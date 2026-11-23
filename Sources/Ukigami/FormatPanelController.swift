//
//  FormatPanelController.swift
//  Ukigami
//
//  整形パネル（Swift版整形パネル仕様.md §1・§2・§12）。
//  Xojo 版の骨格（セット選択＋ステップ一覧＋選択範囲＋実行の単一フローティングパネル）を踏襲し、
//  未保存管理をワーキングコピー方式に刷新：
//  - パネルでの変更（チェック・行の増減・編集・並べ替え）はセットごとのドラフトとして即永続化。
//  - セット切替は警告なし。ドラフトを持つセットはポップアップ・サイドバーに ● 印。
//  - セット一覧サイドバー（§12）＝旧管理シートの置き換え。開閉でウィンドウ幅を±して
//    右ペインの幅を保つ。幅は区切り線のドラッグで可変（自動記憶）。セットポップアップは
//    開時も常時表示＝サイドバーで区切り選択・選択解除しても現在セットが見える
//    （ユーザー要望 2026-07-11）。
//  - ステップの＋−…＝下部バー（2026-08-05。ストック／チェック編集と「ボタン類は下」で統一）。
//    ＋＝サイドバーのライブラリ面（FormattingLibraryView）を開く＝種別メニュー全廃。
//    サイドバーはヘッダのセグメントで「整形セット｜ライブラリ」の2面切替。
//  - 実行結果は各ステップ行の右端に「置換あり/なし」（チェックパネルの件数表示と同流儀。
//    フッタの合計＋内訳ポップオーバーは一覧の複製だったため廃止 2026-07-24。フッタ帯は空）。
//  - 「未保存…」はセットポップアップの右のカプセルバッジ（表示中セットにドラフトがある時だけ。
//    押すと保存/元に戻す/別名で保存）＝状態を対象（現在セット）の真横に置く。
//  - 実行は常に「いま見えている状態」。入れ子参照は参照先の保存済み定義を実行する。
//  - 閉じる＝隠す（アプリ終了まで破棄しない）。位置サイズは自動記憶。
//

import AppKit

// MARK: - パネル本体

/// Finder へのファイル書き出し（外部 .copy）を許可するためのステップ表。
/// 既定では外部への .copy が拒否され、Finder へ落としてもファイル約束が成立しないため override する。
private final class FormatStepsTableView: NSTableView {
    override func draggingSession(_ session: NSDraggingSession,
                                 sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.move, .copy]
    }
}

@MainActor
final class FormatPanelController: NSWindowController, NSWindowDelegate {

    static let shared = FormatPanelController()

    private enum DefaultsKey {
        static let selectedSetID = "formattingSelectedSetID"
        // ※ 「選択範囲」の ON/OFF は **SelectionScope**（ステップ274）が持つ＝チェックパネルと
        //   共有する1つの状態。キー文字列（`formattingUseSelection`）は据え置き。
        static let sidebarVisible = "formattingSidebarVisible"
        static let sidebarWidth = "formattingSidebarWidth"
    }

    // MARK: UI 部品

    /// 「選択範囲」＝**チェックパネルの同名チェックボックスと連動**する（ステップ274。状態は
    /// `SelectionScope` が1つだけ持ち、両パネルはそれを映すだけ）。
    private let selectionCheckbox = NSButton(checkboxWithTitle: String(localized: "Selection"),
                                             target: nil, action: nil)
    private let runButton = NSButton(title: String(localized: "Run"), target: nil, action: nil)
    // ※ 右上の☰（セット操作メニュー）は **ステップ236（2026-08-06）で廃止**＝中身は
    //   サイドバー下部バーへ移した（新規＝＋／保存・別名・改名・元に戻す＝「…」／
    //   ⌥隠しの「文字クラス定数…」＝ツールメニューへ）。
    //   ⚠️ ☰は 157 で全廃 → 166 で再設置 → 213 で廃止 → 218 で再々設置 → **236 で再々廃止**
    //   ＝**5度目の往復**。位置ではなく「セット操作の置き場」が動き続けた箇所。
    // ※ フッタ「…」（行操作ポップオーバー）は 2026-07-20 に廃止＝「選択行を複製」は
    //   種別メニュー末尾へ移設、「すべてチェック」「すべて外す」は不要と判断して削除、
    //   ⌥隠しの「文字クラス定数…」は右上☰へ移設。
    private let setPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// **サイドバーを開いている間だけ**ポップアップと差し替える、表示専用のセット名
    /// （ステップ292・2026-09-11）。**切替口を常に1つに保つ**ための部品＝サイドバーが
    /// 出ているときの切替はサイドバーだけ、閉じているときはポップアップだけ。
    ///
    /// - ⚠️ **グレーアウトではなく「押せる見た目そのものを消す」**（枠と▾を出さない）。
    ///   押せる形のまま反応しないのがいちばん質が悪いため。
    /// - ⚠️ **ポップアップは隠すだけで外さない。** 隠したビューも Auto Layout には効くので、
    ///   中段の高さ（＝ポップアップの **alignment rect 20pt**）がそのまま保たれ、
    ///   区切り線から下の一覧が上下に跳ねない。**frame の 25pt でラベルを組むと 5pt 下がる**
    ///   （`alignmentRectInsets` 上1・下4。HANDOFF ⭐ の NSButton と同型の罠。実測で確認）。
    /// - 現在セットの表示を残すのは 2026-07-11 の要望（サイドバーで選択解除やフォルダを選ぶと
    ///   現在セットが分からなくなる）。**「開時はポップアップごと隠す」は当時撤回済み＝再提案しない。**
    private let setNameLabel = NSTextField(labelWithString: "")
    /// 中段ポップアップの右の⊞（plus.rectangle）＝**ライブラリの引き出し**を開閉する（2026-08-21）。
    /// ⚠️ 実装当初は☰（MenuButton）→実機確認後に「…」（引き出しが NSPopover だったため）→
    ///   **2026-10-25 に plus.rectangle へ変更**（ユーザー指定・ステップ352）＝引き出しは
    ///   ステップ329 で子ウインドウ化しており、下部バーの「…」と同形で区別できなかったため。
    ///   **☰は復活していない**（ステップ236 の廃止のまま）。部品・寸法（28×20・pointSize 16）は
    ///   下部バーのボタンと同じ。**線は light**＝同じ行のサイドバーボタン（light）と線幅を揃える
    ///   （regular だと 3px 対 2px＠Retina で太く見えた。ユーザー指摘・実測）。
    private let libraryMenuButton = AddRemoveButton.makeFlatButton(
        symbol: "plus.rectangle",
        accessibilityDescription: String(localized: "Library"),
        weight: .light)
    /// 組み込み整形項目のカタログ。**サイドバーの第2面から引き出し（中段「…」）へ移設**（2026-08-21）。
    /// 面切替が「セット一覧とカタログを排他にする」＝実務で煩雑というユーザー判断による。
    private let library = FormattingLibraryView()
    /// ステップの＋−（下部バー左端。2026-08-05 に中段ポップアップ右から移動＝ストック／
    /// チェック編集と「ボタン類は下」で統一）。＋＝ライブラリ面を開く（種別メニューは全廃）。
    private let addRemoveButton = AddRemoveButton()
    /// 下部バーの「…」（選択行を複製）。種別メニュー末尾から移設（2026-08-05）。
    private let stepsMoreButton = AddRemoveButton.makeFlatButton(
        symbol: "ellipsis",
        accessibilityDescription: String(localized: "More Actions"))
    private var stepsActionsPopover: NSPopover?
    private let stepsTable = FormatStepsTableView()
    /// 「未保存…」バッジ（整形セットポップアップの右。押すと保存/元に戻す/別名で保存）
    private let dirtyButton = UnsavedBadgeButton()
    private let sidebarToggleButton = HoverIconButton(
        symbolName: "sidebar.left",
        accessibilityDescription: String(localized: "Show or Hide the Formatting Set List"),
        weight: .light)   // 線を少し細く（サイズは無指定時のまま）
    private let sidebar = FormattingSetsSidebar()
    private let sidebarDivider = NSBox()
    private let sidebarResizeHandle = SidebarResizeHandle()

    /// サイドバー開閉で差し替える制約（右ペインの左端）
    private var rightPaneLeadingOpen: NSLayoutConstraint!
    private var rightPaneLeadingClosed: NSLayoutConstraint!
    /// サイドバー幅（ドラッグで可変。UserDefaults に記憶）
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var sidebarDragStartWidth: CGFloat = 0
    /// セットポップアップの**左端**。未保存バッジの有無で差し替える
    /// （未保存＝バッジの右から／通常＝ペーン左端から）。
    /// ⚠️ ステップ237（2026-08-06）で**赤丸をポップアップの左へ移した**＝操作系を左に寄せる
    /// ため（ユーザー指示）。それまでは赤丸が右にあり、差し替えていたのは**右端**だった。
    private var setPopupLeadingToBadge: NSLayoutConstraint!
    private var setPopupLeadingToPane: NSLayoutConstraint!

    // MARK: 状態

    private var storeObserver: NSObjectProtocol?
    /// ライブラリの「特定文字をチェックする」カテゴリ＝チェックリスト一覧を映すため監視
    private var checkupObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var dirtyPopover: NSPopover?
    /// ライブラリの引き出し＝パネルに付く子ウインドウ（ステップ329。それまでは NSPopover）。
    /// 一度作って使い回す（library を貼り替えないため）。外側クリックでは閉じない＝
    /// **連続追加できる／中からパネルへドラッグしても閉じない**（2026-10-16 に検証アプリで
    /// 実機確認済み。検証用/子ウインドウ引き出し検証/）。
    private lazy var libraryDrawer: LibraryDrawer = {
        let drawer = LibraryDrawer(content: library) { [unowned self] in library.contentHeight }
        drawer.onClose = { [weak self] in self?.libraryMenuButton.isActive = false }
        library.onContentHeightChange = { [weak drawer] in
            if drawer?.isShown == true { drawer?.relayout() }
        }
        return drawer
    }()
    /// 実行できなかった理由を実行ボタンの左に出す赤いバッジ（ステップ201→285→285 追記2）。
    private let runNoteBadge = BadgePopoverController()
    /// 「選択範囲」の共有スイッチ（チェックパネルと連動。ステップ274）
    private var selectionScopeObserver: NSObjectProtocol?

    /// 直近の実行結果（各ステップ行の右端に「置換あり/なし」を出す。チェックパネルと同流儀）。
    /// 結果は「実行した時点のステップ列」のもの＝runSteps のスナップショットと行番号で対応
    /// づけ、列が変わったら refreshFromStore が破棄する（古い結果を行に出し続けない。
    /// FormatStep は永続化構造体で ID を持たないため、スナップショット比較＋index で結ぶ）。
    private var runSteps: [FormatStep] = []
    private var runOutcomes: [FormattingEngine.StepOutcome?] = []
    /// 結果を出した実行の対象ウィンドウ。閉じられたら結果を破棄する（ステップ201 追記1）。
    private weak var runTargetWindow: NSWindow?

