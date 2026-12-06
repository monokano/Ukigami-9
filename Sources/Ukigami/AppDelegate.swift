//
//  AppDelegate.swift
//  Ukigami
//
//  アプリケーションデリゲート（純 AppKit）。
//   - 起動前に既定値登録・テーマ移行・メインメニュー構築を行う。
//   - 起動時と「全ウィンドウを閉じた状態での Dock クリック（reopen）」で
//     新規の空ウィンドウ（無題ドキュメント）を開く。
//
//  旧 SwiftUI 版の「applicationDidFinishLaunching で newDocument を呼ぶ保険」は撤去した。
//  あれは DocumentGroup が OpenPanel を出す問題への macOS 13 系向け多層防御であり、
//  純 AppKit のドキュメントアプリは起動時に無題ドキュメントを開くのが本来の既定動作のため不要。
//

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 同梱フォント（Source Han Code JP 等）をプロセススコープで登録する。
        // テーマのフォント名解決（NSFont(name:)）より前に済ませる必要がある。
        BundledFonts.register()
        UkigamiSettings.registerDefaults()
        // 旧 `currentTheme`（単一テーマ）からテーマライブラリへ初回移行する。
        ThemeLibrary.migrateIfNeeded()
        // ウィンドウの自動アニメーション（新規ウィンドウのフェードイン等）を無効化する。
        // ファイルを開いて空ウィンドウを差し替えるときの「フワッ」を根本から出さないため（アプリ全体に適用）。
        UserDefaults.standard.register(defaults: ["NSAutomaticWindowAnimationsEnabled": false])
        // 1行の入力欄でテキスト置換・スペルの自動修正を切る（ステップ404）。
        FieldEditorAutoSubstitution.install()
        // メインメニューをコードで構築する（xib 不使用）。
        MainMenuBuilder.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // ダウンロード直後に移動せず起動した＝App Translocation（一時的な場所から実行）中なら、
        // アプリケーションフォルダへの移動を案内する。移動すれば出なくなるので毎回出す。
        // この間は浮紙8取り込みの初回案内を保留する（「案内済み」も付けない＝移動後に出る）。
        // 2026-11-06 外部報告（ダウンロード直後は浮紙8設定を読めなかった）への対応。ZIP 配布のため。
        // 判定・元の場所の取得は AppTranslocation（共有資料 AppTranslocation対策.md、Glow Ai と同じ実装）。
        if AppTranslocation.isTranslocated(Bundle.main.bundleURL) {
            showTranslocationAlert()
            return
        }
        // 前バージョン（浮紙8）の設定があれば、初回起動時に一度だけ「後からいつでも
        // 取り込める」案内を出す（案内だけ。移行ウィンドウはアプリメニューから開く）。
        LegacyImport.offerImportNoticeOnFirstLaunch()
    }

    /// 隔離起動の案内を出し、「終了」なら終了する（既定＝終了、Esc＝このまま続ける）。
    /// 元の場所がアプリケーションフォルダの中（そこで ZIP を展開した場合など）なら、
    /// 「いったん外へ出して戻す」案内にする。元の場所が分からなければ両方に効く文言にする。
    private func showTranslocationAlert() {
        let original = AppTranslocation.originalURL(of: Bundle.main.bundleURL)
        let title: String
        let action: String
        switch original.map({ AppTranslocation.isInApplicationsFolder($0) }) {
        case true?:
            title = String(localized: "Move Ukigami again in the Finder")
            action = String(localized: "Ukigami is in the Applications folder, but it was moved there in a way that doesn't meet Apple's requirements. Quit Ukigami, move it to the Desktop in the Finder, move it back to the Applications folder, and then open it again. Also, make sure to move it by itself, not together with other apps.")
        case false?:
            title = String(localized: "Move Ukigami to the Applications folder")
            action = String(localized: "Quit Ukigami, move it to the Applications folder in the Finder, and then open it again. Also, make sure to move it by itself, not together with other apps.")
        case nil:
            title = String(localized: "Move Ukigami to the Applications folder")
            action = String(localized: "Quit Ukigami, move it to the Applications folder in the Finder, and then open it again. If it's already in the Applications folder, move it to the Desktop and back again in the Finder. Also, make sure to move it by itself, not together with other apps.")
        }
        let message = [
            String(localized: "Ukigami is running from a temporary location because it was opened right after being downloaded."),
            String(localized: "For security, macOS runs apps obtained from the internet from a copy in a temporary location until you move them in the Finder."),
            action,
        ].joined(separator: "\n\n")
        let choice = UkigamiAlert.run(
            title: title,
            message: message,
            buttons: [String(localized: "Quit"), String(localized: "Continue Anyway")],
            style: .info)
        if choice == 0 { NSApp.terminate(nil) }
    }

    /// 起動時に（開くファイルが無ければ）無題ドキュメントを開く。AppKit の既定動作を明示。
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    /// 実行中に全編集ウィンドウを閉じた状態で Dock アイコンをクリック（reopen）したときも、
    /// 新規の空ウィンドウを開く。判定は flag（可視ウィンドウの有無）ではなく documents.isEmpty
    /// （編集ドキュメントの有無）で行う。ウィンドウを「閉じた」ときだけ新規を開き、
    /// 「最小化しただけ」のときは AppKit の既定の復元に任せるため。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if NSDocumentController.shared.documents.isEmpty {
            NSDocumentController.shared.newDocument(nil)
            return false   // 既定の reopen 処理を抑止
        }
        return true        // 最小化からの復元・前面化などは AppKit に任せる
    }

    // MARK: - Dock メニュー

    /// Dock アイコンの右クリックメニューに「設定…」「ヘルプ」を出す（ヘルプは SPAi・DTP Zipper と同形式）。
    /// 「終了」やウインドウ一覧は OS が自動で付けるので、ここでは足さない。
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let settings = NSMenuItem(title: String(localized: "Settings…"),
                                  action: #selector(dockSettingsClicked(_:)), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let help = NSMenuItem(title: String(localized: "Help"),
                              action: #selector(dockHelpClicked(_:)), keyEquivalent: "")
        help.target = self
        menu.addItem(help)
        return menu
    }

    /// アプリメニューの「設定…」と同じ処理（show() がアプリの前面化も行う）。
    @objc private func dockSettingsClicked(_ sender: Any?) {
        SettingsWindowController.show()
    }

    /// ヘルプウインドウのタイトルはヘルプメニューの項目名（「浮紙９ヘルプ」）に揃える。
    /// MenuActions.showHelpWindow は送り手の項目名をタイトルにするため、Dock からは直接呼ばない。
    @objc private func dockHelpClicked(_ sender: Any?) {
        HelpWindowController.shared.show(title: String(localized: "\(MainMenuBuilder.appName) Help"))
    }
}
