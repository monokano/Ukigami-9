import AppKit

/// 自前描画のアイコンでメニューを表示するボタン。
/// クリックでメニューを表示するのに使用する。
///
/// 使用例:
///   let btn = MenuButton()
///   btn.icon = .gaugeWithNeedle        // 省略時は ≡▾（4本線＋三角）
///   btn.onAction = { point in /* メニューを表示 */ }
///   btn.onCommandKeyAction = { point in /* 別の動作 */ }
///   view.addSubview(btn)
class MenuButton: NSView {

    // MARK: - コールバック (Xojo の Event に相当)

    /// 通常クリック時 (Xojo: Action イベント)
    var onAction: ((_ location: CGPoint) -> Void)?

    /// Command+クリック時 (Xojo: CommandkeyAction イベント)
    var onCommandKeyAction: ((_ location: CGPoint) -> Void)?

    // MARK: - 外観

    /// 描画するアイコンの種類。
    enum Icon {
        /// 4本の横線＋下向き三角形（≡▾。従来の見た目＝既定）
        case menuList
        /// 3本の横線だけのシンプルなハンバーガー（▾なし。丸端）。
        /// 整形パネル用＝モック（2026-07-11 の設計相談）の ti-menu-2 の見た目をユーザーが採用
        case hamburger
        /// ゲージ＋針（SF Symbols「gauge.with.needle」相当の自前描画。
        /// シンボル自体は macOS 14+ のため deployment target 13.5 では使えない）
        case gaugeWithNeedle
    }

    /// 表示するアイコン。デフォルト: menuList（従来の見た目）
    var icon: Icon = .menuList { didSet { needsDisplay = true } }

    /// アイコン周囲の余白（pt）。大きくするほどアイコンが小さくなる。デフォルト: 1
    var iconInset: CGFloat = 1 { didSet { needsDisplay = true } }

    // MARK: - hover / push の演出状態

