//
//  WindowFrameManager.swift
//  Ukigami
//
//  文書ウィンドウのサイズ・位置を記憶し、次の挙動を担う：
//   - (B) 終了→起動など最初の 1 枚: 保存フレーム（サイズ＋位置）を復元。可視領域外なら
//        サイズを保って位置をずらし、収まらなければクランプ。
//   - (C) ⌘N で増えた 2 枚目以降: サイズだけ継承し、カスケード元（最前面の既存文書ウィンドウ）と同じディスプレイ内に
//        カスケード配置。下端が Dock に潜りそうなら上端だけその画面の上端へ（左位置はカスケード継続）、右端が
//        はみ出しそうならその画面の左上隅へ全リセット。macOS が新規を隣画面に置いても元ウィンドウの画面へ収め直す。
//  ※ いずれも上端/下端/左端/右端が（表示中ディスプレイの）可視領域からはみ出さないよう最終調整する（移動優先・無理ならクランプ）。
//  ※ SwiftUI DocumentGroup は state restoration を非サポートのため、フレーム永続化は自前で行う。
//

import SwiftUI
import AppKit

/// 文書ウィンドウのフレーム（サイズ・位置）を UserDefaults に記憶する。
enum WindowFrameStore {
    private static let key = "window.lastDocumentFrame"

    static func save(_ frame: NSRect) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: key)
    }

    static func load() -> NSRect? {
        guard let s = UserDefaults.standard.string(forKey: key) else { return nil }
        let r = NSRectFromString(s)
        return (r.width > 0 && r.height > 0) ? r : nil
    }
}

/// view が window に追加された瞬間を捉えるための NSView。makeNSView の async より早い
/// （＝ウィンドウが画面に出る前の）タイミングでフレームを確定でき、ちらつき防止に使う。
final class WindowAttachView: NSView {
    var onMoveToWindow: ((NSWindow) -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        onMoveToWindow?(window)
    }
}

/// ContentView の背面に置き、各文書ウィンドウのフレームを管理する。
struct WindowFrameManager: NSViewRepresentable {
    /// このウィンドウがファイルを開いて生まれたか（＝空ウィンドウ再利用の起点になりうる）。
    /// 新規（⌘N）・起動時のウィンドウは false。
    var isFileBacked: Bool

