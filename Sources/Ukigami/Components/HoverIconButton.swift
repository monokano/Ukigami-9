//
//  HoverIconButton.swift
//  Ukigami
//
//  枠なしの SF Symbols アイコンボタン＋MenuButton と同じ hover/push ハイライト
//  （角丸3・labelColor 9%/18%）。整形パネルのサイドバートグルと AddRemoveButton の
//  ＋−で使用（ユーザー要望 2026-07-11＝アイコンボタンの演出を MenuButton に統一）。
//

import AppKit

final class HoverIconButton: NSButton {

    /// マウスが乗っている（薄い角丸ハイライトを敷く。MenuButton と同じ演出）。
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    /// 押下中と同じ濃いハイライトを持続させる（既定 false）。
    /// **非同期に開くもの（NSPopover）を開いている間**の表示に使う＝クリックで立つ
    /// `isHighlighted` はマウスを離すと戻るので、「開いている」ことを示せないため
    /// （2026-08-21・整形／チェックパネルのライブラリ引き出しの「…」で追加）。
    var isActive = false { didSet { if isActive != oldValue { needsDisplay = true } } }

    init(symbolName: String, accessibilityDescription: String,
         pointSize: CGFloat? = nil, weight: NSFont.Weight = .regular) {
        super.init(frame: .zero)
        var image = NSImage(systemSymbolName: symbolName,
                            accessibilityDescription: accessibilityDescription)
        if let pointSize {
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            image = image?.withSymbolConfiguration(config)
        } else if weight != .regular {
            // pointSize を指定しない場合でも太さだけ変えられるようにする。既定サイズ
            // （textStyle .body ＝記号の無指定時と同じ寸法）を保ったまま weight のみ適用。
            let config = NSImage.SymbolConfiguration(textStyle: .body)
                .applying(.init(pointSize: 0, weight: weight))
            image = image?.withSymbolConfiguration(config)
        }
        self.image = image
        isBordered = false
        setButtonType(.momentaryChange)
        imagePosition = .imageOnly
        // ボーダーレスのテンプレ画像は既定でグレーに描かれるため明示（MenuButton の
        // labelColor 描画と揃える。プロジェクト既知の落とし穴）
        contentTintColor = .labelColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: 20, height: 20) }

    // NSButton の既定 alignmentRectInsets はグリフ画像の縦横比（例: plus は正方形に
    // 近いが minus は横棒で縦に短い）に応じて frame を伸縮させる。intrinsicContentSize
    // だけでは防げず、hover の角丸矩形（bounds に描画）が記号ごとに違う大きさ・位置に
    // なってしまう（実測で確認: plus 22pt→25.5pt に膨張、minus 22pt→14.5pt に収縮）。
    // frame を AutoLayout の整合矩形と一致させて揃える。
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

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
        // 押下＝isHighlighted（NSButton がクリック中に立てる）・hover＝トラッキング。
        // 無効時はどちらも敷かない（画像の減光は NSButton 任せ）。
        if isEnabled && (isHighlighted || isActive || isHovered) {
            NSColor.labelColor.withAlphaComponent(isHighlighted || isActive ? 0.18 : 0.09).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        }
        super.draw(dirtyRect)
    }

    override var isEnabled: Bool {
        didSet { if !isEnabled { isHovered = false } }
    }
}