    private var selectedSetID: UUID? {
        get {
            guard let string = UserDefaults.standard.string(forKey: DefaultsKey.selectedSetID) else {
                return nil
            }
            return UUID(uuidString: string)
        }
        set {
            UserDefaults.standard.set(newValue?.uuidString, forKey: DefaultsKey.selectedSetID)
            lastStepCheckboxRow = nil   // 行の並びが変わる＝shift 範囲の起点を無効化
        }
    }

    private var currentSet: FormatSet? {
        guard let id = selectedSetID else { return nil }
        return FormattingStore.shared.set(withID: id)
    }

    private var currentSteps: [FormatStep] { currentSet?.displaySteps ?? [] }

    /// 最後にチェックボックスを操作した行（shift+クリックの範囲一括 ON/OFF の起点。
    /// セットを切り替えたら無効化する）。
    private var lastStepCheckboxRow: Int?

    // MARK: - 初期化

    private init() {
        // パネル共通仕様（細いタイトルバー・Dock収納可・フルスクリーン無効・フローティング等）
        // ＝ UkigamiPanelStyle.swift（ユーザー決定 2026-07-10）。
        // 行複製の ⇧⌘D を拾っていた専用サブクラス FormatPanel は廃止（パネルの複製
        // ショートカット全廃＝ユーザー確定 2026-07-19。複製は ☰「選択行を複製」から）。
        let panel = UkigamiPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 450),
                                 styleMask: NSPanel.ukigamiPanelStyleMask,
                                 backing: .buffered, defer: false)
        panel.title = String(localized: "Formatting")
        panel.applyUkigamiPanelBehavior()
        panel.contentMinSize = NSSize(width: 260, height: 200)
        super.init(window: panel)
        panel.delegate = self
        buildUI(in: panel)
        // 位置とサイズの記憶＋初回のみ画面中央（左下隅に出るのを防ぐ。2026-08-08）
        shouldCascadeWindows = false
        window?.applyUkigamiFrameAutosave("UkigamiFormatPanel")

        storeObserver = NotificationCenter.default.addObserver(
            forName: FormattingStore.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFromStore() }
        }
        // チェックリストの増減・改名をライブラリの「特定文字をチェックする」カテゴリへ反映
        checkupObserver = NotificationCenter.default.addObserver(
            forName: CheckupStore.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.library.reloadCatalog() }
        }
        // 「選択範囲」はチェックパネルと共有する1つの状態＝あちらで切り替わったら合わせる
        // （ステップ274。パネルは破棄しない共有インスタンスなので、隠れている間の変更も拾える）
        selectionScopeObserver = NotificationCenter.default.addObserver(
            forName: SelectionScope.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.selectionCheckbox.state = SelectionScope.isOn ? .on : .off
            }
        }
        // 実行結果は「その文書に対して起きたこと」＝対象ウィンドウが閉じたら破棄する
        // （チェックパネルの windowCloseObserver と同じ流儀。ステップ201 追記1）
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let closing = note.object as? NSWindow,
                      closing === self.runTargetWindow else { return }
                self.runNoteBadge.close()
                self.clearRunResult()
                self.stepsTable.reloadData()
            }
        }
        refreshFromStore()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
        if let checkupObserver { NotificationCenter.default.removeObserver(checkupObserver) }
        if let windowCloseObserver { NotificationCenter.default.removeObserver(windowCloseObserver) }
        if let selectionScopeObserver {
            NotificationCenter.default.removeObserver(selectionScopeObserver)
        }
    }

    // MARK: - 表示

    func show() {
        window?.makeKeyAndOrderFront(nil)
    }

    func toggleVisibility() {
        if window?.isVisible == true {
            libraryDrawer.close()   // windowShouldClose と同じ理由
            window?.orderOut(nil)
        } else {
            show()
        }
    }

    var isPanelVisible: Bool { window?.isVisible == true }

    // MARK: - 検索パネルからの追加（Xojo 版 fsTargetWin=4「“セット名”に追加」の移植）

    /// 検索パネルの「“セット名”に追加」用: パネルが表示中で選択中のセットがあればその名前。
    /// 非表示・セット未選択なら nil（＝メニューはグレーアウト＋汎用表記）。
    var currentSetNameForExternalAdd: String? {
        guard isPanelVisible else { return nil }
        return currentSet?.name
    }

    /// 検索パネルから現在のセットの末尾へ行を追加して選択する。
    /// ドラフト（未保存●）として入る＝パネル内での行編集と同じ扱い。
    /// エディタのシート表示中にセットが消された場合に備えて guard（通常は起こらない）。
    func appendStepFromFindPanel(_ step: FormatStep) {
        guard currentSet != nil else { NSSound.beep(); return }
        modifySteps { $0.append(step) }
        selectRow(currentSteps.count - 1)
    }

    /// クローズボタン＝隠すだけ（Xojo 版 CancelClose 踏襲）。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 引き出しは自分では閉じない。パネルを隠すだけだと親のいない引き出しが
        // 画面に残るので、ここで一緒に閉じる（2026-08-21）
        libraryDrawer.close()
        sender.orderOut(nil)
        return false
    }

    // MARK: - UI 構築

    private func buildUI(in panel: UkigamiPanel) {
        guard let content = panel.contentView else { return }

        // 右ペイン（サイドバー開時はサイドバーの右・閉時は全幅）を表すガイド。
        // 上段〜フッタの各部品はすべてこのガイド基準で置く＝開閉は制約の差し替えだけで済む。
        let rightPane = NSLayoutGuide()
        content.addLayoutGuide(rightPane)

        // サイドバー（左端・全高）＋縦の区切り線
        sidebar.onSelectSet = { [weak self] id in
            guard let self else { return }
            self.selectedSetID = id
            self.clearRunResult()
            self.refreshFromStore()
        }
        // サイドバー下部バーのセット操作（ステップ236＝旧☰の中身）。シート表示と現在セットの
        // 付け替えはパネルの仕事なので、サイドバーからコールバックで受ける。
        sidebar.onNewSet = { [weak self] in self?.newSet(nil) }
        sidebar.onSave = { [weak self] in self?.saveDraft(nil) }
        sidebar.onSaveAs = { [weak self] in self?.saveAs(nil) }
        sidebar.onRename = { [weak self] in self?.renameSet(nil) }
        sidebar.onRevert = { [weak self] in self?.revertDraft(nil) }
        // ライブラリ面（第2面）の配線＝挿入・行エディタ・Store 依存のプロバイダ
        library.onInsertStep = { [weak self] step in
            guard let self else { return }
            guard self.currentSet != nil else { NSSound.beep(); return }
            self.insertNewStep(step)
        }
        library.onOpenEditor = { [weak self] in
            guard let self else { return }
            guard self.currentSet != nil else { NSSound.beep(); return }
            self.openStepEditor(replacingIndex: nil)
        }
        // 入れ子参照カテゴリ＝メニュー時代と同じ選択可否（自分自身と、他セットを参照して
        // いるセットは選べない＝ループ防止）。フォルダはフォルダアイコン付きサブカテゴリ。
        // ⚠️ ネスト関数・map クロージャは nonisolated 文脈になり、MainActor 隔離の
        //   containsUserSetReference に触れると警告が出る＝平坦な for 文で組み立てる。
        library.userSetProvider = { [weak self] in
            let currentID = self?.selectedSetID
            var result: [FormattingLibraryView.UserSetItem] = []
            for item in FormattingStore.shared.items {
                switch item {
                case .set(let set):
                    let noNestedReference = !set.containsUserSetReference
                    result.append(.set(.init(
                        id: set.id, name: set.name,
                        isSelectable: set.id != currentID && noNestedReference)))
                case .group(let group):
                    var entries: [FormattingLibraryView.UserSetEntry] = []
                    for set in group.sets {
                        let noNestedReference = !set.containsUserSetReference
                        entries.append(.init(
                            id: set.id, name: set.name,
                            isSelectable: set.id != currentID && noNestedReference))
                    }
                    result.append(.group(id: group.id, name: group.name, sets: entries))
                case .separator:
                    break   // 実行時の items に区切りは残らない
                }
            }
            return result
        }
        // 「特定文字をチェックする」カテゴリ＝先頭「選択中のチェックリスト」（無指定）＋各リスト
        library.checklistProvider = {
            var entries: [FormattingLibraryView.ChecklistEntry] = [
                .init(id: nil, name: "", title: String(localized: "Selected Checklist")),
            ]
            entries += CheckupStore.shared.sets.map {
                .init(id: $0.id, name: $0.name, title: $0.name)
            }
            return entries
        }
        library.reloadCatalog()   // プロバイダ配線後に組み立て直す
        // 引き出しはここで実体化しておく＝windowShouldClose / Esc から遅延生成を心配せずに
        // 触れる（パネルは常駐の shared なので、先に作っても無駄にならない）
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

        // 上段: [◧] [☐ 選択範囲]  [実行]（☰はステップ236 で廃止＝実行が右端まで）
        // トグルは HoverIconButton＝MenuButton と同じ hover/push 演出（ユーザー要望 2026-07-11）
        sidebarToggleButton.toolTip = String(localized: "Show or Hide the Formatting Set List")
        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(toggleSidebar(_:))
        sidebarToggleButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebarToggleButton)

        selectionCheckbox.target = self
        selectionCheckbox.action = #selector(selectionCheckboxChanged(_:))
        selectionCheckbox.state = SelectionScope.isOn ? .on : .off
        // hugging を固定しないと横の余白をチェックボックスが吸って伸び、
        // 実行ボタンが右に押されて広がらない（実行ボタン側を伸ばすため必須）
        selectionCheckbox.setContentHuggingPriority(.required, for: .horizontal)
        selectionCheckbox.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(selectionCheckbox)

        runButton.target = self
        runButton.action = #selector(runPressed(_:))
        runButton.bezelStyle = .rounded
        runButton.keyEquivalent = "\r"
        runButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(runButton)

        // 中段: [セット選択ポップアップ]（未保存バッジ）。
        // ＋−は 2026-08-05 に下部バーへ移動（ステップ157→162 と位置が落ち着かなかった
        // 箇所＝ライブラリ化で「＋がメニューを開く」制約が消え、ストック／チェック編集と
        // 同じ「ボタン類は下部バー」で final にできた）
        setPopup.target = self
        setPopup.action = #selector(setPopupChanged(_:))
        // 圧縮抵抗を windowSizeStayPut(500) 未満に下げる＝スペース不足時はウィンドウを
        // 広げず自身が縮む（既定 750 だと NSWindow が自動でウィンドウ幅を広げてしまう。
        // バッジ表示で実際に広がった＝2026-07-19 実機報告）
        setPopup.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(499),
                                                         for: .horizontal)
        setPopup.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(setPopup)

        // サイドバー開時の表示専用ラベル（ステップ292）。太字＝下のステップ行（13pt regular）に
        // 埋もれず「現在セットの見出し」として読ませるため。圧縮抵抗はポップアップと同じ 499
        // （windowSizeStayPut 500 の罠＝長いセット名でウィンドウ幅を押し広げない）。
        setNameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        setNameLabel.lineBreakMode = .byTruncatingTail
        setNameLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(499),
                                                             for: .horizontal)
        setNameLabel.translatesAutoresizingMaskIntoConstraints = false
        setNameLabel.isHidden = true
        // クリック＝**切替ではなく**サイドバー上の現在セットを表示する（たたまれたフォルダは
        // 開いてスクロール）。「中段を押す」という手が空振りせず、探している場所を指す。
        setNameLabel.addGestureRecognizer(
            NSClickGestureRecognizer(target: self, action: #selector(setNameLabelClicked)))
        content.addSubview(setNameLabel)

        // 「…」＝ライブラリの引き出し（ポップアップの右。2026-08-21 ユーザー指定）
        libraryMenuButton.toolTip = String(localized: "Library")
        libraryMenuButton.target = self
        libraryMenuButton.action = #selector(libraryButtonPressed(_:))
        content.addSubview(libraryMenuButton)

        // 下部バーのボタン（[＋ − …]＝ストックパネルと同じ並び）
        addRemoveButton.onAdd = { [weak self] in self?.addStepPressed() }
        addRemoveButton.onRemove = { [weak self] in self?.removeStepPressed(nil) }
        addRemoveButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(addRemoveButton)
        stepsMoreButton.target = self
        stepsMoreButton.action = #selector(showStepsActionsPopover(_:))
        stepsMoreButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stepsMoreButton)

        // ステップ一覧＝フラットな NSTableView（入れ子参照は1行表示。
        // 旧実装の NSOutlineView＋開示三角は廃止＝開示三角用の固定インセット約26pt が
        // 消せず左マージンを詰められないため。ユーザー決定 2026-07-10）
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("step"))
        column.resizingMask = .autoresizingMask
        stepsTable.addTableColumn(column)
        stepsTable.headerView = nil
        stepsTable.rowHeight = 20
        stepsTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        stepsTable.dataSource = self
        stepsTable.delegate = self
        stepsTable.target = self
        stepsTable.doubleAction = #selector(tableDoubleClicked(_:))
        // dragType＝並べ替え、stock型＝ストック連携、library型＝ライブラリからの挿入、
        // .fileURL＝デスクトップからのファイル取り込み
        stepsTable.registerForDraggedTypes([Self.dragType, StockStore.stepPasteboardType,
                                            StockStore.stepsPasteboardType,
                                            FormattingLibraryView.stepDragType,
                                            FormattingLibraryView.editorDragType, .fileURL])
        // 複数選択＝まとめて並べ替え・ストックへドラッグ・削除（ストックパネルと同じ流儀）
        stepsTable.allowsMultipleSelection = true
        // Xojo 版の見た目に寄せる: 左端揃え・角丸なしのストライプ（inset スタイルをやめる）
        stepsTable.style = .plain
        stepsTable.usesAlternatingRowBackgroundColors = true

        let scroll = NSScrollView()
        scroll.documentView = stepsTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)

        // 一覧の上下の区切り線（左右マージン 0 でベゼル枠をやめたため）
        let topLine = NSBox()
        let bottomLine = NSBox()
        for line in [topLine, bottomLine] {
            line.boxType = .separator
            line.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(line)
        }

        // 「未保存…」バッジ（セットポップアップの右。表示中セットにドラフトがある時だけ表示）
        dirtyButton.toolTip = String(localized: "Unsaved changes — click to save, revert, or save as")
        dirtyButton.target = self
        dirtyButton.action = #selector(dirtyButtonPressed(_:))
        dirtyButton.isHidden = true
        dirtyButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(dirtyButton)

        // ハンドルは最後に載せる＝両テーブルより手前でドラッグを受ける
        content.addSubview(sidebarResizeHandle)

        // 開閉で差し替える制約（applySidebarState でどちらか一方を有効化）
        rightPaneLeadingOpen = rightPane.leadingAnchor.constraint(
            equalTo: sidebarDivider.trailingAnchor)
        rightPaneLeadingClosed = rightPane.leadingAnchor.constraint(
            equalTo: content.leadingAnchor)
        sidebarWidthConstraint = sidebar.widthAnchor.constraint(equalToConstant: storedSidebarWidth)

        // セットポップアップの左端＝未保存バッジの有無で差し替える（refreshFooter で切替）。
        // 通常はペーン左端から／未保存時はバッジの右から。右端は常にペーン右端（＋−は
        // 2026-08-05 に下部バーへ移動済み）。間隔は 6pt（2026-07-26 ユーザー指定で 8→6）。
        setPopupLeadingToBadge = setPopup.leadingAnchor.constraint(
            equalTo: dirtyButton.trailingAnchor, constant: 6)
        setPopupLeadingToPane = setPopup.leadingAnchor.constraint(
            equalTo: rightPane.leadingAnchor, constant: 12)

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

            // サイドバートグル＝上段の左端。2026-07-26 に中段（セットポップアップの左）へ
            // 移して実機確認したが、**サイドバーはパネル全体の変化なので左上が最適**という
            // ユーザー判断でこの位置に戻した＝中段への移動を再提案しない。
            sidebarToggleButton.centerYAnchor.constraint(equalTo: selectionCheckbox.centerYAnchor),
            sidebarToggleButton.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor,
                                                         constant: 10),
            sidebarToggleButton.widthAnchor.constraint(equalToConstant: 22),
            sidebarToggleButton.heightAnchor.constraint(equalToConstant: 20),

            // サイドバーヘッダの「…」を右ペイン上段（トグル/チェックボックス）と横一直線に
            // 揃える＝ヘッダの高さはこの制約で決まる（2026-07-25 ユーザー指定）
            sidebar.headerButtonCenterY.constraint(equalTo: selectionCheckbox.centerYAnchor),

            selectionCheckbox.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            selectionCheckbox.leadingAnchor.constraint(
                equalTo: sidebarToggleButton.trailingAnchor, constant: 8),

            // 実行ボタンはウィンドウ幅に追随（チェックボックスからペーン右端まで）。
            // ☰を廃止（ステップ236）したぶん右へ広がった。
            runButton.centerYAnchor.constraint(equalTo: selectionCheckbox.centerYAnchor),
            runButton.leadingAnchor.constraint(equalTo: selectionCheckbox.trailingAnchor,
                                               constant: 8),
            runButton.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor,
                                                constant: -12),

            setPopup.topAnchor.constraint(equalTo: selectionCheckbox.bottomAnchor, constant: 10),
            // 右端は☰の左まで（間隔6pt＝ステップ236 以前の「実行↔☰」と同値）
            setPopup.trailingAnchor.constraint(equalTo: libraryMenuButton.leadingAnchor,
                                               constant: -6),
            // 左端は setPopupLeadingToBadge / …ToPane で差し替える（activate は下で初期状態を有効化）

            // 表示専用ラベル（ステップ292）＝ポップアップと同じ枠に重ねる。左端をポップアップに
            // 追従させるので、未保存バッジの出入りでも同じように動く。
            // ⚠️ ポップアップの**文字**は可視左端から 8pt 内側に描かれる（titleRect.x=11・
            //    frame は alignment rect より 3pt 外。実測）ので、開閉でセット名は 8pt 横に動く。
            //    ペーン左端 12pt の並び（バッジ・下部バー）と揃えるほうを採った。
            setNameLabel.leadingAnchor.constraint(equalTo: setPopup.leadingAnchor),
            setNameLabel.trailingAnchor.constraint(lessThanOrEqualTo: setPopup.trailingAnchor),
            setNameLabel.centerYAnchor.constraint(equalTo: setPopup.centerYAnchor),

            // 「…」＝ペーン右端（下部バーの「…」と同寸 28×20）
            libraryMenuButton.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor,
                                                        constant: -12),
            libraryMenuButton.centerYAnchor.constraint(equalTo: setPopup.centerYAnchor),
            libraryMenuButton.widthAnchor.constraint(equalToConstant: 28),
            libraryMenuButton.heightAnchor.constraint(equalToConstant: 20),

            // 「未保存…」バッジ＝**ペーン左端**（未保存時のみ表示。ステップ237 で右から移動＝
            // 操作系を左に寄せる。ポップアップはバッジのぶん右へ縮む）
            dirtyButton.centerYAnchor.constraint(equalTo: setPopup.centerYAnchor),
            dirtyButton.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor,
                                                 constant: 12),

            // 一覧は左右マージンなし（区切り線とストライプを端まで通す）
            topLine.topAnchor.constraint(equalTo: setPopup.bottomAnchor, constant: 10),
            topLine.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            scroll.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            bottomLine.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),

            // 下部バー（28pt。2026-08-05）＝[＋ − …]。空の12ptフッタ帯を置き換えた。
            // 線の高さ bottom-28 はサイドバーの barLine と同値＝左右で一直線に揃う。
            rightPane.bottomAnchor.constraint(equalTo: bottomLine.bottomAnchor, constant: 28),
            addRemoveButton.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor,
                                                     constant: 10),
            addRemoveButton.centerYAnchor.constraint(equalTo: bottomLine.bottomAnchor,
                                                     constant: 14),
            stepsMoreButton.leadingAnchor.constraint(equalTo: addRemoveButton.trailingAnchor,
                                                     constant: 8),
            stepsMoreButton.centerYAnchor.constraint(equalTo: addRemoveButton.centerYAnchor),
            stepsMoreButton.widthAnchor.constraint(equalToConstant: 28),
            stepsMoreButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        // ポップアップ左端の初期状態＝未保存バッジなし（ペーン左端から）。refreshFooter で切替。
        setPopupLeadingToPane.isActive = true

        applySidebarState(isSidebarVisible)
    }

    // MARK: - サイドバーの開閉

    private var isSidebarVisible: Bool {
        get { UserDefaults.standard.bool(forKey: DefaultsKey.sidebarVisible) }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.sidebarVisible) }
    }

    @objc private func toggleSidebar(_ sender: Any?) {
        let visible = !isSidebarVisible
        isSidebarVisible = visible
        applySidebarState(visible)
        adjustWindowFrame(forSidebarVisible: visible)
        if visible {
            // 開いた瞬間にポップアップの現在セットを選択して見せる（前回の選択解除などを残さず、
            // 所属グループがたたまれていれば展開する）
            sidebar.refresh(currentSetID: selectedSetID, revealCurrentSet: true)
        }
    }

    /// サイドバーの開閉をレイアウトへ反映する（ウィンドウ幅は変えない。
    /// 起動時は自動記憶されたフレームが開閉状態込みの幅なので、ここでは触らない）。
    ///
    /// **現在セット名は開閉に関わらず常に見える**＝サイドバーで区切りを選んだり選択解除しても
    /// 現在セットが分からなくならない（ユーザー要望 2026-07-11）。
    /// **ステップ292 で変わったのは「切替できるかどうか」だけ**＝開時は表示専用のラベル、
    /// 閉時は従来どおり切替できるポップアップ。**切替口は常にちょうど1つ**になる。
    private func applySidebarState(_ visible: Bool) {
        sidebar.isHidden = !visible
        sidebarDivider.isHidden = !visible
        sidebarResizeHandle.isHidden = !visible
        // 中段の差し替え（ステップ292）。ポップアップは**外さずに隠す**＝中段の高さが保たれ、
        // 一覧が上下に跳ねない（理由は setNameLabel の宣言のコメント）。
        setPopup.isHidden = visible
        setNameLabel.isHidden = !visible
        rightPaneLeadingOpen.isActive = false
        rightPaneLeadingClosed.isActive = false
        (visible ? rightPaneLeadingOpen : rightPaneLeadingClosed).isActive = true
        let sidebarSpan = sidebarWidthConstraint.constant + 1
        window?.contentMinSize = NSSize(width: 260 + (visible ? sidebarSpan : 0), height: 200)
    }

    /// 開閉時にウィンドウ幅を±サイドバー幅して、右ペインの画面上の位置と幅を保つ（左へ広げる。
    /// 画面左端に収まらないぶんは右へ広がる）。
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

    // MARK: ライブラリの引き出し（「…」。2026-08-21）

    @objc private func libraryButtonPressed(_ sender: Any?) {
        toggleLibraryDrawer()
    }

    /// 「…」＝引き出しの開閉。**パネルの右横**へ開く＝パネルに重ねるとドロップ先の
    /// ステップ一覧が隠れて「狙った位置へドラッグ挿入」が死ぬため。
    /// 上端＝パネル上端・高さ＝中身（画面下端で止める）・画面右端では左へ回り込む
    /// （配置の詳細は LibraryDrawer。2026-10-16・ステップ329 で NSPopover から置き換え）。
    /// 閉じると onClose で「…」の押下表示が戻る（閉じるのは「…」の再クリック・Esc・
    /// パネルを閉じたときだけ）。
    private func toggleLibraryDrawer() {
        if libraryDrawer.isShown {
            libraryDrawer.close()
            return
        }
        guard let window else { return }
        libraryDrawer.show(from: libraryMenuButton, in: window)
        libraryMenuButton.isActive = true
    }

    // MARK: サイドバー幅のリサイズ（区切り線のドラッグ）

    /// 記憶された幅（未設定・不正値は既定幅）。
    private var storedSidebarWidth: CGFloat {
        let stored = CGFloat(UserDefaults.standard.double(forKey: DefaultsKey.sidebarWidth))
        return stored >= FormattingSetsSidebar.minWidth ? stored : FormattingSetsSidebar.defaultWidth
    }

    /// ドラッグ中の幅更新。ウィンドウ幅は変えず右ペイン側が伸縮する。
    /// 右ペインの最小幅 260 を割らない範囲にクランプする。
    private func resizeSidebar(toWidth proposed: CGFloat) {
        guard let content = window?.contentView else { return }
        let maxWidth = max(FormattingSetsSidebar.minWidth, content.bounds.width - 1 - 260)
        sidebarWidthConstraint.constant = min(max(proposed, FormattingSetsSidebar.minWidth),
                                              maxWidth)
    }

    private func sidebarResizeEnded() {
        UserDefaults.standard.set(Double(sidebarWidthConstraint.constant),
                                  forKey: DefaultsKey.sidebarWidth)
        applySidebarState(isSidebarVisible)   // contentMinSize を新しい幅で更新
    }

    // MARK: ウィンドウグループからの記録・再現

    /// ウィンドウグループが記録する開閉状態。
    var isSidebarOpen: Bool { isSidebarVisible }

    /// ウィンドウグループの再現用。**ウィンドウ幅は変えない**＝グループのフレームは開閉状態
    /// 込みの幅を記録しているので、ここで足し引きすると二重になる（toggleSidebar との違い）。
    func setSidebarOpen(_ visible: Bool) {
        guard isSidebarVisible != visible else { return }
        isSidebarVisible = visible
        applySidebarState(visible)
        if visible {
            sidebar.refresh(currentSetID: selectedSetID, revealCurrentSet: true)
        }
    }

    // MARK: - Store との同期

    /// Store の内容からポップアップ・一覧・フッタを組み立て直す。
    private func refreshFromStore() {
        let store = FormattingStore.shared

        // 選択セットの妥当性（削除されていたら先頭のセットへ）
        if selectedSetID.flatMap({ store.set(withID: $0) }) == nil {
            selectedSetID = store.sets.first?.id
        }

        // ポップアップ（ドラフトを持つセットは ● 印。グループは選択不可の見出し＋
        // 所属セットを字下げ＝切替は今までどおり 1 クリックで完結。仕様 §12.5）
        setPopup.removeAllItems()
        let menu = NSMenu()
        menu.autoenablesItems = false
        func addSetItem(_ set: FormatSet, indented: Bool) {
            let title = set.isDirty ? "● " + set.name : set.name
            let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            menuItem.representedObject = set.id
            menuItem.isEnabled = true
            menuItem.indentationLevel = indented ? 1 : 0
            menu.addItem(menuItem)
        }
        for item in store.items {
            switch item {
            case .separator:
                menu.addItem(.separator())   // 旧形式読み込み直後の保険（通常は存在しない）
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
        if let id = selectedSetID,
           let index = menu.items.firstIndex(where: { $0.representedObject as? UUID == id }) {
            setPopup.selectItem(at: index)
        }
        // ボタンの面は「名前だけ」（ステップ294）。● は**メニューの中だけ**の印（どのセットに
        // ドラフトがあるかを開いて見分ける用）で、現在セットの未保存は左の赤丸が受け持つ。
        // NSPopUpButton の面は既定で選択項目の題名をそのまま出す＝● が面にも漏れていたので、
        // 面専用の項目（usesItemFromMenu = false）で名前だけを出す。
        // ⚠️ この設定では selectItem しても面は変わらない＝refresh のたびにここで差し替える
        //    （メニューの差し替えで設定が戻るかどうかに依存しないよう、毎回ここで設定する）。
        if let cell = setPopup.cell as? NSPopUpButtonCell {
            cell.usesItemFromMenu = false
            cell.menuItem = NSMenuItem(title: currentSet?.name ?? "", action: nil, keyEquivalent: "")
        }
        // 表示専用ラベル（サイドバー開時。ステップ292）にも同じ現在セット名を出す（● は付けない）。
        setNameLabel.stringValue = currentSet?.name ?? ""

        sidebar.refresh(currentSetID: selectedSetID)
        // ライブラリの入れ子参照カテゴリ（セットの増減・改名・現在セットのグレー）を追従させる
        library.reloadCatalog()
        // 実行結果は「実行した時点のステップ列」のもの＝列が変わっていたら破棄する
        // （編集・並べ替え・追加削除・ON/OFF・ドラフト破棄などあらゆる変更経路をここで一括して拾う）
        if !runOutcomes.isEmpty, currentSteps != runSteps { clearRunResult() }
        stepsTable.reloadData()
        refreshFooter()
    }

    /// 未保存バッジ（ポップアップ右）と＋−の有効状態を更新する。
    private func refreshFooter() {
        let isDirty = currentSet?.isDirty ?? false
        dirtyButton.isHidden = !isDirty
        // ポップアップの左端を差し替える（未保存＝バッジの右から／通常＝ペーン左端から）。
        // 使いたい側を有効化する前に反対側を無効化して制約衝突を避ける。
        if isDirty {
            setPopupLeadingToPane.isActive = false
            setPopupLeadingToBadge.isActive = true
        } else {
            setPopupLeadingToBadge.isActive = false
            setPopupLeadingToPane.isActive = true
        }
        addRemoveButton.canRemove = selectedStepIndex() != nil
    }

    // MARK: - ステップ列の変更（すべてドラフト経由）

    /// 現在のステップ列を書き換えてドラフトとして永続化する。
    private func modifySteps(_ transform: (inout [FormatStep]) -> Void) {
        guard var set = currentSet else { return }
        var steps = set.displaySteps
        transform(&steps)
        set.setDraft(steps)
        FormattingStore.shared.update(set)   // didChange 通知経由で UI が追従する
    }

    // MARK: - 上段・中段のアクション

    @objc private func selectionCheckboxChanged(_ sender: NSButton) {
        // 共有スイッチへ書く＝チェックパネル側のチェックボックスも通知で追随する（ステップ274）
        SelectionScope.isOn = (sender.state == .on)
    }

    /// 表示専用ラベル（サイドバー開時）のクリック＝**切替はしない**。サイドバー上の現在セットを
    /// 表示する（たたまれたフォルダは開いてスクロール）＝ステップ292。
    /// 長く「中段を押して切り替える」手が染みついているので、空振りさせず切替口の場所を指す。
    @objc private func setNameLabelClicked() {
        sidebar.refresh(currentSetID: selectedSetID, revealCurrentSet: true)
    }

    @objc private func setPopupChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? UUID else { return }
        selectedSetID = id
        clearRunResult()
        refreshFromStore()
    }

    /// ＋＝検索置換の行エディタを開く（ライブラリの「検索置換…」と同じ機能。
    /// **機能の重複は承知のうえでユーザー確定 2026-08-06**＝いちばん使う追加を1クリックで出す）。
    /// 挿入位置は選択行の直後（未選択なら末尾）＝ライブラリのダブルクリックと同じ。
    /// ※ 組み込み項目の追加はライブラリ面（ヘッダのセグメントで切り替える）。
    ///   種別メニューは 2026-08-05 に全廃済み＝＋がメニューを開くことはもう無い。
    private func addStepPressed() {
        guard currentSet != nil else { NSSound.beep(); return }
        openStepEditor(replacingIndex: nil)
    }

    /// 下部バー「…」＝選択行を複製（種別メニュー末尾から移設。ボタン式ポップオーバー
    /// ＝破壊的でない操作だが、パネル内の「…」の流儀（サイドバー・ストック）に揃える）。
    @objc private func showStepsActionsPopover(_ sender: NSButton) {
        stepsActionsPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = StepsActionsViewController(
            hasSelection: selectedStepIndex() != nil,
            canSaveToStock: !selectedFindReplaceSteps().isEmpty,
            onDuplicate: { [weak self] in
                self?.stepsActionsPopover?.close()
                self?.duplicateSelectedRow(nil)
            },
            onSaveToStock: { [weak self] in
                self?.stepsActionsPopover?.close()
                self?.saveSelectedRowsToStock()
            })
        stepsActionsPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    private func removeStepPressed(_ sender: Any?) {
        let rows = stepsTable.selectedRowIndexes
        guard !rows.isEmpty else { NSSound.beep(); return }
        modifySteps { steps in
            // 後ろから消せば処理中の行番号がずれない
            for index in rows.sorted().reversed() where steps.indices.contains(index) {
                steps.remove(at: index)
            }
        }
        // 削除後の選択（Xojo 版踏襲: 先頭の消えた位置＝新しい最終行を超えたら最終行へ）
        let newCount = currentSteps.count
        if newCount > 0, let first = rows.first {
            selectRow(min(first, newCount - 1))
        }
    }

    /// 選択中の行の steps 内 index（未選択なら nil）。
    private func selectedStepIndex() -> Int? {
        let row = stepsTable.selectedRow
        return row >= 0 ? row : nil
    }

    /// 行を選択する（範囲外は無視）。
    private func selectRow(_ index: Int) {
        guard currentSteps.indices.contains(index) else { return }
        stepsTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    }

    // MARK: - 実行

    @objc func runPressed(_ sender: Any?) {
        runFormatting()
    }

    /// ツール > 整形を実行（⌘R）からも呼ばれる。パネル表示中のみ有効（メニュー側で検証）。
    func runFormatting() {
        // 「実行を押した時点で前回の結果は必ず消える」＝以降どの経路で早期 return しても、
        // 実行されていない結果が行右端に残らない（ステップ201）。個別の return に消し込みを
        // 足す方式は 3 経路とも漏れていた＝対象なし・文書ウィンドウなし・エンジン例外。
        runNoteBadge.close()
        clearRunResult()
        stepsTable.reloadData()

        guard let textView = Self.targetTextView() else { NSSound.beep(); return }
        let useSelection = selectionCheckbox.state == .on
        let fullText = textView.string as NSString
        let selectedRange = textView.selectedRange()
        let targetRange = useSelection ? selectedRange : NSRange(location: 0, length: fullText.length)
        let targetText = fullText.substring(with: targetRange)
        guard !targetText.isEmpty else {
            // 選択範囲 ON でキャレットだけのとき／空の文書を全文で実行したとき、の両方がここへ来る。
            // ビープだけでは「押したのに何も起きない」としか読めないので理由を出す
            // （メッセージと重複するのでビープは鳴らさない。ユーザー確定 2026-07-31）。
            showRunNote(String(localized: "No characters in\nthe target range."))
            return
        }

        let store = FormattingStore.shared
        var engine = FormattingEngine()
        // CheckupWarningChar ステップ＝チェックリストの ON 項目での一括判定を注入する。
        // どのリストかはステップの指定（無指定＝選択中のリスト）。見つからなければ nil を返す
        // ＝エンジンは実行せず `.checkupListMissing` にする（勝手に別リストで代用しない）。
        engine.checkupCommon = { text, listID, listName in
            let store = CheckupStore.shared
            guard let list = store.resolveList(id: listID, name: listName) else { return nil }
            return CheckupEngine.hasAnyMatch(in: text, items: store.enabledItems(in: list))
        }
        let result: FormattingEngine.RunResult
        do {
            result = try engine.run(text: targetText, steps: currentSteps) { ref in
                store.set(withID: ref)?.savedSteps   // 入れ子は保存済み定義（仕様 §2.3）
            }
        } catch {
            // パネルのシートで出す＝表示中に他のパネルが一斉に消えない（2026-07-19）
            if let window {
                UkigamiAlert.beginSheet(on: window, title: String(localized: "Formatting failed"),
                                        message: error.localizedDescription,
                                        buttons: [String(localized: "OK")]) { _ in }
            }
            return
        }

        // `!=` は正準等価＝NFC 合成だけの変化を「変化なし」と誤判定して反映をスキップしてしまう
        let changed = !FormattingEngine.literallyEqual(result.text, targetText)
        if changed {
            applyResult(result.text, to: textView, range: targetRange,
                        oldTargetText: targetText, previousSelection: selectedRange,
                        useSelection: useSelection)
        }
        showRunResults(result, targetWindow: textView.window)

        // CheckupWarningChar ステップが特定文字を検出していたらチェックパネルを開き、
        // **そのまま検出まで走らせる**（ステップ286・2026-09-01 ユーザー確定＝「自動検出する」の
        // ON/OFF に関係しない。特定文字があると分かっている状態で空のパネルを出しても用をなさない。
        // 確認パネル仕様 §6.3・§7.3）。判定に使ったリストが選択中と違うなら、**そのリストへ
        // 切り替えてから**出す＝パネルの検出結果が整形の判定と一致する（2026-08-03 ユーザー確定）。
        if let detected = firstCheckupDetection(in: result) {
            if let list = CheckupStore.shared.resolveList(id: detected.checkupListID,
                                                          name: detected.checkupListName),
               list.name != CheckupStore.shared.currentSetName {
                CheckupStore.shared.applySet(named: list.name)
            }
            // 対象ウインドウは整形を実行した本人が指名する（パネルを前面に出したあとで
            // `currentDocument` に聞き直すと取り違え得るため。ステップ279 追記1 と同じ手当て）
            CheckupPanelController.shared.showForWarning(in: textView.window)
        } else if hasCheckupNoDetection(in: result) {
            // 「なし」だったとき＝**開いていればリセット**する（ステップ287・2026-09-01 ユーザー指示）。
            // 前の検出結果が残ったままだと「整形は『なし』と言っているのにパネルには結果がある」
            // 状態になり読み違えるため。**閉じているなら何もしない**＝この経路では開かない。
            CheckupPanelController.shared.resetIfVisible()
        }
    }

    /// 特定文字を検出した最初の CheckupWarningChar ステップ（無ければ nil）。
    /// reports は showRunResults と同じ並び＝**有効ステップと実行順で1対1**。
    /// ⚠️ 入れ子参照（UserSet）の中の CheckupWarningChar は**そもそも実行されない**
    /// （ステップ286 でエンジン側が depth > 0 なら `.skipped`。親の reports に出ず
    /// パネルも開かないため、判定するだけ無駄だった。整形仕様 §16.3）。
    private func firstCheckupDetection(in result: FormattingEngine.RunResult) -> FormatStep? {
        for (step, report) in zip(currentSteps.filter(\.isEnabled), result.reports) {
            if case .checkup(true) = report.outcome { return step }
        }
        return nil
    }

    /// CheckupWarningChar ステップが1つでも**「なし」**を返したか（ステップ287）。
    /// ⚠️ `.checkupListMissing`（指定リストが見つからない＝**判定していない**）は含めない
    /// ＝「なし」ではないので、チェックパネルをリセットする理由にならない。
    /// 検出ありと「なし」が混ざるときは**検出ありが優先**（呼び出し側が if / else if で分けている）。
    private func hasCheckupNoDetection(in result: FormattingEngine.RunResult) -> Bool {
        result.reports.contains { report in
            if case .checkup(false) = report.outcome { return true }
            return false
        }
    }

    /// 結果を本文へ反映する（Undo は整形 1 回で 1 まとまり。変化なしなら呼ばれない）。
    /// 検索パネル「すべて置換」と同じく、**見えていた内容が同じ画面位置に来るよう**手当てする
    /// （置換前に可視領域先頭を内容基準で記録 → 反映後にスクロールを合わせ直す）。
    private func applyResult(_ newText: String, to textView: UkigamiNSTextView,
                             range: NSRange, oldTargetText: String,
                             previousSelection: NSRange, useSelection: Bool) {
        guard textView.shouldChangeText(in: range, replacementString: newText) else { return }

        // 置換前に「見えていた先頭行」をアンカーとして記録し、old→new の文字位置写像を用意する。
        let anchor = textView.viewportAnchor()
        let map = TextLocationMapper.make(range: range, oldTarget: oldTargetText, newTarget: newText)

        textView.textStorage?.replaceCharacters(in: range, with: newText)
        textView.didChangeText()
        textView.breakUndoCoalescing()
        // この編集の Undo/Redo でも表示位置を維持する印（同じ Undo グループへ登録。ステップ109）
        textView.markUndoGroupAsViewportPreserving()

        let newLength = (newText as NSString).length
        if useSelection {
            // 選択範囲モード＝結果を選択し直す（同じ範囲に続けて別セットを実行できる）
            textView.setSelectedRange(NSRange(location: range.location, length: newLength))
        } else {
            // 全文モード＝キャレットは先頭へ飛ばさず元位置へ追従させる
            let docLength = (textView.string as NSString).length
            let caret = min(max(0, map(previousSelection.location)), docLength)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }

        // 見えていた内容が同じ画面位置に来るようスクロールを合わせ直す。
        // （アンカーの記録・復元は ViewportAnchor.swift に共通化＝検索パネル「すべて置換」と共用）
        textView.restoreViewport(anchor, mappedBy: map)
    }

    // 表示位置の維持に使う old→new 位置写像（TextLocationMapper）と LineAnchorMap は
    // ViewportAnchor.swift に共通化（エディタの Undo/Redo でも使うため。ステップ109）。

    /// 実行結果を各ステップ行の右端に出す（チェックパネルの件数表示と同流儀＝対象のそばに表示。
    /// フッタの合計とその内訳ポップオーバーは一覧の複製だったため廃止。ユーザー確定 2026-07-24）。
    /// 件数は出さない＝ステップ種別ごとに単位が違い合計に意味がないため、置換の有無だけを
    /// 示す（「置換なし」と絞れば確認項目の「検出」と主張が衝突しない）。
    /// エンジンの reports は有効ステップに対して実行順で並ぶ＝有効ステップと順に突き合わせる。
    private func showRunResults(_ result: FormattingEngine.RunResult, targetWindow: NSWindow?) {
        runTargetWindow = targetWindow
        runSteps = currentSteps
        var reportIndex = 0
        runOutcomes = runSteps.map { step in
            guard step.isEnabled, result.reports.indices.contains(reportIndex) else { return nil }
            defer { reportIndex += 1 }
            return result.reports[reportIndex].outcome
        }
        stepsTable.reloadData()
    }

    /// 行右端の結果文字列（未実行・無効ステップは nil＝空欄）。
    private func runResultText(forRow row: Int) -> String? {
        guard runOutcomes.indices.contains(row), let outcome = runOutcomes[row] else { return nil }
        switch outcome {
        case .replaced(let replaced):
            return replaced ? String(localized: "replaced") : String(localized: "none")
        case .checkup(let found):
            return found ? String(localized: "detected") : String(localized: "none")
        case .checkupListMissing:
            return String(localized: "no checklist")
        case .skipped:
            return String(localized: "not implemented")
        }
    }

    private func clearRunResult() {
        runSteps = []
        runOutcomes = []
        runTargetWindow = nil
    }

    /// 実行できなかった理由を実行ボタンの**右**へ赤いバッジで出す（ステップ201→285→285 追記2→353）。
    /// 部品は Glow Ai から移植した `BadgePopoverController`（背景＝赤・文字＝白）。
    /// 閉じ方は「どこかをクリック」＋「3秒で自動フェード」の2つ（追記1）。
    /// 右は中段 ⊞ の引き出し（ライブラリ・パネルの右横）と同じ場所＝285 追記2 で「下敷きになる」
    /// として一度左へ移したが、ステップ353 で右へ戻した。現在はバッジが引き出しの**上**に出る（実機確認）。
    /// 画面右端に寄っていて入らないときは、部品側が左→下→上の順にフォールバックする。
    private func showRunNote(_ text: String) {
        runNoteBadge.show(message: text, edge: .trailing, color: badgePopoverWarningColor,
                          relativeTo: runButton, autoCloseAfter: 3, dismissOnMouseMove: 8)
    }

    /// 対象＝最前面の文書ウィンドウのエディタ（FindPanelController と同じ流儀）。
    private static func targetTextView() -> UkigamiNSTextView? {
        guard let document = UkigamiNSDocument.frontmostForPanels,
              let contentView = document.windowControllers.first?.window?.contentView else {
            return nil
        }
        return findEditor(in: contentView)
    }

    private static func findEditor(in view: NSView) -> UkigamiNSTextView? {
        if let editor = view as? UkigamiNSTextView { return editor }
        for subview in view.subviews {
            if let editor = findEditor(in: subview) { return editor }
        }
        return nil
    }

    // MARK: - フッタのアクション

    /// NSMenu だと「押して離した位置の項目が実行」されるため、パネルが画面端にあると
    /// メニューが反転してカーソル直下の項目（保存＝取り消し不可）が暴発しうる。
    /// ボタン式ポップオーバーなら同じボタン上で押して離す明示クリックが必要＝
    /// 構造的に誤操作が起きない（2026-07-11 ユーザー決定）。
    @objc private func dirtyButtonPressed(_ sender: NSButton) {
        dirtyPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = DirtyActionsViewController(
            note: String(localized: "Save overwrites the saved formatting set. This cannot be undone."),
            onSave: { [weak self] in
                self?.dirtyPopover?.close()
                self?.saveDraft(nil)
            },
            onRevert: { [weak self] in
                self?.dirtyPopover?.close()
                self?.revertDraft(nil)
            },
            onSaveAs: { [weak self] in
                self?.dirtyPopover?.close()
                self?.saveAs(nil)
            })
        dirtyPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    @objc private func newSet(_ sender: Any?) {
        guard let window else { return }
        FormattingNameSheet.begin(on: window, title: String(localized: "New Formatting Set"),
                                  initialName: "",
                                  isNameTaken: { FormattingStore.shared.isSetNameTaken($0) })
        { [weak self] name in
            guard let self, let name else { return }
            let id = FormattingStore.shared.addSet(named: name)
            self.selectedSetID = id
            self.clearRunResult()
            self.refreshFromStore()
        }
    }

    @objc private func saveDraft(_ sender: Any?) {
        guard let id = selectedSetID else { return }
        FormattingStore.shared.commitDraft(setID: id)
    }

    @objc private func revertDraft(_ sender: Any?) {
        guard let id = selectedSetID else { return }
        FormattingStore.shared.discardDraft(setID: id)
    }

    /// 別名で保存＝見えている状態を新しいセットとして作り、そちらへ切り替える
    /// （新セットは元セットの直後＝同じフォルダ内に入る）。
    ///
    /// ⚠️ **元のセットには触らない**＝未保存の変更（●）があればそのまま残る。
    /// 2026-08-02 ユーザー確定（ステップ214）。それまでは「元セットのドラフトを破棄して
    /// 保存済みへ戻す」書類アプリ流の Save As だったが、**乱暴で引っかかる**という判断で
    /// 整形・チェックの全経路をこの意味に統一した（`CheckupStore.saveCurrentAs` も同じ）。
    @objc private func saveAs(_ sender: Any?) {
        guard let window, let source = currentSet else { return }
        // 別名で保存＝元の名前も「使用中」＝そのままでは保存できない（同名防止）
        FormattingNameSheet.begin(on: window, title: String(localized: "Save As"),
                                  initialName: source.name,
                                  isNameTaken: { FormattingStore.shared.isSetNameTaken($0) })
        { [weak self] name in
            guard let self, let name else { return }
            let store = FormattingStore.shared
            let newID = store.addSet(named: name, steps: source.displaySteps, afterID: source.id)
            self.selectedSetID = newID
            self.clearRunResult()
            self.refreshFromStore()
        }
    }

    /// 名称を変更＝現在セットの改名（☰再設置＝2026-07-20 で復活。シートは別名で保存と同じ。
    /// 自身の現名は「使用中」にしない＝変更なしでも確定できる。確認パネルの renameSet と同型）。
    /// サイドバーのダブルクリック改名（インライン編集）も従来どおり使える。
    @objc private func renameSet(_ sender: Any?) {
        guard let window, let source = currentSet else { return }
        FormattingNameSheet.begin(on: window, title: String(localized: "Change Name"),
                                  initialName: source.name,
                                  isNameTaken: {
                                      FormattingStore.shared.isSetNameTaken($0,
                                                                            excludingID: source.id)
                                  })
        { name in
            guard let name else { return }
            FormattingStore.shared.renameSet(id: source.id, to: name)   // 通知経由で表示更新
        }
    }

    @objc private func duplicateSelectedRow(_ sender: Any?) {
        guard let index = selectedStepIndex() else { NSSound.beep(); return }
        modifySteps { steps in
            steps.insert(steps[index], at: index + 1)
        }
        selectRow(index + 1)
    }

    /// 選択行のうち**検索置換行だけ**を返す（ストックへ持ち出せるのはこれだけ＝ドラッグと同じ規則。
    /// 組み込み変換・入れ子参照はストックに置けない）。
    private func selectedFindReplaceSteps() -> [FormatStep] {
        stepsTable.selectedRowIndexes.compactMap { row in
            guard currentSteps.indices.contains(row) else { return nil }
            let step = currentSteps[row]
            guard case .findReplace = step.kind else { return nil }
            return step
        }
    }

    /// 「…」＞「ストックへ保管」＝選択中の検索置換行をストック（整形項目タブ）の**トップレベル末尾**へ
    /// コピーする（ステップ270）。着地はドラッグでの持ち出しと同じ**コピー・即保存**で、位置だけ
    /// 検索パネルからの保管と同じ「末尾」になる（狙った位置に入れたいときは従来どおりドラッグ）。
    /// 保管後はストックパネルを出して新しい行を選択する＝何も起きないように見える状態を作らない。
    private func saveSelectedRowsToStock() {
        let steps = selectedFindReplaceSteps()
        guard !steps.isEmpty else { NSSound.beep(); return }
        var newIDs: [UUID] = []
        StockStore.shared.modifyFormat { tree in
            newIDs = tree.insert(steps, atTopLevel: tree.entries.count)
        }
        StockPanelController.shared.reveal(tab: .format, select: Set(newIDs))
    }

    // ※「すべてチェック」「すべて外す」（checkAll / uncheckAll）はフッタ「…」廃止
    //   （2026-07-20）に伴い不要と判断して削除。

    // MARK: - ライブラリからの挿入（旧・種別メニュー）

    // ※ 種別メニュー（buildKindMenu／KindChoice／kindChosen／findReplaceChosen）は
    //   2026-08-05 に全廃＝サイドバーのライブラリ面（FormattingLibraryView）へ置き換え。
    //   「既存行の種別変更」も同時に廃止（ユーザー確定 2026-08-05）＝種別を変えたいときは
    //   ライブラリから入れ直して古い行を削除する。組み込み行のダブルクリックは何もしない。

    /// 新しい行を選択行の直後（未選択なら末尾）に追加して選択する。
    private func insertNewStep(_ step: FormatStep) {
        let insertIndex = (selectedStepIndex().map { $0 + 1 }) ?? currentSteps.count
        modifySteps { steps in
            steps.insert(step, at: min(insertIndex, steps.count))
        }
        selectRow(insertIndex)
    }

    /// 検索置換の行エディタ。`replacingIndex` が nil なら確定時に新規行として追加する
    /// （挿入位置は `insertAt` 指定＝ライブラリの「検索置換…」をドロップした位置。
    /// 無指定なら選択行の直後）。
    private func openStepEditor(replacingIndex: Int?, insertAt: Int? = nil) {
        guard let window else { return }
        let existing = replacingIndex.flatMap { index -> FormatStep? in
            guard currentSteps.indices.contains(index) else { return nil }
            return currentSteps[index]
        }
        FormattingStepEditor.begin(on: window, step: existing) { [weak self] edited in
            guard let self, let edited else { return }
            if let index = replacingIndex {
                self.modifySteps { steps in
                    guard steps.indices.contains(index) else { return }
                    steps[index] = edited
                }
            } else if let at = insertAt {
                // エディタ表示中にステップ列が変わりうる＝確定時の列長でクランプする
                var clamped = at
                self.modifySteps { steps in
                    clamped = min(at, steps.count)
                    steps.insert(edited, at: clamped)
                }
                self.selectRow(clamped)
            } else {
                self.insertNewStep(edited)
            }
        }
    }

    // MARK: - 一覧のダブルクリック（編集）

    /// 検索置換行＝行エディタ（従来どおり＝パネル上で即編集できることは守る。ステップ218）。
    /// 組み込み・入れ子参照行＝**同じカテゴリの項目をメニューで出し、選んだものに差し替える**
    /// （2026-10-12 ユーザー要望。ステップ235 の「種別変更の全廃」をカテゴリ内に限って戻した）。
    /// メニューの中身はライブラリのカタログ（`FormattingLibraryView.replacementMenu`）。
    /// カテゴリに属さない項目・項目が1つのカテゴリは従来どおり何もしない。
    @objc private func tableDoubleClicked(_ sender: Any?) {
        let row = stepsTable.clickedRow
        guard currentSteps.indices.contains(row) else { return }
        let step = currentSteps[row]
        if case .findReplace = step.kind {
            openStepEditor(replacingIndex: row)
            return
        }
        // replacementMenu は毎回プロバイダから組み直す＝グレーアウト・リスト名は常に最新
        guard let menu = library.replacementMenu(for: step, onChoose: { [weak self] chosen in
            self?.replaceStep(at: row, original: step, with: chosen)
        }) else { return }
        // 行の真下・左端揃えで出す。一覧は flipped＝行の下端は maxY（§1.3.1）。
        // 画面下端で入らないときの上への逃がしはしない（2026-10-12 ユーザー確定＝AppKit 任せ）。
        // ダブルクリックの追跡（マウスアップ）を抜けてから開く＝離した位置の項目を拾わない。
        let rowRect = stepsTable.rect(ofRow: row)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: rowRect.minX, y: rowRect.maxY),
                       in: self.stepsTable)
        }
    }

    /// 差し替え。メニュー表示中に一覧が変わった（行がずれた）ときは何もしない。
    /// 引き継ぐのはチェックの ON/OFF だけ（組み込み行の表示名は種別で決まる固定名）。
    private func replaceStep(at row: Int, original: FormatStep, with chosen: FormatStep) {
        var replacement = chosen
        replacement.isEnabled = original.isEnabled
        modifySteps { steps in
            guard steps.indices.contains(row), steps[row] == original else { return }
            steps[row] = replacement
        }
        selectRow(row)
    }
}

