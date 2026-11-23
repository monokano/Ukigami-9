//
//  CheckupPanelController.swift
//  Ukigami
//
//  チェックパネル（Swift版確認パネル仕様.md）。
//  - ステップ111 で NSOutlineView 1本に統合（親行＝チェック項目・子行＝検出結果・ライブ追従）。
//  - ステップ193（2026-07-30）で使用専用パネル＋チェック編集ウィンドウの2ウィンドウ構成に分離。
//  - **ステップ254（2026-08-13）で1パネルへ再統合**＝整形パネル（ステップ235〜237/244）の型に
//    データモデルごと合流（設計＝ステップ253・モック確定）:
//    - チェックリストが項目コピー＋ON/OFF＋並びを所有（CheckupStore v5）。編集ウィンドウ廃止。
//    - サイドバー2面【ライブラリ｜チェックリスト】（CheckupSidebar / CheckupLibraryView）。
//      ◧トグルは上段左端（整形と同じ位置＝ステップ187 の確定）。
//    - 一覧＝現在リストの全項目（チェックボックス＝ON/OFF。変更はドラフト●に載る・OFF はグレー）。
//      並べ替え・shift+クリック範囲一括・`.checup9` ドラッグ入出力もパネルに復帰。
//    - 下部バー `[＋ − …]`（＋＝項目シートで新規・−＝削除・…＝複製。整形ステップ236 と同流儀）。
//    - 中段 `[●][リストのポップアップ]`（赤丸＝整形ステップ237 と同配置。クリックで
//      保存/元に戻す/別名で保存）。
//  - 検出は「チェック」ボタンのみ（既定）。環境設定「自動検出する」ON のときだけ表示時に自動更新
//    （仕様 §5・決定 7/8）。検出中は更新ボタン無効＋スピナー表示。
//  - 閉じる＝隠す＋初期化（Xojo 版 CancelClose 踏襲）。位置サイズは自動記憶。
//  - 対象＝「チェック」を押した時点の最前面ドキュメントウインドウ。閉じられたら初期化。
//

import AppKit
import UniformTypeIdentifiers

/// 開示三角の左右の空きを均等にする NSOutlineView（2026-07-14 追加調整）。
/// `.plain` の既定は三角が左端寄り（左2pt / 三角〜内容の間12pt＝非対称）。
/// 内容セル（チェックボックス）の左位置は動かさず、三角だけを左マージンの中央へ寄せる。
private final class CheckupOutlineView: NSOutlineView {
    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        guard frame.width > 0 else { return frame }   // 子行は三角なし（幅0）＝触らない
        let contentX = super.frameOfCell(atColumn: 0, row: row).minX
        // 三角の左端＝(内容の左 − 三角幅)/2 で左右の空きを均等に。左へは動かさない。
        frame.origin.x = max(frame.minX, (contentX - frame.width) / 2)
        return frame
    }

    /// リスト内＝並べ替え（move）／Finder へ＝ファイル書き出し（copy）／
    /// ライブラリへ＝カスタム項目の収納（copy）。
    override func draggingSession(_ session: NSDraggingSession,
                                  sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy] : .copy
    }
}

@MainActor
final class CheckupPanelController: NSWindowController, NSWindowDelegate {

    static let shared = CheckupPanelController()

    private enum DefaultsKey {
        /// ステップ188 時代のキーを再利用（193 で読まれなくなっていたが値の意味は同じ）
        static let sidebarVisible = "checkupSidebarVisible"
        static let sidebarWidth = "checkupSidebarWidth"
    }

    /// 一覧内ドラッグ＋ストックパネル（チェック項目タブ）への収納ドラッグで運ぶ型（ペイロード＝項目 JSON）。
    /// 受け側＝`CheckStockAdapter`（ステップ268。254〜267 はライブラリ面の倉庫が受けていた）。
    static let itemDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.checkupitem")

    /// 同梱カタログ（ライブラリ面のプロバイダ用）。パースが重い（同梱ライブラリは約1.7MB）ので
    /// 起動後の初回参照で1回だけ読む。**挿入時は必ず ID を振り直す**（copyForInsertion）ので、
    /// カタログ側の ID が固定でも衝突しない。
    private static let bundledDefaultsCatalog = CheckupStore.bundledDefaults()
    private static let bundledLibraryCatalog = CheckupStore.bundledLibrary()

    // MARK: アウトラインのノード（NSOutlineView は参照同一性で行を識別するため class で持つ）

    /// 親行＝チェック項目。ストア変更時も同じ id は同じノードを使い回す（展開状態の維持）。
    /// 名前・チェック状態などの真のデータは現在リスト（CheckupStore）が持ち、ここは検出結果だけ持つ。
    private final class ItemNode {
        let id: UUID
        /// 検出を実行済みか（false＝「チェック」前・チェックOFF・パターンエラー＝バッジ非表示）
        var hasResult = false
        var matches: [MatchNode] = []
        /// 検出に使った正規表現（項目シートで編集されたら結果を捨てるための照合用）
        var ranRegex: String?
        init(id: UUID) { self.id = id }
    }

    /// 子行＝検出1件。range はライブ追従で書き換わる（それ以外は検出時点のまま）。
    private final class MatchNode {
        var range: NSRange
        let matchText: String
        let itemName: String
        let codepointText: String
        let containsVariationSelector: Bool
        init(_ match: CheckupMatch) {
            range = match.range
            matchText = match.matchText
            itemName = match.itemName
            codepointText = match.codepointText
            containsVariationSelector = match.containsVariationSelector
        }
    }

    // MARK: UI 部品

    /// サイドバー（ライブラリ｜チェックリスト）＋開閉トグル（上段左端＝整形と同じ位置）
    private let sidebar = CheckupSidebar()
    private let sidebarDivider = NSBox()
    private let sidebarResizeHandle = SidebarResizeHandle()
    private let sidebarToggleButton = HoverIconButton(
        symbolName: "sidebar.left",
        // ライブラリは 2026-08-21 に中段「…」の引き出しへ移ったので、トグルが指すのは一覧だけ
        accessibilityDescription: String(localized: "Show or Hide the Checklists"))
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var sidebarDragStartWidth: CGFloat = 0
    /// 右ペインの左端＝開（区切り線の右）／閉（コンテンツ左端）で差し替える
    private var rightPaneLeadingOpen: NSLayoutConstraint!
    private var rightPaneLeadingClosed: NSLayoutConstraint!

    /// 上段の「選択範囲」チェックボックス（ステップ274）。ON＝**選択範囲だけを検出の対象にする**。
    /// **整形パネルの同名チェックボックスと連動**する（状態は `SelectionScope` が1つだけ持つ）。
    /// 位置・文言・間隔（トグルから 8pt・チェックボタンまで 8pt）は整形パネルと同型。
    private let selectionCheckbox = NSButton(checkboxWithTitle: String(localized: "Selection"),
                                             target: nil, action: nil)

    /// 上段の「チェック」ボタン。
    /// ※ 隣にあった「チェック時に合成」チェックボックスは**ステップ255 で環境設定へ移設**
    ///   （ツール ▸ チェックパネル。解決系の設定が3つに増えて上段に置ききれないため）。
    ///   ステップ274 の「選択範囲」は**実行時の絞り込み**＝常時ONにする設定ではないので上段に置く
    ///   （整形パネルと同じ判断＝仕様 §1.2 の「常時ONの設定は上段に置かない」と矛盾しない）。
    private let updateButton = NSButton(title: String(localized: "Check"),
                                        target: nil, action: nil)
    /// 検出中のフィードバック（回転インジケータ。「正体不明の待ちを作らない」仕様 §5）。
    private let detectingSpinner = NSProgressIndicator()

    /// 中段＝[●未保存][チェックリストのポップアップ][…]（赤丸＝整形ステップ237 と同配置）
    private let dirtyButton = UnsavedBadgeButton()
    private let setPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// **サイドバーを開いている間だけ**ポップアップと差し替える、表示専用のチェックリスト名
    /// （ステップ293＝整形ステップ292 と同型。**理由・罠の詳細は FormatPanelController の
    /// `setNameLabel` と整形仕様 §12.1 が正**）。切替口を常に1つに保つ＝サイドバーが出ている
    /// ときの切替はサイドバーだけ、閉じているときはポップアップだけ。
    /// ⚠️ ポップアップは**隠すだけで外さない**＝中段の高さ（alignment rect 20pt）が保たれ、
    ///   開閉で一覧が跳ねない（frame 25pt でラベルを組むと 5pt 下がる。QUIRKS）。
    private let setNameLabel = NSTextField(labelWithString: "")
    private var setPopupLeadingToBadge: NSLayoutConstraint!
    private var setPopupLeadingToPane: NSLayoutConstraint!
    private var dirtyPopover: NSPopover?

    /// ⊞（plus.rectangle）＝**ライブラリの引き出し**（2026-08-21。整形パネルと同型・同位置＝ポップアップの右）。
    /// ⚠️ ☰→「…」→**2026-10-25 に plus.rectangle へ**（ユーザー指定・ステップ352＝下部バーの「…」と区別）。
    ///   線は light（整形パネルと同じ＝サイドバーボタンと線幅を揃える）。
    private let libraryMenuButton = AddRemoveButton.makeFlatButton(
        symbol: "plus.rectangle",
        accessibilityDescription: String(localized: "Library"),
        weight: .light)
    /// 既定チェック項目のカタログ。**サイドバーの第2面から引き出しへ移設**（2026-08-21）
    private let library = CheckupLibraryView()
    /// ライブラリの引き出し＝パネルに付く子ウインドウ（ステップ329。整形パネルと同じ部品）。
    /// 外側クリックでは閉じない＝連続追加できる／中からパネルへドラッグしても閉じない。
    private lazy var libraryDrawer: LibraryDrawer = {
        let drawer = LibraryDrawer(content: library) { [unowned self] in library.contentHeight }
        drawer.onClose = { [weak self] in self?.libraryMenuButton.isActive = false }
        library.onContentHeightChange = { [weak drawer] in
            if drawer?.isShown == true { drawer?.relayout() }
        }
        return drawer
    }()

    private let outline = CheckupOutlineView()
    private let codepointLabel = NSTextField(wrappingLabelWithString: "")
    private let deleteButton = NSButton(
        title: String(localized: "Delete Only the Detected Character"),
        target: nil, action: nil)

    /// 下部バー [＋ − …]（整形ステップ236 と同じ並び・同じ寸法）
    private let barLine = NSBox()
    private let addRemoveButton = AddRemoveButton()
    private let itemsMoreButton = AddRemoveButton.makeFlatButton(
        symbol: "ellipsis",
        accessibilityDescription: String(localized: "More Actions"))
    private var itemsActionsPopover: NSPopover?

    // MARK: 状態

    /// 検査対象（「チェック」を押した時点の最前面ドキュメントウインドウ。Xojo 版 TargetWin 相当）
    private weak var targetWindow: NSWindow?
    /// 項目ノード（現在リストの displayItems と同順。store 変更のたびに rebuildNodes で同期）
    private var nodes: [ItemNode] = []

    /// 直近に表示していたチェックリスト名（サイドバー・整形発の切替を検知して結果をクリアする）
    private var lastKnownSetName: String?
    private var isDetecting = false
    private var storeObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    /// 「選択範囲」の共有スイッチ（整形パネルと連動。ステップ274）
    private var selectionScopeObserver: NSObjectProtocol?
    /// チェックできなかった理由をチェックボタンの左に出す赤いバッジ
    /// （整形パネルの `runNoteBadge`＝ステップ201→285→285 追記2 と同じ部品・同じ流儀。ステップ274）
    private let checkNoteBadge = BadgePopoverController()
    /// 検出結果のライブ追従（対象 textStorage の didProcessEditing 監視）
    private var textStorageObserver: NSObjectProtocol?
    /// ライブ追従のリロードを1サイクルにまとめるフラグ
    private var pendingLiveReload = false
    /// エディタをハイライト中の項目（ライブ追従後の貼り直し用。選択が外れても残る）
    private weak var highlightedNode: ItemNode?
    /// ライブ追従の選択復元中＝selectionDidChange の副作用を抑止
    private var isRestoringSelection = false
    /// 直近のマウスクリックで選択が変わった＝続く action（rowClicked）での再演出は不要、の印。
    private var clickChangedSelection = false
    /// shift+クリック範囲一括の起点（ID で記憶＝並べ替えに強い。ステップ175⑥の流儀）
    private var shiftAnchorItemID: UUID?

    // MARK: - 初期化

