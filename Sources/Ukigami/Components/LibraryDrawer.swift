//
//  LibraryDrawer.swift
//  Ukigami
//
//  整形／チェックパネルのライブラリ引き出し（中段「…」）。**パネルに付く子ウインドウ**
//  （2026-10-16・ステップ329。それまでは NSPopover＝ステップ272/273）。
//
//  なぜ NSPopover をやめたか: NSPopover は表示中でも contentSize を変えられるが、
//  **本体は常にアンカー（「…」）の縦中心に揃い上下へ均等に伸び縮みする**
//  （positioningRect はアンカーの bounds を超えた分が無視される＝QUIRKS）。
//  中身に合わせると開閉・絞り込みのたびに上端が動くので、画面の高さいっぱいに
//  固定していた＝中身が短いと下に空白が残った（ユーザー指摘）。
//  子ウインドウなら**上端を固定したまま高さ＝中身**にできる。
//
//  配置（ユーザー確定 2026-10-16＝検証アプリ `検証用/子ウインドウ引き出し検証/` で選択）:
//  - 上端＝パネルのコンテンツ上端（タイトルバーの下）
//  - 高さ＝中身ぴったり。画面の可視領域の下端（−12）で止めて中はスクロール。
//    下に 240 も取れないときだけ上端を持ち上げる
//  - 横＝パネルの右（間隔1＝実機で 4→3→2→1 と詰めた。2 はステップ356、1 は 2026-11-22）。画面に入らなければ左へ回り込む（NSPopover と同じ）
//  - 矢羽あり（「…」を指す）・高さ変化のアニメーションなし
//

import AppKit

final class LibraryDrawer {

    static let bodyWidth: CGFloat = 230        // サイドバー既定幅 170 では窮屈なので少し広い
    static let gap: CGFloat = 1
    static let screenMargin: CGFloat = 12
    static let minimumHeight: CGFloat = 240

    private let window = DrawerWindow()
    private let shape = DrawerShapeView()
    private let contentHeight: () -> CGFloat
    private weak var parent: NSWindow?
    private weak var anchor: NSView?
    private var observers: [NSObjectProtocol] = []

    /// 閉じた（「…」の再クリック・Esc・パネルを閉じた）。「…」の押下表示を戻すのに使う
    var onClose: (() -> Void)?

    /// - Parameters:
    ///   - content: 引き出しの中身（絞り込み欄＋カタログ）。背景は塗らないこと＝地は引き出しが持つ
    ///   - contentHeight: 中身をスクロールせずに全部見せるのに要る高さ
    init(content: NSView, contentHeight: @escaping () -> CGFloat) {
        self.contentHeight = contentHeight
        window.contentView = shape
        content.translatesAutoresizingMaskIntoConstraints = false
        shape.body.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: shape.body.topAnchor),
            content.leadingAnchor.constraint(equalTo: shape.body.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: shape.body.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: shape.body.bottomAnchor),
        ])
        window.onEscape = { [weak self] in self?.close() }
    }

    var isShown: Bool { window.isVisible }

    func show(from anchor: NSView, in parent: NSWindow) {
        guard !isShown else { return }
        self.anchor = anchor
        self.parent = parent
        // パネルは isFloatingPanel（文書ウィンドウの上に浮く）＝同じ層に置かないと文書の下に潜る
        window.level = parent.level
        relayout()
        parent.addChildWindow(window, ordered: .above)
        window.orderFront(nil)
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didChangeScreenNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) {
                [weak self] _ in self?.relayout()
            })
        }
    }

    func close() {
        guard isShown else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        parent?.removeChildWindow(window)
        window.orderOut(nil)
        onClose?()
    }

    /// 位置と高さを合わせ直す。中身の高さが変わったとき（開閉・絞り込み）にも呼ぶ。
    func relayout() {
        guard let parent, let anchor,
              let screen = parent.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame.insetBy(dx: 0, dy: Self.screenMargin)
        let anchorRect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let width = Self.bodyWidth + DrawerShapeView.arrowLength

        var top = min(parent.frame.minY + parent.contentLayoutRect.maxY, visible.maxY)
        let wanted = contentHeight()
        let floor = min(wanted, Self.minimumHeight)
        if top - visible.minY < floor { top = min(visible.maxY, visible.minY + floor) }
        let height = min(wanted, top - visible.minY)

        let fitsRight = parent.frame.maxX + Self.gap + width <= screen.visibleFrame.maxX
        let x = fitsRight ? parent.frame.maxX + Self.gap : parent.frame.minX - Self.gap - width
        shape.arrowSide = fitsRight ? .left : .right
        shape.arrowFromTop = top - anchorRect.midY
        window.setFrame(NSRect(x: x, y: top - height, width: width, height: height).integral,
                        display: true)
    }
}