// MARK: - サイドバー幅のドラッグハンドル

/// サイドバーの縦区切り線に重ねる透明ビュー。左右リサイズカーソルを出し、
/// ドラッグ量（開始位置からの差分）をコールバックで渡す。
/// NSSplitView は使わない＝プログラム生成＋Auto Layout では autosave 復元が効かない前例
/// （確認パネル・ステップ80）があるため、幅は自前の UserDefaults キーで管理する。
/// ※ internal＝チェックパネルのサイドバーと共用（ステップ188・2026-07-26）。
@MainActor
final class SidebarResizeHandle: NSView {

    var onDragBegan: (() -> Void)?
    /// ドラッグ開始位置からの X 差分（pt）
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private var dragStartX: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartX = event.locationInWindow.x
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag?(event.locationInWindow.x - dragStartX)
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnded?()
    }
}

// MARK: - カスタム項目のマーク（整形パネル・ストックパネル共通）

/// カスタム項目（ユーザーが作ったもの）を示す紫マークの共通仕様。
/// 紫＝「ユーザーが作ったもの」の印、形＝種別（検索置換=ドット・セット参照=link・組み込み=無印）。
/// 色は1色に絞り、種別の区別は形に担わせる＝色覚特性に依存しない（2026-07-11 ユーザー決定）。
@MainActor
enum StepKindMark {
    static let color: NSColor = .systemPurple
    static let width: CGFloat = 16
    static let textGap: CGFloat = 3

