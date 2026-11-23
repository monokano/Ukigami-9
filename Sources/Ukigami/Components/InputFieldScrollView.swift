//
//  InputFieldScrollView.swift
//  Ukigami
//
//  複数行の入力欄（NSTextView を入れる NSScrollView）の枠。検索パネルの検索欄・置換欄、
//  整形項目の編集シート（検索・置換・メモ）、チェック項目の編集シート（正規表現・メモ）で共通
//  （2026-11-22・ステップ386）。
//
//  なぜ要るか: macOS 26 以降、ライトモードの windowBackgroundColor が #FFFFFF になり
//  （25 までは #ECECEC 前後）、入力欄の地 textBackgroundColor（#FFFFFF）と同じ色になった。
//  従来の bezelBorder の枠線は #EAEAEA と薄く、入力欄の境目がほとんど見えなくなった
//  （ユーザー指摘・macOS 27.2 で実測＝QUIRKS）。
//
//  見た目（ユーザー確定＝案1「入力欄に薄いグレーの地」）:
//  - macOS 26 以降: 地＝薄いグレー（ライト）／やや明るい黒（ダーク）、角丸6・枠線1
//  - macOS 25 以前: 従来どおり bezelBorder＋textBackgroundColor（ウインドウ地がグレーなので不要）
//
//  使い方: `NSScrollView()` の代わりに `InputFieldScrollView()` を使い、borderType は設定しない
//  （設定すると macOS 26 以降の見た目を上書きしてしまう）。documentView に入れた NSTextView の
//  地色はここで決める＝呼び出し側で backgroundColor を設定しない。
//

import AppKit

final class InputFieldScrollView: NSScrollView {

    static let cornerRadius: CGFloat = 6

    /// macOS 26 以降の見た目（薄いグレー地＋角丸枠）を使うか
    static var usesFilledStyle: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// 入力欄の地（macOS 26 以降）
    static let fillColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.16, alpha: 1)
            : NSColor(white: 0.955, alpha: 1)
    }

    /// 入力欄の枠線（macOS 26 以降）。0.80／0.32 は太く見えたので控えめに＝標準の名前欄の枠に
    /// 近い濃さ（ユーザー選択 2026-11-22・ステップ389）。範囲は地のグレーで分かるので枠は補助程度。
    static let strokeColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.25, alpha: 1)
            : NSColor(white: 0.88, alpha: 1)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        guard Self.usesFilledStyle else {
            borderType = .bezelBorder
            return
        }
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = Self.fillColor
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.masksToBounds = true   // 中身・スクローラを角丸で切る
        // 枠線は layer.borderWidth ではなく重ねたビューで描く＝オフスクリーン描画（cacheDisplay）
        // にも写るので /ui-snapshot で確かめられる（layer の枠線は写らなかった）。
        // 色も動的 NSColor のまま draw で解決されるので、外観の切り替えに自動で追随する。
        addSubview(borderOverlay)
    }

    private let borderOverlay = BorderOverlayView()

    /// NSScrollView は自前で足したサブビューを autoresizing しない（tile が独自に並べる＝
    /// autoresizingMask を付けても 0×0 のまま。実測）ので、ここで大きさを合わせる。
    /// スクローラは後から（hasVerticalScroller の設定時に）足されるので、並べ直しのたびに
    /// 枠線を最前面へ戻す（スクローラの下に潜ると右端の枠線が欠ける）。
    override func tile() {
        super.tile()
        guard borderOverlay.superview === self else { return }
        borderOverlay.frame = bounds
        if subviews.last !== borderOverlay {
            addSubview(borderOverlay, positioned: .above, relativeTo: nil)
        }
    }

    override var documentView: NSView? {
        didSet { applyDocumentBackground() }
    }

    private func applyDocumentBackground() {
        guard let textView = documentView as? NSTextView else { return }
        textView.drawsBackground = true
        textView.backgroundColor = Self.usesFilledStyle ? Self.fillColor : .textBackgroundColor
    }
}

/// 入力欄の角丸の枠線だけを描く。クリック・ドラッグは素通りさせる（下の NSTextView が受ける）。
private final class BorderOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let radius = InputFieldScrollView.cornerRadius
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: radius - 0.5, yRadius: radius - 0.5)
        path.lineWidth = 1
        InputFieldScrollView.strokeColor.setStroke()
        path.stroke()
    }
}
