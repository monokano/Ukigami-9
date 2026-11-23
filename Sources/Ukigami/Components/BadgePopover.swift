//
//  BadgePopover.swift
//  Ukigami
//
//  角丸バブル＋尻尾の「バッジ」ポップオーバー（枠なし・透明背景の子 NSPanel）。
//  **Glow Ai の `BadgePopover.swift` からの移植**（ステップ285・2026-08-30）。
//  描画（`BadgeBubbleView`）・配置計算（`BadgePopoverController.placement`）は移植元のまま。
//
//  Ukigami 向けの相違点は3つだけ:
//   1. SwiftUI ラッパ（`View.badgePopover` モディファイア）は移植しない
//      ＝整形パネル・チェックパネルは AppKit なので使わない。辺の指定は SwiftUI の `Edge`
//      の代わりに `BadgeEdge` を定義した（この部品に SwiftUI を持ち込まないため）。
//   2. 警告色 `badgePopoverWarningColor` を追加。
//   3. `autoCloseAfter`（秒）を追加。
//
//  ⚠️ **`NSPanel` は `ignoresMouseEvents = true` ＝クリックが素通りする＝バッジ自身は
//  クリックを受け取れない。** そのため「外側クリックで閉じる」は `NSEvent` のマウスダウン監視で
//  実現している（`dismissOnClick`。ステップ285 追記1）。監視はイベントを握り潰さない
//  ＝閉じるためのクリックは本来の宛先にも届く（`.transient` な `NSPopover` と同じ振る舞い）。
//

import AppKit

// MARK: - デフォルト色

/// バッジポップオーバーのデフォルト背景色（濃いグレー、α=1.0）
let badgePopoverDefaultColor = NSColor(red: 0.40, green: 0.40, blue: 0.40, alpha: 1.0)

/// 警告用の背景色（赤）。白の太字12pt に対してコントラスト比 約5.5:1。
/// `systemRed` を使わないのは、白文字とのコントラストが 約3.4:1 と低くなるため（ステップ285）。
let badgePopoverWarningColor = NSColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1.0)

// MARK: - 辺の指定

/// バッジが現れるアンカーの辺（SwiftUI の `Edge` と同義。この部品は AppKit 専用なので独自定義）。
/// 例: `.trailing` ＝アンカーの右にバッジが出る（尻尾はバブルの左辺）。
enum BadgeEdge {
    case leading, trailing, top, bottom
}

// MARK: - 描画ビュー（丸角矩形 + 三角の尻尾）

/// バブル本体を NSBezierPath で描画する NSView。
/// `tailEdge` はバブルから見て尻尾が突き出す辺。
/// 例: tailEdge = .maxX のとき、尻尾は右側に突き出す（= アンカーがバブルの右にある）。
private final class BadgeBubbleView: NSView {

    static let cornerRadius: CGFloat = 4
    static let tailLength:   CGFloat = 8   // 尻尾の長さ
    static let tailWidth:    CGFloat = 8   // 尻尾の根元の幅
    let message: String
    let tailEdge: NSRectEdge
    let tailCenter: CGFloat
    let bgColor: NSColor