    static func image(for kind: StepKind) -> NSImage? {
        let name: String
        let pointSize: CGFloat
        switch kind {
        case .findReplace:
            name = "circle.fill"
            pointSize = 9.5
        case .userSet:
            name = "link"
            pointSize = 10
        case .builtin, .alphabetFullUpTo:
            return nil
        }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        return NSImage(systemSymbolName: name,
                       accessibilityDescription: FormatStep.localizedKindName(kind))?
            .withSymbolConfiguration(config)
    }
}

// MARK: - NSTableViewDataSource / Delegate

extension FormatPanelController: NSTableViewDataSource, NSTableViewDelegate {

    private static let dragType = NSPasteboard.PasteboardType("com.monokano.ukigami.formatstep")

    func numberOfRows(in tableView: NSTableView) -> Int {
        currentSteps.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard currentSteps.indices.contains(row) else { return nil }
        let step = currentSteps[row]
        let identifier = NSUserInterfaceItemIdentifier("stepCell")
        let cell: StepCellView
        if let reused = tableView.makeView(withIdentifier: identifier,
                                           owner: self) as? StepCellView {
            cell = reused
        } else {
            cell = StepCellView(checkboxTarget: self,
                                checkboxAction: #selector(stepCheckboxToggled(_:)))
            cell.identifier = identifier
        }
        cell.configure(with: step, result: runResultText(forRow: row))
        return cell
    }

    /// ステップ行セル。種別は名前の前のマーク（`StepKindMark`）で示し、文字色は状態専用にする
    /// （無効=グレー、参照切れ=取り消し線）。Xojo 版 §3.4 の文字色による種別分け（紫/茶）は
    /// 廃止＝色が種別と状態の二役を担い、行選択のハイライトとも衝突するため（2026-07-11）。
    /// 固定色の attributed text は選択で自動反転しないので、backgroundStyle に追従して
    /// マーク・文字とも引き直す。
    private final class StepCellView: NSTableCellView {

        private let checkbox: NSButton
        private let markView = NSImageView()
        private let resultField = NSTextField(labelWithString: "")
        private var markWidthConstraint: NSLayoutConstraint!
        private var textGapConstraint: NSLayoutConstraint!

        private var title = ""
        private var hasMark = false
        private var stepEnabled = true
        private var strikethrough = false

        init(checkboxTarget: AnyObject?, checkboxAction: Selector) {
            checkbox = NSButton(checkboxWithTitle: "", target: checkboxTarget,
                                action: checkboxAction)
            checkbox.controlSize = .small
            super.init(frame: .zero)
            // タイトル無しチェックボックスは content hugging が低く、横の余白を全部吸って
            // 幅が伸び、本文ラベルを右へ押しやってしまう（＝リストが右寄せに見える原因）。
            // 固有幅で止め、余白は本文フィールド側に取らせて本文を左揃えにする。
            checkbox.setContentHuggingPriority(.required, for: .horizontal)
            checkbox.setContentCompressionResistancePriority(.required, for: .horizontal)
            checkbox.translatesAutoresizingMaskIntoConstraints = false
            addSubview(checkbox)

            markView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(markView)

            let field = NSTextField(labelWithString: "")
            field.font = NSFont.systemFont(ofSize: 12)
            field.lineBreakMode = .byTruncatingTail
            // 幅が足りないとき折り返さず末尾を「…」で省略する。attributedStringValue で
            // テキストを差し替えると field 側の lineBreakMode が無視されるため、単一行モードを
            // 併用し、省略指定は属性文字列の paragraphStyle 側でも与える（applyColors 参照）。
            field.usesSingleLineMode = true
            field.cell?.truncatesLastVisibleLine = true
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
            textField = field

            // 実行結果（右端。チェックパネルの件数バッジと同位置の流儀）。固有幅で止め、
            // 幅が足りないときは本文側を「…」省略させる
            resultField.font = NSFont.systemFont(ofSize: 11)
            resultField.setContentHuggingPriority(.required, for: .horizontal)
            resultField.setContentCompressionResistancePriority(.required, for: .horizontal)
            resultField.translatesAutoresizingMaskIntoConstraints = false
            addSubview(resultField)

            // 無印（組み込み）の行はシンボル欄を幅 0 に潰し、本文の開始位置を従来どおりにする
            markWidthConstraint = markView.widthAnchor.constraint(equalToConstant: 0)
            textGapConstraint = field.leadingAnchor.constraint(equalTo: markView.trailingAnchor)
            NSLayoutConstraint.activate([
                // 行の左マージン 6pt（2026-08-17。従来2pt では左が右より窮屈に見えたユーザー指摘）。
                // ⚠️ 制約値と可視余白は一致しない＝チェックボックスは枠内余白が約1pt しかないのに対し、
                // 右端の実行結果ラベルは alignmentRect 2pt＋サイドベアリングで約4pt 内側から描き始める。
                // オフスクリーン実測（幅330・.plain の左8/右9インセット込み）＝
                // 制約2pt→可視10pt／4pt→12pt／6pt→14pt／7pt→15pt（右は常に15pt）。
                // 完全一致は 7pt だが、枠のあるチェックボックスは右の淡色文字より存在感が強いので
                // 1pt 左寄りの 6pt をユーザーが選択
                checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
                // チェックボックス直後の余白＝small チェックボックスに文字が密着して
                // 窮屈だったため 4→7 に（無印行の本文開始位置にも共通で効く）
                markView.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 7),
                markView.centerYAnchor.constraint(equalTo: centerYAnchor),
                markWidthConstraint,
                textGapConstraint,
                field.trailingAnchor.constraint(lessThanOrEqualTo: resultField.leadingAnchor,
                                                constant: -6),
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
                resultField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                resultField.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        func configure(with step: FormatStep, result: String?) {
            checkbox.state = step.isEnabled ? .on : .off
            title = step.displayName()
            stepEnabled = step.isEnabled
            strikethrough = false
            resultField.stringValue = result ?? ""

            if case .userSet(let ref) = step.kind {
                if let referenced = FormattingStore.shared.setName(forID: ref) {
                    if step.name.isEmpty { title = referenced }
                } else {
                    if step.name.isEmpty { title = String(localized: "User set deleted") }
                    strikethrough = true
                }
            }

            // 「特定文字をチェックする」＝どのチェックリストで判定するかを名前の後ろに添える。
            // 無指定（＝選択中のチェックリスト）のときは何も足さない＝従来の見た目のまま。
            if case .builtin(.checkupWarningChar) = step.kind,
               step.checkupListID != nil || !step.checkupListName.isEmpty {
                if let list = CheckupStore.shared.resolveList(id: step.checkupListID,
                                                              name: step.checkupListName) {
                    title = String(localized: "\(title) (\(list.name))")
                } else if step.checkupListName.isEmpty {
                    title = String(localized: "\(title) (checklist deleted)")
                    strikethrough = true
                } else {
                    // 「削除済み」を先に置く＝行幅が足りず末尾が「…」で切れても最初に消えない
                    // （ui-snapshot 実測。幅300pt で「（書籍用：…」まで切れた）
                    title = String(localized: "\(title) (deleted: \(step.checkupListName))")
                    strikethrough = true
                }
            }

            markView.image = StepKindMark.image(for: step.kind)
            hasMark = markView.image != nil
            markWidthConstraint.constant = hasMark ? StepKindMark.width : 0
            textGapConstraint.constant = hasMark ? StepKindMark.textGap : 0
            applyColors()
        }

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet { applyColors() }
        }

        private func applyColors() {
            let selected = backgroundStyle == .emphasized
            let textColor: NSColor
            let markColor: NSColor
            if selected {
                textColor = .alternateSelectedControlTextColor
                markColor = .alternateSelectedControlTextColor
            } else if !stepEnabled {
                textColor = .tertiaryLabelColor
                markColor = .tertiaryLabelColor
            } else {
                textColor = strikethrough ? .secondaryLabelColor : .labelColor
                markColor = StepKindMark.color
            }

            // 末尾省略は属性文字列側にも持たせる。これが無いと attributedStringValue の設定で
            // field の lineBreakMode が無視され、幅を狭めたとき折り返して2行になってしまう。
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            var attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: textColor,
                .font: NSFont.systemFont(ofSize: 12),
                .paragraphStyle: paragraph,
            ]
            if strikethrough {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            textField?.attributedStringValue = NSAttributedString(string: title,
                                                                  attributes: attributes)
            markView.contentTintColor = markColor
            // 実行結果は淡色の補足表示（選択反転には追従させる）
            resultField.textColor = selected ? .alternateSelectedControlTextColor
                                             : .secondaryLabelColor
        }
    }

    @objc private func stepCheckboxToggled(_ sender: NSButton) {
        let index = stepsTable.row(for: sender)
        guard index >= 0 else { return }
        let enabled = sender.state == .on
        // shift+クリック＝前回操作した行からの範囲を、今回のチェック状態へ一括で合わせる
        //（ユーザー要望 2026-07-22）。
        let isRange = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        let anchor = lastStepCheckboxRow
        modifySteps { steps in
            guard steps.indices.contains(index) else { return }
            if isRange, let anchor, steps.indices.contains(anchor) {
                for i in min(anchor, index)...max(anchor, index) { steps[i].isEnabled = enabled }
            } else {
                steps[index].isEnabled = enabled
            }
        }
        lastStepCheckboxRow = index
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        addRemoveButton.canRemove = selectedStepIndex() != nil
    }

    // MARK: 並べ替え＋ストックパネルとの相互コピー（Xojo 版 ListBoxMK 相当）

    func tableView(_ tableView: NSTableView,
                   pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard currentSteps.indices.contains(row) else { return nil }
        let step = currentSteps[row]
        // 検索置換行＝Finder へ .fmtitem9 書き出し／ストック持ち出し／並べ替え、を 1 ドラッグに載せる。
        // 組み込み・入れ子はファイル化もストック持ち出しもしない（並べ替えのみ）。
        if case .findReplace = step.kind, let fileData = FormatItemFile.data(for: step) {
            let provider = RowFilePromiseProvider(fileType: UkigamiFileType.formatItem,
                                                  delegate: RowFilePromiseDelegate.shared)
            provider.fileData = fileData
            provider.suggestedName = step.displayName() + "." + UkigamiFileType.formatItemExtension
            provider.addString(String(row), forType: Self.dragType)   // 並べ替え相乗り
            if let stockData = StockStore.pasteboardData(for: step) {
                provider.addData(stockData, forType: StockStore.stepPasteboardType)   // ストック相乗り
            }
            return provider
        }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(String(row), forType: Self.dragType)   // 自分内の並べ替え用
        return pasteboardItem
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard dropOperation == .above else { return [] }   // 行の隙間だけ受け付ける
        // 自分発＝並べ替え（stepPasteboardType も載っているので先に判定する)
        if (info.draggingSource as? NSTableView) === stepsTable { return .move }
        // ストックパネル発＝現在セットのドラフトへコピー挿入（単発ステップ／フォルダ展開の両対応）
        if currentSet != nil, !droppedStockSteps(info).isEmpty {
            return .copy
        }
        // ライブラリ発＝ドロップ位置へ挿入（step＝確定ステップ／editor＝行エディタを開く）
        if currentSet != nil,
           !droppedLibrarySteps(info).isEmpty || hasLibraryEditorMarker(info) {
            return .copy
        }
        // デスクトップのファイル発＝現在セットのドラフトへ取り込み（.fmtitem9 / 浮紙8 .textClipping）
        if currentSet != nil, !formatImportURLs(info).isEmpty {
            return .copy
        }
        return []
    }

    /// ライブラリ発のペーストボードから挿入するステップ群を取り出す。
    private func droppedLibrarySteps(_ info: NSDraggingInfo) -> [FormatStep] {
        (info.draggingPasteboard.pasteboardItems ?? []).compactMap { item in
            guard let data = item.data(forType: FormattingLibraryView.stepDragType) else {
                return nil
            }
            return try? JSONDecoder().decode(FormatStep.self, from: data)
        }
    }

    /// ライブラリの「検索置換…」（＝行エディタを開いてから挿入する印）か。
    private func hasLibraryEditorMarker(_ info: NSDraggingInfo) -> Bool {
        (info.draggingPasteboard.pasteboardItems ?? []).contains {
            $0.string(forType: FormattingLibraryView.editorDragType) != nil
        }
    }

    /// デスクトップからドラッグされた取り込み可能なファイル URL（.fmtitem9 / 浮紙8 .textClipping）。
    private func formatImportURLs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: options) as? [URL] ?? []
        return urls.filter { FormatItemFile.isImportableExtension($0.pathExtension) }
    }