    private init() {
        // パネル共通仕様（細いタイトルバー・Dock収納可・フルスクリーン/最大化無効・フローティング等）
        // ＝ UkigamiPanelStyle.swift（ユーザー決定 2026-07-10）。
        let panel = UkigamiPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 500),
                                 styleMask: NSPanel.ukigamiPanelStyleMask,
                                 backing: .buffered, defer: false)
        panel.title = String(localized: "Checkup Specific Characters")
        panel.applyUkigamiPanelBehavior()
        panel.contentMinSize = NSSize(width: 280, height: 360)
        super.init(window: panel)
        panel.delegate = self
        rebuildNodes()
        buildUI(in: panel)
        // 位置とサイズの記憶＋初回のみ画面中央（左下隅に出るのを防ぐ。2026-08-08）
        shouldCascadeWindows = false
        window?.applyUkigamiFrameAutosave("UkigamiCheckupPanel")

        storeObserver = NotificationCenter.default.addObserver(
            forName: CheckupStore.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFromStore() }
        }
        // 「選択範囲」は整形パネルと共有する1つの状態＝あちらで切り替わったら合わせる
        // （ステップ274。パネルは破棄しない共有インスタンスなので、隠れている間の変更も拾える）
        selectionScopeObserver = NotificationCenter.default.addObserver(
            forName: SelectionScope.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.selectionCheckbox.state = SelectionScope.isOn ? .on : .off
            }
        }
        // 対象ウインドウが閉じられたら初期化（原典 §7.1）
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let closing = note.object as? NSWindow,
                      closing === self.targetWindow else { return }
                self.initializePanel()
            }
        }
        initializePanel()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
        if let windowCloseObserver { NotificationCenter.default.removeObserver(windowCloseObserver) }
        if let textStorageObserver { NotificationCenter.default.removeObserver(textStorageObserver) }
        if let selectionScopeObserver {
            NotificationCenter.default.removeObserver(selectionScopeObserver)
        }
    }

    // MARK: - 表示（表示だけでは検出しない＝決定 7。「自動検出する」ON のときのみ自動更新＝決定 8）
    // ※ 例外は**特定文字を検出したと分かっている2経路**＝`showForWarning(in:)`（整形の
    //   CheckupWarningChar・ステップ286）と `showForOpenWarning(in:)`（オープン時警告・ステップ279）。
    //   どちらも設定に関係なく必ず検出まで走らせる（空のパネルが用をなさないため）。

    func show() {
        let wasVisible = window?.isVisible == true
        window?.makeKeyAndOrderFront(nil)
        if !wasVisible, UkigamiSettings.checkupAutoDetect {
            startDetection()
        }
    }

    /// 整形の CheckupWarningChar ステップが特定文字を検出したときの表示（ステップ286・2026-09-01）。
    ///
    /// **必ず検出まで走らせる**＝設定「パネルを開いたときに自動検出する」の ON/OFF に関係せず、
    /// すでにパネルが出ていても検出し直す（`showForOpenWarning(in:)` と同じ扱い）。
    /// **決定7（表示のみ＝待ちストレス回避）は「ユーザーが自分でパネルを開いたとき」の話**で、
    /// こちらは整形の実行で「本文に特定文字がある」と分かっている状態＝空のパネルは用をなさない。
    /// （ステップ285 まではここが `show()` 任せ＝既定では空のパネルが出るだけだった。）
    ///
    /// ⚠️ **「選択範囲」ON でも本文を全選択し直さない**（`showForOpenWarning(in:)` との違い）
    /// ＝整形とチェックは同じスイッチ `SelectionScope` を共有していて、整形が選択範囲で走ったなら
    /// チェックも同じ範囲になる＝「整形は検出と言ったのにパネルでは何も出ない」が起きない。
    ///
    /// - Parameter documentWindow: 整形を実行した文書ウインドウ（実行した本人が指名する。
    ///   パネルを前面に出したあとで `currentDocument` に聞き直して取り違えないため）。
    func showForWarning(in documentWindow: NSWindow?) {
        window?.makeKeyAndOrderFront(nil)
        startDetection(preferring: documentWindow)
    }

    /// 設定「開く ▸ 特定文字をチェックする」（仕様 §7.2）からの表示。**開いた文書のウインドウを受け取る**
    /// ＝この経路だけは `NSDocumentController.currentDocument` に頼らない（開いた直後は main ウインドウの
    /// 確定タイミングに依存するため。検出対象を取り違えない）。
    ///
    /// ⚠️ `show()`（＝ユーザーが自分でパネルを開いたとき）と**2点違う**（ユーザー確定 2026-08-27・実機確認後。
    /// このうち1点目は `showForWarning(in:)` も同じ扱いになった＝ステップ286）:
    /// - **必ず検出まで走らせる**＝設定「ツール ▸ チェックパネル」の「パネルを開いたときに自動検出する」の
    ///   ON/OFF に関係しない。**決定7（表示のみ＝待ちストレス回避）は「ユーザーがパネルを開いたとき」の話**で、
    ///   こちらは「開いたファイルに特定文字があった」と分かっている状態＝空のパネルを出しても用をなさない。
    /// - **「選択範囲」ON なら本文を全選択してから検出する**＝チェックボックスを無視するのではなく、
    ///   選択そのものを本文全体にする（パネルの表示と結果が食い違わない）。OFF ならそのまま全文が対象。
    func showForOpenWarning(in documentWindow: NSWindow) {
        window?.makeKeyAndOrderFront(nil)
        if SelectionScope.isOn, let contentView = documentWindow.contentView,
           let textView = Self.findEditor(in: contentView) {
            textView.setSelectedRange(NSRange(location: 0, length: (textView.string as NSString).length))
        }
        startDetection(preferring: documentWindow)
    }

    /// 整形の CheckupWarningChar が**「なし」**だったときの後始末（ステップ287・2026-09-01 ユーザー指示）。
    ///
    /// **パネルが開いているときだけ**、開いた直後と同じ状態へ戻す（＝閉じているなら何もしない。
    /// この経路でパネルを**開くことはない**）。前の検出結果が残ったままだと
    /// 「整形は『なし』と言っているのにパネルには結果が並んでいる」状態になり、読み違えるため。
    ///
    /// 中身は `hide()` と同じ初期化＝結果・ハイライト・コードポイント欄・削除ボタンを消し、
    /// **本文のライブ追従も止めて対象ウインドウを手放す**（結果が空なら追従する意味がない）。
    func resetIfVisible() {
        guard window?.isVisible == true else { return }
        checkNoteBadge.close()   // 出ていれば注記も一緒に畳む（hide() と同じ扱い）
        initializePanel()
    }

    func toggleVisibility() {
        if window?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    var isPanelVisible: Bool { window?.isVisible == true }

    /// 隠す＋初期化（Xojo 版 CancelClose の「閉じずに隠して Initialize」踏襲）。
    private func hide() {
        // 引き出しは自分では閉じない。パネルを隠すだけだと親のいない引き出しが
        // 画面に残るので、ここで一緒に閉じる（2026-08-21）
        libraryDrawer.close()
        checkNoteBadge.close()   // 注記も一緒に畳む（ステップ274）
        window?.orderOut(nil)
        initializePanel()
    }

    // MARK: - ライブラリの引き出し（「…」。2026-08-21。整形パネルと同じ仕掛け）

    @objc private func libraryButtonPressed(_ sender: Any?) {
        toggleLibraryDrawer()
    }

    /// 「…」＝引き出しの開閉。パネルの右横へ開く（重ねるとドロップ先の一覧が隠れるため）。
    /// 配置（上端＝パネル上端・高さ＝中身）は LibraryDrawer。整形パネルと同じ（ステップ329）。
    private func toggleLibraryDrawer() {
        if libraryDrawer.isShown {
            libraryDrawer.close()
            return
        }
        guard let window else { return }
        libraryDrawer.show(from: libraryMenuButton, in: window)
        libraryMenuButton.isActive = true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    // MARK: - UI 構築（ステップ254＝サイドバー＋チェックボックス一覧＋下部バー）

    private func buildUI(in panel: UkigamiPanel) {
        guard let content = panel.contentView else { return }

        // 上段〜下部バーの各部品はすべてこのガイド基準で置く＝サイドバーの開閉は
        // 制約の差し替えだけで済む（整形パネルと同じ構造）。
        let rightPane = NSLayoutGuide()
        content.addLayoutGuide(rightPane)

        // ── サイドバー（左端・全高）＋縦の区切り線＋幅リサイズハンドル
        sidebar.onSelectList = { [weak self] name in
            guard name != CheckupStore.shared.currentSetName else { return }
            self?.clearDetectionResults()
            CheckupStore.shared.applySet(named: name)   // didChange 通知経由で UI が追従する
        }
        sidebar.onNewList = { [weak self] in self?.newList() }
        sidebar.onSave = { [weak self] in self?.saveDraft() }
        sidebar.onSaveAs = { [weak self] in self?.saveAs() }
        sidebar.onRename = { [weak self] in self?.renameList() }
        sidebar.onRevert = { [weak self] in self?.revertDraft() }
        // ライブラリ（引き出し）の配線＝カタログの供給と挿入
        // （倉庫はステップ268 でストックパネルへ・カタログ自体は 2026-08-21 に「…」の引き出しへ）
        library.defaultsProvider = { Self.bundledDefaultsCatalog }
        library.bundledProvider = { Self.bundledLibraryCatalog }
        library.onInsertItem = { [weak self] item in
            self?.insertItems([Self.copyForInsertion(item)], at: nil)
        }
        library.onOpenEditor = { [weak self] in
            self?.openNewItemEditor(insertAt: nil)
        }
        library.reloadCatalog()   // プロバイダ配線後に組み立て直す
        // 引き出しはここで実体化＝hide()／Esc から遅延生成を心配せずに触れる
        _ = libraryDrawer
        // Esc の0段目＝引き出しが開いていればそれだけ閉じる（UkigamiPanel が呼ぶ）。
        // 引き出し側にキーがあるときの Esc は引き出し自身が閉じる（LibraryDrawer）
        panel.onEscapeCloseOverlay = { [weak self] in
            guard let self, self.libraryDrawer.isShown else { return false }
            self.libraryDrawer.close()
            return true
        }
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebar)

        sidebarDivider.boxType = .separator
        sidebarDivider.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebarDivider)

        // 区切り線に重ねる幅リサイズ用のドラッグハンドル（透明・カーソルだけ変わる）
        sidebarResizeHandle.onDragBegan = { [weak self] in
            guard let self else { return }
            self.sidebarDragStartWidth = self.sidebarWidthConstraint.constant
        }
        sidebarResizeHandle.onDrag = { [weak self] delta in
            guard let self else { return }
            self.resizeSidebar(toWidth: self.sidebarDragStartWidth + delta)
        }
        sidebarResizeHandle.onDragEnded = { [weak self] in self?.sidebarResizeEnded() }
        sidebarResizeHandle.translatesAutoresizingMaskIntoConstraints = false

        // ── 上段: [◧][☐ 選択範囲][チェック]（ステップ255 で合成チェックボックスを環境設定へ
        //    移設して [◧][チェック] になっていたところへ、ステップ274 で「選択範囲」を追加）
        sidebarToggleButton.toolTip = String(localized: "Show or Hide the Checklists")
        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(toggleSidebar(_:))
        sidebarToggleButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebarToggleButton)

        selectionCheckbox.target = self
        selectionCheckbox.action = #selector(selectionCheckboxChanged(_:))
        selectionCheckbox.state = SelectionScope.isOn ? .on : .off
        // hugging を固定しないと横の余白をチェックボックスが吸って伸び、チェックボタンが
        // 右に押されて広がらない（整形パネルと同じ理由＝ボタン側を伸ばすため必須）
        selectionCheckbox.setContentHuggingPriority(.required, for: .horizontal)

        updateButton.target = self
        updateButton.action = #selector(updatePressed(_:))
        updateButton.bezelStyle = .rounded
        updateButton.keyEquivalent = "\r"

        detectingSpinner.style = .spinning
        detectingSpinner.controlSize = .small
        detectingSpinner.isDisplayedWhenStopped = false   // 停止中は隠れる

        // ── 中段: [●][チェックリストのポップアップ]
        dirtyButton.target = self
        dirtyButton.action = #selector(dirtyButtonPressed(_:))
        dirtyButton.translatesAutoresizingMaskIntoConstraints = false

        setPopup.target = self
        setPopup.action = #selector(setPopupChanged(_:))
        // 圧縮抵抗を windowSizeStayPut(500) 未満に下げる＝スペース不足時はウィンドウを
        // 広げず自身が縮む（整形パネルのステップ162で実証済み・同じ手当）
        setPopup.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(499),
                                                         for: .horizontal)

        // サイドバー開時の表示専用ラベル（ステップ293・整形ステップ292 と同じ構成）。
        // 太字＝一覧の項目名に埋もれず「現在リストの見出し」として読ませる（整形と同じ理由）。
        // 圧縮抵抗 499＝ポップアップと同じ（windowSizeStayPut 500 の罠）。
        setNameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        setNameLabel.lineBreakMode = .byTruncatingTail
        setNameLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(499),
                                                             for: .horizontal)
        setNameLabel.isHidden = true
        // クリック＝**切替ではなく**サイドバー上の現在リストを表示（たたまれたフォルダは開く）
        setNameLabel.addGestureRecognizer(
            NSClickGestureRecognizer(target: self, action: #selector(setNameLabelClicked)))

        // ── 一覧（全項目＋チェックボックス＋検出結果。複数選択＝並べ替え・削除・複製用）
        outline.headerView = nil
        outline.indentationPerLevel = 12
        outline.style = .plain   // .inset より開示三角の左余白が狭い（2026-07-14 追加調整）
        outline.usesAlternatingRowBackgroundColors = true
        outline.allowsMultipleSelection = true
        outline.autosaveExpandedItems = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(rowClicked(_:))
        outline.doubleAction = #selector(rowDoubleClicked(_:))
        // 受け＝自分内の並べ替え・ライブラリ／ストックパネル（チェック項目タブ）からのコピー挿入
        // （item＝1項目・items＝フォルダの中身）・「チェック項目…」・`.checup9` 等のファイル
        outline.registerForDraggedTypes([Self.itemDragType,
                                         CheckupLibraryView.itemDragType,
                                         CheckupLibraryView.itemsDragType,
                                         CheckupLibraryView.editorDragType,
                                         .fileURL])

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true

        let topSeparator = NSBox()
        topSeparator.boxType = .separator
        let bottomSeparator = NSBox()
        bottomSeparator.boxType = .separator

        codepointLabel.alignment = .center
        codepointLabel.font = NSFont.systemFont(ofSize: 12)

        deleteButton.target = self
        deleteButton.action = #selector(deletePressed(_:))
        deleteButton.bezelStyle = .rounded
        deleteButton.controlSize = .regular
        deleteButton.isEnabled = false
        deleteButton.toolTip = String(localized:
            "Removes detected characters that cannot be selected on their own because they are inside emoji or combining character sequences.")

        // ── 下部バー [＋ − …]
        barLine.boxType = .separator
        addRemoveButton.onAdd = { [weak self] in self?.addItemPressed() }
        addRemoveButton.onRemove = { [weak self] in self?.removeSelectedItems() }
        itemsMoreButton.target = self
        itemsMoreButton.action = #selector(showItemsActionsPopover(_:))

        // 「…」＝ライブラリの引き出し（ポップアップの右。整形パネルと同じ 28×20・同じ位置）
        libraryMenuButton.toolTip = String(localized: "Library")
        libraryMenuButton.target = self
        libraryMenuButton.action = #selector(libraryButtonPressed(_:))

        let views: [NSView] = [selectionCheckbox, updateButton, detectingSpinner,
                               dirtyButton, setPopup, setNameLabel, libraryMenuButton,
                               topSeparator, scroll, bottomSeparator,
                               codepointLabel, deleteButton,
                               barLine, addRemoveButton, itemsMoreButton]
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        content.addSubview(sidebarResizeHandle)

        // ポップアップの左端＝未保存バッジの有無で差し替える（refreshListControls で切替）。
        // 間隔 6pt は整形ステップ187/237 と同値。
        setPopupLeadingToBadge = setPopup.leadingAnchor.constraint(
            equalTo: dirtyButton.trailingAnchor, constant: 6)
        setPopupLeadingToPane = setPopup.leadingAnchor.constraint(
            equalTo: rightPane.leadingAnchor, constant: 12)

        // 開閉で差し替える制約（applySidebarState でどちらか一方を有効化）
        rightPaneLeadingOpen = rightPane.leadingAnchor.constraint(
            equalTo: sidebarDivider.trailingAnchor)
        rightPaneLeadingClosed = rightPane.leadingAnchor.constraint(
            equalTo: content.leadingAnchor)
        sidebarWidthConstraint = sidebar.widthAnchor.constraint(equalToConstant: storedSidebarWidth)

        NSLayoutConstraint.activate([
            rightPane.topAnchor.constraint(equalTo: content.topAnchor),
            rightPane.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            rightPane.trailingAnchor.constraint(equalTo: content.trailingAnchor),

            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebarWidthConstraint,

            sidebarDivider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            sidebarDivider.topAnchor.constraint(equalTo: content.topAnchor),
            sidebarDivider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebarDivider.widthAnchor.constraint(equalToConstant: 1),

            sidebarResizeHandle.centerXAnchor.constraint(equalTo: sidebarDivider.centerXAnchor),
            sidebarResizeHandle.widthAnchor.constraint(equalToConstant: 7),
            sidebarResizeHandle.topAnchor.constraint(equalTo: content.topAnchor),
            sidebarResizeHandle.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            // サイドバートグル＝上段の左端（整形と同じ位置＝ステップ187 のユーザー確定を踏襲）
            // ※ **上段の縦位置の基準はこのトグル**（ステップ255）。それまで基準にしていた
            //   合成チェックボックスを撤去したため。`top+10` は整形パネルのトグルと同じ実測値で、
            //   HoverIconButton は alignmentRect＝frame なのでこの定数がそのまま実位置になる。
            //   ⚠️ 代わりにチェックボタンを基準（`top+12`）にすると**上段全体が 2pt 下がる**
            //   ＝角丸ボタンは frame が alignmentRect より上下に大きいため（オフスクリーン実測）。
            sidebarToggleButton.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            sidebarToggleButton.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor,
                                                         constant: 10),
            sidebarToggleButton.widthAnchor.constraint(equalToConstant: 22),
            sidebarToggleButton.heightAnchor.constraint(equalToConstant: 20),

            // サイドバーヘッダのタイトルを右ペイン上段と横一直線に揃える
            // ＝ヘッダの高さはこの制約で決まる（整形と同じ流儀）
            sidebar.headerButtonCenterY.constraint(equalTo: sidebarToggleButton.centerYAnchor),

            // 「選択範囲」＝トグルの右（間隔 8pt＝整形パネルと同値。ステップ274）。
            // ⚠️ **縦位置の基準はトグルのまま**＝既存の上段・中段を 1pt も動かさないため
            //   （整形パネルはチェックボックス基準の `top+12`。両パネルの上段は元から
            //   1pt ずれており、ここで揃えると中段まで動くので触らない）。
            selectionCheckbox.centerYAnchor.constraint(equalTo: sidebarToggleButton.centerYAnchor),
            selectionCheckbox.leadingAnchor.constraint(equalTo: sidebarToggleButton.trailingAnchor,
                                                       constant: 8),

            // チェックボタンはウィンドウ幅に追随（「選択範囲」からペーン右端まで）
            updateButton.centerYAnchor.constraint(equalTo: sidebarToggleButton.centerYAnchor),
            updateButton.leadingAnchor.constraint(equalTo: selectionCheckbox.trailingAnchor,
                                                  constant: 8),
            updateButton.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor,
                                                   constant: -12),

            // 中段＝[●][ポップアップ][…]。8pt はトグル基準に張り替えた際の実測値
            // ＝チェックボックス基準（10pt）だったときと**同じ位置**になる（ステップ255）。
            setPopup.topAnchor.constraint(equalTo: sidebarToggleButton.bottomAnchor, constant: 8),
            // 右端は「…」の左まで（間隔6pt＝整形と同値）
            setPopup.trailingAnchor.constraint(equalTo: libraryMenuButton.leadingAnchor,
                                               constant: -6),

            // 「…」＝ペーン右端（28×20＝下部バーの「…」・整形と同寸）
            libraryMenuButton.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor,
                                                        constant: -12),
            libraryMenuButton.centerYAnchor.constraint(equalTo: setPopup.centerYAnchor),
            libraryMenuButton.widthAnchor.constraint(equalToConstant: 28),
            libraryMenuButton.heightAnchor.constraint(equalToConstant: 20),
            // 左端は setPopupLeadingToBadge / …ToPane で差し替える（下で初期状態を有効化）

            // 表示専用ラベル（ステップ293）＝ポップアップと同じ枠に重ねる。左端はポップアップに
            // 追従＝未保存バッジの出入りでも同じように動く（整形と同じ3本）。
            setNameLabel.leadingAnchor.constraint(equalTo: setPopup.leadingAnchor),
            setNameLabel.trailingAnchor.constraint(lessThanOrEqualTo: setPopup.trailingAnchor),
            setNameLabel.centerYAnchor.constraint(equalTo: setPopup.centerYAnchor),

            dirtyButton.centerYAnchor.constraint(equalTo: setPopup.centerYAnchor),
            dirtyButton.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 12),

            topSeparator.topAnchor.constraint(equalTo: setPopup.bottomAnchor, constant: 10),
            topSeparator.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            topSeparator.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            scroll.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),

            bottomSeparator.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            // 検出中スピナー＝コード表示ラベルと同じ行の右端（停止中は隠れる）
            detectingSpinner.centerYAnchor.constraint(equalTo: codepointLabel.centerYAnchor),
            detectingSpinner.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor,
                                                       constant: -12),

            // 12 はピクセル実測による（ステップ164 追記＝上下の空きを均等化する値）
            codepointLabel.topAnchor.constraint(equalTo: bottomSeparator.bottomAnchor,
                                                constant: 12),
            codepointLabel.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor,
                                                    constant: 12),
            codepointLabel.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor,
                                                     constant: -12),

            deleteButton.topAnchor.constraint(equalTo: codepointLabel.bottomAnchor, constant: 8),
            deleteButton.centerXAnchor.constraint(equalTo: rightPane.centerXAnchor),
            deleteButton.leadingAnchor.constraint(greaterThanOrEqualTo: rightPane.leadingAnchor,
                                                  constant: 12),

            // 下部バー（28pt）＝[＋ − …]。線の高さ bottom-28 はサイドバーの barLine と同値
            // ＝左右で一直線に揃う（整形と同じ）。
            barLine.topAnchor.constraint(equalTo: deleteButton.bottomAnchor, constant: 10),
            barLine.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            barLine.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            rightPane.bottomAnchor.constraint(equalTo: barLine.bottomAnchor, constant: 28),
            addRemoveButton.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor,
                                                     constant: 10),
            addRemoveButton.centerYAnchor.constraint(equalTo: barLine.bottomAnchor, constant: 14),
            itemsMoreButton.leadingAnchor.constraint(equalTo: addRemoveButton.trailingAnchor,
                                                     constant: 8),
            itemsMoreButton.centerYAnchor.constraint(equalTo: addRemoveButton.centerYAnchor),
            itemsMoreButton.widthAnchor.constraint(equalToConstant: 28),
            itemsMoreButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        // ポップアップ左端の初期状態＝未保存バッジなし（ペーン左端から）
        setPopupLeadingToPane.isActive = true

        applySidebarState(isSidebarVisible)
        refreshListControls()
        // 起動時からサイドバーが開いている場合の初期表示（refresh は store 変更と
        // トグル操作でしか走らないため、ここで一度組み立てておく＝ui-snapshot で発見）
        if isSidebarVisible {
            sidebar.refresh(currentListName: CheckupStore.shared.currentSetName,
                            revealCurrentList: true)
        }
    }

    // MARK: - サイドバーの開閉（整形パネルと同じ流儀）

    private var isSidebarVisible: Bool {
        get { UserDefaults.standard.bool(forKey: DefaultsKey.sidebarVisible) }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.sidebarVisible) }
    }

    private var storedSidebarWidth: CGFloat {
        let stored = CGFloat(UserDefaults.standard.double(forKey: DefaultsKey.sidebarWidth))
        return stored >= CheckupSidebar.minWidth ? stored : CheckupSidebar.defaultWidth
    }

    @objc private func toggleSidebar(_ sender: Any?) {
        let visible = !isSidebarVisible
        isSidebarVisible = visible
        applySidebarState(visible)
        adjustWindowFrame(forSidebarVisible: visible)
        if visible {
            sidebar.refresh(currentListName: CheckupStore.shared.currentSetName,
                            revealCurrentList: true)
        }
    }

    /// サイドバーの開閉をレイアウトへ反映する。**現在リスト名は開閉に関わらず常に見える**／
    /// 変わるのは「切替できるかどうか」だけ＝開時は表示専用ラベル・閉時はポップアップ
    /// （ステップ293＝整形ステップ292 と同じ。切替口は常にちょうど1つ）。
    private func applySidebarState(_ visible: Bool) {
        sidebar.isHidden = !visible
        sidebarDivider.isHidden = !visible
        sidebarResizeHandle.isHidden = !visible
        // 中段の差し替え。ポップアップは**外さずに隠す**（中段の高さを保つ＝setNameLabel の宣言）
        setPopup.isHidden = visible
        setNameLabel.isHidden = !visible
        rightPaneLeadingOpen.isActive = false
        rightPaneLeadingClosed.isActive = false
        (visible ? rightPaneLeadingOpen : rightPaneLeadingClosed).isActive = true
        let sidebarSpan = sidebarWidthConstraint.constant + 1
        window?.contentMinSize = NSSize(width: 280 + (visible ? sidebarSpan : 0), height: 360)
    }

    /// 開閉時はウィンドウ幅ごと増減させる（右ペインのレイアウトを保つ。整形と同じ）。
    private func adjustWindowFrame(forSidebarVisible visible: Bool) {
        guard let window else { return }
        let delta = sidebarWidthConstraint.constant + 1
        var frame = window.frame
        if visible {
            frame.origin.x -= delta
            frame.size.width += delta
            if let screen = window.screen?.visibleFrame, frame.minX < screen.minX {
                frame.origin.x = screen.minX
            }
        } else {
            frame.origin.x += delta
            frame.size.width -= delta
        }
        window.setFrame(frame, display: true)
    }

    /// ドラッグ中の幅更新。ウィンドウ幅は変えず右ペイン側が伸縮する。
    /// 右ペインの最小幅 280 を割らない範囲にクランプする。
    private func resizeSidebar(toWidth proposed: CGFloat) {
        guard let content = window?.contentView else { return }
        let maxWidth = max(CheckupSidebar.minWidth, content.bounds.width - 1 - 280)
        sidebarWidthConstraint.constant = min(max(proposed, CheckupSidebar.minWidth), maxWidth)
    }

    private func sidebarResizeEnded() {
        UserDefaults.standard.set(Double(sidebarWidthConstraint.constant),
                                  forKey: DefaultsKey.sidebarWidth)
        applySidebarState(isSidebarVisible)   // contentMinSize を新しい幅で更新
    }

    // MARK: ウィンドウグループからの記録・再現（ステップ254 で整形と同様に有効化）

    /// ウィンドウグループが記録する開閉状態。
    var isSidebarOpen: Bool { isSidebarVisible }

    /// ウィンドウグループの再現用。**ウィンドウ幅は変えない**＝グループのフレームは開閉状態
    /// 込みの幅を記録しているので、ここで足し引きすると二重になる（toggleSidebar との違い）。
    func setSidebarOpen(_ visible: Bool) {
        guard isSidebarVisible != visible else { return }
        isSidebarVisible = visible
        applySidebarState(visible)
        if visible {
            sidebar.refresh(currentListName: CheckupStore.shared.currentSetName,
                            revealCurrentList: true)
        }
    }

    // MARK: - 初期化（Xojo 版 Initialize 相当）

    private func initializePanel() {
        // チェックパネル由来のハイライトを解除（閉じる・対象ウインドウが閉じたとき）。
        FindPanelController.shared.clearExternalHighlights()
        stopObservingTextStorage()
        targetWindow = nil
        for node in nodes {
            node.matches = []
            node.hasResult = false
        }
        resetCodepointDisplay()
        deleteButton.isEnabled = false
        outline.reloadData()
    }

    private func resetCodepointDisplay() {
        codepointLabel.attributedStringValue = NSAttributedString(
            string: String(localized: "Codepoints in Selection"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: Self.centeredParagraphStyle,
            ])
    }

    private static let centeredParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byCharWrapping
        return style
    }()

    // MARK: - Store との同期（ノードは ID で対応づけ＝並べ替え・削除に強い）

    /// 一覧に出す項目＝**現在チェックリストの全項目**（ドラフト優先。ON/OFF はチェックボックス）。
    private var currentItems: [CheckupItem] {
        CheckupStore.shared.currentSet?.displayItems ?? []
    }

    /// ノードは ID で使い回しつつ、**項目の正規表現が検出時と変わっていたら結果を捨てる**
    /// （項目シートでの編集に追従する陳腐化対策）。**OFF の項目の結果も捨てる**
    /// ＝「ON/OFF はその項目の検出結果をクリア」（ステップ193 以前の §1.4 の挙動を復元）。
    private func rebuildNodes() {
        let existing = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        nodes = currentItems.map { item in
            let node = existing[item.id] ?? ItemNode(id: item.id)
            if node.hasResult, node.ranRegex != item.regex || !item.isEnabled {
                node.matches = []
                node.hasResult = false
                node.ranRegex = nil
            }
            return node
        }
    }

    private func refreshFromStore() {
        refreshListControls()
        // サイドバー・整形発のチェックリスト切替＝パネル側の検出結果も破棄する
        // （パネル内の切替経路は従来どおり切替前に clearDetectionResults 済み＝二重でも無害）
        if lastKnownSetName != CheckupStore.shared.currentSetName {
            lastKnownSetName = CheckupStore.shared.currentSetName
            clearDetectionResults()
        }
        let selectedIDs = selectedItemNodes().map(\.id)
        rebuildNodes()
        outline.reloadData()
        if !selectedIDs.isEmpty {
            var indexes = IndexSet()
            for id in selectedIDs {
                if let node = nodes.first(where: { $0.id == id }) {
                    let row = outline.row(forItem: node)
                    if row >= 0 { indexes.insert(row) }
                }
            }
            outline.selectRowIndexes(indexes, byExtendingSelection: false)
        }
        if !sidebar.isHidden {
            sidebar.refresh(currentListName: CheckupStore.shared.currentSetName)
        }
        updateItemButtonsEnabled()
    }

    private func storeItem(for id: UUID) -> CheckupItem? {
        currentItems.first { $0.id == id }
    }

    /// 選択行の属する項目ノード（子行なら親を返す）。
    private func selectedItemNode() -> ItemNode? {
        let row = outline.selectedRow
        guard row >= 0 else { return nil }
        if let item = outline.item(atRow: row) as? ItemNode { return item }
        if let match = outline.item(atRow: row) as? MatchNode {
            return outline.parent(forItem: match) as? ItemNode
        }
        return nil
    }

    /// 選択中の項目ノード（親行のみ。複数選択＝削除・複製・並べ替え用）。
    private func selectedItemNodes() -> [ItemNode] {
        outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? ItemNode }
    }

    // MARK: - 検出（Xojo 版 CheckupStart 相当）

    @objc private func updatePressed(_ sender: Any?) {
        startDetection()
    }

    /// 「選択範囲」の切り替え（ステップ274）。共有スイッチへ書く＝整形パネル側の
    /// チェックボックスも通知で追随する。**すでに出ている検出結果は消さない**
    /// ＝結果は「チェックを押した時点のもの」で、次の「チェック」から新しい範囲が効く。
    @objc private func selectionCheckboxChanged(_ sender: NSButton) {
        SelectionScope.isOn = (sender.state == .on)
    }

    /// 検出を開始する。パネル表示は即時のまま、検出中は更新ボタン無効＋スピナー表示
    /// （「正体不明の待ち」を作らない。仕様 §5）。
    /// - Parameter editorWindow: 対象にしたい文書ウインドウ（省略＝最前面の文書）。
    ///   設定「開く ▸ 特定文字をチェックする」からの検出だけが渡す（仕様 §7.2）＝開いた直後は
    ///   `NSDocumentController.currentDocument` の確定タイミングに依存するため、開いた本人が指名する。
    func startDetection(preferring editorWindow: NSWindow? = nil) {
        guard !isDetecting else { return }

        // 押した時点で前回の注記は消える（整形パネル runFormatting と同じ流儀。ステップ274）
        checkNoteBadge.close()

        // 結果を初期化
        stopObservingTextStorage()
        for node in nodes {
            node.matches = []
            node.hasResult = false
        }
        outline.reloadData()
        resetCodepointDisplay()
        deleteButton.isEnabled = false

        // 対象＝指名があればそのウインドウ、無ければ最前面のドキュメントウインドウ（Xojo 版 App.w 相当）
        guard let docWindow = editorWindow
                ?? UkigamiNSDocument.frontmostForPanels?
                    .windowControllers.first?.window,
              let contentView = docWindow.contentView,
              let textView = Self.findEditor(in: contentView) else {
            targetWindow = nil
            return
        }
        targetWindow = docWindow

        isDetecting = true
        updateButton.isEnabled = false
        detectingSpinner.startAnimation(nil)

        // 表示を先に反映してから検出する（同期実行だとスピナーが描画されないため 1 サイクル譲る）
        DispatchQueue.main.async { [weak self] in
            self?.performDetection(textView: textView)
        }
    }

    /// エラーで検出できなかった項目の結果を消す（ステップ340）＝前回の検出結果を残さない
    /// （パターンを書き間違えた／複雑すぎて最後まで走査できなかったのに、古い件数が出たままだった）。
    private func clearResult(of node: ItemNode) {
        node.matches = []
        node.hasResult = false
        node.ranRegex = nil
    }

    private func performDetection(textView: UkigamiNSTextView) {
        defer {
            isDetecting = false
            updateButton.isEnabled = true
            detectingSpinner.stopAnimation(nil)
        }

        // 「選択範囲」ON＝選択だけを検出の対象にする（ステップ274。整形パネルの実行と同じ規則
        // ＝**押した時点の選択**。結果行をクリックして選択が動いた後に押せば、その1件が対象に
        // なる＝ユーザー確定 2026-08-25）。
        let useSelection = selectionCheckbox.state == .on
        var text = textView.string
        // 選択範囲は**下ごしらえの前に**控える（下ごしらえで文字数が変わると位置がずれるため）
        var selectedRange = textView.selectedRange()
        guard !text.isEmpty, !(useSelection && selectedRange.length == 0) else {
            // 「選択範囲 ON でキャレットだけ」と「空の文書を全文でチェック」の両方がここへ来る。
            // 無音だと「押したのに何も起きない」としか読めないので理由を出す
            // ＝整形パネルの実行と同じ文言・同じ出し方（ステップ201／274）。
            outline.reloadData()
            showCheckNote(String(localized: "No characters in\nthe target range."))
            return
        }

        // チェック前の下ごしらえ（原典 ConpositeALL＝合成）＝**合成の1つだけ**。
        // 設定は環境設定「ツール ▸ チェックパネル」の
        // 「チェック時に結合文字列をできるだけ合成する」（既定 ON）。
        // ⚠️ ステップ255 で足した**解決系2つ（CJK部首補助／康煕部首・縦組用約物）は
        //   ステップ275（2026-08-25）で設定・処理とも廃止**（ユーザー指示）＝チェックが本文を
        //   書き換える範囲を狭めた。副作用として、既定項目「CJK部首補助／康煕部首」が
        //   **実際にヒットするようになった**（255 で「事実上ヒットしなくなる」と記録した状態の解消）。
        //   解決したいときは整形項目「漢字　CJK部首補助／康煕部首を解決」「約物　縦組用約物を解決」
        //   を使う（`FormattingEngine` の実装は整形側が使い続けるので残っている）。
        // ⚠️ **「選択範囲」ON でも下ごしらえは本文全体に効く**（ユーザー確定 2026-08-25・
        //   ステップ274）＝検出する範囲だけを絞る。そのぶん選択範囲の位置が動き得るので、
        //   下ごしらえのあとで選択を写し直す（下の useSelection 分岐）。
        var prepared = text
        if UkigamiSettings.checkupCompositeOnUpdate {
            // 互換漢字保護つき NFC＝整形パネルと同じ safeNFC
            // （「できるだけ」＝互換漢字などは合成しない、の意）
            prepared = FormattingEngine.safeNFC(prepared)
        }
        // `!=` は正準等価＝合成だけの変化を見逃す（FormattingEngine.literallyEqual 参照）
        if !FormattingEngine.literallyEqual(prepared, text) {
            let fullRange = NSRange(location: 0, length: (text as NSString).length)
            if textView.shouldChangeText(in: fullRange, replacementString: prepared) {
                // 検索「すべて置換」・整形「実行」と同じく、見えていた内容が同じ画面位置に
                // 来るよう手当てする（ViewportAnchor 共用）。キャレットも先頭へ飛ばさず追従。
                let anchor = textView.viewportAnchor()
                let previousSelection = selectedRange
                let map = TextLocationMapper.make(range: fullRange,
                                                  oldTarget: text, newTarget: prepared)
                textView.textStorage?.replaceCharacters(in: fullRange, with: prepared)
                textView.didChangeText()
                textView.breakUndoCoalescing()
                // この編集の Undo/Redo でも表示位置を維持する印（整形パネルと同じ）
                textView.markUndoGroupAsViewportPreserving()
                let docLength = (textView.string as NSString).length
                if useSelection {
                    // 選択範囲モードでは**選択を潰さない**（ステップ274）。潰すと、これから
                    // 検出する範囲そのものが消えてしまう。下ごしらえで長さが変わり得るので
                    // 両端を写して選び直す（整形パネル applyResult の選択し直しと同じ狙い）。
                    let start = min(max(0, map(previousSelection.location)), docLength)
                    let end = min(max(start, map(previousSelection.upperBound)), docLength)
                    selectedRange = NSRange(location: start, length: end - start)
                    textView.setSelectedRange(selectedRange)
                } else {
                    // 全文モード＝キャレットは先頭へ飛ばさず元位置へ追従させる（従来どおり）
                    let caret = min(max(0, map(previousSelection.location)), docLength)
                    textView.setSelectedRange(NSRange(location: caret, length: 0))
                }
                textView.restoreViewport(anchor, mappedBy: map)
                text = prepared
            }
        }

        // 走査する範囲を決める（ステップ274）。「選択範囲」ON＝選択だけ・OFF＝本文全体。
        // ⚠️ 選択範囲モードは**部分文字列に対する正規表現**＝`^ $ \b` や後読みは選択の端を
        //   文頭・文末とみなす（整形パネルの選択範囲実行と同じ性質）。
        let nsText = text as NSString
        let wholeRange = NSRange(location: 0, length: nsText.length)
        let targetRange = useSelection ? NSIntersectionRange(selectedRange, wholeRange) : wholeRange
        guard targetRange.length > 0 else {
            outline.reloadData()
            showCheckNote(String(localized: "No characters in\nthe target range."))
            return
        }
        // 全文モードでは部分文字列を作らない（本文長ぶんの複製を1回省く）
        let targetText = useSelection ? nsText.substring(with: targetRange) : text

        // ON の項目ごとに全走査（nodes は現在リストと同順＝rebuildNodes で同期済み）。
        // 走査対象は**ここで1つだけ**作って全項目で使い回す（ステップ186）。
        let subject = CheckupEngine.Subject(targetText)
        var errors: [String] = []
        let nodeByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        for item in currentItems where item.isEnabled {
            guard let node = nodeByID[item.id] else { continue }
            do {
                node.matches = try CheckupEngine.matches(in: subject, item: item)
                    .map(MatchNode.init)
                // 選択範囲モードの位置は**部分文字列の中の位置**＝本文の位置へ戻す（ステップ274）。
                // これで結果行のクリック・削除・ライブ追従は従来どおり動く（すべて本文基準）。
                if targetRange.location > 0 {
                    for match in node.matches { match.range.location += targetRange.location }
                }
                node.hasResult = true
                node.ranRegex = item.regex
            } catch let error as PCRE2Regex.RegexError {
                errors.append(item.localizedName + ": " + error.message)
                clearResult(of: node)
            } catch {
                errors.append(item.localizedName + ": " + error.localizedDescription)
                clearResult(of: node)
            }
        }
        outline.reloadData()
        // ヒットした項目を自動展開。ただし **上限件数を超えたら畳んだまま**＝多量検知でスクロールが
        // 大変になるのを避ける（件数は親行に出るのでヒットの有無は畳んでいても分かる）。
        // 上限は環境設定「ツール ▸ チェックパネル」（既定 5・0＝展開しない。ステップ199 で 2件固定
        // → ステップ325 で設定化）。超えた項目を明示的に collapse するのは、AppKit が展開状態を
        // 項目ごとに保持するため＝前回の検出や手動展開で開いたままだと、畳む指定が効かなくなるから。
        let autoExpandMax = UkigamiSettings.checkupAutoExpandMaxMatches
        for node in nodes where !node.matches.isEmpty {
            if node.matches.count <= autoExpandMax {
                outline.expandItem(node)
            } else {
                outline.collapseItem(node)
            }
        }
        // 以後、本文編集に結果を追従させる
        startObservingTextStorage(textView.textStorage)
        // 選択中の項目があればハイライトを貼り直す
        highlight(selectedItemNode())

        if !errors.isEmpty, let window {
            // パネルのシートで出す＝表示中に他のパネルが一斉に消えない（2026-07-19）
            UkigamiAlert.beginSheet(on: window, title: String(localized: "Pattern error"),
                                    message: errors.joined(separator: "\n"),
                                    buttons: [String(localized: "OK")]) { _ in }
        }
    }

    /// チェックできなかった理由をチェックボタンの**右**へ赤いバッジで出す
    /// （ステップ274→285→285 追記2→353。整形パネルの `showRunNote` と同じ部品・同じ流儀）。
    /// 閉じ方は「どこかをクリック」＋「3秒で自動フェード」の2つ（追記1）。
    /// 右は中段 ⊞ の引き出し（ライブラリ・パネルの右横）と同じ場所＝285 追記2 で「下敷きになる」
    /// として一度左へ移したが、ステップ353 で右へ戻した。現在はバッジが引き出しの**上**に出る（実機確認）。
    private func showCheckNote(_ text: String) {
        checkNoteBadge.close()
        guard window?.isVisible == true else { return }   // 隠れている間は出さない（防御）
        checkNoteBadge.show(message: text, edge: .trailing, color: badgePopoverWarningColor,
                            relativeTo: updateButton, autoCloseAfter: 3, dismissOnMouseMove: 8)
    }

    /// 対象ウインドウのエディタ（結果選択・削除用。無効なら nil）。
    private func targetTextView() -> UkigamiNSTextView? {
        guard let targetWindow, let contentView = targetWindow.contentView else { return nil }
        return Self.findEditor(in: contentView)
    }

    private static func findEditor(in view: NSView) -> UkigamiNSTextView? {
        if let editor = view as? UkigamiNSTextView { return editor }
        for subview in view.subviews {
            if let editor = findEditor(in: subview) { return editor }
        }
        return nil
    }

    // MARK: - 検出結果のライブ追従（ステップ111）

    private func startObservingTextStorage(_ storage: NSTextStorage?) {
        stopObservingTextStorage()
        guard let storage else { return }
        // queue: nil＝投稿スレッド（メイン）で同期受信。didProcessEditing の最中は
        // レイアウトを誘発しないよう、データだけ更新して UI は次サイクルへ回す。
        textStorageObserver = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.textStorageDidEdit(note) }
        }
    }

    private func stopObservingTextStorage() {
        if let textStorageObserver {
            NotificationCenter.default.removeObserver(textStorageObserver)
        }
        textStorageObserver = nil
        pendingLiveReload = false
    }

    /// 本文が編集された: 編集位置より後ろのマッチをシフト・編集と重なったマッチは削除。
    /// 「直した文字は一覧から消える」＝先頭から順に修正できる（末尾から遡る必要なし）。
    /// 消える方向にしか壊れない（消えすぎたら「チェック」し直せば戻る）。
    private func textStorageDidEdit(_ note: Notification) {
        guard let storage = note.object as? NSTextStorage,
              storage.editedMask.contains(.editedCharacters) else { return }
        let edited = storage.editedRange
        let delta = storage.changeInLength
        // 編集前の座標系での置換範囲（編集後 editedRange から逆算）
        let oldRange = NSRange(location: edited.location, length: edited.length - delta)

        var changed = false
        for node in nodes {
            let before = node.matches.count
            node.matches.removeAll { match in
                if NSMaxRange(match.range) <= oldRange.location { return false }   // 編集より前＝不変
                if match.range.location >= NSMaxRange(oldRange) {                  // 後ろ＝シフト
                    match.range.location += delta
                    return false
                }
                return true                                                        // 重なり＝直された
            }
            if node.matches.count != before { changed = true }
        }
        // シフトだけでもオフセット列の表示が古くなるため、本文が変わったら常に再表示
        if delta != 0 { changed = true }
        guard changed, !pendingLiveReload else { return }
        pendingLiveReload = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLiveReload = false
            self.reloadAfterLiveEdit()
        }
    }

    /// ライブ追従後の再表示。選択はノードの同一性で復元し、副作用
    /// （前面化・選択・スクロール・ポヨン）は起こさない（タイピング中の暴発防止）。
    /// エディタのハイライトは、ハイライト中の項目の最新範囲で貼り直す（黄地＋薄暗がりの穴。
    /// 編集しても強調を消さない＝2026-10-14 ユーザー要望）。選択していたマッチが直されて
    /// 選択が外れても、項目のハイライトは残る（highlightedNode で覚えている）。
    private func reloadAfterLiveEdit() {
        let selected: AnyObject? = outline.selectedRow >= 0
            ? outline.item(atRow: outline.selectedRow) as AnyObject? : nil
        isRestoringSelection = true
        outline.reloadData()
        if let selected {
            let row = outline.row(forItem: selected)
            if row >= 0 {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                // 選択していたマッチが「直されて」消えた
                outline.deselectAll(nil)
                resetCodepointDisplay()
                deleteButton.isEnabled = false
            }
        }
        isRestoringSelection = false
        if let node = highlightedNode, let textView = targetTextView() {
            FindPanelController.shared.refreshExternalHighlights(node.matches.map(\.range),
                                                                 in: textView)
        }
    }

    // MARK: - エディタのハイライト（検索パネルの「すべてハイライト」を借りる。2026-07-11 流儀）

    /// 項目のマッチ全部をハイライト（current 指定で「次へ」と同じ強調＋選択＋スクロール）。
    /// マッチが無ければチェックパネル由来のハイライトだけを解除する（検索パネルのものは残す）。
    private func highlight(_ node: ItemNode?, current: NSRange? = nil) {
        highlightedNode = nil
        guard let node, !node.matches.isEmpty, let textView = targetTextView() else {
            FindPanelController.shared.clearExternalHighlights()
            return
        }
        // ライブ追従で範囲は常に本文内のはずだが、防御として境界チェックは残す
        let length = (textView.string as NSString).length
        let ranges = node.matches.map(\.range).filter { NSMaxRange($0) <= length }
        guard !ranges.isEmpty else {
            FindPanelController.shared.clearExternalHighlights()
            return
        }
        FindPanelController.shared.showMatchesFromExternal(ranges, current: current, in: textView)
        highlightedNode = node
    }

    // MARK: - 選択内コードポイント表示（原典 §2.6 ShowCodepointInSelection）

    /// 対象ウインドウの選択文字列のコードポイントを表示し、当該検出のコードポイントを赤字にする。
    /// 削除ボタンの可否（削除許可項目か・選択内に該当があるか）もここで決める。
    private func showCodepointsInSelection(for match: MatchNode) {
        guard let textView = targetTextView() else { return }
        let nsText = textView.string as NSString
        let selection = textView.selectedRange()
        guard selection.length > 0, NSMaxRange(selection) <= nsText.length else {
            codepointLabel.attributedStringValue = NSAttributedString(string: "")
            deleteButton.isEnabled = false
            return
        }
        let selText = nsText.substring(with: selection)
        let matchScalars = Set(match.matchText.unicodeScalars.map(\.value))

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: Self.centeredParagraphStyle,
        ]
        var redAttributes = baseAttributes
        redAttributes[.foregroundColor] = NSColor.systemRed

        let display = NSMutableAttributedString()
        var found = false
        for (index, scalar) in selText.unicodeScalars.enumerated() {
            if index > 0 {
                display.append(NSAttributedString(string: " ", attributes: baseAttributes))
            }
            let hex = String(format: "%04X", scalar.value)
            let isTarget = matchScalars.contains(scalar.value)
            if isTarget { found = true }
            display.append(NSAttributedString(string: hex,
                                              attributes: isTarget ? redAttributes : baseAttributes))
        }
        codepointLabel.attributedStringValue = display
        // ボタンは「検出文字を単独で選択できない」マッチ専用（2026-07-28 ユーザー指定）。
        // NSTextView の選択スナップは composedCharacterSequence 境界＝マッチ範囲をクラスタ境界へ
        // 拡張して範囲が変わるなら単独選択不能（絵文字内の VS16/ZWJ・漢字＋異体字セレクタ等）。
        // 変わらないなら普通に選択して delete で消せるので無効のまま。
        // チェック項目による制限は無い（原典 §4.3 の4項目除外＝allowsDeletion はステップ347 で撤去。
        // 「単独で選択できない文字専用」がユーザーの意図）。
        let selectableAlone = NSMaxRange(match.range) <= nsText.length
            && nsText.rangeOfComposedCharacterSequences(for: match.range) == match.range
        deleteButton.isEnabled = found && !selectableAlone
    }

    // MARK: - 削除ボタン（原典 §4.3）

    @objc private func deletePressed(_ sender: Any?) {
        guard let textView = targetTextView() else { NSSound.beep(); return }
        let row = outline.selectedRow
        guard row >= 0, let match = outline.item(atRow: row) as? MatchNode else {
            NSSound.beep()
            return
        }

        let nsText = textView.string as NSString
        let selection = textView.selectedRange()
        guard selection.length > 0, NSMaxRange(selection) <= nsText.length else {
            NSSound.beep()
            return
        }
        // .literal 必須: 既定の検索は正準等価・合成文字列単位の照合のため、絵文字クラスタ内部の
        // ZWJ や異体字セレクタにマッチしない（選択は書記素境界へスナップされるので、選択内テキスト
        // はクラスタ全体になっている）。UTF-16 コード単位の完全一致で「検出文字」を探す。
        var targets: [NSRange] = []
        var searchRange = selection
        while searchRange.length > 0 {
            let found = nsText.range(of: match.matchText, options: .literal, range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            targets.append(found)
            let next = NSMaxRange(found)
            searchRange = NSRange(location: next, length: NSMaxRange(selection) - next)
        }
        guard !targets.isEmpty else { NSSound.beep(); return }

        // 選択範囲を丸ごと置き換えず、検出文字だけを1つずつ消す（後ろから＝前の位置がずれない）。
        // 丸ごと置き換えると、ライブ追従が書記素内に残る他の検出文字まで「直された」扱いで
        // 一覧・強調から落としてしまう（ステップ324 追記・ユーザー報告 2026-10-14）。
        // 各 replaceCharacters は beginEditing で束ねない＝編集ごとに didProcessEditing が出て、
        // ライブ追従の編集範囲が消した文字そのものになる。Undo は複数範囲の1操作として登録。
        let removedLength = targets.reduce(0) { $0 + $1.length }
        if textView.shouldChangeText(inRanges: targets.map { NSValue(range: $0) },
                                     replacementStrings: targets.map { _ in "" }) {
            for range in targets.reversed() {
                textView.textStorage?.replaceCharacters(in: range, with: "")
            }
            textView.didChangeText()
            textView.breakUndoCoalescing()
            textView.setSelectedRange(NSRange(location: selection.location,
                                              length: selection.length - removedLength))
        }
        showCodepointsInSelection(for: match)
    }

    // MARK: - 上段・中段のアクション

    /// 行のシングルクリック（action。selectionDidChange と違い、選択済みの行の再クリックでも
    /// 毎回飛んでくる）。既に選択されている結果行をもう一度クリックしたときも「次へ」と同じ
    /// 見せ方をやり直す＝再ポヨン（ユーザー要望 2026-07-19）。
    @objc private func rowClicked(_ sender: Any?) {
        let changedByThisClick = clickChangedSelection
        clickChangedSelection = false
        // いまのクリックで選択が変わった＝selectionDidChange が演出済み（二重ポヨンさせない）
        guard !changedByThisClick else { return }
        let row = outline.clickedRow
        guard row >= 0,
              outline.selectedRowIndexes == IndexSet(integer: row),
              let match = outline.item(atRow: row) as? MatchNode,
              let parent = outline.parent(forItem: match) as? ItemNode,
              let textView = targetTextView() else { return }
        let length = (textView.string as NSString).length
        guard NSMaxRange(match.range) <= length else { return }
        highlight(parent, current: match.range)
        showCodepointsInSelection(for: match)
    }

    /// ダブルクリック＝項目シート（既定項目は閲覧のみ。ステップ254 でパネル内完結に復帰）。
    @objc private func rowDoubleClicked(_ sender: Any?) {
        let row = outline.clickedRow
        guard row >= 0, let node = outline.item(atRow: row) as? ItemNode else { return }
        openItemEditor(forItemID: node.id)
    }

    /// チェックボックス＝現在リストのドラフトに ON/OFF を載せる（●が付く）。
    /// shift+クリックで範囲一括（起点＝最後に操作した項目を ID で記憶。ステップ175⑥の復元）。
    @objc private func itemCheckboxToggled(_ sender: NSButton) {
        let row = outline.row(for: sender)
        guard row >= 0, let node = outline.item(atRow: row) as? ItemNode else { return }
        let turnOn = sender.state == .on

        var targetIDs: Set<UUID> = [node.id]
        if NSEvent.modifierFlags.contains(.shift),
           let anchorID = shiftAnchorItemID,
           let anchorIndex = currentItems.firstIndex(where: { $0.id == anchorID }),
           let clickedIndex = currentItems.firstIndex(where: { $0.id == node.id }) {
            let range = min(anchorIndex, clickedIndex)...max(anchorIndex, clickedIndex)
            targetIDs = Set(currentItems[range].map(\.id))
        }
        shiftAnchorItemID = node.id

        guard var set = CheckupStore.shared.currentSet else { return }
        var items = set.displayItems
        for index in items.indices where targetIDs.contains(items[index].id) {
            items[index].isEnabled = turnOn
        }
        set.setDraft(items)
        CheckupStore.shared.update(set)   // didChange → rebuildNodes が OFF の結果をクリアする
    }

    // MARK: - チェックリスト（ポップアップ・未保存バッジ）

    /// ポップアップと未保存バッジを store に合わせて更新する。
    private func refreshListControls() {
        let store = CheckupStore.shared
        setPopup.removeAllItems()
        let menu = NSMenu()
        menu.autoenablesItems = false   // フォルダ見出しの isEnabled=false を自動有効化で上書きさせない
        func addSetItem(_ set: CheckupSet, indented: Bool) {
            // ドラフトを持つチェックリストは ● 印（整形パネルのポップアップと同じ）
            let title = set.isDirty ? "● " + set.name : set.name
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = set.name
            item.isEnabled = true
            item.indentationLevel = indented ? 1 : 0
            menu.addItem(item)
        }
        // フォルダ（ステップ271）＝見出し（無効項目）＋中身をインデント。整形パネルと同じ描き方
        for item in store.items {
            switch item {
            case .set(let set):
                addSetItem(set, indented: false)
            case .group(let group):
                if !menu.items.isEmpty { menu.addItem(.separator()) }   // フォルダ見出しの上に区切り線
                let header = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
                for set in group.sets { addSetItem(set, indented: true) }
            }
        }
        setPopup.menu = menu
        if let index = menu.items.firstIndex(where: {
            $0.representedObject as? String == store.currentSetName
        }) {
            setPopup.selectItem(at: index)
        }
        // ボタンの面は「名前だけ」（ステップ294＝整形と同じ。理由は FormatPanelController の
        // refreshFromStore のコメント）。● はメニューの中だけ・現在リストの未保存は左の赤丸。
        // ⚠️ usesItemFromMenu = false では selectItem しても面は変わらない＝毎回ここで差し替える。
        if let cell = setPopup.cell as? NSPopUpButtonCell {
            cell.usesItemFromMenu = false
            cell.menuItem = NSMenuItem(title: store.currentSetName, action: nil, keyEquivalent: "")
        }
        // 表示専用ラベル（サイドバー開時。ステップ293）にも同じ現在リスト名を出す（● は付けない）。
        setNameLabel.stringValue = store.currentSetName

        // 未保存の変更がある間だけ赤丸バッジ（整形ステップ237 と同じ＝ポップアップの左）。
        // ステップ193 で「クリック挙動が整形と異なる混乱を避ける」ため撤去した箇所だが、
        // 254 の統合で挙動そのものが整形と同じになったため復活（設計＝ステップ253）。
        let isDirty = store.currentSet?.isDirty ?? false
        dirtyButton.isHidden = !isDirty
        setPopupLeadingToBadge.isActive = false
        setPopupLeadingToPane.isActive = false
        (isDirty ? setPopupLeadingToBadge : setPopupLeadingToPane).isActive = true
    }

    /// ON/OFF がまとめて変わる操作（切替・元に戻す・削除・新規）の前に検出結果を捨てる
    /// （チェック変更で結果をクリアする既存挙動と同じ理由＝設定と結果の食い違いを残さない）。
    private func clearDetectionResults() {
        FindPanelController.shared.clearExternalHighlights()
        for node in nodes {
            node.matches = []
            node.hasResult = false
        }
        resetCodepointDisplay()
        deleteButton.isEnabled = false
    }

    /// 表示専用ラベル（サイドバー開時）のクリック＝**切替はしない**。サイドバー上の現在リストを
    /// 表示する（たたまれたフォルダは開いてスクロール）＝ステップ293（整形ステップ292 と同じ）。
    @objc private func setNameLabelClicked() {
        sidebar.refresh(currentListName: CheckupStore.shared.currentSetName,
                        revealCurrentList: true)
    }

    @objc private func setPopupChanged(_ sender: NSPopUpButton) {
        guard let name = sender.selectedItem?.representedObject as? String,
              name != CheckupStore.shared.currentSetName else { return }
        clearDetectionResults()
        CheckupStore.shared.applySet(named: name)   // didChange 通知経由で UI が追従する
    }

    /// 赤丸バッジ＝保存/元に戻す/別名で保存のポップオーバー（整形パネルと同じ部品・同じ挙動）。
    @objc private func dirtyButtonPressed(_ sender: Any?) {
        dirtyPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = DirtyActionsViewController(
            note: String(localized: "Save overwrites the saved checklist. This cannot be undone."),
            onSave: { [weak self] in
                self?.dirtyPopover?.close()
                self?.saveDraft()
            },
            onRevert: { [weak self] in
                self?.dirtyPopover?.close()
                self?.revertDraft()
            },
            onSaveAs: { [weak self] in
                self?.dirtyPopover?.close()
                self?.saveAs()
            })
        dirtyPopover = popover
        popover.show(relativeTo: dirtyButton.bounds, of: dirtyButton, preferredEdge: .maxY)
    }

    private func saveDraft() {
        CheckupStore.shared.commitCurrentDraft()
    }

    private func revertDraft() {
        clearDetectionResults()
        CheckupStore.shared.discardCurrentDraft()
    }

    private func saveAs() {
        guard let window, CheckupStore.shared.currentSet != nil else { NSSound.beep(); return }
        FormattingNameSheet.begin(
            on: window, title: String(localized: "Save As…"),
            initialName: CheckupStore.shared.currentSetName,
            placeholder: String(localized: "Checklist name"),
            isNameTaken: { CheckupStore.shared.isSetNameTaken($0) }
        ) { name in
            guard let name else { return }
            CheckupStore.shared.saveCurrentAs(named: name)
        }
    }

    private func renameList() {
        guard let window, CheckupStore.shared.currentSet != nil else { NSSound.beep(); return }
        let current = CheckupStore.shared.currentSetName
        FormattingNameSheet.begin(
            on: window, title: String(localized: "Change Name"),   // シート題は「…」なし（整形パネルと同じ）
            initialName: current,
            placeholder: String(localized: "Checklist name"),
            isNameTaken: { CheckupStore.shared.isSetNameTaken($0, excludingName: current) }
        ) { name in
            guard let name else { return }
            CheckupStore.shared.renameCurrentSet(to: name)
        }
    }

    /// 新規チェックリスト（**空で作る**＝2026-08-13 ユーザー確定。中身はライブラリから入れる）。
    private func newList() {
        guard let window else { NSSound.beep(); return }
        FormattingNameSheet.begin(
            on: window, title: String(localized: "New Checklist…"),
            initialName: "",
            placeholder: String(localized: "Checklist name"),
            isNameTaken: { CheckupStore.shared.isSetNameTaken($0) }
        ) { [weak self] name in
            guard let name else { return }
            self?.clearDetectionResults()
            CheckupStore.shared.addSet(named: name)
        }
    }

    // MARK: - 項目の追加・削除・複製（下部バー [＋ − …]）

    /// 挿入用のコピー＝**必ず新しい ID を振る**（同じライブラリ行を2回入れても衝突しない）。
    /// 追加は ON で入れる（すぐ効く＝整形の新規ステップと同じ。Xojo 版の「未チェックで追加」は
    /// マスター方式時代の流儀なので踏襲しない）。
    private static func copyForInsertion(_ item: CheckupItem,
                                         enabled: Bool = true) -> CheckupItem {
        CheckupItem(name: item.name, regex: item.regex, isDefault: item.isDefault,
                    isEnabled: enabled, note: item.note)
    }

    /// 現在の挿入位置＝選択行の直後（未選択なら末尾）。
    private func defaultInsertionIndex() -> Int {
        if let last = selectedItemNodes().last,
           let index = currentItems.firstIndex(where: { $0.id == last.id }) {
            return index + 1
        }
        return currentItems.count
    }

    /// 項目群を現在リストのドラフトへ挿入する（at nil＝選択行の直後）。
    private func insertItems(_ newItems: [CheckupItem], at index: Int?) {
        guard var set = CheckupStore.shared.currentSet else { NSSound.beep(); return }
        guard !newItems.isEmpty else { return }
        var items = set.displayItems
        let clamped = min(max(0, index ?? defaultInsertionIndex()), items.count)
        items.insert(contentsOf: newItems, at: clamped)
        set.setDraft(items)
        CheckupStore.shared.update(set)
        selectItems(ids: newItems.map(\.id))
    }

    /// 指定 ID の親行を選択してスクロールする（挿入・複製の後始末）。
    private func selectItems(ids: [UUID]) {
        var indexes = IndexSet()
        for id in ids {
            if let node = nodes.first(where: { $0.id == id }) {
                let row = outline.row(forItem: node)
                if row >= 0 { indexes.insert(row) }
            }
        }
        guard !indexes.isEmpty else { return }
        outline.selectRowIndexes(indexes, byExtendingSelection: false)
        if let first = indexes.first { outline.scrollRowToVisible(first) }
    }

    /// ＋＝項目シートで新規作成（挿入位置＝選択行の直後。ライブラリの「チェック項目…」と同じ）。
    private func addItemPressed() {
        openNewItemEditor(insertAt: nil)
    }

    /// −＝選択した項目行をドラフトから削除。
    ///
    /// **カスタム項目（◆）を含むときだけ確認シートを出す**（ステップ267・ユーザー要望 2026-08-18
    /// ＝サイドバーの倉庫（`CheckupSidebar.removeSelectedLibraryItems`）と揃える）。
    /// - **既定項目のコピーだけなら従来どおり確認なし**＝ライブラリから入れ直せば元通りなので
    ///   問い返す価値がない（整形パネルの−と同じ扱い、という元の方針もここでは維持）。
    /// - ◆はユーザーが書いたもので、**倉庫に控えが無ければ保存した時点で失われる**＝確認する。
    /// - ⚠️ 文面に「取り消せません」は**書かない**。ここはドラフト操作で「元に戻す」で戻せる
    ///   （倉庫の削除は即時・不可逆なので、あちらだけが「取り消せません」と言う）。
    private func removeSelectedItems() {
        let ids = Set(selectedItemNodes().map(\.id))
        guard !ids.isEmpty, CheckupStore.shared.currentSet != nil else {
            NSSound.beep()
            return
        }
        let customItems = ids.compactMap { storeItem(for: $0) }.filter { !$0.isDefault }
        guard !customItems.isEmpty, let window else {
            applyItemRemoval(ids: ids)
            return
        }
        let message: String
        if ids.count == 1, let item = customItems.first {
            message = String(localized:
                "Delete the check item “\(item.localizedName)” from this checklist?")
        } else {
            message = String(localized:
                "Delete \(ids.count) check items from this checklist?")
        }
        UkigamiAlert.beginSheet(on: window, title: String(localized: "Delete Check Item"),
                                message: message,
                                buttons: [String(localized: "Delete"),
                                          String(localized: "Cancel")]) { [weak self] choice in
            guard choice == 0 else { return }
            self?.applyItemRemoval(ids: ids)
        }
    }

    /// 実際にドラフトから外す（確認の有無で分岐した先の共通処理）。
    private func applyItemRemoval(ids: Set<UUID>) {
        guard var set = CheckupStore.shared.currentSet else { return }
        var items = set.displayItems
        items.removeAll { ids.contains($0.id) }
        set.setDraft(items)
        CheckupStore.shared.update(set)
    }

    /// 「…」＝複製（整形ステップ235 の StepsActionsViewController と同じボタン式ポップオーバー）。
    @objc private func showItemsActionsPopover(_ sender: NSButton) {
        itemsActionsPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = ItemsActionsViewController(
            canDuplicate: !selectedItemNodes().isEmpty,
            canSaveToStock: !selectedCustomItems().isEmpty,
            onDuplicate: { [weak self] in
                self?.itemsActionsPopover?.close()
                self?.duplicateSelectedItems()
            },
            onSaveToStock: { [weak self] in
                self?.itemsActionsPopover?.close()
                self?.saveSelectedItemsToStock()
            })
        itemsActionsPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// 選択行を複製して直後に挿入する。**既定項目の複製はユーザー項目になる**（編集して
    /// 亜種を作る用途のため。名前は表示名で確定＝内部名のままだと英語キーが見えてしまう）。
    private func duplicateSelectedItems() {
        let selectedIDs = selectedItemNodes().map(\.id)
        guard !selectedIDs.isEmpty, var set = CheckupStore.shared.currentSet else {
            NSSound.beep()
            return
        }
        var items = set.displayItems
        let sources = items.filter { item in selectedIDs.contains(item.id) }
        guard !sources.isEmpty else { return }
        let copies = sources.map { source in
            var copy = Self.copyForInsertion(source, enabled: source.isEnabled)
            if copy.isDefault {
                copy.isDefault = false
                copy.name = source.localizedName
            }
            return copy
        }
        let insertAt = items.lastIndex { item in selectedIDs.contains(item.id) }
            .map { $0 + 1 } ?? items.count
        items.insert(contentsOf: copies, at: insertAt)
        set.setDraft(items)
        CheckupStore.shared.update(set)
        selectItems(ids: copies.map(\.id))
    }

    /// 選択行のうち**カスタム項目（◆）だけ**を返す（ストックへ持ち出せるのはこれだけ＝ドラッグと
    /// 同じ規則。既定項目のコピーは同梱カタログにいつでもあるので倉庫に入れない）。
    private func selectedCustomItems() -> [CheckupItem] {
        selectedItemNodes().compactMap { node in
            guard let item = storeItem(for: node.id), !item.isDefault else { return nil }
            return item
        }
    }

    /// 「…」＞「ストックへ保管」＝選択中の◆をストック（チェック項目タブ）の**トップレベル末尾**へ
    /// コピーする（ステップ270）。ドラッグでの収納と同じ**コピー・即保存・正規化**（新 ID・未チェック）で、
    /// 位置だけ「末尾」固定になる（狙った位置・フォルダの中へ入れたいときは従来どおりドラッグ）。
    /// 保管後はストックパネルを出して新しい行を選択する＝何も起きないように見える状態を作らない。
    private func saveSelectedItemsToStock() {
        let items = selectedCustomItems()
        guard !items.isEmpty else { NSSound.beep(); return }
        var newIDs: [UUID] = []
        StockStore.shared.modifyCheck { tree in
            newIDs = tree.insert(items.map(StockStore.stockCopy), atTopLevel: tree.entries.count)
        }
        StockPanelController.shared.reveal(tab: .check, select: Set(newIDs))
    }

    /// −・複製の有効状態（選択に追随）。
    private func updateItemButtonsEnabled() {
        addRemoveButton.canRemove = !selectedItemNodes().isEmpty
    }

    // MARK: - 項目シート（CheckupItemEditor。既定項目は閲覧のみ）

    /// 新規作成（＋ボタン・ライブラリ「チェック項目…」・ライブラリ editor ドロップ）。
    private func openNewItemEditor(insertAt: Int?) {
        guard let window else { return }
        guard CheckupStore.shared.currentSet != nil else { NSSound.beep(); return }
        CheckupItemEditor.begin(on: window, name: "", regex: "", note: "",
                                isReadOnly: false) { [weak self] result in
            guard let self, let result else { return }
            let item = CheckupItem(name: result.name.isEmpty ? "empty" : result.name,
                                   regex: result.regex, isDefault: false,
                                   isEnabled: true, note: result.note)
            self.insertItems([item], at: insertAt)
        }
    }

    /// 現在リストの項目を開く（既定項目のコピー＝閲覧のみ／ユーザー項目＝編集してドラフトへ）。
    private func openItemEditor(forItemID id: UUID) {
        guard let window, let item = storeItem(for: id) else { return }
        CheckupItemEditor.begin(on: window,
                                name: item.isDefault ? item.localizedName : item.name,
                                regex: item.regex, note: item.note,
                                isReadOnly: item.isDefault) { result in
            guard let result, !item.isDefault else { return }
            guard var set = CheckupStore.shared.currentSet else { return }
            var items = set.displayItems
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].name = result.name.isEmpty ? "empty" : result.name
            items[index].regex = result.regex
            items[index].note = result.note
            set.setDraft(items)
            CheckupStore.shared.update(set)   // 正規表現が変わればノード側の結果は自動で捨てられる
        }
    }

}