    func makeNSView(context: Context) -> NSView {
        let view = WindowAttachView()
        // 主経路：view が window に付いた瞬間（＝ウィンドウが画面に出る前のことが多い）に attach する。
        //  表示前に位置を決められるので、既定のカスケード位置で一瞬見えてから移動する「ちらつき」を防げる。
        view.onMoveToWindow = { [coordinator = context.coordinator] window in
            coordinator.attach(to: window)
        }
        // フォールバック：viewDidMoveToWindow が期待通り呼ばれない場合に備え、次ランループでも試みる
        //  （attach は self.window == nil ガードで一度きり。二重に呼んでも害はない）。
        DispatchQueue.main.async { [coordinator = context.coordinator] in
            guard let window = view.window else { return }
            coordinator.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(isFileBacked: isFileBacked) }

    final class Coordinator: NSObject {
        /// 生成済みの文書ウィンドウ（自分以外の枚数で「起動時 or ⌘N」を判定する）。
        /// 弱参照なので閉じたウィンドウは自動で抜ける（UkigamiColorWell と同じパターン）。
        private static let liveWindows = NSHashTable<NSWindow>.weakObjects()

        /// このウィンドウがファイルを開いて生まれたか（空ウィンドウ再利用の起点になりうる）。
        private let isFileBacked: Bool

        private weak var window: NSWindow?
        private var tokens: [NSObjectProtocol] = []

        init(isFileBacked: Bool) {
            self.isFileBacked = isFileBacked
            super.init()
        }

        func attach(to window: NSWindow) {
            guard self.window == nil else { return }
            self.window = window

            // このウィンドウが現れた時点で、既に他の文書ウィンドウがあるか。
            let others = Coordinator.liveWindows.allObjects.filter { $0 !== window }
            Coordinator.liveWindows.add(window)

            if isFileBacked, let reused = Coordinator.reusableEmptyFront(excluding: window) {
                // ファイルを開いて生まれたウィンドウで、直前に最前面だったのが「空ウィンドウ」だった場合
                //  → 空ウィンドウのサイズ・位置を引き継ぎ、「空ウィンドウがそのままファイルに変わった」ように見せる。
                //    NSDocumentController には触れず、NSWindow のプロパティだけで完結させる（SwiftUI DocumentGroup と非干渉）。
                let frame = reused.frame
                let visible = Coordinator.visibleFrame(containing: frame, fallback: window)
                // このウィンドウを、画面に出る「前」に空ウィンドウの位置へ重ねて置く（display:false）。
                window.setFrame(Coordinator.fitInside(frame, within: visible), display: false)
                // ウィンドウのフェードインは NSAutomaticWindowAnimationsEnabled=false（UkigamiApp.init）で
                //  無効化済みなので、新ウィンドウは空ウィンドウの位置に瞬時に出る。空ウィンドウはこのウィンドウが
                //  表示された後（次ランループ）に閉じる。位置が同じなので、裏で静かに消える。
                DispatchQueue.main.async { reused.close() }
            } else if let saved = WindowFrameStore.load() {
                if others.isEmpty {
                    // (B) 最初の 1 枚: サイズ＋位置を復元。可視領域からはみ出すなら
                    //     サイズを保ったまま位置をずらし、収まらない軸だけクランプ。
                    let visible = Coordinator.visibleFrame(containing: saved, fallback: window)
                    window.setFrame(Coordinator.fitInside(saved, within: visible), display: true)
                } else {
                    // (C) ⌘N: サイズだけ継承し、カスケード元（最前面の既存文書ウィンドウ）と同じディスプレイ内に
                    //     配置する。⚠️ macOS は新規ウィンドウを元ウィンドウの右下＝隣の画面に置くことがあるため、
                    //     window.screen（＝生まれた画面）ではなく「カスケード元の画面」を基準にして、その画面内へ収める。
                    //     ・右端がはみ出しそう → その画面の左上隅へ全リセット。
                    //     ・下端が Dock に潜りそう → 上端だけその画面の上端へ（左位置はカスケード継続＝列が右へ進む）。
                    let size = saved.size
                    let cascadeStep: CGFloat = 24

                    // カスケード元＝自分以外で最前面の文書ウィンドウ（手動移動・アクティブ画面に追従）。
                    let live = Coordinator.liveWindows.allObjects
                    let front = NSApp.orderedWindows.first { w in
                        w !== window && live.contains { $0 === w }
                    }
                    // 基準画面は「カスケード元の画面」。無ければ自分の画面。
                    let anchorScreen = front?.screen ?? window.screen
                    let visible = anchorScreen?.visibleFrame
                        ?? Coordinator.visibleFrame(containing: window.frame, fallback: window)

                    let base = front.map { NSPoint(x: $0.frame.minX, y: $0.frame.maxY) }
                        ?? NSPoint(x: visible.minX, y: visible.maxY)

                    var topLeft = NSPoint(x: base.x + cascadeStep, y: base.y - cascadeStep)
                    if topLeft.x + size.width > visible.maxX {
                        // 右端がはみ出す → 左上隅へ全リセット。
                        topLeft = NSPoint(x: visible.minX, y: visible.maxY)
                    } else if topLeft.y - size.height < visible.minY {
                        // 下端が Dock に潜る → 上端だけ可視領域上端へ（x はそのまま＝カスケード継続）。
                        topLeft = NSPoint(x: topLeft.x, y: visible.maxY)
                    }

                    // 4 辺すべてがはみ出さないよう最終調整（サイズ維持で移動、無理ならクランプ）。
                    let placed = NSRect(x: topLeft.x, y: topLeft.y - size.height,
                                        width: size.width, height: size.height)
                    window.setFrame(Coordinator.fitInside(placed, within: visible), display: true)
                }
            }

            // フレーム変化を保存する（デリゲートは奪わず通知で監視）。
            let nc = NotificationCenter.default
            for name in [NSWindow.didResizeNotification,
                         NSWindow.didMoveNotification,
                         NSWindow.willCloseNotification] {
                let token = nc.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                    guard let window else { return }
                    WindowFrameStore.save(window.frame)
                }
                tokens.append(token)
            }
        }

        /// ファイルを開いて生まれた window の直前に最前面だった「空ウィンドウ」を返す（無ければ nil）。
        /// 空ウィンドウ = 無題（`representedURL == nil`）・未編集（`!isDocumentEdited`）・本文テキストが空、の3条件すべて。
        /// 「自分以外で最前面の文書ウィンドウ」1 枚だけを見る＝最前面が空のときだけ再利用する（要件）。
        static func reusableEmptyFront(excluding window: NSWindow) -> NSWindow? {
            let live = liveWindows.allObjects
            guard let front = NSApp.orderedWindows.first(where: { w in
                w !== window && w.isVisible && !w.isMiniaturized && live.contains { $0 === w }
            }) else { return nil }
            guard front.representedURL == nil,   // ② 無題（ファイル未添付＝プロキシアイコン無し）
                  !front.isDocumentEdited,        // ③ 未編集（クローズボタンのドット無し）
                  isTextEmpty(in: front)          // ① 本文が空
            else { return nil }
            return front
        }

        /// ウィンドウ内の本文 NSTextView を探し、テキストが空かを返す（見つからなければ空とみなす）。
        static func isTextEmpty(in window: NSWindow) -> Bool {
            guard let textView = firstTextView(in: window.contentView) else { return true }
            return textView.string.isEmpty
        }

        /// ビュー階層から最初に見つかった NSTextView を返す。
        static func firstTextView(in view: NSView?) -> NSTextView? {
            guard let view else { return nil }
            if let textView = view as? NSTextView { return textView }
            for subview in view.subviews {
                if let found = firstTextView(in: subview) { return found }
            }
            return nil
        }

        /// frame を size を保ったまま visible 内へ移動する。収まらない（frame が visible より大きい）
        /// 軸だけサイズをクランプする。上端/下端/左端/右端のすべてがはみ出さないことを保証。
        static func fitInside(_ frame: NSRect, within visible: NSRect) -> NSRect {
            var f = frame
            if f.width > visible.width {
                f.origin.x = visible.minX
                f.size.width = visible.width
            } else {
                if f.maxX > visible.maxX { f.origin.x = visible.maxX - f.width }
                if f.minX < visible.minX { f.origin.x = visible.minX }
            }
            if f.height > visible.height {
                f.origin.y = visible.minY
                f.size.height = visible.height
            } else {
                if f.maxY > visible.maxY { f.origin.y = visible.maxY - f.height }
                if f.minY < visible.minY { f.origin.y = visible.minY }
            }
            return f
        }

        /// frame に最も大きく重なる画面の visibleFrame。無ければ fallback の画面／メイン画面。
        static func visibleFrame(containing frame: NSRect, fallback: NSWindow) -> NSRect {
            let best = NSScreen.screens.max { a, b in
                let ai = a.frame.intersection(frame), bi = b.frame.intersection(frame)
                return ai.width * ai.height < bi.width * bi.height
            }
            return (best ?? fallback.screen ?? NSScreen.main)?.visibleFrame ?? frame
        }

        deinit {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
        }
    }
}
