//
//  UkigamiNSDocument.swift
//  Ukigami
//
//  NSDocument サブクラス（文書のライフサイクル）。テキスト・エンコーディング等の実体は
//  値型モデル `UkigamiDocument` に持ち、このクラスは読み書き・ウィンドウ生成・保存フローを担う。
//
//  🔑 本アプリの大原則: 「ユーザーが ⌘S 等で"自分が保存した"と意識できる方法」以外で
//     勝手に保存しない。そのため `autosavesInPlace = false`（従来型の保存モデル）。
//     - 定期自動保存・ウィンドウを閉じる時やアプリ終了時の無言保存は発生しない。
//     - 未保存の変更があれば、閉じる／終了時に「保存しますか？」を確認する（AppKit 標準）。
//
//  非Unicode保存の警告は `save(withDelegate:)`（⌘S・閉じる時の保存・終了時の保存の合流点）
//  でのみ表示する。「別名で保存」は保存パネル自体にエンコーディング選択が付くため警告しない
//  （エンコーディング変換の唯一の経路＝保存パネル。ユーザー決定 2026-07-02）。
//
//  Info.plist の CFBundleDocumentTypes に `NSDocumentClass = UkigamiNSDocument` を宣言して
//  結び付けている（@objc 名。モジュール接頭辞を避けるため @objc(UkigamiNSDocument) を付与）。
//

import AppKit
import SwiftUI
import Combine

@objc(UkigamiNSDocument)
final class UkigamiNSDocument: NSDocument, ObservableObject, NSOpenSavePanelDelegate {

    /// 文書の実体（テキスト・エンコーディング・改行変換ロジック）。
    /// @Published なので ContentView（SwiftUI）が変更に追従する。
    @Published var model: UkigamiDocument

    /// このウィンドウだけのフォントズーム（pt加算・非永続）。テーマ定義は変えない。
    /// 「表示 ▸ 大きく/小さく/テーマのサイズに戻す」（MainMenu）とステータスバーが操作する。
    /// 旧実装は ContentView の @State ＋ FocusedValue だったが、AppKit メニューからは
    /// FocusedValue に届かないため文書（＝ウィンドウと1対1）へ移した。
    @Published var fontZoom: Double = 0

    /// `isDocumentEdited` の SwiftUI 向けミラー。ステータスバーの「ファイル/保存予定」ラベルの
    /// 切替に使う（＝閉じるボタンの未保存ドットと完全に連動する）。
    /// isDocumentEdited 自体は @Published でないため、変更の合流点 updateChangeCount で写す。
    @Published private(set) var isDirty = false

    /// 「選択でコピー」（選択が確定したらクリップボードへコピーする）のウィンドウごとのトグル。
    /// 新規ウィンドウは常に OFF・非永続（ユーザー決定 2026-07-03）。クリップボードを黙って
    /// 上書きする機能なので、意図せず ON のまま持ち越されない方が安全。
    /// 操作は「ツール」メニュー（⇧⌘C）とタイトルバーのクリップボードボタン（FloatingWindowBinder）から。
    @Published var copyOnSelect = false

    /// 「フローティング」（このウィンドウを常に最前面＝他アプリより上に浮かせる）のウィンドウごとのトグル。
    /// 新規ウィンドウは常に OFF・非永続（copyOnSelect と同じ扱い）。実際のウィンドウ挙動・タイトルバーUIは
    /// FloatingWindowBinder がこの値を購読して適用する。操作は「ツール」メニュー（⇧⌘U）とタイトルバーの画鋲。
    @Published var isFloating = false

    // MARK: 表示メニューの5項目（ウィンドウごと）
    //
    // 「表示」メニューの 不可視文字／タブ線／行番号／行ハイライト／行を折り返す は
    // **ウィンドウ（文書）ごとの状態**（ユーザー指示 2026-12-04）。以前は UserDefaults を
    // 全 ContentView が @AppStorage で共有していたため、1つ切り替えると全ウィンドウが変わった。
    // - 初期値＝UserDefaults の同名キー＝環境設定「開く ▸ 表示」（ステップ409）。メニューでの
    //   切り替えはこの文書だけを変え、初期値は**書き換えない**（ユーザー決定 2026-12-04）。
    //   ⚠️ 408 当初は UserDefaults にも書いて「直前の切り替えを引き継ぐ」方式だった（409 で撤回）。
    // - ファイルごとには保存しない（開き直すとその時点の UserDefaults の値で始まる）。
    @Published var showsInvisibles = UkigamiSettings.showsInvisibles
    @Published var showsTabGuides = UkigamiSettings.showsTabGuides
    @Published var showsLineNumbers = UkigamiSettings.showsLineNumbers
    @Published var showsCurrentLineHighlight = UkigamiSettings.showsCurrentLineHighlight
    @Published var wrapsLines = UkigamiSettings.wrapsLines

    /// 各ウィンドウの isFloating を、そのウィンドウのレベル/タイトルバーUIへ橋渡しするバインダ
    /// （makeWindowControllers で窓ごとに1つ生成・保持）。
    private var floatingBinders: [FloatingWindowBinder] = []

    override init() {
        self.model = UkigamiDocument()
        super.init()
    }