// MARK: - NSOutlineViewDataSource / Delegate

extension CheckupPanelController: NSOutlineViewDataSource, NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item else { return nodes.count }
        return (item as? ItemNode)?.matches.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let item else { return nodes[index] }
        return (item as! ItemNode).matches[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? ItemNode).map { !$0.matches.isEmpty } ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        item is ItemNode ? 20 : 16   // 行高を1pt狭く（2026-07-14 追加調整。元は 21/17）
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        if let node = item as? ItemNode { return itemCell(for: node) }
        if let match = item as? MatchNode { return matchCell(for: match) }
        return nil
    }

    // MARK: 親行（チェック項目）のセル

    private func itemCell(for node: ItemNode) -> NSView? {
        guard let item = storeItem(for: node.id) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("itemCell")
        let cell: CheckupItemCellView
        if let reused = outline.makeView(withIdentifier: identifier,
                                         owner: self) as? CheckupItemCellView {
            cell = reused
        } else {
            cell = CheckupItemCellView()
            cell.identifier = identifier
            cell.checkbox.target = self
            cell.checkbox.action = #selector(itemCheckboxToggled(_:))
        }
        cell.configure(name: item.localizedName,
                       isUserItem: !item.isDefault,
                       isEnabled: item.isEnabled,
                       count: node.hasResult ? node.matches.count : nil)
        return cell
    }

    // MARK: 子行（検出結果）のセル

    private func matchCell(for match: MatchNode) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("matchCell")
        let cell: CheckupMatchCellView
        if let reused = outline.makeView(withIdentifier: identifier,
                                         owner: self) as? CheckupMatchCellView {
            cell = reused
        } else {
            cell = CheckupMatchCellView()
            cell.identifier = identifier
        }
        var codepoint = match.codepointText
        if match.containsVariationSelector { codepoint += ", VS" }
        cell.configure(offset: match.range.location, codepoint: codepoint)
        return cell
    }

    // MARK: 選択の変化

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateItemButtonsEnabled()
        // ライブ追従の選択復元中は副作用（ハイライト・スクロール）を起こさない
        guard !isRestoringSelection else { return }
        // マウスクリック由来の選択変更を記録（クリック後の action＝rowClicked が「再クリック」か
        // 「選択を変えたクリック」かを見分けるため。キーボード選択はここを通っても記録しない）。
        if let event = NSApp.currentEvent,
           event.type == .leftMouseDown || event.type == .leftMouseDragged || event.type == .leftMouseUp {
            clickChangedSelection = true
        }

        // ハイライト等は単一選択のときだけ（複数選択は並べ替え・削除・複製用）。
        let selected = outline.selectedRowIndexes
        guard selected.count == 1, let row = selected.first else {
            resetCodepointDisplay()
            deleteButton.isEnabled = false
            FindPanelController.shared.clearExternalHighlights()
            return
        }

        if let node = outline.item(atRow: row) as? ItemNode {
            // 項目行の選択＝その項目のマッチ全部をハイライト
            resetCodepointDisplay()
            deleteButton.isEnabled = false
            highlight(node)
            return
        }

        guard let match = outline.item(atRow: row) as? MatchNode,
              let parent = outline.parent(forItem: match) as? ItemNode,
              let textView = targetTextView() else { return }
        // 結果行の選択 → 該当文字をハイライト＋選択＋スクロール（検索パネルの「次へ」と同じ
        // 見せ方）。**対象ウインドウはアクティブにしない**（ユーザー要望 2026-07-14）。
        let length = (textView.string as NSString).length
        guard NSMaxRange(match.range) <= length else {
            NSSound.beep()   // ライブ追従があるため通常来ない（防御）
            return
        }
        highlight(parent, current: match.range)
        showCodepointsInSelection(for: match)
    }

    // MARK: ドラッグ（並べ替え・ストックパネルへの収納・.checup9 の入出力。ステップ254 で復帰・268 で収納先がストックへ）

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        // 親行のみドラッグ可（子行＝検出結果は掴めない）
        guard let node = item as? ItemNode, let storeItem = storeItem(for: node.id) else {
            return nil
        }
        // Finder へ .checup9 書き出し＋並べ替え/ストックパネルへの収納（項目 JSON）を 1 ドラッグに相乗り
        guard let json = try? JSONEncoder().encode(storeItem),
              let fileData = try? CheckupStore.exportData(for: storeItem) else { return nil }
        let provider = RowFilePromiseProvider(fileType: UkigamiFileType.checkupItem,
                                              delegate: RowFilePromiseDelegate.shared)
        provider.fileData = fileData
        provider.suggestedName = storeItem.localizedName + "."
            + UkigamiFileType.checkupItemExtension
        provider.addData(json, forType: Self.itemDragType)
        return provider
    }

    /// ドラッグ中の項目 ID（自分内の並べ替え用。ペイロードの JSON から引く）。
    private func draggedItemIDs(_ info: NSDraggingInfo) -> [UUID] {
        (info.draggingPasteboard.pasteboardItems ?? []).compactMap { pbItem in
            guard let data = pbItem.data(forType: Self.itemDragType),
                  let item = try? JSONDecoder().decode(CheckupItem.self, from: data) else {
                return nil
            }
            return item.id
        }
    }

    /// ライブラリ／ストックパネル（チェック項目タブ）発のドラッグ＝挿入する項目（コピー・新 ID・ON）。
    /// item＝1項目／items＝ストックのフォルダの中身（ステップ268）。
    private func libraryItems(_ info: NSDraggingInfo) -> [CheckupItem] {
        (info.draggingPasteboard.pasteboardItems ?? []).flatMap { pbItem -> [CheckupItem] in
            if let data = pbItem.data(forType: CheckupLibraryView.itemDragType),
               let item = try? JSONDecoder().decode(CheckupItem.self, from: data) {
                return [Self.copyForInsertion(item)]
            }
            if let data = pbItem.data(forType: CheckupLibraryView.itemsDragType),
               let items = try? JSONDecoder().decode([CheckupItem].self, from: data) {
                return items.map { Self.copyForInsertion($0) }
            }
            return []
        }
    }

    /// デスクトップからドラッグされた取り込み可能なファイル URL。
    private func checkupImportURLs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: options) as? [URL] ?? []
        return urls.filter {
            CheckupStore.importableExtensions.contains($0.pathExtension.lowercased())
        }
    }

    private func isLibraryEditorDrag(_ info: NSDraggingInfo) -> Bool {
        info.draggingPasteboard.pasteboardItems?.contains {
            $0.string(forType: CheckupLibraryView.editorDragType) != nil
        } ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        // 受けるのはトップレベルの行間だけ（項目の中・子行へは不可＝従来と同じ）
        guard item == nil, index >= 0 else { return [] }
        guard CheckupStore.shared.currentSet != nil else { return [] }
        if (info.draggingSource as? NSOutlineView) === outline {
            return draggedItemIDs(info).isEmpty ? [] : .move       // 自分内＝並べ替え
        }
        if !libraryItems(info).isEmpty || isLibraryEditorDrag(info) {
            return .copy                                           // ライブラリ＝コピー挿入
        }
        if !checkupImportURLs(info).isEmpty {
            return .copy                                           // ファイル＝取り込み
        }
        return []
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard item == nil, index >= 0 else { return false }
        // 自分内＝並べ替え（ドラフトに載る）
        if (info.draggingSource as? NSOutlineView) === outline {
            return reorderItems(draggedIDs: Set(draggedItemIDs(info)), to: index)
        }
        // ライブラリの「チェック項目…」＝ドロップ位置を覚えて項目シートを開く
        if isLibraryEditorDrag(info) {
            openNewItemEditor(insertAt: index)
            return true
        }
        // ライブラリの項目＝コピー挿入
        let fromLibrary = libraryItems(info)
        if !fromLibrary.isEmpty {
            insertItems(fromLibrary, at: index)
            return true
        }
        // デスクトップのファイル＝落とした位置へ取り込み（OFF で入る＝中身を確かめてから ON に）
        let urls = checkupImportURLs(info)
        guard !urls.isEmpty else { return false }
        var imported: [CheckupItem] = []
        var failures: [String] = []
        for url in urls {
            do {
                imported += try CheckupStore.parseImportedItems(from: url)
            } catch {
                failures.append(url.lastPathComponent + ": " + error.localizedDescription)
            }
        }
        if !imported.isEmpty {
            insertItems(imported, at: index)
        }
        if !failures.isEmpty, let window {
            UkigamiAlert.beginSheet(on: window, title: String(localized: "Import failed"),
                                    message: failures.joined(separator: "\n"),
                                    buttons: [String(localized: "OK")]) { _ in }
        }
        return !imported.isEmpty
    }

    /// 並べ替え＝ドラフトの配列操作（アンカー方式＝整形ステップ一覧と同じ）。
    private func reorderItems(draggedIDs: Set<UUID>, to index: Int) -> Bool {
        guard !draggedIDs.isEmpty, var set = CheckupStore.shared.currentSet else { return false }
        var items = set.displayItems
        // 挿入位置のアンカー＝index 以降で最初の「ドラッグされていない」項目の ID
        var anchorID: UUID?
        if index < items.count {
            for j in index..<items.count where !draggedIDs.contains(items[j].id) {
                anchorID = items[j].id
                break
            }
        }
        let moved = items.filter { draggedIDs.contains($0.id) }
        guard !moved.isEmpty else { return false }
        items.removeAll { draggedIDs.contains($0.id) }
        let insertAt = anchorID.flatMap { id in items.firstIndex { $0.id == id } } ?? items.count
        items.insert(contentsOf: moved, at: insertAt)
        set.setDraft(items)
        CheckupStore.shared.update(set)
        return true
    }

}