    /// マウスが乗っている（薄い角丸ハイライトを敷く）。
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    /// 押下中（濃いハイライト）。onAction のメニュー表示（popUp）は同期なので、
    /// メニューが開いている間も押下表示が続く＝本物のメニューボタンと同じ振る舞いになる。
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// 現在のマウス位置から hover 状態を取り直す
    /// （メニュー表示中はトラッキングイベントが飛ばず、閉じた後に状態がずれるため）。
    private func refreshHover() {
        guard let window else { isHovered = false; return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        isHovered = bounds.contains(point)
    }

    // MARK: - 初期化

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // MARK: - レイアウト

    override var intrinsicContentSize: NSSize {
        NSSize(width: 20, height: 20)
    }

    // MARK: - 描画
    // 20×20pt 固定サイズ前提。NSView座標（y=0が下端）。
    // iconInset で余白を設けてアイコンを縮小できる。

    override func draw(_ dirtyRect: NSRect) {
        // hover / push のハイライト（ツールバーボタン風の角丸。押下中は濃く）。
        if isPressed || isHovered {
            NSColor.labelColor.withAlphaComponent(isPressed ? 0.18 : 0.09).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        }

        NSColor.labelColor.setFill()
        NSColor.labelColor.setStroke()

        // iconInset 分だけ内側にスケール・オフセット
        let scale = (20.0 - 2 * iconInset) / 20.0
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let xf = NSAffineTransform()
        xf.translateX(by: iconInset, yBy: iconInset)
        xf.scale(by: scale)
        xf.concat()

        switch icon {
        case .menuList:        drawMenuList()
        case .hamburger:       drawHamburger()
        case .gaugeWithNeedle: drawGaugeWithNeedle()
        }
    }

    /// 3本の横線（▾なしのハンバーガー）。Tabler `menu-2` 相当＝等幅3本・丸端。
    /// 20×20 内で幅 12・太さ 1.4・ピッチ 4（中央の線が y=10）。線幅はゲージ（円 Ø13・
    /// 線幅 1.4）と共通。幅 13 で円と端を揃えたら大きく見える→一段階縮小（ユーザー指示
    /// 2026-07-11。検索パネルの縦積みでオフスクリーン比較）。
    /// 太さは 1.6→1.4 へ微減（アイコンの線を少し細く・ユーザー要望 2026-07-12）。
    private func drawHamburger() {
        let path = NSBezierPath()
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        for i in 0..<3 {
            let y = 6 + CGFloat(i) * 4
            path.move(to: NSPoint(x: 4, y: y))
            path.line(to: NSPoint(x: 16, y: y))
        }
        path.stroke()
    }

    /// ≡▾（4本線＋下向き三角形）。
    private func drawMenuList() {
        // ── 4本の横線（左側: x 1–11, 高さ 1.5pt, 3ptピッチ） ─────────────
        for i in 0..<4 {
            let y = 4.0 + CGFloat(i) * 3.0
            NSBezierPath(rect: NSRect(x: 1, y: y, width: 10, height: 1.5)).fill()
        }

        // ── 下向き三角形（右側: 幅 5.5pt・高さ 4pt。下端をバー下端 y=4 に揃える） ──
        // 7×5・天地中央 → 5.5×4・下端揃えへ縮小（ユーザー要望 2026-07-04）。
        // 全体幅 19.5→18pt になったぶん、アイコン全体を 1pt 右へ寄せて
        // hover ハイライトの 20×20 ボックス内で光学的に中央に置く（x 1..19）。
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 13.5, y: 8.0))    // 左上
        path.line(to: NSPoint(x: 19.0, y: 8.0))    // 右上
        path.line(to: NSPoint(x: 16.25, y: 4.0))   // 下の頂点（バー下端と同じ高さ）
        path.close()
        path.fill()
    }

    /// ゲージ＋針（SF Symbols「gauge.with.needle」の再現）。
    /// **閉じた円**の盤面＋中心から左上 135° へ伸びる**先細りのくさび形**の針
    /// （macOS 15 実機で本物のシンボルをレンダリングして形状を照合済み 2026-07-04。
    /// 当初の「下が開いた円弧」は誤った記憶＝開口が「切れている」ように見えるとユーザー指摘）。
    /// サイズは ≡▾ とのバランスで r6.5・線幅1.4（オフスクリーン比較で決定。
    /// 1.6→1.4 へ微減＝ハンバーガーと共通・アイコンの線を少し細く 2026-07-12）。
    private func drawGaugeWithNeedle() {
        let center = NSPoint(x: 10, y: 10)
        let radius: CGFloat = 6.5
        let lineWidth: CGFloat = 1.4

        // ── 盤面＝閉じた円 ───────────────────────────────────────────────
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                               width: radius * 2, height: radius * 2))
        ring.lineWidth = lineWidth
        ring.stroke()

        // ── 針＝丸い付け根（中心）から左上 135° へ先細りするくさび形 ─────
        // 付け根の半円＋先端へ収束する三角形を1つの塗りパスで描く。
        let angle = 135.0 * CGFloat.pi / 180.0
        let tipLength = radius * 0.7          // 先端は盤面の内側（本物と同じ約7割）
        let baseHalfWidth: CGFloat = 1.3      // 付け根の太さ（旧ハブに相当）
        let tip = NSPoint(x: center.x + cos(angle) * tipLength,
                          y: center.y + sin(angle) * tipLength)
        // 針軸と直交する付け根の両端（135°±90°＝45°と225°方向）
        let base1 = NSPoint(x: center.x + cos(angle - .pi / 2) * baseHalfWidth,
                            y: center.y + sin(angle - .pi / 2) * baseHalfWidth)
        let base2 = NSPoint(x: center.x + cos(angle + .pi / 2) * baseHalfWidth,
                            y: center.y + sin(angle + .pi / 2) * baseHalfWidth)
        let needle = NSBezierPath()
        needle.move(to: base1)
        needle.line(to: tip)
        needle.line(to: base2)
        // 付け根を丸める（225°→45° を反時計回り＝針と反対側の 315° 経由でまわる半円）
        needle.appendArc(withCenter: center, radius: baseHalfWidth,
                         startAngle: 225, endAngle: 45, clockwise: false)
        needle.close()
        needle.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: - マウス操作

    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        isPressed = true
        displayIfNeeded()   // popUp（同期・入れ子イベントループ）の前に押下表示を画面へ反映
        if event.modifierFlags.contains(.command) {
            onCommandKeyAction?(location)
        } else {
            onAction?(location)
        }
        isPressed = false
        refreshHover()
    }
}
