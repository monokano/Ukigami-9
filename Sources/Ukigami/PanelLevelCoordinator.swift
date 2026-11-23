//
//  PanelLevelCoordinator.swift
//  Ukigami
//
//  フローティングパネル（検索・整形・ストック・確認・コードポイント）と、
//  通常レベルのダイアログ／ウィンドウ（開く・保存・About・浮紙8設定取り込み・
//  アラート等）の前後関係を調停する（ユーザー要望 2026-07-14）。
//
//  問題: パネルは isFloatingPanel（= .floating レベル）で常に文書の上に浮くため、
//  通常レベルのダイアログが重なるとパネルの下に隠れてしまう。
//
//  方針: 「文書ウィンドウか浮紙パネル（とその付属ウィンドウ）がキーのときだけ浮く」。
//  それ以外がキーになったら全パネルを一時的に .normal へ降格してキーウィンドウの
//  下に回し、文書／パネルに戻ったら .floating へ復帰させる。
//  判定はキーウィンドウの変化（didBecomeKeyNotification）だけで足りる:
//  アプリ非アクティブ（キー無し）はパネルの hidesOnDeactivate が受け持つ。
//
//  対象パネルの登録は applyUkigamiPanelBehavior()（UkigamiPanelStyle.swift）が行う
//  ので、共通仕様に従う限り新しいパネルも自動的に調停対象になる。
//
//  2026-07-15: 「フローティング」（編集ウィンドウを常に最前面）も同じ調停に載せるため、
//  対象を NSPanel から NSWindow 一般へ拡張した。FloatingWindowBinder が ON で register・
//  OFF で unregister する。これでフローティング窓もダイアログ表示中は自動で一時降格する。
//
//  ※ friendly ウィンドウ機構（2026-07-30〜。チェック編集ウィンドウ＝「キーになっても
//    パネルを降格させず、自身はキーの間だけ .floating へ昇格」）は、ステップ254
//    （2026-08-13）でチェック編集ウィンドウごと廃止した。同種の「パネルと併用する通常
//    ウィンドウ」を再び作るときは、履歴のこのファイル（registerFriendlyKeyWindow）と
//    確認パネル仕様の旧 §12.2 に実装と教訓（初回表示の orderFront 競合バグ）が残っている。
//

import AppKit

@MainActor
final class PanelLevelCoordinator {

    static let shared = PanelLevelCoordinator()

    /// 調停対象（浮紙パネル＝applyUkigamiPanelBehavior() から登録、
    /// フローティング中の編集ウィンドウ＝FloatingWindowBinder から登録）。弱参照＝解放を妨げない。
    private let floaters = NSHashTable<NSWindow>.weakObjects()

    private var observer: NSObjectProtocol?

    private init() {}

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// ウィンドウを調停対象に加える。初回登録時にキーウィンドウの監視を開始する。
    func register(_ window: NSWindow) {
        floaters.add(window)
        ensureObserving()
        // ダイアログ表示中に新しく登録された場合も現状に合わせる
        if let key = NSApp.keyWindow { keyWindowChanged(to: key) }
    }

    private func ensureObserving() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            // queue: .main 指定＝主スレッド。コンパイラに分離を明示する。
            MainActor.assumeIsolated { self?.keyWindowChanged(to: window) }
        }
    }

    /// 調停対象から外す（フローティングOFFのとき）。レベルの .normal 復帰は呼び出し側が行う。
    func unregister(_ window: NSWindow) {
        floaters.remove(window)
    }

    // MARK: - 判定と適用

    private func keyWindowChanged(to key: NSWindow) {
        apply(floating: shouldFloat(forKey: key), keyWindow: key)
    }

    /// キーウィンドウから「パネルが浮いていてよいか」を判定する。
    /// - シート: 根の親がパネルなら浮いたまま（パネルの一部＝整形シート・項目シート等）。
    ///   文書ウィンドウ等のシート（保存ダイアログ等）はダイアログなので降格。
    /// - パネル本体・その子ウィンドウ（フォント設定ポップオーバー等）・文書ウィンドウ: 浮いたまま。
    /// - それ以外（開くダイアログ・About・取り込み・アラート等）: 降格。
    private func shouldFloat(forKey key: NSWindow) -> Bool {
        if key.isSheet {
            var root = key
            while let parent = root.sheetParent { root = parent }
            return isRegistered(root)
        }
        var window = key
        while let parent = window.parent { window = parent }
        if isRegistered(window) { return true }
        return window.windowController?.document != nil
    }

    private func isRegistered(_ window: NSWindow) -> Bool {
        floaters.contains(window)
    }

    /// 全パネル（と各パネルに付いたシート）のレベルを切り替える。
    /// 降格時は同レベル内の前後も明示してキーウィンドウの下に回す
    /// （level の変更だけでは同レベル内の順序が保証されないため）。
    private func apply(floating: Bool, keyWindow: NSWindow) {
        let level: NSWindow.Level = floating ? .floating : .normal
        for window in floaters.allObjects {
            window.level = level
            window.attachedSheet?.level = level
            if !floating, window.isVisible, window !== keyWindow {
                window.order(.below, relativeTo: keyWindow.windowNumber)
            }
        }
    }
}