// MARK: - 「…」のアクションポップオーバー（複製。整形の StepsActionsViewController と同型）

@MainActor
private final class ItemsActionsViewController: NSViewController {

    private let canDuplicate: Bool
    private let canSaveToStock: Bool
    private let onDuplicate: () -> Void
    private let onSaveToStock: () -> Void

    init(canDuplicate: Bool, canSaveToStock: Bool,
         onDuplicate: @escaping () -> Void, onSaveToStock: @escaping () -> Void) {
        self.canDuplicate = canDuplicate
        self.canSaveToStock = canSaveToStock
        self.onDuplicate = onDuplicate
        self.onSaveToStock = onSaveToStock
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let duplicateButton = NSButton(title: String(localized: "Duplicate Selected Row"),
                                       target: self, action: #selector(duplicatePressed))
        duplicateButton.bezelStyle = .rounded
        duplicateButton.isEnabled = canDuplicate

        // 「ストックへ保管」＝選択中の◆をストック（チェック項目タブ）の末尾へコピー（ステップ270）。
        // 既定項目のコピーしか選んでいないときは無効（ドラッグでも収納できない＝規則を揃える）。
        let stockButton = NSButton(title: String(localized: "Save to Stock"),
                                   target: self, action: #selector(saveToStockPressed))
        stockButton.bezelStyle = .rounded
        stockButton.isEnabled = canSaveToStock

        let stack = NSStackView(views: [duplicateButton, stockButton])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(equalToConstant: 150),
            duplicateButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stockButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        view = container
    }

    @objc private func duplicatePressed(_ sender: Any?) { onDuplicate() }
    @objc private func saveToStockPressed(_ sender: Any?) { onSaveToStock() }
}

// MARK: - カスタム項目のマーク（チェックパネル・ライブラリ面共通）

/// チェックのユーザー項目を示す紫マークの共通仕様。
///
/// **紫＝ユーザーが作ったもの・形＝種別**（ステップ81 規約）に従い、**菱形 `diamond.fill`** を使う。
/// 整形パネルの `StepKindMark`（検索置換＝`circle.fill`／セット参照＝`link`）と**色は同じ紫のまま、
/// 形だけで区別する**＝色覚特性に依存しない。
///
/// ⚠️ **以前は整形と同じ「丸」だった**（8pt の NSTextField「●」）ため、整形の検索置換ステップと
/// 見分けが付かず、まったく別物の項目をユーザーが混同する恐れがあった（2026-08-08 に菱形へ変更）。
/// **丸に戻さないこと。**
///
/// サイズの根拠（ui-snapshot でインク実測）: 整形の `circle.fill` 9.5pt はインク幅 10.0pt。
/// 菱形は同じ幅だと面積が小さく見える（0.5d² 対 0.785c²）ので、光学的に等価な幅は 10.0×1.253≒12.5pt。
/// `diamond.fill` 10.5pt のインク幅 12.62pt がこれに一致する＝整形の●と同じ重さで並ぶ。
/// 枠幅・字間は `StepKindMark` と共通にして、2つのパネルの行頭を揃える。
@MainActor
enum CheckupItemMark {
    static let color: NSColor = StepKindMark.color
    static let width: CGFloat = StepKindMark.width
    static let textGap: CGFloat = StepKindMark.textGap

    static func image() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        return NSImage(systemSymbolName: "diamond.fill",
                       accessibilityDescription: String(localized: "Custom item"))?
            .withSymbolConfiguration(config)
    }

    /// 共通の設定を済ませたマーク用ビューを作る（各セルで同じ見た目にするため）
    static func makeImageView() -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleNone
        view.image = image()
        view.contentTintColor = color
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        return view
    }
}