    /// ストックパネル発のペーストボードから検索置換ステップ群を取り出す
    /// （葉＝単発 stepPasteboardType／フォルダ＝展開した stepsPasteboardType の両対応）。
    private func droppedStockSteps(_ info: NSDraggingInfo) -> [FormatStep] {
        (info.draggingPasteboard.pasteboardItems ?? []).flatMap { item -> [FormatStep] in
            if let data = item.data(forType: StockStore.stepPasteboardType),
               let step = StockStore.step(fromPasteboardData: data) {
                return [step]
            }
            if let data = item.data(forType: StockStore.stepsPasteboardType),
               let steps = StockStore.steps(fromPasteboardData: data) {
                return steps
            }
            return []
        }
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard dropOperation == .above else { return false }
        // 自分内の並べ替え（複数行対応）
        if (info.draggingSource as? NSTableView) === stepsTable {
            var sourceRows = IndexSet()
            for item in (info.draggingPasteboard.pasteboardItems ?? []) {
                if let string = item.string(forType: Self.dragType), let source = Int(string) {
                    sourceRows.insert(source)
                }
            }
            guard !sourceRows.isEmpty else { return false }
            // ドラッグした行を「元の並び順」を保って target の位置へブロック移動する
            // （ストック側 StockStore.move(from:to:) と同じ考え方）
            var insertionIndex = row
            modifySteps { steps in
                let sorted = sourceRows.filter { steps.indices.contains($0) }.sorted()
                guard !sorted.isEmpty else { return }
                let moving = sorted.map { steps[$0] }
                for index in sorted.reversed() { steps.remove(at: index) }
                // 挿入先＝target から「その手前で抜いた行数」を引いた位置
                insertionIndex = max(0, min(row - sorted.filter { $0 < row }.count, steps.count))
                steps.insert(contentsOf: moving, at: insertionIndex)
            }
            // 移動したブロックを選択し直す
            let end = min(insertionIndex + sourceRows.count, currentSteps.count)
            stepsTable.selectRowIndexes(IndexSet(integersIn: insertionIndex..<end),
                                        byExtendingSelection: false)
            return true
        }
        // ストックパネルからのコピー（複数行・フォルダ展開対応。ドラフト経由＝「変更あり」。Xojo 版と同じ）
        let dropped = droppedStockSteps(info)
        if !dropped.isEmpty {
            modifySteps { steps in
                steps.insert(contentsOf: dropped, at: min(row, steps.count))
            }
            selectRow(min(row + dropped.count - 1, currentSteps.count - 1))
            return true
        }
        // ライブラリからの挿入（ドロップ位置＝狙った位置。メニューにはできなかった芸当）
        let libraryDropped = droppedLibrarySteps(info)
        if !libraryDropped.isEmpty {
            modifySteps { steps in
                steps.insert(contentsOf: libraryDropped, at: min(row, steps.count))
            }
            selectRow(min(row + libraryDropped.count - 1, currentSteps.count - 1))
            return true
        }
        // ライブラリの「検索置換…」＝ドロップ位置を覚えて行エディタを開く（確定時に挿入）
        if hasLibraryEditorMarker(info) {
            openStepEditor(replacingIndex: nil, insertAt: row)
            return true
        }
        // デスクトップのファイルからの取り込み（.fmtitem9 / 浮紙8 .textClipping。検索置換のみ受理）。
        let importedSteps = formatImportURLs(info).flatMap { FormatItemFile.steps(fromFileAt: $0) }
        if !importedSteps.isEmpty {
            modifySteps { steps in
                steps.insert(contentsOf: importedSteps, at: min(row, steps.count))
            }
            selectRow(min(row + importedSteps.count - 1, currentSteps.count - 1))
            return true
        }
        return false
    }
}