    init(message: String, tailEdge: NSRectEdge, tailCenter: CGFloat, bgColor: NSColor) {
        self.message = message
        self.tailEdge = tailEdge
        self.tailCenter = tailCenter
        self.bgColor = bgColor
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        let r = Self.cornerRadius
        let tl = Self.tailLength
        let tw = Self.tailWidth

        // バブル本体の矩形（尻尾分を内側に寄せる）
        var body = bounds
        switch tailEdge {
        case .minX: body.origin.x   += tl; body.size.width  -= tl
        case .maxX: body.size.width  -= tl
        case .minY: body.origin.y   += tl; body.size.height -= tl
        case .maxY: body.size.height -= tl
        @unknown default: break
        }

        // 角丸矩形パス
        let bodyPath = NSBezierPath(roundedRect: body, xRadius: r, yRadius: r)

        // 尻尾パス
        let tailPath = NSBezierPath()
        switch tailEdge {
        case .maxX:
            let cy = clampTail(tailCenter, min: body.minY + r + tw/2, max: body.maxY - r - tw/2)
            tailPath.move(to: NSPoint(x: body.maxX, y: cy + tw/2))
            tailPath.line(to: NSPoint(x: body.maxX + tl, y: cy))
            tailPath.line(to: NSPoint(x: body.maxX, y: cy - tw/2))
            tailPath.close()
        case .minX:
            let cy = clampTail(tailCenter, min: body.minY + r + tw/2, max: body.maxY - r - tw/2)
            tailPath.move(to: NSPoint(x: body.minX, y: cy - tw/2))
            tailPath.line(to: NSPoint(x: body.minX - tl, y: cy))
            tailPath.line(to: NSPoint(x: body.minX, y: cy + tw/2))
            tailPath.close()
        case .maxY:
            let cx = clampTail(tailCenter, min: body.minX + r + tw/2, max: body.maxX - r - tw/2)
            tailPath.move(to: NSPoint(x: cx - tw/2, y: body.maxY))
            tailPath.line(to: NSPoint(x: cx, y: body.maxY + tl))
            tailPath.line(to: NSPoint(x: cx + tw/2, y: body.maxY))
            tailPath.close()
        case .minY:
            let cx = clampTail(tailCenter, min: body.minX + r + tw/2, max: body.maxX - r - tw/2)
            tailPath.move(to: NSPoint(x: cx + tw/2, y: body.minY))
            tailPath.line(to: NSPoint(x: cx, y: body.minY - tl))
            tailPath.line(to: NSPoint(x: cx - tw/2, y: body.minY))
            tailPath.close()
        @unknown default: break
        }

        path.append(bodyPath)
        path.append(tailPath)
        path.windingRule = .nonZero

        bgColor.setFill()
        path.fill()

        // テキスト描画
        let textRect = body.insetBy(dx: 10, dy: 7)
        let para = NSMutableParagraphStyle()
        para.alignment = (tailEdge == .minY || tailEdge == .maxY) ? .center : .left
        let attr: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 12),
            .foregroundColor: NSColor.white,
            .paragraphStyle: para,
        ]
        (message as NSString).draw(in: textRect, withAttributes: attr)
    }

    private func clampTail(_ v: CGFloat, min lo: CGFloat, max hi: CGFloat) -> CGFloat {
        if hi < lo { return (lo + hi) / 2 }
        return Swift.min(Swift.max(v, lo), hi)
    }

    /// メッセージから必要なバブルサイズを算出する。
    static func fittingSize(message: String, tailEdge: NSRectEdge) -> NSSize {
        let attr: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12)]
        let textBound = (message as NSString).boundingRect(
            with: NSSize(width: 360, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attr)
        var w = ceil(textBound.width)  + 10 * 2
        var h = ceil(textBound.height) + 7  * 2
        switch tailEdge {
        case .minX, .maxX: w += tailLength
        case .minY, .maxY: h += tailLength
        @unknown default: break
        }
        return NSSize(width: w, height: h)
    }
}

// MARK: - バッジパネル（枠なし・透明背景の NSPanel）

private final class BadgePanel: NSPanel {