// MARK: - 親行セル（チェックボックス＋紫菱形＋名前＋件数バッジ。ステップ254 で ON/OFF 復帰）

/// チェックボックス＝現在リストでの ON/OFF（ドラフトに載る）。OFF の名前はグレー（状態＝色。
/// 旧編集ウィンドウの EditorItemCellView と同じ secondary）。ユーザー項目は紫の菱形◆。
/// 件数バッジ: 検出あり＝アクセント色カプセル／0件＝グレー「0」／未検出＝非表示。
@MainActor
private final class CheckupItemCellView: NSTableCellView {

    let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let markView = CheckupItemMark.makeImageView()
    private let nameField = NSTextField(labelWithString: "")
    private let badge = CheckupCountBadgeView()
    private var nameAfterMark: NSLayoutConstraint!
    private var nameAfterCheckbox: NSLayoutConstraint!
    private var itemIsEnabled = true

    init() {
        super.init(frame: .zero)

        checkbox.controlSize = .small
        // タイトル無しチェックボックスは content hugging が低く余白を吸って伸びる（既知の罠）
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        checkbox.setContentCompressionResistancePriority(.required, for: .horizontal)

        nameField.font = NSFont.systemFont(ofSize: 12)
        nameField.lineBreakMode = .byTruncatingTail
        textField = nameField

        for view in [checkbox, markView, nameField, badge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        nameAfterMark = nameField.leadingAnchor.constraint(equalTo: markView.trailingAnchor,
                                                           constant: CheckupItemMark.textGap)
        nameAfterCheckbox = nameField.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor,
                                                               constant: 6)
        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            markView.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 5),
            markView.widthAnchor.constraint(equalToConstant: CheckupItemMark.width),
            markView.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameField.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor,
                                                constant: -6),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(name: String, isUserItem: Bool, isEnabled: Bool, count: Int?) {
        checkbox.state = isEnabled ? .on : .off
        markView.isHidden = !isUserItem
        nameAfterMark.isActive = false
        nameAfterCheckbox.isActive = false
        (isUserItem ? nameAfterMark : nameAfterCheckbox)?.isActive = true
        nameField.stringValue = name
        badge.count = count
        itemIsEnabled = isEnabled
        applyColors()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let emphasized = backgroundStyle == .emphasized
        markView.contentTintColor = emphasized ? .alternateSelectedControlTextColor
                                               : CheckupItemMark.color
        // OFF 項目はグレー（状態＝色）。選択反転時は視認性を優先して白
        nameField.textColor = emphasized
            ? .alternateSelectedControlTextColor
            : (itemIsEnabled ? .labelColor : .secondaryLabelColor)
        // 件数バッジも一緒に反転させる（ステップ288・2026-09-01）。
        // ⚠️ ここを忘れると `CheckupCountBadgeView.isEmphasized` が**永久に false のまま**＝
        // 選択行用の描き分け（白カプセル＋白文字／「0」は白）が死んだコードになり、
        // アクセント青の選択地にアクセント色のバッジを描いて埋もれる（実測コントラスト比 1.66）。
        badge.isEmphasized = emphasized
    }
}

