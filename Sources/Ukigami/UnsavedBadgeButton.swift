//
//  UnsavedBadgeButton.swift
//  Ukigami
//
//  未保存インジケータ（整形パネル・確認パネルのセットポップアップ右で共用）。
//  2026-07-19 ステップ163: 「Unsaved…」カプセルバッジ → 文字なしの赤丸へ変更
//  （ユーザー要望＝幅の節約。ウィンドウのクローズボタンと同系の見せ方）。
//  クリックで保存/元に戻す/別名で保存のポップオーバーを開く
//  （target/action・toolTip は持ち主のコントローラが設定する）。
//

import AppKit

/// クローズボタン風の小さな赤丸（クリック可能）。文字は描かない。
/// hover でわずかに濃く・押下でさらに濃くして、押せることを示す。
final class UnsavedBadgeButton: NSButton {

    /// 丸の直径（ウィンドウのクローズボタンと同じ 12pt）
    private let diameter: CGFloat = 12

    /// マウスが乗っている（HoverIconButton と同じ流儀の押せる演出）
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        isBordered = false                 // 既定のベゼルは描かない（自前で丸を描く）
        setButtonType(.momentaryChange)
        imagePosition = .noImage
        // 文字が無いので読み上げ用のラベルを持つ（既存キーを再利用）
        setAccessibilityLabel(String(localized: "Unsaved…"))
        // 常に固有サイズを保つ（ウィンドウ幅の変化は隣のポップアップに吸わせる）
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: diameter, height: diameter)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        // 色・寸法は本物のクローズボタンを開発機（macOS 15）でレンダリングして
        // ピクセル実測した値（丸12pt。ライト/ダーク共通＝トラフィックライトは
        // 外観で色を変えない）。中央の点（変更ありクローズボタンの再現）は一度入れたが
        // 「不安感をかきたてられる」でユーザーが削除を確定（2026-07-19）＝再提案しない。
        let base = NSColor(srgbRed: 0.96, green: 0.38, blue: 0.35, alpha: 1.0)
        let rim = NSColor(srgbRed: 0.84, green: 0.26, blue: 0.23, alpha: 1.0)

        let circle = NSRect(x: (bounds.width - diameter) / 2,
                            y: (bounds.height - diameter) / 2,
                            width: diameter, height: diameter)

        // 地の丸＋輪郭（0.5pt 内側に細い縁＝クローズボタンの見え方に寄せる）
        base.setFill()
        NSBezierPath(ovalIn: circle).fill()
        rim.setStroke()
        let rimPath = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
        rimPath.lineWidth = 0.5
        rimPath.stroke()

        // hover/押下＝丸の内側だけ黒を薄く重ねる
        if isEnabled && (isHighlighted || isHovered) {
            NSColor.black.withAlphaComponent(isHighlighted ? 0.25 : 0.12).setFill()
            NSBezierPath(ovalIn: circle).fill()
        }
    }
}