    init(contentView: NSView) {
        super.init(contentRect: NSRect(origin: .zero, size: contentView.frame.size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true   // ポップオーバー越しに下のクリックを通す
        level = .floating
        self.contentView = contentView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - コントローラ

final class BadgePopoverController {

    private var panel: BadgePanel?
    private weak var anchorView: NSView?
    private var observers: [NSObjectProtocol] = []
    private var autoCloseTimer: Timer?
    private var clickMonitors: [Any] = []
    private var mouseMoveTimer: Timer?

    var isShown: Bool { panel != nil }

    /// バッジを出す。すでに出ていれば出し直す。
    /// - Parameters:
    ///   - autoCloseAfter: 指定秒後にフェードアウトして消える。nil＝`close()` を呼ぶまで残る。
    ///   - dismissOnClick: true＝どこかがクリックされたら閉じる（既定）。`.transient` な
    ///     `NSPopover` と同じ感覚。バッジ自身はクリックを透過するので `NSEvent` 監視で実現する。
    ///   - dismissOnMouseMove: マウスが表示時の位置からこの距離（pt）以上離れたら閉じる。
    ///     nil＝マウス移動では閉じない（既定）。クリック直後の手ぶれで即消えないよう距離で判定する。
    func show(message: String, edge: BadgeEdge, color: NSColor, relativeTo view: NSView,
              autoCloseAfter: TimeInterval? = nil,
              dismissOnClick: Bool = true,
              dismissOnMouseMove: CGFloat? = nil) {
        close()
        anchorView = view

        guard let window = view.window, let screen = window.screen else { return }

        let preferred = nsRectEdge(from: edge)
        let candidates: [NSRectEdge] = [preferred, opposite(preferred)] + perpendiculars(preferred)

        for candidate in candidates {
            if let placement = placement(for: candidate, message: message,
                                         anchorView: view, window: window, screen: screen) {
                let bubble = BadgeBubbleView(message: message,
                                             tailEdge: candidate,
                                             tailCenter: placement.tailCenter,
                                             bgColor: color)
                bubble.frame = NSRect(origin: .zero, size: placement.size)
                let p = BadgePanel(contentView: bubble)
                p.setFrame(NSRect(origin: placement.origin, size: placement.size), display: true)
                window.addChildWindow(p, ordered: .above)
                p.orderFront(nil)
                self.panel = p
                installObservers(window: window, view: view)
                if let autoCloseAfter {
                    scheduleAutoClose(after: autoCloseAfter)
                }
                if dismissOnClick {
                    installClickMonitors()
                }
                if let dismissOnMouseMove {
                    startMouseMoveWatch(distance: dismissOnMouseMove)
                }
                return
            }
        }
    }

    func close() {
        autoCloseTimer?.invalidate()
        autoCloseTimer = nil
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
        mouseMoveTimer?.invalidate()
        mouseMoveTimer = nil
        if let p = panel {
            p.parent?.removeChildWindow(p)
            p.orderOut(nil)
        }
        panel = nil
        anchorView = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    // MARK: クリックで閉じる

    /// どこかがクリックされたら閉じる（ステップ285 追記1）。
    /// ⚠️ **バッジは `ignoresMouseEvents` ＝クリックを透過する＝ヒットテストされない。**
    /// したがって「バッジの外か中か」を判定する必要はない＝**どのクリックでも閉じてよい**。
    /// - ローカル監視＝このアプリ内のクリック。**イベントはそのまま返す**（握り潰さない）
    ///   ＝閉じるためのクリックは本来の宛先にも届く（`.transient` な `NSPopover` と同じ）。
    /// - グローバル監視＝他アプリのクリック。マウスイベントの監視はアクセシビリティ権限を要さない
    ///   （権限が要るのはキーイベント）。
    /// ⚠️ **バッジを出したクリック自身では閉じない。** `NSButton` の action が呼ばれるのは
    /// 押した `mouseDown` の**処理中**（ボタンのトラッキングループの中）＝監視を仕掛けるのはその後で、
    /// 続く `mouseUp` はトラッキングループが食べる。監視するのは `…MouseDown` だけ。
    private func installClickMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // ⚠️ `if let x = …(matching:) { … }` と書くと末尾クロージャが if 本体と誤読される。
        // ハンドラは `handler:` ラベル付きで渡し、束縛は別行にする。
        let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.close()
            return event
        })
        if let local { clickMonitors.append(local) }

        let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.close()
        })
        if let global { clickMonitors.append(global) }
    }

    // MARK: マウスを動かしたら閉じる

