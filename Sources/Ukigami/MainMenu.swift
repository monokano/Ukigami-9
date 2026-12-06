//
//  MainMenu.swift
//  Ukigami
//
//  メインメニューのプログラム構築（xib 不使用）。AppDelegate.applicationWillFinishLaunching から
//  MainMenuBuilder.install() を呼ぶ。旧 SwiftUI 版の SaveCommands / ViewCommands を置き換える。
//
//  方針:
//   - 標準コマンド（New/Open/Save/Undo/Cut…）は target = nil（レスポンダチェーン）で
//     NSDocumentController / NSDocument / NSTextView に届く。有効・無効の判定も AppKit 任せ。
//   - アプリ固有コマンド（テーマ選択・ズーム・表示トグル・設定）は MenuActions（シングルトン）が
//     target になり、validateMenuItem で状態（チェックマーク・グレーアウト）を返す。
//   - 「最近使った項目を開く」は AppKit が管理する特殊メニュー。プログラム構築では
//     プライベートセレクタ `_setMenuName:("NSRecentDocumentsMenu")` で識別させる定石を使う
//     （xib 経由と同じ内部経路。App Store 非配布のため私用 API 許容・要実機確認）。
//   - 検索（⌘F 系）は performTextFinderAction: ＋ tag で NSTextView の Find バーへ配線
//     （usesFindBar は UkigamiTextView 側で設定済み。旧版からの未配線がこれで解消）。
//

import AppKit
import SwiftUI

@MainActor
enum MainMenuBuilder {