/// 件数バッジ。動的色を draw 時に解決する/// 件数バッジ。動的色を draw 時に解決する（レイヤー色の固定を避け、外観切替に追従）。
@MainActor
private final class CheckupCountBadgeView: NSView {

    var count: Int? {
        didSet {
            if count != oldValue {
                invalidateIntrinsicContentSize()
                needsDisplay = true
            }
        }
    }
    var isEmphasized = false {
        didSet { if isEmphasized != oldValue { needsDisplay = true } }
    }

    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let zeroFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    private var text: String { count.map(String.init) ?? "" }
    private var font: NSFont { count == 0 ? Self.zeroFont : Self.countFont }

    override var intrinsicContentSize: NSSize {
        guard let count else { return .zero }
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        if count == 0 { return NSSize(width: ceil(width), height: 16) }
        return NSSize(width: max(24, ceil(width) + 14), height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let count else { return }

        let textColor: NSColor
        if count == 0 {
            // tertiary は薄すぎて読めない（ユーザー指摘 2026-07-22）＝一段濃い secondary へ
            textColor = isEmphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        } else if isEmphasized {
            // 選択行（アクセント青の反転地）＝白の半透明カプセル＋白文字（両モード共通）
            NSColor.white.withAlphaComponent(0.25).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2,
                         yRadius: bounds.height / 2).fill()
            textColor = .white
        } else {
            // 非選択の検出ありバッジ。ダークは「淡色地＋アクセント文字」だと地・文字とも
            // 背景（ほぼ黒）に沈むため、地を濃く（0.16→0.30）・文字を白へ 80% 寄せて
            // コントラストを確保する。ライトは確定済みの見た目のまま（0.16＋アクセント文字）。
            let accent = NSColor.controlAccentColor
            let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            accent.withAlphaComponent(isDark ? 0.30 : 0.16).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2,
                         yRadius: bounds.height / 2).fill()
            textColor = isDark ? (accent.blended(withFraction: 0.8, of: .white) ?? accent) : accent
        }

        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let size = (text as NSString).size(withAttributes: attributes)
        let origin = NSPoint(x: (bounds.width - size.width) / 2,
                             y: (bounds.height - size.height) / 2)
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }
}