    // MARK: - dirty 状態のミラー

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        isDirty = isDocumentEdited
    }

    override func updateChangeCount(withToken changeCountToken: Any, for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
        isDirty = isDocumentEdited
    }

    // MARK: - 保存モデル

    /// 自動保存を無効化する（本アプリの大原則）。これにより：
    /// - 編集途中の定期自動保存が発生しない。
    /// - 未保存のままウィンドウを閉じる／終了すると「保存しますか？」の確認が出る。
    override nonisolated class var autosavesInPlace: Bool { false }

    // MARK: - 読み書き

    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        // canConcurrentlyReadDocuments は既定 false のため、読み込みはメインスレッドで走る。
        try MainActor.assumeIsolated {
            model = try UkigamiDocument(data: data,
                                        fileName: fileURL?.lastPathComponent,
                                        // 拡張属性 com.apple.TextEncoding（判定カスケードの BOM の次）。
                                        xattrEncoding: TextEncodingXattr.read(from: fileURL))
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        // 保存パネルで改行が選ばれた書き出しなら、それを設定より優先する（save(to:) が設定・解除する）。
        try model.fileData(lineEnding: pendingSaveLineEnding)
    }

    /// 「最後に保存した状態に戻す」（Revert）。super が read(from:) で本文を丸ごと差し替えるため、
    /// 旧テキストの範囲を参照する Undo は全消去する（reinterpret と同じ理由＝クラッシュ源。
    /// NSDocument は revert で Undo を消してくれない。TextEdit も自前で消している）。
    /// 読み直しで立つ曖昧シフトJIS／判定不能アラートのフラグは、ContentView が model の変更を
    /// onChange で拾って出し直す（onAppear は再表示では呼ばれないため）。
    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        undoManager?.removeAllActions()
    }

    // MARK: - プリント（仕様: Swift版プリント仕様.md）

    /// ページ設定は**全体で1つ**（書類ごとに持たない。ユーザー決定 2026-07-12）。
    /// NSDocument 既定の「書類ごとの printInfo」を共有 NSPrintInfo へ橋渡しし、
    /// 変更（ページ設定… の OK → setter）は UserDefaults へ永続化して次回起動に引き継ぐ。
    override var printInfo: NSPrintInfo {
        get {
            PrintInfoStore.restoreIfNeeded()
            return NSPrintInfo.shared
        }
        set {
            NSPrintInfo.shared = newValue
            PrintInfoStore.persist()
        }
    }

    /// プリント（⌘P）。画面のエディタは刷らず、印刷専用ビュー（UkigamiPrintView）を組んで返す。
    /// 文字=黒／地=白 固定・フォントはテーマと同ファミリー・同サイズ（ズーム非反映）・
    /// 用紙の印字可能幅で折り返し。PDF 書き出しは印刷パネルの「PDF ▾」で自動対応。
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        // 横は折り返し済みの幅で等倍（切らない）・縦は自動改ページ（NSTextView が行境界で分割）。
        info.horizontalPagination = .clip
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        // NSView 標準のヘッダ/フッタ機構は使わない（位置が「用紙端から余白の 1/4」固定で本文ともずれる）。
        // ヘッダ/フッタは UkigamiPrintView.drawPageBorder が余白帯の中央に描く（2026-10-13）。
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = false
        // 余白はアプリ固定（標準のページ設定に余白項目は無いため）。約 2cm 四方。
        // 上下の余白帯にヘッダ（ファイル名・日付）／フッタ（ページ / 総ページ）を描く。
        info.leftMargin = 56
        info.rightMargin = 56
        info.topMargin = 56
        info.bottomMargin = 56

        // アクティブテーマ（フォント・タブ幅・行間の参照元。色は使わない）。
        var theme = ThemeLibrary(jsonString: UserDefaults.standard.string(forKey: ThemeLibrary.storageKey) ?? "")?
            .selected ?? .default
        // このウィンドウのズーム（fontZoom）を反映＝「いま TextView に見えている文字サイズ」で刷る
        // （ユーザー実機指摘 2026-07-12: プリントの文字サイズが TextView と一致しなかった）。
        // ContentView.effectiveTheme と同じ計算・同じクランプ。
        theme.fontSize = min(max(theme.fontSize + fontZoom, 6), 96)
        let editorFontSize = Int(theme.fontSize.rounded())
        let editorLineSpacing = Int(theme.lineSpacing.rounded())
        // 「エディタの文字サイズと行間を使う」が OFF なら印刷用の値で刷る（ユーザー要望 2026-10-13）。
        if !PrintOptions.matchesEditorTypography {
            theme.fontSize = Double(PrintOptions.fontSize ?? editorFontSize)
            theme.lineSpacing = Double(PrintOptions.lineSpacing ?? editorLineSpacing)
        }

        let printView = UkigamiPrintView(text: model.text,
                                         theme: theme,
                                         documentName: displayName,
                                         printInvisibles: PrintOptions.printInvisibles,
                                         printsHeader: PrintOptions.printsHeader,
                                         printsFooter: PrintOptions.printsFooter)
        printView.apply(printInfo: info)

        let operation = NSPrintOperation(view: printView, printInfo: info)
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling])
        operation.printPanel.addAccessoryController(PrintAccessoryController(printView: printView,
                                                                             editorFontSize: editorFontSize,
                                                                             editorLineSpacing: editorLineSpacing))
        return operation
    }

    // MARK: - ウィンドウ

    /// ファイル ▸ 新規タブ（⌘T）と、タブバーの「＋」ボタンが呼ぶ。現在の文書ウィンドウの
    /// タブグループへ新規無題文書のウィンドウをタブとして追加する。実装が在ること自体が
    /// AppKit にタブの「＋」ボタンを出させる条件でもある（レスポンダチェーン経由で届く）。
    @objc func newWindowForTab(_ sender: Any?) {
        guard let currentWindow = windowControllers.first?.window,
              let newDoc = try? NSDocumentController.shared
                .openUntitledDocumentAndDisplay(false) as? UkigamiNSDocument else {
            NSSound.beep()
            return
        }
        newDoc.makeWindowControllers()
        guard let newWindow = newDoc.windowControllers.first?.window else { return }
        currentWindow.addTabbedWindow(newWindow, ordered: .above)
        newWindow.makeKeyAndOrderFront(nil)
    }

    override func makeWindowControllers() {
        // 判定不能・曖昧シフトJISは、**ウィンドウと本文ビューを作る前に**決める。
        // ・窓が先に出る「開いた後の確認」に見える違和感を避ける（ユーザー指摘 2026-07-05）。
        // ・自前パネル（UkigamiAlert）は親ウィンドウ不要なので、窓が無い状態でも出せる。
        // ・ここで解決してからウィンドウを作るので、この後の空ウィンドウ再利用（WindowFrameManager
        //   の attach は contentView 設定＝下行で走る）・前面化・カスケードはすべて標準どおり動く。
        //   （旧: showWindows override は contentView 設定後にモーダルを出していたため、アラート前に
        //     空ウィンドウが再利用で閉じる／新ウィンドウが背面に出る不具合があった。2026-07-05 修正）
        // キャンセル＝開くのをやめる → ウィンドウを作らず閉じる（open 完了処理との再入回避で次ランループ）。
        // Revert 由来の再判定は makeWindowControllers を経由しない（窓は既に在る）＝ContentView の onChange。
        let promptedBeforeShow = model.needsEncodingSelection || model.needsShiftJISDisambiguation
        if promptedBeforeShow {
            let proceed = model.needsEncodingSelection
                ? promptEncodingSelection()
                : promptShiftJISDisambiguation()
            guard proceed else {
                DispatchQueue.main.async { [weak self] in self?.close() }
                return
            }
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // フォールバックの初期位置（WindowFrameManager が保存フレームで上書きする）。
        window.center()
        // ⚠️ contentView を設定した瞬間に WindowAttachView（WindowFrameManager）が
        //    viewDidMoveToWindow で配置を確定させる。center() より後にすること。
        window.contentView = NSHostingView(rootView: ContentView(document: self))

        let controller = NSWindowController(window: window)
        // 配置（起動時の復元・⌘N のカスケード・空ウィンドウ再利用）は WindowFrameManager が
        // 一元管理するため、NSWindowController のカスケードは切る。
        controller.shouldCascadeWindows = false
        addWindowController(controller)

        // 「フローティング」（常に最前面）をこのウィンドウに橋渡しする。既定OFFなので初期挙動は変わらない。
        floatingBinders.append(FloatingWindowBinder(window: window, document: self))

        // キャレットを最初からエディタに置く（⌘N 直後にクリック無しで入力できるように。
        // ユーザー指摘 2026-07-03）。NSHostingView の中身は表示時に構築されるため、
        // 次ランループでテキストビューを探して first responder にする。
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window else { return }
            // 表示前モーダルを出したときは、モーダル終了時に AppKit が直前のキーウィンドウ
            // （既存の文書ウィンドウ）を遅延復帰させ、標準の showWindows による前面化の後に走って
            // 新ウィンドウを背面へ回す。次ランループで前面を取り直す（ユーザー報告 2026-07-05・③）。
            if promptedBeforeShow { window.makeKeyAndOrderFront(nil) }
            if let textView = WindowFrameManager.Coordinator.firstTextView(in: window.contentView) {
                window.makeFirstResponder(textView)
            }
            // 本文へキャレットを置いたあとで特定文字チェック（パネルを出すのでこの順）。
            self?.checkSpecificCharactersOnOpen()
        }
    }

    // MARK: - 開くときの特定文字チェック（設定「開く ▸ 特定文字をチェックする」）

    /// ファイルを開いた直後に、チェックリストの ON 項目で**本文全体**を走査し、
    /// 何か見つかったらチェックパネルを表示する（Swift版確認パネル仕様.md §7.2＝原典のオープン時警告）。
    /// 整形項目「特定文字をチェックする」（`CheckupWarningChar`）と同じ流儀:
    /// - 判定は `CheckupEngine.hasAnyMatch`（ON 項目のどれかに当たれば true）。
    /// - 判定に使ったリストが選択中と違うなら**そのリストへ切り替えてから**パネルを出す
    ///   ＝パネルで「チェック」を押したとき同じ結果になる。
    /// - パネルは**そのまま検出まで走らせる**（`showForOpenWarning(in:)`。ユーザー確定 2026-08-27＝
    ///   「自動検出する」の ON/OFF に関係しない。「選択範囲」ON なら本文を全選択してから検出する）。
    ///
    /// - ⚠️ 対象は**ディスクから開いた文書だけ**（`fileURL != nil`）＝⌘N の無題文書では走らせない。
    /// - ⚠️ **既定 OFF**。ON 項目全部で全文走査する（大きいファイルでも実用上は十分速いことを
    ///   ユーザーが実機で確認済み＝2026-08-27。仕様 §9 決定1 の懸念は解消）。
    /// - ⚠️ 複数ファイルを一度に開くと文書ごとに走る＝**最後に検出した文書のリストが選ばれる**
    ///   （パネルは1つしかないため）。
    private func checkSpecificCharactersOnOpen() {
        guard UkigamiSettings.checkupOnOpen, fileURL != nil,
              let docWindow = windowControllers.first?.window else { return }
        let store = CheckupStore.shared
        // 指定リストが見つからない（削除済み）なら黙って何もしない＝別リストで代用しない
        // （整形の CheckupWarningChar と同じ判断）。
        guard let list = store.resolveList(id: UkigamiSettings.checkupOnOpenListID,
                                           name: UkigamiSettings.checkupOnOpenListName),
              CheckupEngine.hasAnyMatch(in: model.text, items: store.enabledItems(in: list))
        else { return }

        if list.name != store.currentSetName { store.applySet(named: list.name) }
        // 開いた本人のウインドウを渡す＝currentDocument の確定タイミングに依存させない
        CheckupPanelController.shared.showForOpenWarning(in: docWindow)
    }

    // MARK: - タブで開く（設定「文書を常にタブで開く」）

    /// 窓を初めて表示する瞬間に、設定 ON なら直前の最前面文書ウィンドウ
    /// （＝この新規ウィンドウの背面になるウィンドウ）へタブとして結合する。
    /// ステップ131 では「ディスクから開いた文書」（fileURL != nil）限定だったが、ステップ250 で
    /// 新規無題文書（⌘N・文字クラス定数ダンプ等）にも広げた（ユーザー確定 2026-08-12）。
    /// 対象は、まだ表示していない窓だけ
    /// （`!isVisible`＝再オープンで前面化するだけの showWindows では結合し直さない）。
    /// 背面に結合先が無ければ super に委ねて通常の新規ウィンドウで開く（ユーザー確定 2026-07-16）。
    /// 起動時・Dock 再オープンの空ウィンドウは、結合先が無い状況でしか作られないので自然に通常表示になる。
    override func showWindows() {
        guard UkigamiSettings.openDocumentsInTabs,
              let newWindow = windowControllers.first?.window,
              !newWindow.isVisible,
              let host = Self.frontDocumentWindow(excluding: self) else {
            super.showWindows()
            return
        }
        host.addTabbedWindow(newWindow, ordered: .above)
        newWindow.makeKeyAndOrderFront(nil)
    }

    /// 現在いちばん手前にある「別の」浮紙文書ウィンドウ（可視・非最小化）。結合先の探索に使う。
    private static func frontDocumentWindow(excluding doc: UkigamiNSDocument) -> NSWindow? {
        NSApp.orderedWindows.first { window in
            guard let owner = window.windowController?.document as? UkigamiNSDocument,
                  owner !== doc else { return false }
            return window.isVisible && !window.isMiniaturized
        }
    }

    /// パネル（チェック・検索・整形・コードポイント・エンコーディング互換性）が操作する文書。
    /// まず `currentDocument`（main ウインドウの文書）。それが nil のとき＝**設定ウインドウ等の
    /// 文書でない通常ウインドウが main になっている**ときは、いちばん手前の浮紙文書ウインドウ
    /// （可視・非最小化）へフォールバックする（ステップ326。以前は nil のまま何もしなかった）。
    /// ⚠️ メニューコマンド（MainMenu.currentDocument）は対象外＝main ウインドウの文書だけを相手にする標準の流儀。
    static var frontmostForPanels: UkigamiNSDocument? {
        if let document = NSDocumentController.shared.currentDocument as? UkigamiNSDocument {
            return document
        }
        for window in NSApp.orderedWindows where window.isVisible && !window.isMiniaturized {
            if let document = window.windowController?.document as? UkigamiNSDocument {
                return document
            }
        }
        return nil
    }

    // MARK: - エンコーディング選択（判定不能ファイル）

    /// 判定不能ファイルに提示するエンコーディング候補の並び（現実的な取りこぼし順＝EUC-JP 先頭）。
    /// UTF-8・シフトJIS系はここへ来る時点で棄却済みなので、後方は BOM 誤検知などの保険。
    /// ISO-2022-JP は入れない: 本物の JIS は 7bit＝厳密 UTF-8 判定を通るので構造的にここへ来ない
    /// （Foundation の JIS デコーダは 8bit のゴミも通すため、入れると純バイナリに「JIS」候補が出る）。
    private static let encodingSelectionOrder: [TextEncoding] =
        [.eucJP, .utf16LE, .utf16BE, .cp932, .macJapanese, .utf8]

    /// 判定不能ファイルのエンコーディングを選ばせ、選ばれたら再解釈して true を返す。
    /// キャンセル（または候補ゼロ＝テキストとして開けない）なら false（呼び出し側が閉じる）。
    @MainActor
    func promptEncodingSelection() -> Bool {
        guard model.needsEncodingSelection, let data = model.originalData else { return true }
        let candidates = Self.encodingSelectionOrder.filter { $0.decode(data) != nil }

        // どの候補でもデコードできない（純バイナリ等）＝テキストとして開けない。
        guard !candidates.isEmpty else {
            var message = String(localized: "This file could not be interpreted as text in any supported encoding.")
            if let name = model.fileName { message += "\n" + name }
            _ = UkigamiAlert.run(
                title: String(localized: "Could not determine the encoding"),
                message: message,
                buttons: [String(localized: "Close")]
            )
            return false
        }

        let choice = UkigamiAlert.chooseFromList(
            title: String(localized: "Could not determine the encoding"),
            message: String(localized: "The encoding of this file could not be detected automatically. Choose an encoding to open it with."),
            fileName: model.fileName,
            options: candidates.map(\.displayName),
            footnotes: [
                String(localized: "• If the text looks garbled after opening, you can reopen it from the encoding display in the status bar."),
                String(localized: "• Cancel closes the window without opening the file."),
            ],
            confirmTitle: String(localized: "Open"),
            cancelTitle: String(localized: "Cancel")
        )
        guard let choice else { return false }
        reinterpret(as: candidates[choice])
        return true
    }

    /// 曖昧シフトJIS（CP932 / MacJapanese の判別）を選ばせ、選ばれたら再解釈して true を返す。
    /// キャンセルは「開くのをやめる」意味＝false（呼び出し側が閉じる。ユーザー決定 2026-07-05）。
    /// 初回オープンは showWindows が表示前に呼び、Revert 由来は ContentView の onChange が窓の上で呼ぶ。
    @MainActor
    func promptShiftJISDisambiguation() -> Bool {
        guard model.needsShiftJISDisambiguation else { return true }
        let variants: [TextEncoding] = [.cp932, .macJapanese]
        let choice = UkigamiAlert.chooseFromList(
            title: String(localized: "Choose the Shift JIS variant"),
            message: String(localized: "The encoding was guessed as Shift JIS. Please choose CP932 or MacJapanese."),
            fileName: model.fileName,
            options: variants.map(\.displayName),
            footnotes: [
                String(localized: "• Files from Windows are normally CP932."),
                String(localized: "• The wrong choice will garble characters such as circled numbers."),
            ],
            confirmTitle: String(localized: "Open"),
            cancelTitle: String(localized: "Cancel")
        )
        guard let choice else { return false }
        reinterpret(as: variants[choice])
        return true
    }

    // MARK: - モデル操作（ステータスバーのエンコーディングメニューから）

    /// 元バイト列を指定エンコーディングで再デコードする（開き直す＝再解釈）。
    /// 破棄の確認・デコード可否の事前チェックは呼び出し側（ContentView.reopen(with:)）が行う。
    func reinterpret(as enc: TextEncoding) {
        model = model.reinterpreted(as: enc)
        // 本文テキストを丸ごと差し替えるため、旧テキストの範囲を参照する Undo は危険。全消去する。
        undoManager?.removeAllActions()
        // 開き直した結果はファイル内容の解釈そのもの＝未保存の変更は無い。
        // dirty を解除して閉じるボタンのドットを消す（改行のLF正規化で開くのと同じ扱い）。
        updateChangeCount(.changeCleared)
    }

    // MARK: - 保存フロー（非Unicode警告）

    /// 「保存」（⌘S）は、ファイル既存の文書では未編集の間は無効にする（ユーザー決定 2026-07-03）。
    /// 閉じるボタンに未保存ドットが無いのに ⌘S できるのは他アプリの感覚と合わない。
    /// 併せて、クリーンな文書の ⌘S がステータスバーの「保存予定」表示を経ずにエンコーディング変換
    /// （ステップ34の「自動」＝レガシー→UTF-8）を起こす唯一の経路も塞がる＝変換は必ず予告付きになる。
    /// **無題（保存先なし）は未編集でも ⌘S 可**＝「先にファイルを保存してから書き始める」流儀を許す
    /// （「保存するには何かを書かないといけない」より気が楽、というユーザー要望 2026-07-03）。
    /// 「別名で保存…」（⇧⌘S）は明示的な意図なので常に有効のまま。
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSDocument.save(_:)) {
            return isDocumentEdited || fileURL == nil
        }
        return super.validateUserInterfaceItem(item)
    }

    /// 保存を始める前のエンコーディング。保存の入口（save(withDelegate:)・saveAs(_:)）で毎回覚え直し、
    /// 書き出しが失敗したら save(to:) の完了時にここへ戻す＝失敗した保存でエンコーディングを変えない
    /// （保存前の変換・保存パネルでの選択はファイルが書けて初めて事実になる）。
    private var encodingBeforeSave: TextEncoding?

    /// 直前に保存が失敗したときのエンコーディング。失敗アラートの文言と［互換性チェック］が参照する
    /// （アラートはエンコーディングを戻したあとに出るため、model.encoding はもう保存前の値になっている）。
    private var failedSaveEncoding: TextEncoding?

    /// ⌘S（saveDocument:）・ウィンドウを閉じる時の「保存」・終了時の「保存」の合流点。
    /// 非Unicode系エンコーディングで保存しようとしたら、UTF-8 への変換を促すアラートを挟む。
    override func save(
        withDelegate delegate: Any?,
        didSave didSaveSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        breakUndoCoalescing()
        encodingBeforeSave = model.encoding
        failedSaveEncoding = nil
        // 保存エンコーディングの解決（Xojo版「自動」＝ステップ34）: 開いたファイル由来の
        // レガシーは UTF-8 に変換して書く（ステータスバーの「ファイルに保存予定」が事前に予告している）。
        // 変換後は Unicode なので、下の非Unicode警告は自然にスキップされる＝**警告が出るのは
        // 設定「非UnicodeをUTF-8で保存する」が OFF でレガシーを維持するときだけ**
        // （その場合は保存のたびに出る。うるさければ警告設定を OFF にする。ステップ241）。
        if model.encoding != model.resolvedSaveEncoding {
            model = model.converted(to: model.resolvedSaveEncoding)
        }
        switch Self.confirmNonUnicodeSaveIfNeeded(encoding: model.encoding) {
        case .saveAsUTF8:
            model = model.converted(to: .utf8)
        case .keepEncoding:
            break
        case .cancel:
            // 保存しなかった＝保存前の変換も無かったことにする。
            if let before = encodingBeforeSave, before != model.encoding {
                model = model.converted(to: before)
            }
            encodingBeforeSave = nil
            // 呼び出し元（閉じる／終了フロー）に「保存しなかった」と伝える。
            sendDidSave(false, to: delegate, selector: didSaveSelector, contextInfo: contextInfo)
            return
        }
        super.save(withDelegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
    }

    /// 「別名で保存…」（⇧⌘S・セレクタ saveDocumentAs:）。save(withDelegate:) を通らない。
    /// 非Unicode警告は出さない（保存パネル自体にエンコーディング選択があるため。ユーザー決定 2026-07-02）。
    override func saveAs(_ sender: Any?) {
        breakUndoCoalescing()
        encodingBeforeSave = model.encoding
        failedSaveEncoding = nil
        super.saveAs(sender)
    }

    // MARK: - 保存パネル（エンコーディング選択＝変換の唯一の経路／改行コード選択）

    /// 保存パネルのアクセサリビューに置いたエンコーディングポップアップ。
    /// パネル表示のたびに作り直す。パネルを経由しない保存（上書き ⌘S）では参照しない。
    private var savePanelEncodingPopUp: NSPopUpButton?

    /// 保存パネルのアクセサリビューに置いた改行コードポップアップ（ステップ314）。扱いは上と同じ。
    private var savePanelLineEndingPopUp: NSPopUpButton?

    /// 改行コードポップアップをユーザーが手で選んだか。選ぶまでは、パネル内でエンコーディングを
    /// 変えるたびに設定どおりの改行（CP932→CRLF 等）へ追従させる。パネル表示のたびにリセット。
    private var savePanelLineEndingTouched = false

    /// 保存パネルの「拡張属性を付ける」チェック（ステップ360）。
    /// 扱いは上のポップアップと同じ（パネル表示のたびに作り直し・パネルを経由しない保存では参照しない）。
    private var savePanelXattrCheckbox: NSButton?

    /// 保存パネルで選ばれた「拡張属性を付ける」。**その1回の書き出しの間だけ**値を持つ
    /// （環境設定 `writeEncodingXattr` より優先。以後の上書き ⌘S は設定どおり。`pendingSaveLineEnding` と同じ扱い）。
    private var pendingWriteXattr: Bool?

    /// 保存パネルで選ばれた改行コード。**その1回の書き出しの間だけ**値を持つ
    /// （save(to:) で設定 → data(ofType:) と保存後処理が参照 → 完了時に nil へ戻す）。
    /// ⚠️ 以後の上書き ⌘S は設定どおりの改行に戻る＝エンコーディングと同じ扱い（ステップ241・314）。
    private var pendingSaveLineEnding: LineEnding?

    /// 保存パネル（別名で保存・無題の初回保存）に「エンコーディング:」「改行コード:」ポップアップを付ける。
    /// エンコーディングの初期値は「保存に使うエンコーディング」（resolvedSaveEncoding＝Xojo版「自動」。ステップ34）:
    /// 開いたファイル由来のレガシーなら UTF-8 が初期選択になる。解決後は必ず saveGroups に
    /// 含まれるエンコーディングになる（EUC/JIS はレガシー→UTF-8 に解決されるため一覧に無くて良い）。
    /// 改行コードの初期値は、そのエンコーディングで設定が決める改行（effectiveLineEnding。ステップ314）。
    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        // グループ（TextEncoding.saveGroups）間に区切り線を入れるため、選択の受け渡しは
        // インデックスではなく tag（＝allCases 上の位置）で行う。区切り線は tag を持たない
        // が既定値 0 が utf8 と重複する——先頭項目が utf8 なので selectItem(withTag: 0) は
        // 必ず utf8 に解決される（区切り線より前に現れるため）。
        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        for (groupIndex, group) in TextEncoding.saveGroups.enumerated() {
            if groupIndex > 0 { popUp.menu?.addItem(.separator()) }
            for enc in group {
                let item = NSMenuItem(title: enc.displayName, action: nil, keyEquivalent: "")
                item.tag = TextEncoding.allCases.firstIndex(of: enc) ?? 0
                popUp.menu?.addItem(item)
            }
        }
        popUp.selectItem(withTag: TextEncoding.allCases.firstIndex(of: model.resolvedSaveEncoding) ?? 0)
        popUp.sizeToFit()
        popUp.target = self
        popUp.action = #selector(savePanelEncodingChanged(_:))

        // 改行コード（設定「改行コードの全置換」と同じ4択・同じ並び）。tag＝allCases 上の位置。
        let lineEndingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
        for (index, ending) in LineEnding.allCases.enumerated() {
            let item = NSMenuItem(title: ending.displayName, action: nil, keyEquivalent: "")
            item.tag = index
            lineEndingPopUp.menu?.addItem(item)
        }
        lineEndingPopUp.target = self
        lineEndingPopUp.action = #selector(savePanelLineEndingChanged(_:))
        savePanelLineEndingPopUp = lineEndingPopUp
        savePanelLineEndingTouched = false
        selectSavePanelLineEnding(UkigamiSettings.effectiveLineEnding(for: model.resolvedSaveEncoding))
        lineEndingPopUp.sizeToFit()

        // 拡張属性（初期値＝環境設定。パネルでの変更はこの1回の保存だけ）と、拡張子の補完（既定 ON）。
        let xattrCheckbox = NSButton(checkboxWithTitle: String(localized: "Add extended attribute"),
                                     target: nil, action: nil)
        xattrCheckbox.state = UkigamiSettings.writeEncodingXattr ? .on : .off
        savePanelXattrCheckbox = xattrCheckbox

        // 拡張子は**入力どおり**にする（.jsx 等、システムが知らない拡張子が「.jsx.js」のように
        // 型の拡張子に置き換わる／足されるのを防ぐ）。拡張子が無いときの .txt は、型任せにせず
        // `panel(_:userEnteredFilename:confirmed:)` で自前で足す。
        savePanel.allowedContentTypes = []
        savePanel.allowsOtherFileTypes = true
        savePanel.delegate = self
        // 「拡張子を非表示」は既定 OFF（ユーザー指定 2026-10-25）。チェックボックスは残す。
        savePanel.canSelectHiddenExtension = true
        savePanel.isExtensionHidden = false

        // ラベルは右揃え・ポップアップは左端揃えのグリッド（最下行はチェックボックス）。
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: String(localized: "Encoding:")), popUp],
            [NSTextField(labelWithString: String(localized: "Line Endings:")), lineEndingPopUp],
            [NSGridCell.emptyContentView, xattrCheckbox],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.translatesAutoresizingMaskIntoConstraints = false

        // ⚠️ 保存パネルはアクセサリーを横に引き伸ばす。グリッドを左右両端に固定すると、
        //    余った幅がすべてラベル列に入って部品が右へ大きくずれる（ユーザー報告 2026-09-30）。
        //    グリッドの幅を自然幅に固定して左端に寄せ、余りは右の余白に取らせる。
        let gridWidth = grid.fittingSize.width
        let container = NSView()
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.widthAnchor.constraint(equalToConstant: gridWidth),
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            container.trailingAnchor.constraint(greaterThanOrEqualTo: grid.trailingAnchor, constant: 20),
        ])
        container.translatesAutoresizingMaskIntoConstraints = true
        container.frame = NSRect(origin: .zero, size: container.fittingSize)

        savePanel.accessoryView = container
        savePanelEncodingPopUp = popUp
        return true
    }

    /// 入力された名前に拡張子が無ければ `.txt` を足す（常に有効。DTP 用途では拡張子なしの保存を
    /// 想定しない＝ユーザー決定 2026-10-25）。上書き確認はこの名前で行われる。
    /// ⚠️ 「.txt を使用」をチェックボックスで切り替える案は撤回した。名前欄の「.txt」を消しても、
    ///    パネルが（「拡張子を非表示」を自動で ON にして）元の拡張子を戻し、デリゲートには
    ///    すでに「foo.txt」が渡る。OFF の挙動を作れなかったため（診断ログで確認。ステップ360）。
    nonisolated func panel(_ sender: Any, userEnteredFilename filename: String, confirmed okFlag: Bool) -> String? {
        guard okFlag, (filename as NSString).pathExtension.isEmpty else { return filename }
        return filename + ".txt"
    }

    /// パネル内でエンコーディングを変えたとき、改行コードをまだ手で選んでいなければ
    /// そのエンコーディングで設定が決める改行へ追従させる（CP932→CRLF・MacJapanese→CR 等）。
    @objc private func savePanelEncodingChanged(_ sender: NSPopUpButton) {
        guard !savePanelLineEndingTouched else { return }
        let tag = sender.selectedItem?.tag ?? -1
        guard TextEncoding.allCases.indices.contains(tag) else { return }
        selectSavePanelLineEnding(UkigamiSettings.effectiveLineEnding(for: TextEncoding.allCases[tag]))
    }

    /// 改行コードを手で選んだら、以後そのパネルではエンコーディングに追従させない。
    @objc private func savePanelLineEndingChanged(_ sender: NSPopUpButton) {
        savePanelLineEndingTouched = true
    }

    private func selectSavePanelLineEnding(_ ending: LineEnding) {
        savePanelLineEndingPopUp?.selectItem(withTag: LineEnding.allCases.firstIndex(of: ending) ?? 0)
    }

    /// 実際の書き出しの合流点。保存パネルを経由した保存（別名で保存＝.saveAsOperation、
    /// 無題の初回保存＝fileURL がまだ nil）なら、パネルで選ばれたエンコーディングと改行コード
    /// （ステップ314）を反映してから書く。
    /// ⚠️ **パネルでの指定は「この1回の書き出し」だけ**（ステップ241・2026-08-07）。
    /// 以後の上書き ⌘S がどうなるかは設定「非UnicodeをUTF-8で保存する」で決まる
    /// ＝OFF（既定）なら UTF-8、ON ならそのエンコーディングのまま。
    /// かつては「その窓に限り以後も維持」だったが（2026-07-02）、窓を閉じて開き直すと消える
    /// 隠れ状態だったため廃止した（`UkigamiDocument.resolvedSaveEncoding` の注記を参照）。
    /// ⚠️ パネルをキャンセルすると古いポップアップ参照が残るため、「パネルを経由した保存か」を
    ///    必ず操作種別で判定する（上書き保存に紛れ込ませない）。
    override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let cameFromSavePanel = (saveOperation == .saveAsOperation || fileURL == nil)
        if cameFromSavePanel, let popUp = savePanelEncodingPopUp {
            // 区切り線入りメニューのため位置ではなく tag（allCases 上の位置）で読む。
            let tag = popUp.selectedItem?.tag ?? -1
            if TextEncoding.allCases.indices.contains(tag) {
                let chosen = TextEncoding.allCases[tag]
                if chosen != model.encoding {
                    model = model.converted(to: chosen)
                }
            }
        }
        // 改行コードも同じく「パネルを経由した保存」のときだけ、この1回の書き出しに限って使う。
        pendingSaveLineEnding = nil
        if cameFromSavePanel, let popUp = savePanelLineEndingPopUp {
            let tag = popUp.selectedItem?.tag ?? -1
            if LineEnding.allCases.indices.contains(tag) {
                pendingSaveLineEnding = LineEnding.allCases[tag]
            }
        }
        pendingWriteXattr = cameFromSavePanel ? savePanelXattrCheckbox.map { $0.state == .on } : nil
        savePanelEncodingPopUp = nil
        savePanelLineEndingPopUp = nil
        savePanelXattrCheckbox = nil
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            // 保存に成功したら、書き出した内容がディスク上の新しい事実になる。
            // ステータスバーの「ファイル: …」表示のためにファイルの改行構成を更新する
            // （completionHandler はメインスレッドで呼ばれる）。
            if let self {
                MainActor.assumeIsolated {
                    let panelLineEnding = self.pendingSaveLineEnding
                    // 成否に関わらずここで解除する＝以後の上書き ⌘S は設定どおりの改行に戻る。
                    self.pendingSaveLineEnding = nil
                    let writesXattr = self.pendingWriteXattr ?? UkigamiSettings.writeEncodingXattr
                    self.pendingWriteXattr = nil
                    let before = self.encodingBeforeSave
                    self.encodingBeforeSave = nil
                    guard error == nil else {
                        // 書けなかった＝ディスク上は保存前のまま。エンコーディングもそこへ戻す。
                        self.failedSaveEncoding = self.model.encoding
                        if let before, before != self.model.encoding {
                            self.model = self.model.converted(to: before)
                        }
                        return
                    }
                    let ending = panelLineEnding
                        ?? UkigamiSettings.effectiveLineEnding(for: self.model.encoding)
                    let bufferCounts = LineEndingCounts(of: self.model.text)
                    self.model.fileLineEndingCounts = bufferCounts.replacingAll(with: ending)
                    // 浮紙がこのエンコーディングで書いた＝絶対確実（注記が消え、「開き直す」も無効になる）。
                    self.model.encodingProvenance = .savedByApp
                    // 拡張属性 com.apple.TextEncoding: 設定 ON なら書き、OFF なら既存を削除する
                    // （書き出したバイト列と矛盾する古い属性を残さない。ユーザー決定 2026-07-03）。
                    if writesXattr {
                        TextEncodingXattr.write(self.model.encoding, to: url)
                    } else {
                        TextEncodingXattr.remove(from: url)
                    }
                    self.syncBufferLineEndings(afterSavingAs: ending, bufferCounts: bufferCounts)
                }
            }
            completionHandler(error)
        }
    }

    // MARK: - 保存後のバッファ改行同期

    /// 保存成功後、バッファ（TextView）の改行を「保存したファイルを開き直したときの状態」へ揃える
    /// （ユーザー決定 2026-07-22）。保存時の全置換はファイルにだけ効くため、混在改行や貼り付けた
    /// CRLF が保存後もバッファに残り、検索・文字数がファイルと食い違っていた。
    /// 揃え先は「開き直し状態」＝
    /// - 「開くときに LF へ統一」ON → LF（保存先が CRLF でも開き直せば LF に正規化される。
    ///   バッファを保存先へ寄せると、セッション継続と開き直しで状態が食い違ってしまう）。
    /// - OFF → 保存の置換先そのもの。
    /// - 保存設定が「置換しない」（keep）→ 何もしない（バッファがそのまま書かれた＝既に一致。
    ///   ここで揃えるとバッファが変わり、次の保存で書かれる内容まで変わってしまう）。
    /// 置換は通常の Undo 可能な編集として行う（Undo 登録なしの差し替えは、旧テキストの範囲を
    /// 参照する既存 Undo を壊す＝revert と同じクラッシュ源）。直後に変更カウントを消して
    /// 「保存済み」へ戻す（⌘Z すると改行が戻り未保存に戻る＝通常の編集と同じ挙動）。
    private func syncBufferLineEndings(afterSavingAs saveEnding: LineEnding, bufferCounts: LineEndingCounts) {
        guard saveEnding != .keep else { return }
        let target: LineEnding = UkigamiSettings.normalizeToLFOnOpen ? .lf : saveEnding
        guard !bufferCounts.isUniform(as: target) else { return }
        guard let root = windowControllers.first?.window?.contentView,
              let textView = WindowFrameManager.Coordinator.firstTextView(in: root) as? UkigamiNSTextView,
              !textView.hasMarkedText()   // IME 変換中の全文差し替えは未確定文字を壊すため見送る
        else { return }

        let oldText = textView.string
        let newText = target.converted(oldText)
        let fullRange = NSRange(location: 0, length: (oldText as NSString).length)
        guard textView.shouldChangeText(in: fullRange, replacementString: newText) else { return }

        // 整形パネル「実行」と同じ手当て＝見えていた内容を同じ画面位置に保つ（ViewportAnchor.swift）。
        // 改行の置換は行の順序・行数を変えないので、選択範囲の両端を同じ写像で写しても単調性は崩れない
        // （TextLocationMapper の「両端ペア写しに流用しない」注意書きは行順が変わる編集の話）。
        let anchor = textView.viewportAnchor()
        let map = TextLocationMapper.make(range: fullRange, oldTarget: oldText, newTarget: newText)
        let oldSelection = textView.selectedRange()

        textView.textStorage?.replaceCharacters(in: fullRange, with: newText)
        textView.didChangeText()
        textView.breakUndoCoalescing()
        textView.markUndoGroupAsViewportPreserving()

        let newLength = (newText as NSString).length
        let start = min(max(0, map(oldSelection.location)), newLength)
        let end = min(max(start, map(oldSelection.location + oldSelection.length)), newLength)
        textView.setSelectedRange(NSRange(location: start, length: end - start))
        textView.restoreViewport(anchor, mappedBy: map)

        // この編集で文書の変更カウントが進み dirty（未保存ドット）が立つが、揃えた結果は
        // いま保存した内容と同じ意味＝「保存済み」のまま扱う。カウントが進むタイミングは
        // 即時（Undo グループを開いた時）とランループ末尾（グループが閉じた時）の両方がありうるので、
        // いま消し、次のランループでもう一度消す（二重消しは無害）。
        updateChangeCount(.changeCleared)
        DispatchQueue.main.async { [weak self] in
            self?.updateChangeCount(.changeCleared)
        }
    }

    /// エンコードできない文字があって保存に失敗したとき、原因と解決手段が分かるメッセージに
    /// 差し替える（ユーザー決定 2026-07-02）。
    ///
    /// ステップ243（2026-08-07）で **「互換性チェック」ボタン**を足した＝原因の文字がどこにあるかを
    /// その場で本文にハイライトできる。それまでは「別名で保存…で別のエンコーディングを選べ」としか
    /// 言えておらず、**どの文字が問題なのかを知る手段がなかった**（直すか変換するかを選べない）。
    /// 文面も「保存できなかった」ことを先に言う形へ改めた（旧文は「含まれています」で終わり、
    /// **ファイルが書かれなかった事実が読み取りにくかった**）。
    override func willPresentError(_ error: Error) -> Error {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == CocoaError.fileWriteInapplicableStringEncoding.rawValue {
            let encoding = failedSaveEncoding ?? model.encoding
            var info = nsError.userInfo
            info[NSLocalizedDescriptionKey] = String(
                localized: "The document was not saved because it contains characters that cannot be represented in \(encoding.displayName)."
            )
            info[NSLocalizedRecoverySuggestionErrorKey] = String(
                localized: "Check Compatibility highlights those characters in the text. If possible, select a different text encoding."
            )
            // 先頭が既定ボタン（右端）。原因を見せる側を既定にする。
            info[NSLocalizedRecoveryOptionsErrorKey] = [
                String(localized: "Check Compatibility"),
                String(localized: "OK"),
            ]
            info[NSRecoveryAttempterErrorKey] = self
            return NSError(domain: nsError.domain, code: nsError.code, userInfo: info)
        }
        return super.willPresentError(error)
    }

    /// アラートのボタン（`NSLocalizedRecoveryOptionsErrorKey`）が押されたときの処理。
    /// 0 = 互換性チェック（パネルを開いて、失敗した当のエンコーディングで検査する）／1 = OK（何もしない）。
    ///
    /// ⚠️ **戻り値（回復したか）は常に false。** 意味は「エラーから回復した＝保存し直せた」なので、
    /// true を返すと保存が成功したものとして閉じる／終了フローが進んでしまう。
    private func attemptEncodingRecovery(optionIndex: Int) {
        guard optionIndex == 0 else { return }
        let encoding = failedSaveEncoding ?? model.encoding
        // アラートのシートが閉じてから開く（重なると対象＝最前面ドキュメントの解決が揺れる）。
        DispatchQueue.main.async {
            EncodingCompatibilityPanelController.shared.showAndCheck(encoding: encoding)
        }
    }

    /// アプリモーダルで提示された場合の回復試行（`NSErrorRecoveryAttempting` の同期版）。
    override func attemptRecovery(fromError error: Error, optionIndex recoveryOptionIndex: Int) -> Bool {
        attemptEncodingRecovery(optionIndex: recoveryOptionIndex)
        return false
    }

    /// ⚠️ **シート（書類モーダル）で提示される場合は、こちらの非同期版が無いと
    /// 回復オプションそのものが破棄される**（ボタンが出ないだけでなく、
    /// `NSLocalizedRecoverySuggestionErrorKey` まで Cocoa 既定へ戻る）。
    /// 保存失敗のアラートはシートで出るので、実質こちらが本番。同期版だけを実装して
    /// 「ボタンが出ない」原因を追った経緯は QUIRKS を参照（2026-08-07・ステップ243）。
    override func attemptRecovery(fromError error: Error,
                                  optionIndex recoveryOptionIndex: Int,
                                  delegate: Any?,
                                  didRecoverSelector: Selector?,
                                  contextInfo: UnsafeMutableRawPointer?) {
        attemptEncodingRecovery(optionIndex: recoveryOptionIndex)
        // 「回復しなかった」を呼び出し元へ返す（sendDidSave と同じ流儀で BOOL 付きセレクタを送る）。
        guard let delegate = delegate as? NSObject, let didRecoverSelector else { return }
        typealias DidRecoverIMP = @convention(c) (
            NSObject, Selector, ObjCBool, UnsafeMutableRawPointer?
        ) -> Void
        let imp = delegate.method(for: didRecoverSelector)
        let fn = unsafeBitCast(imp, to: DidRecoverIMP.self)
        fn(delegate, didRecoverSelector, ObjCBool(false), contextInfo)
    }

    private enum NonUnicodeChoice { case saveAsUTF8, keepEncoding, cancel }

    /// 設定が ON かつ非Unicode系なら確認アラートを出す。それ以外は「そのまま保存」を返す。
    /// ⚠️ **保存のたびに出す**（回数を絞らない。ユーザー決定 2026-08-07）。設定
    /// 「非UnicodeをUTF-8で保存する」を OFF にすると ⌘S ごとに出ることになるが、
    /// **黙らせる手段は既に「非Unicodeで保存するとき警告する」を OFF にすることで用意されている**
    /// ＝「文書ごとに最初の1回だけ」という暗黙の回数制限を別に設けると、設定で説明できない挙動が増える。
    private static func confirmNonUnicodeSaveIfNeeded(encoding: TextEncoding) -> NonUnicodeChoice {
        guard UkigamiSettings.warnOnNonUnicodeSave, !encoding.isUnicode else { return .keepEncoding }
        let choice = UkigamiAlert.run(
            title: String(localized: "How do you want to save this file?"),
            message: String(
                localized: "The current encoding (\(encoding.displayName)) is not Unicode. Saving as UTF-8 is recommended."
            ),
            buttons: [
                String(localized: "Save as \(TextEncoding.utf8.displayName)"), // 既定
                String(localized: "Save as \(encoding.displayName)"),
                String(localized: "Cancel"),
            ]
        )
        switch choice {
        case 0:  return .saveAsUTF8
        case 1:  return .keepEncoding
        default: return .cancel
        }
    }

    /// didSave コールバック（doc, didSave, contextInfo）を手動で呼ぶ。
    /// 保存をキャンセルしたとき、閉じる／終了フローへ「保存されなかった」を正しく伝えるために必要。
    private func sendDidSave(
        _ didSave: Bool,
        to delegate: Any?,
        selector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        guard let delegate = delegate as? NSObject, let selector else { return }
        typealias DidSaveIMP = @convention(c) (
            NSObject, Selector, NSDocument, ObjCBool, UnsafeMutableRawPointer?
        ) -> Void
        let imp = delegate.method(for: selector)
        let fn = unsafeBitCast(imp, to: DidSaveIMP.self)
        fn(delegate, selector, self, ObjCBool(didSave), contextInfo)
    }

    /// 保存直前にタイピングの Undo 合体（coalescing）を区切る。保存境界をまたいで
    /// タイプ入力が 1 つの Undo グループに合体すると、dirty 状態の追跡が不正確になるため。
    private func breakUndoCoalescing() {
        for controller in windowControllers {
            guard let root = controller.window?.contentView else { continue }
            WindowFrameManager.Coordinator.firstTextView(in: root)?.breakUndoCoalescing()
        }
    }
}