    /// ローカライズ済みのアプリ表示名（About/Hide/Quit・ヘルプ用。Dock メニューのヘルプからも使う）。
    static var appName: String {
        (Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? "Ukigami"
    }

    /// 中身が動的に組み変わるサブメニュー（最近使った項目・サービス・テーマ・
    /// ウインドウグループ）。ショートカット設定の対象外として register へ渡す。
    /// 各メニューの構築時にここへ積む（install 冒頭でクリア）。
    private static var dynamicMenus: [NSMenu] = []

    static func install() {
        dynamicMenus.removeAll()
        let mainMenu = NSMenu()
        let appItem = appMenuItem()
        let fileItem = fileMenuItem()
        let editItem = editMenuItem()
        let viewItem = viewMenuItem()
        let toolsItem = toolsMenuItem()
        let windowItem = windowMenuItem()
        let helpItem = helpMenuItem()
        for barItem in [appItem, fileItem, editItem, viewItem, toolsItem, windowItem, helpItem] {
            mainMenu.addItem(barItem)
        }
        NSApp.mainMenu = mainMenu
        // ショートカットのユーザー設定を登録し、保存済みの上書きを適用する
        // （対象＝ファイル〜ウインドウの固定項目。アプリ・ヘルプは変更対象外だが
        //   ⌘Q 等との競合判定のため「予約済み」として渡す）。
        MenuShortcuts.shared.register(
            customizable: [fileItem, editItem, viewItem, toolsItem, windowItem],
            reserved: [appItem, helpItem],
            excludedMenus: dynamicMenus)
    }

    // MARK: - 部品

    /// サブメニュー付きのバー項目を作る。
    private static func barItem(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    /// メニュー項目を作る（target 指定なし＝レスポンダチェーン）。
    private static func item(
        _ title: String,
        action: Selector?,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = .command,
        target: AnyObject? = nil,
        tag: Int = 0
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.target = target
        item.tag = tag
        return item
    }

    // MARK: - アプリメニュー

    private static func appMenuItem() -> NSMenuItem {
        let menu = NSMenu()   // タイトルはシステムがプロセス名で置き換える

        menu.addItem(item(String(localized: "About \(appName)"),
                          action: #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Settings…"),
                          action: #selector(MenuActions.showSettings(_:)),
                          key: ",", target: MenuActions.shared))
        // 前バージョン（浮紙8）設定の取り込み。Ukigami8 の設定が無ければ項目ごと隠す
        // （メニューを開くたびに menuNeedsUpdate で判定＝あとから SSD を繋いだ場合も反映）。
        let legacyImportItem = item(String(localized: "Import Ukigami 8 Settings…"),
                                    action: #selector(MenuActions.showLegacyImportWindow(_:)),
                                    target: MenuActions.shared)
        legacyImportItem.isHidden = !LegacyImport.hasLegacyData
        menu.addItem(legacyImportItem)
        MenuActions.shared.legacyImportItem = legacyImportItem
        menu.delegate = MenuActions.shared
        menu.addItem(.separator())

        let servicesMenu = NSMenu(title: String(localized: "Services"))
        let servicesItem = item(String(localized: "Services"), action: nil)
        servicesItem.submenu = servicesMenu
        menu.addItem(servicesItem)
        NSApp.servicesMenu = servicesMenu
        dynamicMenus.append(servicesMenu)

        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Hide \(appName)"),
                          action: #selector(NSApplication.hide(_:)), key: "h"))
        menu.addItem(item(String(localized: "Hide Others"),
                          action: #selector(NSApplication.hideOtherApplications(_:)),
                          key: "h", modifiers: [.command, .option]))
        menu.addItem(item(String(localized: "Show All"),
                          action: #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Quit \(appName)"),
                          action: #selector(NSApplication.terminate(_:)), key: "q"))

        return barItem("", menu)
    }

    // MARK: - ファイルメニュー

    private static func fileMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "File"))

        menu.addItem(item(String(localized: "New"),
                          action: #selector(NSDocumentController.newDocument(_:)), key: "n"))
        // 現在のウィンドウにタブとして新規文書を足す（macOS 標準の ⌘T）。ターゲットは
        // レスポンダチェーン＝キー文書の UkigamiNSDocument.newWindowForTab(_:) が処理する。
        menu.addItem(item(String(localized: "New Tab"),
                          action: #selector(NSWindow.newWindowForTab(_:)), key: "t"))
        menu.addItem(item(String(localized: "Open…"),
                          action: #selector(NSDocumentController.openDocument(_:)), key: "o"))
        menu.addItem(openRecentItem())
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Close"),
                          action: #selector(NSWindow.performClose(_:)), key: "w"))
        menu.addItem(item(String(localized: "Save"),
                          action: #selector(NSDocument.save(_:)), key: "s"))
        menu.addItem(item(String(localized: "Save As…"),
                          action: #selector(NSDocument.saveAs(_:)),
                          key: "s", modifiers: [.command, .shift]))
        menu.addItem(item(String(localized: "Revert to Saved"),
                          action: #selector(NSDocument.revertToSaved(_:))))
        menu.addItem(.separator())
        // プリント（仕様: Swift版プリント仕様.md）。標準セレクタ＝NSDocument が処理する
        // （printDocument: は UkigamiNSDocument.printOperation(withSettings:) に届く）。
        menu.addItem(item(String(localized: "Page Setup…"),
                          action: #selector(NSDocument.runPageLayout(_:)),
                          key: "p", modifiers: [.command, .shift]))
        menu.addItem(item(String(localized: "Print…"),
                          action: #selector(NSDocument.printDocument(_:)), key: "p"))

        return barItem(String(localized: "File"), menu)
    }

    /// 「最近使った項目を開く」。AppKit の管理下に置くため、プライベートセレクタで
    /// メニュー名 NSRecentDocumentsMenu を与える（xib で作った場合と同じ扱いになる）。
    private static func openRecentItem() -> NSMenuItem {
        let submenu = NSMenu(title: String(localized: "Open Recent"))
        let setName = NSSelectorFromString("_setMenuName:")
        if submenu.responds(to: setName) {
            submenu.perform(setName, with: "NSRecentDocumentsMenu")
        }
        // 「メニューを消去」。履歴自体は AppKit がこの上へ自動挿入する。
        submenu.addItem(item(String(localized: "Clear Menu"),
                             action: #selector(NSDocumentController.clearRecentDocuments(_:))))
        let recentItem = item(String(localized: "Open Recent"), action: nil)
        recentItem.submenu = submenu
        dynamicMenus.append(submenu)
        return recentItem
    }

    // MARK: - 編集メニュー

    private static func editMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Edit"))

        menu.addItem(item(String(localized: "Undo"), action: Selector(("undo:")), key: "z"))
        menu.addItem(item(String(localized: "Redo"), action: Selector(("redo:")),
                          key: "z", modifiers: [.command, .shift]))
        // Undo を区切る（⌥⌘Z）＝Xojo 版の「区切る」。取り消しの合体を手動で打ち切る。
        menu.addItem(item(String(localized: "Break"),
                          action: #selector(MenuActions.breakUndo(_:)),
                          key: "z", modifiers: [.command, .option],
                          target: MenuActions.shared))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Cut"), action: #selector(NSText.cut(_:)), key: "x"))
        menu.addItem(item(String(localized: "Copy"), action: #selector(NSText.copy(_:)), key: "c"))
        menu.addItem(item(String(localized: "Paste"), action: #selector(NSText.paste(_:)), key: "v"))
        menu.addItem(item(String(localized: "Delete"), action: #selector(NSText.delete(_:))))
        menu.addItem(item(String(localized: "Select All"),
                          action: #selector(NSText.selectAll(_:)), key: "a"))
        menu.addItem(.separator())

        // 検索（自作の検索置換パネル＝FindPanelController。ステップ39）。
        // 旧実装は NSTextView の Find バー（performTextFinderAction:）だったが、
        // 正規表現（PCRE2）・置換・ストック対応のため独自パネルに置き換えた。
        let actions = MenuActions.shared
        let findMenu = NSMenu(title: String(localized: "Find"))
        findMenu.addItem(item(String(localized: "Find…"),
                              action: #selector(MenuActions.showFindPanel(_:)),
                              key: "f", target: actions))
        findMenu.addItem(item(String(localized: "Find Next"),
                              action: #selector(MenuActions.findNext(_:)),
                              key: "g", target: actions))
        findMenu.addItem(item(String(localized: "Find Previous"),
                              action: #selector(MenuActions.findPrevious(_:)),
                              key: "g", modifiers: [.command, .shift], target: actions))
        findMenu.addItem(item(String(localized: "Use Selection for Find"),
                              action: #selector(MenuActions.useSelectionForFind(_:)),
                              key: "e", target: actions))
        // 行へ移動（⌘J）。専用パネルは作らず、文字数ポップオーバーの行番号欄を開く（ステップ321）。
        findMenu.addItem(.separator())
        findMenu.addItem(item(String(localized: "Go to Line…"),
                              action: #selector(MenuActions.goToLine(_:)),
                              key: "j", target: actions))
        let findItem = item(String(localized: "Find"), action: nil)
        findItem.submenu = findMenu
        menu.addItem(findItem)

        return barItem(String(localized: "Edit"), menu)
    }

    // MARK: - 表示メニュー（旧 ViewCommands の移植）

    private static func viewMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "View"))
        let actions = MenuActions.shared

        // テーマ（サブメニュー。内容は開くたびに MenuActions が組み直す）。
        let themeMenu = NSMenu(title: String(localized: "Theme"))
        themeMenu.delegate = actions
        let themeItem = item(String(localized: "Theme"), action: nil)
        themeItem.submenu = themeMenu
        menu.addItem(themeItem)
        dynamicMenus.append(themeMenu)

        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Larger"),
                          action: #selector(MenuActions.makeFontLarger(_:)),
                          key: "+", target: actions))
        menu.addItem(item(String(localized: "Smaller"),
                          action: #selector(MenuActions.makeFontSmaller(_:)),
                          key: "-", target: actions))
        // 「戻す」は **⌥⌘＋**（ユーザー指示 2026-08-02・ステップ216）＝拡大 ⌘+／縮小 ⌘− と
        // **同じ「＋」キーの上に載せる**（家族が1つのキーに集まる）。
        // ⚠️ 経緯: ⌥⌘0（当初）→ ステップ142 で ⌘K〔根拠＝「拡大縮小と同じ ⌘＋1キーに揃える／
        // ⌥⌘0 は修飾キーが多くて押しにくい」。Safari 流の ⌘0 は整形パネルが使用中〕→
        // ステップ216 で ⌥⌘＋。**142 の「修飾キー1つ」という根拠は撤回された**（キーの位置＝
        // ＋−と同じ場所であることを優先）。**⌘K は再び空き。⌘K へ戻す提案はしないこと。**
        menu.addItem(item(String(localized: "Reset to theme size"),
                          action: #selector(MenuActions.resetFontZoom(_:)),
                          key: "0", modifiers: [.command, .shift], target: actions))
        // ⚠️ 2026-10-25 ユーザー指示で ⌥⌘＋ → ⇧⌘0 に変更（ウィンドウグループを ⇧⌥⌘0 始まりに
        // したのに合わせ、0 キーの家族＝⌘0 整形パネル／⇧⌘0 サイズ戻し／⇧⌥⌘0〜 グループ）。
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Invisible Characters"),
                          action: #selector(MenuActions.toggleInvisibles(_:)),
                          key: "i", modifiers: [.command, .option], target: actions))
        menu.addItem(item(String(localized: "Tab Guides"),
                          action: #selector(MenuActions.toggleTabGuides(_:)),
                          key: "t", modifiers: [.command, .option], target: actions))
        menu.addItem(item(String(localized: "Line Numbers"),
                          action: #selector(MenuActions.toggleLineNumbers(_:)),
                          key: "g", modifiers: [.command, .option], target: actions))
        // 現在行ハイライト（本文の背景帯。既定 ON＝チェック付き）。⌥⌘B。
        menu.addItem(item(String(localized: "Line Highlight"),
                          action: #selector(MenuActions.toggleCurrentLineHighlight(_:)),
                          key: "b", modifiers: [.command, .option], target: actions))
        // 折り返し（既定 ON＝チェック付き）。⌥⌘L（行番号を ⌥⌘G へ譲った枠）。
        menu.addItem(item(String(localized: "Wrap Lines"),
                          action: #selector(MenuActions.toggleWrapLines(_:)),
                          key: "l", modifiers: [.command, .option], target: actions))
        menu.addItem(.separator())
        // Noncontiguous Layout（大きなファイル向けの遅延レイアウト。既定 ON・ショートカットなし）。
        // 項目自体は普段は隠し、⌥ を押しながら表示メニューを開いたときだけ現す
        // （項目＋直後の区切り線を menuNeedsUpdate でまとめて出し入れ）。
        let asyncLayoutItem = item(String(localized: "Noncontiguous Layout"),
                                   action: #selector(MenuActions.toggleNonContiguousLayout(_:)),
                                   target: actions)
        let asyncLayoutSeparator = NSMenuItem.separator()
        asyncLayoutItem.isHidden = true
        asyncLayoutSeparator.isHidden = true
        menu.addItem(asyncLayoutItem)
        menu.addItem(asyncLayoutSeparator)
        actions.nonContiguousLayoutItem = asyncLayoutItem
        actions.nonContiguousLayoutSeparator = asyncLayoutSeparator
        menu.delegate = actions   // ⌥ の状態で上記2項目を出し入れ

        menu.addItem(item(String(localized: "Enter Full Screen"),
                          action: #selector(NSWindow.toggleFullScreen(_:)),
                          key: "f", modifiers: [.command, .control]))

        return barItem(String(localized: "View"), menu)
    }

    // MARK: - ツールメニュー

    private static func toolsMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Tools"))
        // パネル3つのショートカットは **⌘0＝整形／⌘1＝チェック／⌘2＝ストック**（ユーザー指示 2026-08-18・
        // ステップ269）。**⇧⌘0 は空き。**
        // 割当の根拠＝**ストックは「整形項目とチェック項目の両方の倉庫」になった**（ステップ268 のタブ統合）
        // ので、整形の 0 系にぶら下げる根拠（＝整形項目だけの保管場所だった）が消えた＝独立した番号 2 を持つ。
        // メニュー上も専用のグループ（区切り線で挟む）に置き、並び＝整形／チェック／ストックと番号が一致する。
        // ⚠️ **何度も動いたキー＝往復の経緯ごと記録する**（順に読むだけでは最終状態が分からないため）:
        // ステップ76 で ⇧⌘0 → ステップ140（2026-07-16）で「メニューの並び順と一致させる」根拠から ⌘1 →
        // ステップ215（2026-08-02）で ⌘2 → 同日 追記1 で ⇧⌘0（根拠＝整形項目の保管場所なので整形と同じ 0 系）→
        // **ステップ269（2026-08-18）で ⌘2**（268 で倉庫の性格が変わり 0 系の根拠が失効）。
        // ウィンドウグループは ⇧⌥⌘1〜9 へ譲る（WindowGroupManager 参照）。
        // 整形パネル（表示トグル）と「整形を実行 ⌘R」。⌘R はパネル表示中のみ有効＝
        // 設定を確認せずに実行させない安全原則（Xojo 版踏襲・ユーザー明示要望）。
        menu.addItem(item(String(localized: "Formatting Panel"),
                          action: #selector(MenuActions.toggleFormatPanel(_:)),
                          key: "0", target: MenuActions.shared))
        menu.addItem(item(String(localized: "Run Formatting"),
                          action: #selector(MenuActions.runFormatting(_:)),
                          key: "r", target: MenuActions.shared))
        menu.addItem(.separator())
        // チェックパネル（表示トグル）。表示だけでは検出しない
        // （検出は「チェック」ボタン。自動検出 ON のときのみ表示時に自動検出）。
        // ※「チェック編集…」（⌥⌘1）はステップ254（2026-08-13）で廃止＝編集ウィンドウごと
        //   パネルへ統合（サイドバー2面【ライブラリ｜チェックリスト】）。
        menu.addItem(item(String(localized: "Checkup Panel"),
                          action: #selector(MenuActions.toggleCheckupPanel(_:)),
                          key: "1", target: MenuActions.shared))
        // 「チェックを実行 ⇧⌘R」＝パネルの「チェック」ボタンと同じ検出（ステップ289）。
        // ⌘R（整形を実行）と修飾キーを揃えた対。整形と同じく**パネル表示中のみ有効**＝
        // どのチェックリストで走るのか確認せずに実行させない（ユーザー指示 2026-09-02）。
        menu.addItem(item(String(localized: "Run Check"),
                          action: #selector(MenuActions.runCheckup(_:)),
                          key: "r", modifiers: [.command, .shift], target: MenuActions.shared))
        menu.addItem(.separator())
        // ストックパネル（Xojo 版はツールメニュー配下）。表示/非表示のトグル。
        // ⚠️ 位置も往復している＝ステップ122 で整形系グループ（整形パネル・整形を実行の直下）に置いた
        // （ユーザー指示 2026-07-15）が、**ステップ269 でチェックパネルとコードポイントパネルの間の
        // 独立したグループへ移した**（268 で整形・チェック両方の倉庫になったため、整形系に属させない）。
        menu.addItem(item(String(localized: "Stock Panel"),
                          action: #selector(MenuActions.toggleStockPanel(_:)),
                          key: "2", target: MenuActions.shared))
        menu.addItem(.separator())
        // コードポイントパネル（表示トグル・⌘U）。開いた時点の選択を取得して表示（自動追従しない）。
        menu.addItem(item(String(localized: "Codepoint Panel"),
                          action: #selector(MenuActions.toggleCodepointPanel(_:)),
                          key: "u", target: MenuActions.shared))
        // エンコーディング互換性パネル（表示トグル）。開いた時点で対象のエンコーディングを
        // ポップアップに反映するだけで、検査は「互換性チェック」ボタンから（ステップ242）。
        menu.addItem(item(String(localized: "Encoding Compatibility Panel"),
                          action: #selector(MenuActions.toggleEncodingCompatibilityPanel(_:)),
                          key: "", target: MenuActions.shared))
        menu.addItem(.separator())
        // 「入力」サブメニュー＝スペース類・ハイフン/ダッシュ類の特殊文字を、フォーカス中の
        // テキスト欄（本文エディタ・検索/置換欄・行エディタ等）へ挿入する（ユーザー指示 2026-07-15）。
        // 「選択でコピー」の直上に置き、下に区切り線。
        menu.addItem(inputMenuItem())
        menu.addItem(.separator())
        // 改行の処理（編集ウィンドウの本文エディタのみが対象）。
        // 「選択範囲内の改行系文字を削除」＝選択範囲内の改行系文字
        // （CRLF/CR/LF/VT/FF/NEL/LS/PS）をすべて除く（⇧⌘−）。改ページ（FF）も消す。
        menu.addItem(item(String(localized: "Delete Line Breaks in Selection"),
                          action: #selector(MenuActions.deleteLineBreaksInSelection(_:)),
                          key: "-", modifiers: [.command, .shift], target: MenuActions.shared))
        // 「すべての改行系文字を LF にする」＝本文全体の改行系文字（CRLF/CR/VT/NEL/LS/PS）を
        // LF に統一し、改ページ（FF）だけ空行にする（⌥⇧⌘L）。整形項目「すべて改行に」と同一処理。
        menu.addItem(item(String(localized: "Convert All Line Breaks to LF"),
                          action: #selector(MenuActions.normalizeLineEndingsToLF(_:)),
                          key: "l", modifiers: [.command, .shift, .option], target: MenuActions.shared))
        menu.addItem(.separator())
        // 「選択行をソート」サブメニュー＝選択範囲に掛かる行（行全体）を改行区切りで並べ替える
        // （Finder ソート＝localizedStandardCompare）。編集ウィンドウの本文エディタが対象。
        menu.addItem(sortSelectedLinesMenuItem())
        // 「選択行を逆順にする」＝選択に掛かる行を改行区切りで逆順に。編集ウィンドウの本文が対象。
        menu.addItem(item(String(localized: "Reverse Selected Lines"),
                          action: #selector(MenuActions.reverseSelectedLines(_:)),
                          target: MenuActions.shared))
        // 「選択行の重複をまとめる」＝選択に掛かる行のうち、続いている同じ行を1行に（整形項目
        // 「重複行をまとめる」と同じ判定。ステップ395・ユーザー指示）。キー割当なし。
        menu.addItem(item(String(localized: "Merge Duplicate Selected Lines"),
                          action: #selector(MenuActions.mergeDuplicateSelectedLines(_:)),
                          target: MenuActions.shared))
        // 「選択範囲を仮名に変換」＝選択範囲の漢字を含む単語をひらがなの読みにする（ソート用の読み仮名。
        // ユーザー指示 2026-10-22）。ソートと使う道具なので同じグループに置く。対象は選択範囲そのもの
        // （行全体へ広げない）。キー割当なし。
        menu.addItem(item(String(localized: "Convert Selection to Kana"),
                          action: #selector(MenuActions.convertSelectionToKana(_:)),
                          target: MenuActions.shared))
        menu.addItem(.separator())
        // 「クリップボードのテキストをトリム」＝クリップボードのテキスト先頭・末尾の空白
        // （浮紙の空白文字定数 FormattingTables.defaultWhitespaces）を除く。対象はクリップボード。
        menu.addItem(item(String(localized: "Trim Clipboard Text"),
                          action: #selector(MenuActions.trimClipboardText(_:)),
                          key: "d", target: MenuActions.shared))
        // 「クリップボードのテキストがトリム可能なら警告」＝コピー／カットしたテキストの先頭・末尾に空白があれば
        // 警告する（ClipboardWhitespaceWarning）。頻繁に切り替えると分かったため設定から移設（ステップ372）。
        menu.addItem(item(String(localized: "Warn If Clipboard Text Is Trimmable"),
                          action: #selector(MenuActions.toggleWarnClipboardWhitespace(_:)),
                          key: "d", modifiers: [.command, .shift], target: MenuActions.shared))
        menu.addItem(.separator())
        // 「フローティング」＝この編集ウィンドウを常に最前面（他アプリより上）に浮かせる（ウィンドウごとのトグル）。
        // 対象は最前面の編集ウィンドウ。⇧⌘U 割当・「選択でコピー」の直上（ユーザー指示 2026-07-15）。
        menu.addItem(item(String(localized: "Floating"),
                          action: #selector(MenuActions.toggleFloating(_:)),
                          key: "u", modifiers: [.command, .shift], target: MenuActions.shared))
        // 「選択でコピー」＝選択が確定したらクリップボードへコピー（ウィンドウごとのトグル）。
        // ⇧⌘C＝直上の「フローティング ⇧⌘U」と修飾キーを揃えた（ユーザー指示 2026-07-16。
        // 旧 ⌥⌘C は「⌘C の親戚」の語呂で選んだが、隣り合う2つで修飾キーが不揃いだった）。
        // 位置は最下部（ユーザー指示 2026-07-11）。
        menu.addItem(item(String(localized: "Copy on Select"),
                          action: #selector(MenuActions.toggleCopyOnSelect(_:)),
                          key: "c", modifiers: [.command, .shift], target: MenuActions.shared))
        // 「フォントにない文字のチェック項目を作成…」（ステップ197・2026-07-31）。
        // チェック項目を仕込むときだけ使う道具なので、普段は隠し、⌥ を押しながら
        // ツールメニューを開いたときだけ現す（表示メニューの「非同期レイアウト」と同じ流儀＝
        // 区切り線とセットで menuNeedsUpdate が出し入れする）。
        let fontItemSeparator = NSMenuItem.separator()
        let fontCheckItem = item(String(localized: "Create Check Item for Characters Not in a Font…"),
                                 action: #selector(MenuActions.createFontCheckItem(_:)),
                                 target: MenuActions.shared)
        fontItemSeparator.isHidden = true
        fontCheckItem.isHidden = true
        menu.addItem(fontItemSeparator)
        menu.addItem(fontCheckItem)
        MenuActions.shared.fontCheckItem = fontCheckItem
        MenuActions.shared.fontCheckItemSeparator = fontItemSeparator
        // 「文字クラス定数…」（ステップ236・2026-08-06）＝整形パネル右上☰の⌥隠し項目から移設
        // （☰そのものを廃止したため）。同じ⌥隠しの前例（上の項目）に揃えて同じ区切りの下に置く。
        let charClassItem = item(String(localized: "Character Class Constants…"),
                                 action: #selector(MenuActions.dumpCharacterClassConstants(_:)),
                                 target: MenuActions.shared)
        charClassItem.isHidden = true
        menu.addItem(charClassItem)
        MenuActions.shared.charClassConstantsItem = charClassItem
        menu.delegate = MenuActions.shared   // ⌥ の状態で上記3項目を出し入れ
        return barItem(String(localized: "Tools"), menu)
    }

    /// ツール ▸「入力」サブメニュー。SpecialCharacter.inputGroups から項目を構築する。
    /// 各項目は MenuActions.insertSpecialCharacter(_:) を動作にし、representedObject に
    /// 挿入する文字列を持たせる（内側の配列＝グループ間は区切り線）。
    private static func inputMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Input"))
        for (index, group) in SpecialCharacter.inputGroups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for special in group {
                let menuItem = item(special.menuTitle,
                                    action: #selector(MenuActions.insertSpecialCharacter(_:)),
                                    key: special.key,
                                    modifiers: special.modifiers,
                                    target: MenuActions.shared)
                menuItem.representedObject = special.character
                menu.addItem(menuItem)
            }
        }
        return barItem(String(localized: "Input"), menu)
    }

    /// ツール ▸「選択行をソート」サブメニュー。昇順（△）・降順（▽）の2項目。
    /// 動作は編集ウィンドウの本文エディタが対象（sortSelectedLinesAscending/Descending）。
    private static func sortSelectedLinesMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Sort Selected Lines"))
        menu.addItem(item(String(localized: "△ Ascending"),
                          action: #selector(MenuActions.sortSelectedLinesAscending(_:)),
                          target: MenuActions.shared))
        menu.addItem(item(String(localized: "▽ Descending"),
                          action: #selector(MenuActions.sortSelectedLinesDescending(_:)),
                          target: MenuActions.shared))
        return barItem(String(localized: "Sort Selected Lines"), menu)
    }

    // MARK: - ウインドウメニュー

    /// 「ウインドウ > タブ」サブメニュー。項目は固定（タブ 1〜8＋最後のタブ）で、
    /// 有効/無効は MenuActions.validateMenuItem が最前面文書のタブ枚数から決める。
    /// **タブの実名を並べる動的リストにはしない**＝タブが 5 枚のとき「タブ5」と「最後のタブ」が
    /// 同じ 1 枚を指し、1 項目に ⇧⌘5 と ⇧⌘9 の両方を表示できないため（固定なら割当が常に一目で分かる）。
    private static func tabsMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Tabs"))
        for n in 1...8 {
            menu.addItem(item(String(localized: "Tab \(n)"),
                              action: #selector(MenuActions.selectTab(_:)),
                              key: "\(n)", modifiers: [.command, .shift],
                              target: MenuActions.shared, tag: n))
        }
        // ⇧⌘9＝最後のタブ（Safari・Finder 流。9 番目ではない）。
        menu.addItem(item(String(localized: "Last Tab"),
                          action: #selector(MenuActions.selectTab(_:)),
                          key: "9", modifiers: [.command, .shift],
                          target: MenuActions.shared, tag: 9))
        let tabsItem = item(String(localized: "Tabs"), action: nil)
        tabsItem.submenu = menu
        return tabsItem
    }

    private static func windowMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Window"))
        menu.addItem(item(String(localized: "Minimize"),
                          action: #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item(String(localized: "Zoom"),
                          action: #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        // タブ切替（⇧⌘1〜⇧⌘9）。ウインドウグループ（⇧⌥⌘0〜9）と修飾キー 1 つ違いで
        // 「タブ／グループ」が対応する（ユーザー指示 2026-07-16。グループは 2026-10-25 に 0 始まりへ）。
        menu.addItem(tabsMenuItem())
        // ウインドウグループ（Xojo 版の移植・WindowGroupManager.swift）。中身は開くたびに
        // WindowGroups が menuNeedsUpdate で組み直す（⇧⌥⌘0〜9 は登録順に自動割当）。
        let groupsMenu = NSMenu(title: String(localized: "Window Groups"))
        groupsMenu.delegate = WindowGroups.shared
        let groupsItem = item(String(localized: "Window Groups"), action: nil)
        groupsItem.submenu = groupsMenu
        menu.addItem(groupsItem)
        dynamicMenus.append(groupsMenu)
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Bring All to Front"),
                          action: #selector(NSApplication.arrangeInFront(_:))))
        NSApp.windowsMenu = menu   // ウィンドウ一覧は AppKit が自動で追記する
        return barItem(String(localized: "Window"), menu)
    }

    // MARK: - ヘルプメニュー

    private static func helpMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Help"))
        // 同梱ヘルプブック（Ukigami 9 Help.help）を自前のヘルプウインドウで表示（ステップ349）。
        menu.addItem(item(String(localized: "\(appName) Help"),
                          action: #selector(MenuActions.showHelpWindow(_:)), key: "?",
                          target: MenuActions.shared))
        menu.addItem(.separator())
        // 同梱フォント等のクレジット（About の Credits 領域は体裁を制御できないため自前ウィンドウ）。
        menu.addItem(item(String(localized: "Acknowledgements…"),
                          action: #selector(MenuActions.showAcknowledgements(_:)),
                          target: MenuActions.shared))
        NSApp.helpMenu = menu
        return barItem(String(localized: "Help"), menu)
    }
}

// MARK: - アプリ固有コマンドの実行・検証

/// テーマ選択・フォントズーム・表示トグル・設定ウィンドウなど、レスポンダチェーンに
/// 乗らないアプリ固有メニューの target。チェックマーク・グレーアウトも一手に引き受ける。
@MainActor
final class MenuActions: NSObject {

    static let shared = MenuActions()
    private override init() { super.init() }

    /// 「非同期レイアウト」項目とその直後の区切り線。既定は隠し、⌥ を押しながら
    /// 表示メニューを開いたときだけ現す（menuNeedsUpdate で切替。ステップ追加 2026-07-05）。
    weak var nonContiguousLayoutItem: NSMenuItem?
    weak var nonContiguousLayoutSeparator: NSMenuItem?

    /// アプリメニューの「浮紙８の設定を取り込む…」。Ukigami8 の設定が無ければ
    /// メニューを開くたびに隠す（menuNeedsUpdate で判定）。
    weak var legacyImportItem: NSMenuItem?

    /// ツールメニュー末尾の「フォントにない文字のチェック項目を作成…」とその直前の区切り線。
    /// 既定は隠し、⌥ を押しながらツールメニューを開いたときだけ現す（ステップ197・2026-07-31）。
    weak var fontCheckItem: NSMenuItem?
    weak var fontCheckItemSeparator: NSMenuItem?

    /// ツールメニュー末尾の「文字クラス定数…」（開発用ダンプ）。fontCheckItem と同じ⌥隠し
    /// グループ＝同じ区切り線を共有する（ステップ236・2026-08-06 に整形パネル☰から移設）。
    weak var charClassConstantsItem: NSMenuItem?

    // MARK: テーマライブラリ（UserDefaults の JSON と @AppStorage ビューをライブ共有）

    private var library: ThemeLibrary {
        ThemeLibrary(jsonString: UserDefaults.standard.string(forKey: ThemeLibrary.storageKey) ?? "")
            ?? .seeded
    }

    private func writeLibrary(_ lib: ThemeLibrary) {
        // UserDefaults へ書けば、@AppStorage(ThemeLibrary.storageKey) を観察している
        // ContentView / 環境設定へライブ反映される（旧 ViewCommands と同じ経路）。
        UserDefaults.standard.set(lib.jsonString, forKey: ThemeLibrary.storageKey)
    }

    /// 最前面（main window）の文書。ズーム操作の対象。
    private var currentDocument: UkigamiNSDocument? {
        NSDocumentController.shared.currentDocument as? UkigamiNSDocument
    }

    // MARK: タブ切替（⇧⌘1〜⇧⌘9）

    /// 最前面の文書ウィンドウが属するタブグループのウィンドウ＝タブバーの並び順そのまま。
    /// タブになっていない単独ウィンドウでも AppKit は 1 枚だけの tabGroup を返す。
    private var currentTabWindows: [NSWindow] {
        guard let window = currentDocument?.windowControllers.first?.window,
              let group = window.tabGroup else { return [] }
        return group.windows
    }

    /// tag（1〜9）が指すタブ。**tag 9 は「9 番目」ではなく「最後のタブ」**＝Safari・Finder 流
    /// （ユーザー確定 2026-07-16。タブが 10 枚以上でも末尾へ飛べる実用性を優先）。
    /// タブが 1 枚だけのときは切り替え先が無いので nil＝メニューはグレーアウト。
    private func tabWindow(forTag tag: Int) -> NSWindow? {
        let windows = currentTabWindows
        guard windows.count > 1 else { return nil }
        if tag == 9 { return windows.last }
        let index = tag - 1
        return windows.indices.contains(index) ? windows[index] : nil
    }

    /// N 番目（tag 9＝最後）のタブを選ぶ。tag は項目生成時に振ってある。
    @objc func selectTab(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag,
              let target = tabWindow(forTag: tag) else { NSSound.beep(); return }
        target.makeKeyAndOrderFront(nil)
    }

    // MARK: アクション

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.show()
    }

    /// 設定移行ウィンドウ（前バージョン設定の取り込み。初回起動時に自動表示されるものと同じ）。
    @objc func showLegacyImportWindow(_ sender: Any?) {
        MigrationWindowController.shared.show()
    }

    @objc func showAcknowledgements(_ sender: Any?) {
        AcknowledgementsWindowController.show()
    }

    /// ヘルプ ▸「浮紙９ヘルプ」（⌘?）。ウインドウ名はメニュー項目と同じ文字列。
    @objc func showHelpWindow(_ sender: Any?) {
        let title = (sender as? NSMenuItem)?.title ?? String(localized: "Help")
        HelpWindowController.shared.show(title: title)
    }

    @objc func selectTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        var lib = library
        lib.selectedID = id
        writeLibrary(lib)
    }

    // ⌘+ / ⌘-: 検索パネル（または検索置換の行エディタ／確認項目編集のシート）がキーウィンドウの
    // ときはフィールドの文字サイズ、それ以外は従来どおり最前面文書のフォントズーム
    // （ユーザー要望 2026-07-03。シートへの拡張は 2026-07-11・確認項目編集は 2026-07-17）。
    @objc func makeFontLarger(_ sender: Any?) {
        adjustFieldOrDocumentFontSize(by: +1)
    }

    @objc func makeFontSmaller(_ sender: Any?) {
        adjustFieldOrDocumentFontSize(by: -1)
    }

    private func adjustFieldOrDocumentFontSize(by delta: Double) {
        if let stepEditor = FormattingStepEditor.keyInstance {
            stepEditor.adjustFieldFontSize(by: delta)
        } else if let checkupEditor = CheckupItemEditor.keyInstance {
            checkupEditor.adjustFieldFontSize(by: delta)
        } else if let findPanel = FindPanelController.keyInstance {
            findPanel.adjustFieldFontSize(by: delta)
        } else {
            adjustFontSize(by: delta)
        }
    }

    @objc func resetFontZoom(_ sender: Any?) {
        currentDocument?.fontZoom = 0
    }

    /// 最前面ウィンドウのズームを delta だけ動かす。表示サイズ（＝選択テーマの base + zoom）が
    /// 6〜96 に収まるようにズーム量を決める（設定画面の Stepper と同じ範囲）。テーマ定義は変えない。
    private func adjustFontSize(by delta: Double) {
        guard let document = currentDocument else { return }
        let base = library.selected.fontSize
        let currentEffective = min(max(base + document.fontZoom, 6), 96)
        let newEffective = min(max(currentEffective + delta, 6), 96)
        document.fontZoom = newEffective - base
    }

    // 表示メニューの5項目は**ウィンドウごと**（2026-12-04 ユーザー指示・ステップ408）。最前面の文書の
    // 値だけを切り替える。新規ウィンドウの初期値は環境設定「開く ▸ 表示」で決め、メニューでは
    // **書き換えない**（ステップ409 でユーザー決定。408 当初は UserDefaults にも書いて引き継いでいた）。
    // 文書ウィンドウが無いときは validateMenuItem でグレーアウト。

    @objc func toggleInvisibles(_ sender: Any?) {
        toggleDocumentView(\.showsInvisibles)
    }

    @objc func toggleTabGuides(_ sender: Any?) {
        toggleDocumentView(\.showsTabGuides)
    }

    @objc func toggleLineNumbers(_ sender: Any?) {
        toggleDocumentView(\.showsLineNumbers)
    }

    @objc func toggleCurrentLineHighlight(_ sender: Any?) {
        toggleDocumentView(\.showsCurrentLineHighlight)
    }

    @objc func toggleWrapLines(_ sender: Any?) {
        toggleDocumentView(\.wrapsLines)
    }

    /// 最前面の文書の表示状態を反転する（UserDefaults＝新規ウィンドウの初期値は変えない）。
    private func toggleDocumentView(_ keyPath: ReferenceWritableKeyPath<UkigamiNSDocument, Bool>) {
        guard let document = currentDocument else { NSSound.beep(); return }
        document[keyPath: keyPath].toggle()
    }

    @objc func toggleNonContiguousLayout(_ sender: Any?) {
        toggleDefault(UkigamiSettings.Key.allowsNonContiguousLayout)
    }

    /// 「クリップボードのテキストがトリム可能なら警告」（ツールメニュー ⇧⌘D）。アプリ全体の設定。
    /// OFF にすると、出ている警告は ClipboardWhitespaceWarning が UserDefaults の変更を見て閉じる。
    @objc func toggleWarnClipboardWhitespace(_ sender: Any?) {
        toggleDefault(UkigamiSettings.Key.warnClipboardWhitespace)
    }

    /// 「選択でコピー」（ツールメニュー ⇧⌘C）。ウィンドウごとの状態なので、
    /// UserDefaults ではなく最前面の文書（＝ウィンドウと1対1）が持つ（fontZoom と同じ型）。
    @objc func toggleCopyOnSelect(_ sender: Any?) {
        currentDocument?.copyOnSelect.toggle()
    }

    /// 「フローティング」（ツールメニュー ⇧⌘U）。ウィンドウごとの状態なので最前面の文書が持つ
    /// （copyOnSelect と同じ扱い）。実際のウィンドウ挙動・タイトルバーUIは FloatingWindowBinder が反映する。
    @objc func toggleFloating(_ sender: Any?) {
        currentDocument?.isFloating.toggle()
    }

    // MARK: Undo を区切る（Xojo 版「区切る」）

    /// Undo を区切る（⌥⌘Z）。取り消しの合体（coalescing）を打ち切り、次の編集から別の取り消し単位に
    /// する＝Cmd+Z の粒度をユーザーが手で決められる（Xojo 版の機能の移植）。
    @objc func breakUndo(_ sender: Any?) {
        guard let root = currentDocument?.windowControllers.first?.window?.contentView,
              let textView = WindowFrameManager.Coordinator.firstTextView(in: root) else {
            NSSound.beep(); return
        }
        textView.breakUndoCoalescing()
    }

    // MARK: 検索（検索置換パネル。ステップ39）

    @objc func showFindPanel(_ sender: Any?) {
        FindPanelController.shared.show()
    }

    @objc func findNext(_ sender: Any?) {
        FindPanelController.shared.findNextFromMenu()
    }

    @objc func findPrevious(_ sender: Any?) {
        FindPanelController.shared.findPreviousFromMenu()
    }

    @objc func useSelectionForFind(_ sender: Any?) {
        FindPanelController.shared.useSelectionForFind()
    }

    /// 行へ移動（⌘J）。最前面の文書のステータスバーにある文字数ポップオーバーを開かせる
    /// （行番号欄にフォーカスが入る）。ポップオーバーの開閉状態は SwiftUI 側（CountStatusItem）が
    /// 持つので、文書を object にした通知で頼む。移動そのものは GoToLine.jump が行う。
    @objc func goToLine(_ sender: Any?) {
        guard let document = currentDocument else { NSSound.beep(); return }
        NotificationCenter.default.post(name: .ukigamiShowGoToLine, object: document)
    }

    @objc func toggleStockPanel(_ sender: Any?) {
        StockPanelController.shared.toggleVisibility()
    }

    // MARK: 整形パネル

    @objc func toggleFormatPanel(_ sender: Any?) {
        FormatPanelController.shared.toggleVisibility()
    }

    /// 整形を実行（⌘R）。パネル表示中のみ有効（validateMenuItem で検証）。
    @objc func runFormatting(_ sender: Any?) {
        FormatPanelController.shared.runFormatting()
    }

    // MARK: 確認パネル

    @objc func toggleCheckupPanel(_ sender: Any?) {
        CheckupPanelController.shared.toggleVisibility()
    }

    /// チェックを実行（⇧⌘R）。パネル表示中のみ有効（validateMenuItem で検証）。
    /// パネルの「チェック」ボタン（updatePressed）と同じ入口＝対象も同じ（最前面の文書ウインドウ）。
    @objc func runCheckup(_ sender: Any?) {
        CheckupPanelController.shared.startDetection()
    }

    /// 「フォントにない文字のチェック項目を作成…」（⌥でツールメニューに現れる隠し項目。
    /// ステップ197）＝フォントの cmap から否定文字クラスを作り `.checup9` に保存する。
    @objc func createFontCheckItem(_ sender: Any?) {
        FontCheckItemMaker.run()
    }

    /// 「文字クラス定数…」（⌥でツールメニューに現れる隠し項目。ステップ236 で整形パネルの
    /// ☰から移設）＝空白等の文字クラス定数を新規無題ウィンドウのテキストとして流し込む。
    @objc func dumpCharacterClassConstants(_ sender: Any?) {
        guard let document = try? NSDocumentController.shared
            .openUntitledDocumentAndDisplay(false) as? UkigamiNSDocument else {
            NSSound.beep()
            return
        }
        document.model.text = FormattingTables.characterClassConstantsDump
        document.makeWindowControllers()
        document.showWindows()
    }

    // MARK: コードポイントパネル

    @objc func toggleEncodingCompatibilityPanel(_ sender: Any?) {
        EncodingCompatibilityPanelController.shared.toggleVisibility()
    }

    @objc func toggleCodepointPanel(_ sender: Any?) {
        CodepointPanelController.shared.toggleVisibility()
    }

    // MARK: 入力（特殊文字の挿入）

    /// ツール ▸ 入力 の各項目。representedObject に持たせた挿入文字を、キーウィンドウで
    /// 編集中のテキストビュー（本文エディタ／NSTextField 編集時はそのフィールドエディタ）へ
    /// 挿入する。読み取り専用ビューやテキスト欄が非フォーカスのときは無効（validateMenuItem）。
    @objc func insertSpecialCharacter(_ sender: NSMenuItem) {
        guard let character = sender.representedObject as? String,
              let textView = MenuActions.editableTextResponder() else {
            NSSound.beep(); return
        }
        textView.insertText(character, replacementRange: textView.selectedRange())
    }

    /// キーウィンドウで文字入力を受け付けている編集可能な NSTextView（NSTextField 編集時は
    /// そのフィールドエディタ）。無ければ nil。
    static func editableTextResponder() -> NSTextView? {
        guard let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
              textView.isEditable else { return nil }
        return textView
    }

    // MARK: 改行の処理（編集ウィンドウの本文エディタのみが対象）

    /// 最前面の文書ウィンドウの本文エディタ（UkigamiNSTextView）。検索/置換欄や行エディタは対象外＝
    /// あくまで編集ウィンドウの本文だけを返す。無ければ nil。
    private func documentTextView() -> UkigamiNSTextView? {
        guard let root = currentDocument?.windowControllers.first?.window?.contentView else {
            return nil
        }
        return WindowFrameManager.Coordinator.firstTextView(in: root) as? UkigamiNSTextView
    }

    /// 選択範囲内の**改行系文字**（LF/CR/CRLF/VT/FF/NEL/LS/PS）を削除する（⇧⌘−）。
    /// 編集ウィンドウの本文エディタが対象。**改ページ（FF）も削除する**（ステップ227）。
    ///
    /// ステップ226 以前は LF/CR/CRLF だけだった＝**VT/LS が残るため「改行を消したのに一部消えない」**
    /// という実害があった（DTP 原稿には Word の段落内改行由来の VT/LS が日常的に混入する。
    /// ステップ226 追記1）。判定範囲は `FormattingEngine.lineSeparatorScalars` に集約して共有する。
    /// 対象が無ければ何もしない。表示位置・取り消しは replacePreservingViewport が手当てする。
    @objc func deleteLineBreaksInSelection(_ sender: Any?) {
        guard let textView = documentTextView(), textView.isEditable else {
            NSSound.beep(); return
        }
        let selectedRange = textView.selectedRange()
        guard selectedRange.length > 0 else { NSSound.beep(); return }
        let selected = (textView.string as NSString).substring(with: selectedRange)
        let stripped = FormattingEngine.removingLineSeparators(selected)
        guard stripped != selected else { return }   // 改行系文字が無ければ何もしない
        // 選択範囲を対象にしたので、結果（改行を抜いた分だけ短い）を選択し直す。
        replacePreservingViewport(in: textView, range: selectedRange,
                                  oldTargetText: selected, newText: stripped,
                                  previousSelection: selectedRange, reselectResult: true)
    }

    /// 本文全体の**改行系文字**（CRLF/CR/VT/NEL/LS/PS）を LF に統一する（⌥⇧⌘L）。
    /// **改ページ（FF）だけは空行**にする。編集ウィンドウの本文エディタが対象。
    ///
    /// 処理は整形項目「改行系文字　すべて改行に」と**同一**＝`FormattingEngine.allBreaksToLineBreak`
    /// を共有する（ステップ226。それ以前は `LineEnding.normalizedToLF`＝CRLF/CR だけだった）。
    /// 対象が無ければ何もしない。表示位置・取り消しは replacePreservingViewport が手当てする。
    @objc func normalizeLineEndingsToLF(_ sender: Any?) {
        guard let textView = documentTextView(), textView.isEditable else {
            NSSound.beep(); return
        }
        let text = textView.string
        let normalized = FormattingEngine.allBreaksToLineBreak(text)
        guard normalized != text else { return }   // 対象の改行系文字が無ければ何もしない
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        // 全文が対象＝キャレットは先頭へ飛ばさず、元位置を内容上の位置へ追従させる。
        replacePreservingViewport(in: textView, range: fullRange,
                                  oldTargetText: text, newText: normalized,
                                  previousSelection: textView.selectedRange(), reselectResult: false)
    }

    /// 選択範囲に掛かる行を昇順に並べ替える。編集ウィンドウの本文エディタが対象。
    @objc func sortSelectedLinesAscending(_ sender: Any?) {
        reorderSelectedLines { contents in
            contents.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    /// 選択範囲に掛かる行を降順に並べ替える。編集ウィンドウの本文エディタが対象。
    @objc func sortSelectedLinesDescending(_ sender: Any?) {
        reorderSelectedLines { contents in
            contents.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        }
    }

    /// 選択範囲に掛かる行を逆順にする（改行区切り）。編集ウィンドウの本文エディタが対象。
    @objc func reverseSelectedLines(_ sender: Any?) {
        reorderSelectedLines { $0.reversed() }
    }

    /// 選択範囲に掛かる行（行全体）のうち、続いている同じ内容の行を1行にまとめる（ステップ395）。
    /// 判定は整形項目「重複行をまとめる」と同じ（隣接する同一行のみ）。ただし整形項目と違い
    /// **改行コードは LF に統一しない**＝ソート・逆順と同じく元の改行を保つ（`LineSplitter` 参照）。
    /// まとめる行が無ければ何もしない。表示位置・取り消しは replacePreservingViewport が手当てし、
    /// 結果の行ブロックを選択し直す。
    @objc func mergeDuplicateSelectedLines(_ sender: Any?) {
        guard let textView = documentTextView(), textView.isEditable else {
            NSSound.beep(); return
        }
        let selectedRange = textView.selectedRange()
        guard selectedRange.length > 0 else { NSSound.beep(); return }
        let nsString = textView.string as NSString
        let blockRange = LineSplitter.lineRange(in: nsString, for: selectedRange)
        let block = nsString.substring(with: blockRange)
        let (contents, terminators) = LineSplitter.lines(in: block as NSString)
        guard contents.count > 1 else { return }   // 1 行以下はまとめるものが無い
        let rebuilt = LineSplitter.mergingAdjacentDuplicates(contents: contents,
                                                             terminators: terminators)
        guard rebuilt != block else { return }   // 続いている同じ行が無ければ何もしない
        replacePreservingViewport(in: textView, range: blockRange,
                                  oldTargetText: block, newText: rebuilt,
                                  previousSelection: selectedRange, reselectResult: true)
    }

    /// 選択範囲の**漢字を含む単語**をひらがなの読みにする（ソート用の読み仮名）。
    /// 編集ウィンドウの本文エディタが対象。対象は選択範囲そのもの（行全体へ広げない）。
    /// ひらがな・カタカナ・英数字・記号・空白・改行は元のまま（規則は KanaReading 参照）。
    /// 変化しなければ何もしない。表示位置・取り消しは replacePreservingViewport が手当てする。
    @objc func convertSelectionToKana(_ sender: Any?) {
        guard let textView = documentTextView(), textView.isEditable else {
            NSSound.beep(); return
        }
        let selectedRange = textView.selectedRange()
        guard selectedRange.length > 0 else { NSSound.beep(); return }
        let selected = (textView.string as NSString).substring(with: selectedRange)
        let converted = KanaReading.hiraganaReading(of: selected)
        guard converted != selected else { return }   // 漢字が無ければ何もしない
        // 選択範囲を対象にしたので、結果（読みの長さに変わる）を選択し直す。
        replacePreservingViewport(in: textView, range: selectedRange,
                                  oldTargetText: selected, newText: converted,
                                  previousSelection: selectedRange, reselectResult: true)
    }

    /// 選択範囲に掛かる行（選択が行の途中でも行全体）を取り出し、`reorder` で並べ替えて書き戻す。
    /// 改行（LF/CRLF/CR）は各位置に温存し、塊末尾に改行が無ければ付けない＝元の構造を保つ
    /// （内容だけ入れ替える）。並びが変わらなければ何もしない。表示位置・取り消しは
    /// replacePreservingViewport が手当てし、結果の行ブロックを選択し直す。
    private func reorderSelectedLines(_ reorder: ([String]) -> [String]) {
        guard let textView = documentTextView(), textView.isEditable else {
            NSSound.beep(); return
        }
        let selectedRange = textView.selectedRange()
        guard selectedRange.length > 0 else { NSSound.beep(); return }
        let nsString = textView.string as NSString
        // 選択に掛かる行を行全体へ広げる（先頭行の頭〜末尾行の改行まで）。
        // 行の区切りは **CR/LF/CRLF だけ**＝`^`/`$` の定義に揃える（ステップ228）。
        // Foundation の lineRange(for:) / enumerateSubstrings(.byLines) は NEL/LS/PS でも
        // 行を分けてしまい、行番号ルーラと食い違うため使わない（LineSplitter のコメント参照）。
        let blockRange = LineSplitter.lineRange(in: nsString, for: selectedRange)
        let block = nsString.substring(with: blockRange)

        // 行内容と、その行に続く改行（末尾行は "" のこともある）を位置ごとに取り出す。
        let (contents, terminators) = LineSplitter.lines(in: block as NSString)
        guard contents.count > 1 else { return }   // 1 行以下は並べ替えても変わらない

        let reordered = reorder(contents)
        // 改行は位置ごとに温存（内容だけ入れ替える）。
        var rebuilt = ""
        for (index, line) in reordered.enumerated() {
            rebuilt += line
            rebuilt += terminators[index]
        }
        guard rebuilt != block else { return }   // 並びが変わらなければ何もしない
        replacePreservingViewport(in: textView, range: blockRange,
                                  oldTargetText: block, newText: rebuilt,
                                  previousSelection: selectedRange, reselectResult: true)
    }

    /// クリップボードのテキストの先頭・末尾の空白を除く（トリム）。対象はクリップボード。
    /// 除く空白の定義は `ClipboardWhitespace`（コピー時の警告と共通）。
    /// テキストが無い・変化しないときは何もしない。
    @objc func trimClipboardText(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        guard let text = pasteboard.string(forType: .string) else { NSSound.beep(); return }
        // 先頭側（\A の直後）・末尾側（\z の直前）に連なる空白だけを除く。
        guard let regex = try? PCRE2Regex(pattern: ClipboardWhitespace.trimPattern),
              let trimmed = try? regex.replacingMatches(in: text, withTemplate: "").result else {
            NSSound.beep(); return
        }
        guard trimmed != text else { return }   // 変化しなければ何もしない
        pasteboard.clearContents()
        pasteboard.setString(trimmed, forType: .string)
        ClipboardWhitespaceWarning.shared.close()   // 警告の原因が解消した
    }

    /// 本文エディタの `range` を `newText` へ置き換え、**見えていた内容が同じ画面位置に来るよう**
    /// 手当てする。検索パネル「すべて置換」・整形パネル「実行」と同じ方式（ViewportAnchor 共用）＝
    /// 置換前に可視領域先頭を内容基準で記録 → 反映後にスクロールを合わせ直し、この編集の Undo/Redo でも
    /// 表示位置を維持する印を付ける。Undo は 1 コマンド 1 まとまり。
    /// `reselectResult=true` は結果を選択し直す（選択範囲対象）。false は元キャレットを内容上の位置へ
    /// 追従させる（全文対象）。
    private func replacePreservingViewport(
        in textView: UkigamiNSTextView, range: NSRange,
        oldTargetText: String, newText: String,
        previousSelection: NSRange, reselectResult: Bool
    ) {
        guard textView.shouldChangeText(in: range, replacementString: newText) else { return }
        let anchor = textView.viewportAnchor()
        let map = TextLocationMapper.make(range: range, oldTarget: oldTargetText, newTarget: newText)
        textView.textStorage?.replaceCharacters(in: range, with: newText)
        textView.didChangeText()
        textView.breakUndoCoalescing()
        textView.markUndoGroupAsViewportPreserving()
        let newLength = (newText as NSString).length
        if reselectResult {
            textView.setSelectedRange(NSRange(location: range.location, length: newLength))
        } else {
            let docLength = (textView.string as NSString).length
            let caret = min(max(0, map(previousSelection.location)), docLength)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
        textView.restoreViewport(anchor, mappedBy: map)
    }

    private func toggleDefault(_ key: String) {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: key), forKey: key)
        // @AppStorage を観察している ContentView が拾ってエディタへ反映する。
    }
}

// MARK: 検証（チェックマーク・グレーアウト）

extension MenuActions: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let defaults = UserDefaults.standard
        switch menuItem.action {
        case #selector(selectTab(_:)):
            // 切り替え先のタブが実在するときだけ有効（タブ 1 枚・そのタブが無い番号はグレーアウト）。
            // 現在のタブを指す項目にはチェックマーク（＝どれを見ているかが分かる）。
            let target = tabWindow(forTag: menuItem.tag)
            let isCurrent = target != nil
                && target === currentDocument?.windowControllers.first?.window
            menuItem.state = isCurrent ? .on : .off
            return target != nil
        case #selector(makeFontLarger(_:)), #selector(makeFontSmaller(_:)):
            // 検索パネルか行エディタ／確認項目編集のシートがキーのときは
            // フィールド文字サイズ変更として常に有効。
            return currentDocument != nil || FindPanelController.keyInstance != nil
                || FormattingStepEditor.keyInstance != nil
                || CheckupItemEditor.keyInstance != nil
        case #selector(resetFontZoom(_:)):
            guard let document = currentDocument else { return false }
            return document.fontZoom != 0
        case #selector(toggleInvisibles(_:)):
            // 表示5項目はウィンドウごと＝最前面の文書の状態を映す。文書ウィンドウが無ければグレーアウト。
            menuItem.state = (currentDocument?.showsInvisibles ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleWarnClipboardWhitespace(_:)):
            menuItem.state = defaults.bool(forKey: UkigamiSettings.Key.warnClipboardWhitespace) ? .on : .off
            return true
        case #selector(toggleTabGuides(_:)):
            menuItem.state = (currentDocument?.showsTabGuides ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleLineNumbers(_:)):
            menuItem.state = (currentDocument?.showsLineNumbers ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleCurrentLineHighlight(_:)):
            menuItem.state = (currentDocument?.showsCurrentLineHighlight ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleWrapLines(_:)):
            menuItem.state = (currentDocument?.wrapsLines ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleNonContiguousLayout(_:)):
            menuItem.state = defaults.bool(forKey: UkigamiSettings.Key.allowsNonContiguousLayout) ? .on : .off
            return true
        case #selector(toggleCopyOnSelect(_:)):
            // ウィンドウごとの状態＝最前面の文書のものを映す。文書ウィンドウが無ければグレーアウト。
            menuItem.state = (currentDocument?.copyOnSelect ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleFloating(_:)):
            // ウィンドウごとの状態＝最前面の文書のものを映す。文書ウィンドウが無ければグレーアウト。
            menuItem.state = (currentDocument?.isFloating ?? false) ? .on : .off
            return currentDocument != nil
        case #selector(toggleFormatPanel(_:)):
            menuItem.state = FormatPanelController.shared.isPanelVisible ? .on : .off
            return true
        case #selector(toggleCheckupPanel(_:)):
            menuItem.state = CheckupPanelController.shared.isPanelVisible ? .on : .off
            return true
        case #selector(toggleCodepointPanel(_:)):
            menuItem.state = CodepointPanelController.shared.isPanelVisible ? .on : .off
            return true
        case #selector(toggleEncodingCompatibilityPanel(_:)):
            menuItem.state = EncodingCompatibilityPanelController.shared.isPanelVisible ? .on : .off
            return true
        case #selector(insertSpecialCharacter(_:)):
            // フォーカス中の編集可能なテキスト欄があるときだけ有効（読み取り専用は除外）。
            return MenuActions.editableTextResponder() != nil
        case #selector(toggleStockPanel(_:)):
            menuItem.state = StockPanelController.shared.isPanelVisible ? .on : .off
            return true
        case #selector(runFormatting(_:)):
            // 設定を確認せずに ⌘R で実行できてしまうのは危険＝パネル表示中のみ有効
            return FormatPanelController.shared.isPanelVisible && currentDocument != nil
        case #selector(runCheckup(_:)):
            // 整形と同型＝どのチェックリストで走るか見えていないまま ⇧⌘R で実行させない
            return CheckupPanelController.shared.isPanelVisible && currentDocument != nil
        case #selector(findNext(_:)), #selector(findPrevious(_:)),
             #selector(useSelectionForFind(_:)):
            // 検索対象＝最前面の文書ウィンドウが必要（パネル自体は文書なしでも開ける）。
            return currentDocument != nil
        case #selector(breakUndo(_:)):
            // 取り消しの区切り＝編集対象の文書エディタが最前面のときだけ有効
            return currentDocument != nil
        case #selector(deleteLineBreaksInSelection(_:)):
            // 選択範囲内の改行削除＝編集ウィンドウの本文に選択があるときだけ有効。
            let range = documentTextView()?.selectedRange()
            return (range?.length ?? 0) > 0
        case #selector(goToLine(_:)):
            // 行へ移動＝編集ウィンドウの本文があるときだけ有効。
            return documentTextView() != nil
        case #selector(normalizeLineEndingsToLF(_:)):
            // 改行の LF 統一＝編集ウィンドウがアクティブのときだけ有効。
            return documentTextView() != nil
        case #selector(sortSelectedLinesAscending(_:)), #selector(sortSelectedLinesDescending(_:)),
             #selector(reverseSelectedLines(_:)):
            // 選択行のソート／逆順＝編集ウィンドウの本文に選択があるときだけ有効。
            let range = documentTextView()?.selectedRange()
            return (range?.length ?? 0) > 0
        case #selector(convertSelectionToKana(_:)), #selector(mergeDuplicateSelectedLines(_:)):
            // 仮名に変換／選択行の重複をまとめる＝編集ウィンドウの本文が編集可能で、選択があるときだけ有効。
            guard let textView = documentTextView(), textView.isEditable else { return false }
            return textView.selectedRange().length > 0
        case #selector(trimClipboardText(_:)):
            // クリップボードのトリム＝クリップボードにテキストがあるときだけ有効
            // （文字列データの有無だけ確かめる＝中身は読まない）。
            return NSPasteboard.general.availableType(from: [.string]) != nil
        default:
            return true
        }
    }
}

// MARK: テーマサブメニューの動的構築

extension MenuActions: NSMenuDelegate {
    /// メニューを開く直前の更新。用途で分岐する。
    func menuNeedsUpdate(_ menu: NSMenu) {
        // 表示メニュー: ⌥ を押しながら開いたときだけ「非同期レイアウト」を現す（既定は隠す）。
        if let asyncItem = nonContiguousLayoutItem, menu === asyncItem.menu {
            let optionHeld = NSEvent.modifierFlags.contains(.option)
            asyncItem.isHidden = !optionHeld
            nonContiguousLayoutSeparator?.isHidden = !optionHeld
            return
        }

        // ツールメニュー: ⌥ を押しながら開いたときだけ「フォントにない文字のチェック項目を
        // 作成…」を現す（既定は隠す。ステップ197）。⚠️ この分岐は必ず末尾の
        // 「テーマサブメニューの組み直し」より前に置くこと（あちらは removeAllItems する）。
        if let fontItem = fontCheckItem, menu === fontItem.menu {
            let optionHeld = NSEvent.modifierFlags.contains(.option)
            fontItem.isHidden = !optionHeld
            fontCheckItemSeparator?.isHidden = !optionHeld
            charClassConstantsItem?.isHidden = !optionHeld   // 同じ⌥隠しグループ（ステップ236）
            return
        }

        // アプリメニュー: Ukigami8 の設定が無ければ「浮紙８の設定を取り込む…」を隠す。
        if let importItem = legacyImportItem, menu === importItem.menu {
            importItem.isHidden = !LegacyImport.hasLegacyData
            return
        }

        // テーマサブメニューを開くたびに、ライブラリの現状（プリセット＋ユーザーテーマ）から組み直す。
        menu.removeAllItems()
        let lib = library

        func addTheme(_ theme: Theme) {
            let item = NSMenuItem(title: theme.name,
                                  action: #selector(selectTheme(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = theme.id
            item.state = (theme.id == lib.selectedID) ? .on : .off
            menu.addItem(item)
        }

        for theme in Theme.presets { addTheme(theme) }
        if !lib.userThemes.isEmpty {
            menu.addItem(.separator())
            for theme in lib.userThemes { addTheme(theme) }
        }
    }
}