    /// 表示時のマウス位置から `distance` 以上離れたら閉じる（ステップ354）。
    /// ⚠️ `mouseMoved` の監視ではなくポーリングにしている＝ローカル監視の `mouseMoved` は
    /// ウィンドウの `acceptsMouseMovedEvents` に左右され、パネルごとに設定を持ち込みたくないため。
    /// `NSEvent.mouseLocation` はスクリーン座標＝どのアプリの上で動かしても判定できる。
    private func startMouseMoveWatch(distance: CGFloat) {
        let origin = NSEvent.mouseLocation
        mouseMoveTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            let now = NSEvent.mouseLocation
            if hypot(now.x - origin.x, now.y - origin.y) >= distance {
                self?.close()
            }
        }
    }

    // MARK: 自動で消える

    /// 指定秒後にフェードアウトさせる（ステップ285）。
    /// クリックで閉じられる（`dismissOnClick`）ようになった今も、**放置されたときの上限**として残す
    /// ＝赤い警告を画面に置きっぱなしにしない。フェードの途中で `close()` されても、
    /// `panel` を握り直さないので安全。
    private func scheduleAutoClose(after seconds: TimeInterval) {
        autoCloseTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, let panel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                // フェード中に出し直されていたら、その新しいバッジを消さない
                guard let self, self.panel === panel else { return }
                self.close()
            })
        }
    }

    // MARK: 配置計算

    private struct Placement {
        let origin: NSPoint     // スクリーン座標
        let size: NSSize
        let tailCenter: CGFloat // バブル座標系での尻尾中心
    }

    private func placement(for tailEdge: NSRectEdge,
                           message: String,
                           anchorView: NSView,
                           window: NSWindow,
                           screen: NSScreen) -> Placement? {
        let size = BadgeBubbleView.fittingSize(message: message, tailEdge: tailEdge)
        let visible = screen.visibleFrame

        // アンカービューの window 座標 → screen 座標
        let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
        let anchorInScreen = window.convertToScreen(anchorInWindow)

        let gap: CGFloat = 0
        var origin = NSPoint.zero

        switch tailEdge {
        case .maxX: origin.x = anchorInScreen.minX - size.width - gap
        case .minX: origin.x = anchorInScreen.maxX + gap
        case .minY: origin.y = anchorInScreen.maxY + gap
        case .maxY: origin.y = anchorInScreen.minY - size.height - gap
        @unknown default: return nil
        }

        // 主軸（尻尾が突き出す方向）が画面内に収まらない場合はこの edge を不採用
        switch tailEdge {
        case .maxX: if origin.x < visible.minX { return nil }
        case .minX: if origin.x + size.width > visible.maxX { return nil }
        case .minY: if origin.y + size.height > visible.maxY { return nil }
        case .maxY: if origin.y < visible.minY { return nil }
        @unknown default: return nil
        }

        // 副軸（尻尾と平行な方向）はバブルを画面内にクランプし、
        // 尻尾の中心位置でアンカー中心を指すように補正する。
        let tailCenter: CGFloat
        switch tailEdge {
        case .maxX, .minX:
            let desiredY = anchorInScreen.midY - size.height / 2
            origin.y = clamp(desiredY, lo: visible.minY, hi: visible.maxY - size.height)
            tailCenter = anchorInScreen.midY - origin.y
        case .minY, .maxY:
            let desiredX = anchorInScreen.midX - size.width / 2
            origin.x = clamp(desiredX, lo: visible.minX, hi: visible.maxX - size.width)
            tailCenter = anchorInScreen.midX - origin.x
        @unknown default: return nil
        }

        return Placement(origin: origin, size: size, tailCenter: tailCenter)
    }

    private func clamp(_ v: CGFloat, lo: CGFloat, hi: CGFloat) -> CGFloat {
        if hi < lo { return lo }
        return Swift.min(Swift.max(v, lo), hi)
    }

    // BadgeEdge → 尻尾が突き出す辺（NSRectEdge）
    // edge = .leading → ポップオーバーはアンカーの左、尻尾はバブルの右辺(.maxX)
    private func nsRectEdge(from edge: BadgeEdge) -> NSRectEdge {
        switch edge {
        case .leading:  return .maxX
        case .trailing: return .minX
        case .top:      return .minY
        case .bottom:   return .maxY
        }
    }

    private func opposite(_ e: NSRectEdge) -> NSRectEdge {
        switch e {
        case .minX: return .maxX
        case .maxX: return .minX
        case .minY: return .maxY
        case .maxY: return .minY
        @unknown default: return .maxX
        }
    }

    private func perpendiculars(_ e: NSRectEdge) -> [NSRectEdge] {
        switch e {
        case .minX, .maxX: return [.maxY, .minY]
        case .minY, .maxY: return [.maxX, .minX]
        @unknown default: return []
        }
    }

    // MARK: アンカーの追従／クローズ

    private func installObservers(window: NSWindow, view: NSView) {
        let nc = NotificationCenter.default
        let names: [NSNotification.Name] = [
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSView.frameDidChangeNotification,
            NSView.boundsDidChangeNotification,
        ]
        view.postsFrameChangedNotifications = true
        for name in names {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.reposition()
            }
            observers.append(obs)
        }
        let closeObs = nc.addObserver(forName: NSWindow.willCloseNotification,
                                      object: window, queue: .main) { [weak self] _ in
            self?.close()
        }
        observers.append(closeObs)
    }

    private func reposition() {
        guard let view = anchorView, let window = view.window, let screen = window.screen,
              let panel = panel,
              let bubble = panel.contentView as? BadgeBubbleView else { return }
        if let placement = placement(for: bubble.tailEdge, message: bubble.message,
                                     anchorView: view, window: window, screen: screen) {
            panel.setFrame(NSRect(origin: placement.origin, size: placement.size), display: true)
        }
    }
}