// MARK: - ウインドウ

/// 枠なしだがキーを取れる（絞り込み欄のため）。becomesKeyOnlyIfNeeded＝行のクリックや
/// ドラッグではパネルからキーを奪わない（UkigamiPanel と同じ）。
private final class DrawerWindow: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 239, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = true          // パネルと同じく、他アプリへ切り替えたら隠れる
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

// MARK: - 形（角丸の本体＋矢羽）

private enum ArrowSide { case left, right }

/// 地＝NSVisualEffectView（material .popover＝NSPopover と同じ地）を「角丸＋矢羽」の形でマスク。
/// 影はウインドウの影（形に沿う）。
private final class DrawerShapeView: NSView {
    static let radius: CGFloat = 10
    static let arrowLength: CGFloat = 9
    static let arrowHalfBase: CGFloat = 9

    var arrowSide: ArrowSide = .left {
        didSet { if arrowSide != oldValue { needsLayout = true } }
    }
    /// 矢羽の中心＝本体上端からの距離
    var arrowFromTop: CGFloat = 24 {
        didSet { if arrowFromTop != oldValue { needsLayout = true } }
    }

    private let effect = NSVisualEffectView()
    /// 中身を置く領域（矢羽を除いた本体）
    let body = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        addSubview(effect)
        addSubview(body)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var bodyRect: NSRect {
        var rect = bounds
        rect.size.width -= Self.arrowLength
        if arrowSide == .left { rect.origin.x += Self.arrowLength }
        return rect
    }

    private func shapePath() -> NSBezierPath {
        let rect = bodyRect
        let path = NSBezierPath(roundedRect: rect, xRadius: Self.radius, yRadius: Self.radius)
        // 矢羽は角丸にかからない範囲へ寄せる（「…」が本体の縦範囲の外にあるときも形を保つ）
        let limit = Self.radius + Self.arrowHalfBase
        let fromTop = min(max(arrowFromTop, limit), max(limit, rect.height - limit))
        let cy = rect.maxY - fromTop
        let baseX = arrowSide == .left ? rect.minX + 1 : rect.maxX - 1
        let tipX = arrowSide == .left ? rect.minX - Self.arrowLength : rect.maxX + Self.arrowLength
        // ⚠️ 三角は本体（角丸四角＝反時計回り）と同じ回転方向で描くこと。逆向きだと
        //   nonZero 規則で本体との重なり（1px 幅）が相殺されて穴になり、影の縁が継ぎ目に見える
        //   （左回り込み＝矢羽が右のときに実際に起きた。ステップ384）。上→先端→下 は左なら反時計回り、
        //   右なら時計回りになるので、右のときは 下→先端→上 の順にする。
        let h = arrowSide == .left ? Self.arrowHalfBase : -Self.arrowHalfBase
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: baseX, y: cy + h))
        arrow.line(to: NSPoint(x: tipX, y: cy))
        arrow.line(to: NSPoint(x: baseX, y: cy - h))
        arrow.close()
        path.append(arrow)
        return path
    }

    override func layout() {
        super.layout()
        body.frame = bodyRect
        effect.frame = bounds
        let path = shapePath()
        effect.maskImage = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.black.setFill()
            path.fill()
            return true
        }
        window?.invalidateShadow()
    }
}