// MARK: - 子行セル（オフセット＋コードポイント）

@MainActor
private final class CheckupMatchCellView: NSTableCellView {

    private let offsetField = NSTextField(labelWithString: "")
    private let codeField = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        offsetField.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        offsetField.alignment = .right
        codeField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        codeField.lineBreakMode = .byTruncatingTail
        textField = codeField
        for view in [offsetField, codeField] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            offsetField.leadingAnchor.constraint(equalTo: leadingAnchor),
            offsetField.widthAnchor.constraint(equalToConstant: 42),
            offsetField.centerYAnchor.constraint(equalTo: centerYAnchor),
            codeField.leadingAnchor.constraint(equalTo: offsetField.trailingAnchor, constant: 14),
            codeField.centerYAnchor.constraint(equalTo: centerYAnchor),
            codeField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(offset: Int, codepoint: String) {
        offsetField.stringValue = String(offset)
        codeField.stringValue = codepoint
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let emphasized = backgroundStyle == .emphasized
        offsetField.textColor = emphasized ? .alternateSelectedControlTextColor
                                           : .secondaryLabelColor
        codeField.textColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
    }
}

// MARK: - 検査項目の編集シート（Xojo 版 CheckupSheet 相当。原典 §5）

/// 名前＋正規表現＋検証。既定項目は閲覧のみ（入力欄無効・保存無効）。
@MainActor
final class CheckupItemEditor: NSObject, NSTextViewDelegate, NSTextFieldDelegate,
                               NSLayoutManagerDelegate {

    struct Result {
        let name: String
        let regex: String
        let note: String
    }

    private static var retained: [CheckupItemEditor] = []

    /// シートのサイズ記憶（コンテンツサイズ。2026-07-17）。
    private enum SizeKey {
        static let width  = "checkupEditorSheetWidth"
        static let height = "checkupEditorSheetHeight"
    }
    private static let defaultContentSize = NSSize(width: 424, height: 314)
    private static let minContentSize = NSSize(width: 380, height: 280)

    private let sheet: NSPanel
    private let parent: NSWindow
    private let completion: (Result?) -> Void

    private let nameField = NSTextField(string: "")
    private var regexTextView: NSTextView!
    private var regexScroll: NSScrollView!
    private var noteTextView: PlaceholderTextView!
    private var noteScroll: NSScrollView!
    /// 検証結果を「検証」ボタンの右に出すラベル（行エディタ・検索パネルと同じ流儀）。
    private let verifyStatusLabel = NSTextField(labelWithString: "")
    /// 「検証」ボタン（正規表現欄が空のあいだは無効。ステップ328）。
    private let verifyButton = NSButton(title: "", target: nil, action: nil)
    /// @ ボタン（正規表現記法の挿入。検索置換パネル・行エディタと同じ RegexInsertMenu を流用
    /// ＝2026-08-04）。チェック項目は**常に PCRE2**（plain/Perl の選択が無い）ので表示の出し分けは
    /// 不要＝常に出す。**閲覧のみ（既定項目）のときだけ無効化**（欄の構成は変わらないので隠さない
    /// ＝ステップ220 で決めた基準）。位置は左列の「RegEx:」ラベルの真下（ユーザー選択 2026-08-04）。
    private var regexInsertButton: HoverIconButton!
    private var regexInsertMenu: NSMenu!
    /// 保存ボタン（名前欄・正規表現欄が空のあいだは無効。ステップ222）。
    private let saveButton = NSButton(title: "", target: nil, action: nil)
    /// 既定項目＝閲覧のみ（保存は常に無効）。`updateSaveEnabled()` の判定に使う。
    private var isReadOnly = false

    /// 正規表現欄の行高さ固定（検索パネル・行エディタと同じ＝文字サイズ×1.2 をフォントに
    /// 依らず強制）。
    private var fieldLineHeight: CGFloat = 0
    private var fieldBaselineOffset: CGFloat = 0
    /// 直近に適用したフォント設定（変更検出用。サイズは専用キー＝検索パネルと連動しない
    /// ため、ここで見るのはファミリー／スタイルのみ）。
    private var appliedFontFamily: String?
    private var appliedFontFace: String?
    /// 適用済みの「正規表現をカラーリングする」設定（UserDefaults.didChange の間引き用）。
    private var appliedRegexColoring: Bool?
    /// 適用済みの「不可視文字をグレーにする」設定（同・間引き用）。
    private var appliedFieldInvisiblesGray: Bool?
    /// フォント設定（検索パネル側の ≡▾「フォント…」でのファミリー/スタイル変更）のライブ反映用。
    private var defaultsObserver: NSObjectProtocol?

    /// シートがキーウィンドウの編集シート（表示メニューの 大きく/小さく の振り分け判定用）。
    static var keyInstance: CheckupItemEditor? {
        retained.first { $0.sheet.isKeyWindow }
    }

    /// 編集シートを開く。既定項目は `isReadOnly: true`（閲覧のみ）。
    /// キャンセル（または閲覧のみ）なら completion に nil を渡す。
    static func begin(on window: NSWindow, name: String, regex: String, note: String,
                      isReadOnly: Bool, completion: @escaping (Result?) -> Void) {
        let editor = CheckupItemEditor(parent: window, name: name, regex: regex, note: note,
                                       isReadOnly: isReadOnly, completion: completion)
        retained.append(editor)
        editor.present()
    }

    private init(parent: NSWindow, name: String, regex: String, note: String, isReadOnly: Bool,
                 completion: @escaping (Result?) -> Void) {
        self.parent = parent
        self.completion = completion
        // 前回のシートサイズを復元（未保存なら既定。最小サイズ未満は最小へ丸める）。
        let defaults = UserDefaults.standard
        let savedWidth = CGFloat(defaults.double(forKey: SizeKey.width))
        let savedHeight = CGFloat(defaults.double(forKey: SizeKey.height))
        let size = NSSize(
            width: savedWidth > 0 ? max(savedWidth, Self.minContentSize.width)
                                  : Self.defaultContentSize.width,
            height: savedHeight > 0 ? max(savedHeight, Self.minContentSize.height)
                                    : Self.defaultContentSize.height)
        sheet = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.contentMinSize = Self.minContentSize
        super.init()
        buildUI(name: name, regex: regex, note: note, isReadOnly: isReadOnly)
        applyFieldFont()

        // 検索パネル側でのフォント設定変更（≡▾「フォント…」）をライブ反映する。
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fieldFontMayHaveChanged() }
        }
    }

    private func present() {
        parent.beginSheet(sheet) { _ in }
        // 最初のフォーカス＝先頭の正規表現欄（整形項目の編集が検索欄から始まるのと同じ。
        // ステップ391 で並びを揃えたのに合わせて名前欄から変更）。閲覧のみ（既定項目）では置かない。
        if regexTextView.isEditable {
            sheet.makeFirstResponder(regexTextView)
        }
        // 長い内容でも先頭から表示する（レイアウト確定後に先頭へスクロール）。
        regexTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        noteTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    private func buildUI(name: String, regex: String, note: String, isReadOnly: Bool) {
        guard let content = sheet.contentView else { return }
        self.isReadOnly = isReadOnly

        let nameLabel = NSTextField(labelWithString: String(localized: "Name:"))
        nameField.stringValue = name
        // 空欄のときの表示＝整形項目の編集と同じ文字列（ステップ392）
        nameField.placeholderString = String(localized: "Name (required)")
        nameField.isEnabled = !isReadOnly

        let regexLabel = NSTextField(labelWithString: String(localized: "RegEx:"))
        regexScroll = InputFieldScrollView()   // 枠と地色（ステップ386）
        regexScroll.hasVerticalScroller = true
        // 不可視文字を常時可視化（検索パネル・行エディタと同じ UkigamiLayoutManager 構成。
        // フォントは検索パネルとファミリー/スタイル共有・サイズだけ専用キーで独立＝
        // applyFieldFont() が適用する。2026-07-17）。
        let storage = NSTextStorage()
        let layoutManager = UkigamiLayoutManager()
        layoutManager.showsInvisibles = true
        layoutManager.invisiblesColor = .ukigamiFieldInvisiblesRed   // 検索パネルと同じ薄い赤（正規表現オフ時）
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer()
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        regexTextView = NSTextView(frame: .zero, textContainer: container)
        regexTextView.delegate = self   // 編集で検証結果をクリアする
        layoutManager.delegate = self   // 行高さ固定（検索パネル・行エディタと同じ）
        regexTextView.isRichText = false
        regexTextView.allowsUndo = true
        regexTextView.isVerticallyResizable = true
        regexTextView.isHorizontallyResizable = false
        // maxSize 既定値は生成時 frame（.zero）由来＝ビューが内容の高さまで伸びられず
        // 末尾までスクロールできなくなる（本文エディタと同じ明示設定。CLI 実測で確認済み）。
        regexTextView.minSize = .zero
        regexTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                       height: CGFloat.greatestFiniteMagnitude)
        regexTextView.autoresizingMask = [.width]
        regexTextView.textContainerInset = NSSize(width: 2, height: 4)
        regexTextView.isAutomaticQuoteSubstitutionEnabled = false
        regexTextView.isAutomaticDashSubstitutionEnabled = false
        regexTextView.isAutomaticTextReplacementEnabled = false
        regexTextView.isAutomaticSpellingCorrectionEnabled = false
        regexTextView.isContinuousSpellCheckingEnabled = false
        // 本文・検索パネルと揃える（ステップ400）
        regexTextView.isAutomaticDataDetectionEnabled = false
        regexTextView.isAutomaticLinkDetectionEnabled = false
        regexTextView.isGrammarCheckingEnabled = false
        regexTextView.smartInsertDeleteEnabled = false
        regexTextView.string = regex
        // .string 代入後は選択が末尾に残り、表示時に末尾へスクロールされてしまう＝先頭へ戻す。
        regexTextView.setSelectedRange(NSRange(location: 0, length: 0))
        regexTextView.isEditable = !isReadOnly
        regexScroll.documentView = regexTextView

        // @ ボタン＝検索置換パネル・行エディタと同じ見た目（symbol "at"・11pt・light）とメニュー。
        // チェック項目のパターンは「検索する側」だけなので kind は .search のみ。
        let regexInsert = HoverIconButton(
            symbolName: "at",
            accessibilityDescription: String(localized: "Insert Pattern"),
            pointSize: 11, weight: .light)
        regexInsert.toolTip = String(localized: "Insert Pattern")
        regexInsert.target = self
        regexInsert.action = #selector(showRegexInsertMenu(_:))
        regexInsert.isEnabled = !isReadOnly   // 閲覧のみの既定項目では挿入させない
        regexInsertButton = regexInsert
        regexInsertMenu = RegexInsertMenu.makeMenu(kind: .search, target: self,
                                                   action: #selector(insertRegexToken(_:)))

        // 備考欄（整形項目のメモと同じ位置づけ。ユーザー項目のみ編集可＝既定は閲覧のみ）。
        let noteLabel = NSTextField(labelWithString: String(localized: "Note:"))
        noteScroll = InputFieldScrollView()   // 枠と地色（ステップ386）
        noteScroll.hasVerticalScroller = true
        noteScroll.autohidesScrollers = true
        noteTextView = PlaceholderTextView()
        noteTextView.placeholderString = String(localized: "Note")
        noteTextView.isRichText = false
        noteTextView.allowsUndo = true
        noteTextView.usesFontPanel = false
        noteTextView.font = NSFont.systemFont(ofSize: 13)
        noteTextView.typingAttributes = [.font: NSFont.systemFont(ofSize: 13),
                                         .foregroundColor: NSColor.textColor]
        noteTextView.isVerticallyResizable = true
        noteTextView.isHorizontallyResizable = false
        noteTextView.minSize = .zero   // 正規表現欄と同じ理由（maxSize 既定値の罠）
        noteTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                      height: CGFloat.greatestFiniteMagnitude)
        noteTextView.autoresizingMask = [.width]
        noteTextView.textContainerInset = NSSize(width: 2, height: 4)
        noteTextView.isAutomaticQuoteSubstitutionEnabled = false
        noteTextView.isAutomaticDashSubstitutionEnabled = false
        noteTextView.isAutomaticTextReplacementEnabled = false
        noteTextView.isAutomaticSpellingCorrectionEnabled = false
        noteTextView.isContinuousSpellCheckingEnabled = false
        noteTextView.isAutomaticDataDetectionEnabled = false   // 本文・検索パネルと揃える（ステップ400）
        noteTextView.isAutomaticLinkDetectionEnabled = false
        noteTextView.isGrammarCheckingEnabled = false
        noteTextView.smartInsertDeleteEnabled = false
        noteTextView.string = note
        noteTextView.setSelectedRange(NSRange(location: 0, length: 0))   // 正規表現欄と同じ理由
        noteTextView.isEditable = !isReadOnly
        noteTextView.delegate = self   // Tab/⇧Tab でフォーカス移動（ステップ401）
        noteScroll.documentView = noteTextView

        verifyButton.title = String(localized: "Verify")
        verifyButton.target = self
        verifyButton.action = #selector(verifyPattern(_:))
        verifyStatusLabel.font = .systemFont(ofSize: 11)
        verifyStatusLabel.textColor = .secondaryLabelColor
        verifyStatusLabel.lineBreakMode = .byTruncatingTail
        // 長いエラーメッセージでシートが広がらないよう、ラベル側が縮んで省略する。
        verifyStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cancelButton = NSButton(title: String(localized: "Cancel"), target: self,
                                    action: #selector(cancel(_:)))
        cancelButton.keyEquivalent = "\u{1b}"
        saveButton.title = String(localized: "Save")
        saveButton.target = self
        saveButton.action = #selector(save(_:))
        saveButton.keyEquivalent = "\r"
        nameField.delegate = self   // 名前の入力に応じて保存ボタンの可否を更新する

        let views: [NSView] = [nameLabel, nameField, regexLabel, regexScroll, regexInsert,
                               noteLabel, noteScroll,
                               verifyButton, verifyStatusLabel, cancelButton, saveButton]
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }

        // 縦の並び＝正規表現 → 名前 → メモ（整形項目の編集シートと同じ順。ステップ391。
        // それまでは名前が先頭）。
        NSLayoutConstraint.activate([
            regexLabel.topAnchor.constraint(equalTo: regexScroll.topAnchor, constant: 2),
            regexLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            regexScroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            regexScroll.leadingAnchor.constraint(greaterThanOrEqualTo: regexLabel.trailingAnchor,
                                                 constant: 8),
            regexScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 90),
            regexScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            regexScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            // @ ボタンは左列の「RegEx:」ラベルの真下（ユーザー選択 2026-08-04＝案A）。
            // 記号は 20pt の箱の中に 11pt で描かれるため、箱の左端をラベルの制約値（16）に
            // 合わせると記号だけ右へずれて見える。**箱は 13pt** ＝オフスクリーンのピクセル実測で
            // 「RegEx:」の文字の左端（x=17）と @ の記号の左端が一致する値
            //（記号のインク開始は箱の左端＋4pt・ラベルのインク開始は制約値＋1pt。2026-08-04）。
            regexInsert.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 13),
            regexInsert.topAnchor.constraint(equalTo: regexLabel.bottomAnchor, constant: 4),

            nameLabel.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            nameLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            nameField.topAnchor.constraint(equalTo: regexScroll.bottomAnchor, constant: 12),   // 10→12（ステップ393）
            nameField.leadingAnchor.constraint(equalTo: regexScroll.leadingAnchor),
            nameField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            noteLabel.topAnchor.constraint(equalTo: noteScroll.topAnchor, constant: 2),
            noteLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            noteScroll.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 8),
            noteScroll.leadingAnchor.constraint(greaterThanOrEqualTo: noteLabel.trailingAnchor,
                                                constant: 8),
            noteScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 90),
            noteScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            noteScroll.heightAnchor.constraint(equalToConstant: 60),

            verifyButton.topAnchor.constraint(equalTo: noteScroll.bottomAnchor, constant: 10),
            verifyButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            verifyStatusLabel.centerYAnchor.constraint(equalTo: verifyButton.centerYAnchor),
            verifyStatusLabel.leadingAnchor.constraint(equalTo: verifyButton.trailingAnchor,
                                                       constant: 8),
            verifyStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelButton.leadingAnchor,
                                                        constant: -8),

            saveButton.centerYAnchor.constraint(equalTo: verifyButton.centerYAnchor),
            saveButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            saveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
        ])

        updateSaveEnabled()   // ＋からの新規は両欄とも空＝最初は無効
        updateVerifyEnabled()

        // シンタックスカラーリングは applyFieldFont()（init が buildUI の直後に呼ぶ）が
        // フォント適用とまとめて掛ける（検査は常に PCRE2。閲覧のみでも着色する）。
    }

    /// 保存できる状態か（ステップ222・ユーザー要望 2026-08-04）。
    /// **名前は空白だけも「空」とみなす**（一覧で意味を成さないため trim して判定）。
    /// **正規表現は trim しない＝長さ0のときだけ無効**（半角スペースそのものを検出する項目は
    /// 正当なパターンなので、trim すると正しい項目が保存できなくなる）。
    /// 空の正規表現は `CheckupEngine.matches` が弾く＝実害はないが、
    /// **ON にしても永久に何も検出しない項目**ができてしまうので入口で止める。
    /// 「検証」ボタン＝**正規表現欄が空でないときだけ有効**（ステップ328）。空のパターンは
    /// PCRE2 の構文上は通る＝空欄で「有効です」と返して誤解を招くため。空の判定は保存ボタンと
    /// 同じく長さ0のみ（trim しない）。閲覧のみ（既定項目）でも中身があれば検証できる。
    private func updateVerifyEnabled() {
        verifyButton.isEnabled = !regexTextView.string.isEmpty
    }

    private func updateSaveEnabled() {
        let hasName = !nameField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasRegex = !regexTextView.string.isEmpty
        saveButton.isEnabled = !isReadOnly && hasName && hasRegex
    }

    /// 名前欄の入力（NSTextField）。正規表現欄は `textDidChange`（NSTextView）で拾う。
    func controlTextDidChange(_ obj: Notification) {
        updateSaveEnabled()
    }

    // MARK: 正規表現欄のフォント（ファミリー/スタイルは検索パネルと共有＝FindFieldFont。
    // 文字サイズだけシート専用キーで独立＝検索パネルと連動しない。2026-07-17）

    /// 表示メニューの 大きく/小さく（シートがキーのとき MenuActions から振り向けられる）。
    /// 閲覧のみ（既定項目）でもサイズ変更は効く。
    func adjustFieldFontSize(by delta: CGFloat) {
        FindFieldFont.checkupEditorSize += delta
        applyFieldFont()
    }

    /// フォント設定（ファミリー／スタイル）が変わったときだけ再適用する
    /// （UserDefaults.didChange の間引き。検索パネル・行エディタと同じ）。
    private func fieldFontMayHaveChanged() {
        let defaults = UserDefaults.standard
        let family = defaults.string(forKey: FindFieldFont.Key.family) ?? ""
        let face = defaults.string(forKey: FindFieldFont.Key.face) ?? ""
        if family != appliedFontFamily || face != appliedFontFace {
            applyFieldFont()   // 末尾で refreshRegexHighlighting() も掛かる
            return
        }
        // 設定「正規表現をカラーリングする」「不可視文字をグレーにする」の変更もライブ反映する
        // （シートを開いたまま切替可）。
        if UkigamiSettings.regexSyntaxColoring != appliedRegexColoring
            || UkigamiSettings.fieldInvisiblesAlwaysGray != appliedFieldInvisiblesGray {
            refreshRegexHighlighting()
        }
    }

    /// フォントを正規表現欄へ反映する。不可視文字グリフのサイズと
    /// 行高さ固定（文字サイズ×1.2）も連動して更新する（行エディタと同じ方式）。
    private func applyFieldFont() {
        let size = FindFieldFont.checkupEditorSize
        let font = FindFieldFont.resolvedFont(ofSize: size)
        appliedFontFamily = UserDefaults.standard.string(forKey: FindFieldFont.Key.family) ?? ""
        appliedFontFace = UserDefaults.standard.string(forKey: FindFieldFont.Key.face) ?? ""

        fieldLineHeight = (size * 1.2).rounded()
        let ascent = font.ascender
        let descent = -font.descender   // descender は負値
        fieldBaselineOffset = ((fieldLineHeight - (ascent + descent)) / 2 + ascent).rounded()

        regexTextView.font = font
        regexTextView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        if let storage = regexTextView.textStorage {
            let full = NSRange(location: 0, length: storage.length)
            storage.addAttribute(.font, value: font, range: full)
            storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: full)
        }
        (regexTextView.layoutManager as? UkigamiLayoutManager)?.invisiblesFontSize = size
        // 行高さの変更を全行へ反映させる。
        if let layoutManager = regexTextView.layoutManager,
           let container = regexTextView.textContainer {
            let length = regexTextView.textStorage?.length ?? 0
            layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length),
                                           actualCharacterRange: nil)
            layoutManager.ensureLayout(for: container)
        }
        regexTextView.needsDisplay = true
        // .string 直接代入（buildUI）の後は必ずここを通る＝着色もここで掛け直す。
        refreshRegexHighlighting()
    }

    /// 正規表現欄をシンタックスカラーリングする（検査は常に PCRE2）。
    /// 設定「正規表現をカラーリングする」が OFF なら .none＝着色を除去し
    /// 不可視文字色も通常（赤）へ戻す（apply(.none) がその両方を行う）。
    private func refreshRegexHighlighting() {
        let coloringEnabled = UkigamiSettings.regexSyntaxColoring
        appliedRegexColoring = coloringEnabled
        appliedFieldInvisiblesGray = UkigamiSettings.fieldInvisiblesAlwaysGray
        RegexSyntaxHighlighter.apply(to: regexTextView,
                                     mode: coloringEnabled ? .pcrePattern : .none)
    }

    /// 各行の高さを固定値に強制する（検索パネル・行エディタと同じ仕組み）。
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard fieldLineHeight > 0 else { return false }
        lineFragmentRect.pointee.size.height = fieldLineHeight
        lineFragmentUsedRect.pointee.size.height = fieldLineHeight
        baselineOffset.pointee = fieldBaselineOffset
        return true
    }

    /// 正規表現の構文チェック（PCRE2。検出と同じオプションでコンパイル）。
    /// 結果は「検証」ボタン右のラベルへ（行エディタ・検索パネルと同じ流儀）。
    @objc private func verifyPattern(_ sender: Any?) {
        clearVerifyStatus()
        do {
            _ = try PCRE2Regex(pattern: regexTextView.string, options: CheckupEngine.regexOptions)
            verifyStatusLabel.textColor = .secondaryLabelColor
            verifyStatusLabel.stringValue = String(localized: "The pattern is valid.")
        } catch let error as PCRE2Regex.RegexError {
            let (message, selection) = error.displayMessageAndSelection(
                inPattern: regexTextView.string as NSString)
            showVerifyError(message)
            if let selection {
                // 該当文字を選択して示す（閲覧のみでも選択は可能）。
                regexTextView.setSelectedRange(selection)
                regexTextView.scrollRangeToVisible(selection)
                sheet.makeFirstResponder(regexTextView)
            }
        } catch {
            showVerifyError(error.localizedDescription)
        }
    }

    private func clearVerifyStatus() {
        verifyStatusLabel.stringValue = ""
    }

    private func showVerifyError(_ message: String) {
        verifyStatusLabel.textColor = .systemRed
        verifyStatusLabel.stringValue = message
    }

    // MARK: @ メニュー（正規表現記法の挿入。検索置換パネル・行エディタと同じ RegexInsertMenu）

    @objc private func showRegexInsertMenu(_ sender: NSButton) {
        // ボタン下端のすぐ下に出す（NSButton はフリップ座標なので y はボタン高さ＋4）。
        let y = sender.isFlipped ? sender.bounds.height + 4 : -4
        regexInsertMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: sender)
    }

    @objc private func insertRegexToken(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? RegexInsertMenu.TokenBox else { return }
        RegexInsertMenu.insert(box.token, into: regexTextView)   // 欄は1つ＝対象の判定は不要
        sheet.makeFirstResponder(regexTextView)
    }

    /// 正規表現欄が編集されたら古い検証結果を消し、着色を掛け直す。
    func textDidChange(_ notification: Notification) {
        if (notification.object as? NSTextView) === regexTextView {
            clearVerifyStatus()
            refreshRegexHighlighting()
            updateSaveEnabled()   // 空になったら保存を止める（ステップ222）
            updateVerifyEnabled()
        }
    }

    // MARK: Tab キーでのフォーカス巡回（タブ文字は入力しない＝整形項目の編集と同じ。ステップ401）

    /// Tab で巡回する順序＝正規表現欄→名前欄→メモ欄→正規表現欄…（⇧Tab は逆順）。
    /// 閲覧のみ（既定項目）では名前欄が無効＝飛ばす。
    private var tabCycle: [NSView] {
        var views: [NSView] = [regexTextView]
        if nameField.isEnabled { views.append(nameField) }
        views.append(noteTextView)
        return views
    }

    private func moveFocus(from view: NSView, forward: Bool) {
        let cycle = tabCycle
        guard let index = cycle.firstIndex(where: { $0 === view }) else { return }
        let next = cycle[(index + (forward ? 1 : cycle.count - 1)) % cycle.count]
        if sheet.makeFirstResponder(next) {
            // フィールドへ Tab で入ったときの標準挙動に合わせて全選択
            //（NSTextField は makeFirstResponder が自動で全選択する）。
            (next as? NSTextView)?.selectAll(nil)
            // 移動元の選択は解除してキャレットだけ残す（整形項目の編集と同じ）。
            if let previous = view as? NSTextView {
                previous.setSelectedRange(
                    NSRange(location: previous.selectedRange().upperBound, length: 0))
            }
        }
    }

    /// 正規表現欄・メモ欄（NSTextView）の Tab/⇧Tab。
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSStandardKeyBindingResponding.insertTab(_:)):
            moveFocus(from: textView, forward: true)
            return true
        case #selector(NSStandardKeyBindingResponding.insertBacktab(_:)):
            moveFocus(from: textView, forward: false)
            return true
        default:
            return false
        }
    }

    /// 名前欄（NSTextField）の Tab/⇧Tab（キービューループ任せだとボタン類へ流れて巡回にならない）。
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        guard control === nameField else { return false }
        switch commandSelector {
        case #selector(NSStandardKeyBindingResponding.insertTab(_:)):
            moveFocus(from: nameField, forward: true)
            return true
        case #selector(NSStandardKeyBindingResponding.insertBacktab(_:)):
            moveFocus(from: nameField, forward: false)
            return true
        default:
            return false
        }
    }

    @objc private func cancel(_ sender: Any?) {
        finish(nil)
    }

    @objc private func save(_ sender: Any?) {
        let name = nameField.stringValue
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 名前が空なら "empty"（Xojo 版踏襲。Store 側でも同じ補正をする）。
        // ステップ222 以降、**このシートからは空のまま保存できない**（保存ボタンが無効）ので
        // ここは到達しないが、読み込み等の他経路のために Store 側ともども残す。
        finish(Result(name: name.isEmpty ? "empty" : name, regex: regexTextView.string,
                      note: noteTextView.string))
    }

    private func finish(_ result: Result?) {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        // シートサイズを記憶（保存/キャンセル共通。次回の contentRect に使う）。
        if let contentSize = sheet.contentView?.frame.size {
            UserDefaults.standard.set(Double(contentSize.width), forKey: SizeKey.width)
            UserDefaults.standard.set(Double(contentSize.height), forKey: SizeKey.height)
        }
        parent.endSheet(sheet)
        sheet.orderOut(nil)
        completion(result)
        Self.retained.removeAll { $0 === self }
    }
}