// MARK: - 「変更あり…」のアクションポップオーバー

/// フッタ「変更あり…」用＝保存/元に戻す/別名で保存…のボタン3つ＋注記。
/// キー equivalent は付けない＝Enter での不意の実行を避け、必ず明示クリックにする。
@MainActor
// 確認パネル（ステップ120）と共用するため private にしない。
final class DirtyActionsViewController: NSViewController {

    private let note: String
    private let onSave: () -> Void
    private let onRevert: () -> Void
    private let onSaveAs: () -> Void

    /// note＝「保存」の上書き注記。パネルごとに対象の語（整形セット/チェックリスト）を
    /// 明示するためパラメータ（裸の「セット」を UI に出さない方針・2026-07-20）。
    init(note: String, onSave: @escaping () -> Void, onRevert: @escaping () -> Void,
         onSaveAs: @escaping () -> Void) {
        self.note = note
        self.onSave = onSave
        self.onRevert = onRevert
        self.onSaveAs = onSaveAs
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        func button(_ title: String, _ action: Selector) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            return button
        }
        let saveButton = button(String(localized: "Save"), #selector(savePressed))
        let revertButton = button(String(localized: "Revert"), #selector(revertPressed))
        let saveAsButton = button(String(localized: "Save As…"), #selector(saveAsPressed))

        let note = NSTextField(wrappingLabelWithString: self.note)
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 170

        // 保存（取り消し不可）は最下段＝注記の直上（2026-07-11 ユーザー決定）
        let stack = NSStackView(views: [revertButton, saveAsButton, saveButton, note])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 6
        stack.setCustomSpacing(10, after: saveButton)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            // 幅は固定＝alignment .width だけではボタンが自然幅のまま右寄せになり、
            // 幅を可変にすると fittingSize が縮んで注記が切れる（オフスクリーン検証で確認）
            stack.widthAnchor.constraint(equalToConstant: 170),
            saveButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
            revertButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
            saveAsButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        view = container
    }

    @objc private func savePressed(_ sender: Any?) { onSave() }
    @objc private func revertPressed(_ sender: Any?) { onRevert() }
    @objc private func saveAsPressed(_ sender: Any?) { onSaveAs() }
}

// MARK: - 下部バー「…」のアクションポップオーバー

/// 整形パネル下部バーの「…」＝選択行を複製（種別メニュー全廃＝2026-08-05 に伴う移設先）。
/// ショートカットは付けない（ステップ156 の決定＝パネルの複製ショートカットは今後も追加しない）。
@MainActor
private final class StepsActionsViewController: NSViewController {

    private let hasSelection: Bool
    private let canSaveToStock: Bool
    private let onDuplicate: () -> Void
    private let onSaveToStock: () -> Void

    init(hasSelection: Bool, canSaveToStock: Bool,
         onDuplicate: @escaping () -> Void, onSaveToStock: @escaping () -> Void) {
        self.hasSelection = hasSelection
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
        duplicateButton.isEnabled = hasSelection

        // 「ストックへ保管」＝選択中の検索置換行をストック（整形項目タブ）の末尾へコピー（ステップ270）。
        // 組み込み・入れ子参照しか選んでいないときは無効（ドラッグでも持ち出せない＝規則を揃える）。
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
