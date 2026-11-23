//
//  FormattingLibraryView.swift
//  Ukigami
//
//  整形パネルの「ライブラリ」面（2026-08-05 ユーザー承認）＝＋の種別メニューの置き換え。
//  種別メニュー（buildKindMenu）は「ボタン位置によって出現位置が変わり、ボタンを下段へ
//  移せない」制約の原因だったため、サイドバーの第2面として**常設のカタログ**にする:
//  - 構成は旧種別メニュー（仕様 §1.3.1）をそのまま縦に開いたもの。**組み込み項目だけ**を
//    載せる＝「ストック項目」カテゴリは置かない（2026-08-05 ユーザー却下。倉庫はストック
//    パネルのまま＝検索パネルにも影響なし）。
//  - カテゴリの開閉は持続（UserDefaults）。絞り込み欄＝カテゴリ横断の検索
//    （「全角」で括弧・仮名・英数の「全角にする」系が一望できる＝メニューでは不可能）。
//  - 追加はドラッグ（狙った位置へ挿入）またはダブルクリック（選択行の下へ挿入）。
//  - 「検索置換…」は行エディタを開いてから挿入（ドラッグはドロップ位置を覚えて開く）。
//  - 入れ子参照（整形セット）は自己参照・多重参照を選択不可（グレー）＝メニューと同じ。
//  - 「特定文字をチェックする」はカテゴリ＝子がチェックリスト（ステップ217 のサブメニュー相当）。
//    既存行の種別変更は全廃（2026-08-05 ユーザー確定）→ 2026-10-12（ステップ317）に
//    「同じカテゴリ内の差し替え」だけ復活＝パネルの行ダブルクリックで replacementMenu を出す
//    （リスト指定の変更もこれで行える）。
//  依存はクロージャ注入（userSetProvider / checklistProvider）＝ストアと疎結合にして
//  オフスクリーン検証（ui-snapshot）で単体コンパイルできる形を保つ。
//

import AppKit

@MainActor
final class FormattingLibraryView: NSView {

    // MARK: - 外部インターフェイス

    /// ダブルクリック＝このステップを（パネルが）選択行の下へ挿入する
    var onInsertStep: ((FormatStep) -> Void)?
    /// 「検索置換…」のダブルクリック＝行エディタを開く（確定時に選択行の下へ挿入）
    var onOpenEditor: (() -> Void)?

    /// 入れ子参照カテゴリの中身（パネルが Store から組み立てて渡す。
    /// isSelectable=false＝自己参照・多重参照＝グレーアウトで選べない）
    struct UserSetEntry {
        let id: UUID
        let name: String
        let isSelectable: Bool
    }
    enum UserSetItem {
        case set(UserSetEntry)
        case group(id: UUID, name: String, sets: [UserSetEntry])
    }
    var userSetProvider: @MainActor () -> [UserSetItem] = { [] }

    /// 「特定文字をチェックする」カテゴリの中身（先頭に「選択中のチェックリスト」＝ id nil）
    struct ChecklistEntry {
        let id: UUID?
        let name: String
        let title: String
    }
    var checklistProvider: @MainActor () -> [ChecklistEntry] = { [] }

    /// 中身の高さが変わった（カテゴリの開閉・絞り込み・組み立て直し）＝引き出しが高さを合わせ直す
    /// （2026-10-16・ステップ329＝引き出しは高さ＝中身の子ウインドウ）
    var onContentHeightChange: (() -> Void)?

    /// 引き出しに要る高さ＝絞り込み欄＋一覧の全行（スクロールせずに全部見える高さ）。
    /// 値は init の制約（絞り込み欄の上6・欄と一覧の間6・一覧の上インセット4）に揃える。
    /// 末尾の 6 は最後の行の下の余白（本体の角丸に行が触れないように）。
    /// ⚠️ 一覧の高さは**各行の高さの合計**で求める。`rect(ofRow:)` は高さをまだ問い合わせて
    ///   いない行を平均行高で推定する＝区切り線（9）が平均を下げ、展開直後は実際より短く出る
    ///   （起動直後に「アルファベット」→「N文字まで全角」で約10pt 不足しスクロールバーが出た。
    ///   2026-10-25・ステップ355。QUIRKS）。
    var contentHeight: CGFloat {
        let listHeight = (0..<outlineView.numberOfRows).reduce(CGFloat(0)) { sum, row in
            guard let item = outlineView.item(atRow: row) else { return sum }
            return sum + self.outlineView(outlineView, heightOfRowByItem: item)
                + outlineView.intercellSpacing.height
        }
        return 6 + searchField.intrinsicContentSize.height + 6 + 4 + listHeight + 6
    }

    /// ドラッグで運ぶ型。step＝確定した 1 ステップ（JSON）／editor＝行エディタを開く印
    static let stepDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.librarystep")
    static let editorDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.libraryeditor")

    // MARK: - ノード

    private final class Node: NSObject {
        enum Payload {
            case editor                    // 検索置換…
            case step(FormatStep)          // 挿入できる 1 ステップ
            case category(String)          // 開閉カテゴリ（値＝開閉状態の記憶キー）
            case separatorLine             // 区切り線
        }
        let payload: Payload
        let title: String
        let isSelectable: Bool
        /// フォルダアイコンを付ける（入れ子参照カテゴリ内の本物のフォルダだけ。
        /// 通常カテゴリは開示三角＋bold のみ＝本物のフォルダと見分ける）
        let showsFolderIcon: Bool
        var children: [Node]

        init(payload: Payload, title: String, isSelectable: Bool = true,
             showsFolderIcon: Bool = false, children: [Node] = []) {
            self.payload = payload
            self.title = title
            self.isSelectable = isSelectable
            self.showsFolderIcon = showsFolderIcon
            self.children = children
        }

        var categoryKey: String? {
            if case .category(let key) = payload { return key }
            return nil
        }
    }

    // MARK: - 状態

    private static let expandedDefaultsKey = "formattingLibraryExpanded"

    private let searchField = NSSearchField()
    private let outlineView: NSOutlineView = LibraryOutlineView()
    private var nodes: [Node] = []
    /// 開いているカテゴリのキー集合。カテゴリは UserDefaults に持続、
    /// 入れ子参照のフォルダ（"group:" 接頭辞）はセッション内のみ。
    private var expanded: Set<String>
    /// reloadCatalog 中の開閉合わせを記憶へ流さないためのガード
    private var isReloading = false
    private var filterText: String { searchField.stringValue }

    // MARK: - 初期化

    init() {
        expanded = Set(UserDefaults.standard.stringArray(forKey: Self.expandedDefaultsKey) ?? [])
        super.init(frame: .zero)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("library"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowHeight = 21
        outlineView.style = .plain
        outlineView.indentationPerLevel = 13
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        // ⚠️ 引き出しの中では**背景を塗らない**＝引き出し（LibraryDrawer）の地を見せる。
        //   地は矢羽ごと引き出しが描く（material .popover＝ポップオーバーと同じ地。ステップ329）
        //   ので、ここで塗ると本体だけ色が変わって矢羽と食い違う。
        //   〔NSPopover 時代（〜ステップ328）の経緯〕
        //   NSPopover の矢羽（三角）と枠はポップオーバーの地の色で描かれ、本体の四角い領域だけを
        //   コンテンツビューが塗る。ここに underPageBackgroundColor を敷くと**矢羽だけが
        //   塗り残されて明るく見える**（実測: ライト 矢羽 #f5f5f5／本体 #ebebeb、
        //   ダーク 矢羽 #393939／本体 #1b1b1b＝ダークのほうが差が大きい。2026-08-27）。
        //   コンテンツ側に何を塗っても矢羽の色は変えられない（ルートビューの layer.backgroundColor・
        //   NSVisualEffectView も実測したがいずれも不一致）＝**透明にするのが唯一の一致手段**。
        //   サイドバー（FormattingSetsSidebar）は引き出しではないので underPage トーンのまま。
        outlineView.backgroundColor = .clear
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(outlineClicked(_:))
        outlineView.doubleAction = #selector(outlineDoubleClicked(_:))

        let scroll = NSScrollView()
        scroll.documentView = outlineView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        // 上マージンはインセットで取る（スクロールしても最初の行が帯に食い込まない）
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 0, right: 0)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        searchField.controlSize = .small
        searchField.font = NSFont.systemFont(ofSize: 11)
        searchField.placeholderString = String(localized: "Filter")
        searchField.delegate = self
        // 圧縮抵抗を下げる＝スペース不足でサイドバー幅を押し広げない（titleLabel と同型の罠）
        searchField.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(searchField)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),

            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        reloadCatalog()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - カタログの組み立て（旧種別メニュー §1.3.1 の並びをそのまま縦に開く）

    /// Store（セット・チェックリスト）が変わったら持ち主が呼ぶ。開閉状態・絞り込みは維持される。
    func reloadCatalog() {
        nodes = buildNodes(filter: filterText)
        isReloading = true
        outlineView.reloadData()
        applyExpansion(to: nodes)
        isReloading = false
        onContentHeightChange?()
    }

    private func applyExpansion(to nodes: [Node]) {
        let filtering = !filterText.isEmpty
        for node in nodes where node.categoryKey != nil {
            // 絞り込み中＝ヒットしたカテゴリをすべて開いて見せる（開閉記憶は触らない）
            if filtering || expanded.contains(node.categoryKey!) {
                outlineView.expandItem(node)
            } else {
                outlineView.collapseItem(node)
            }
            applyExpansion(to: node.children)
        }
    }

    private func buildNodes(filter: String) -> [Node] {
        var result: [Node] = []
        let filtering = !filter.isEmpty

        func leaf(_ title: String, _ kind: StepKind) -> Node {
            Node(payload: .step(FormatStep(kind: kind)), title: title)
        }
        /// カテゴリ名がヒット＝子を全部見せる／子だけヒット＝その子だけ見せる
        func category(_ key: String, _ title: String, _ children: [Node]) -> Node? {
            guard filtering else {
                return Node(payload: .category(key), title: title,
                            isSelectable: false, children: children)
            }
            if matches(title, filter) {
                return Node(payload: .category(key), title: title,
                            isSelectable: false, children: children)
            }
            let hit = children.compactMap { filterNode($0, filter) }
            guard !hit.isEmpty else { return nil }
            return Node(payload: .category(key), title: title,
                        isSelectable: false, children: hit)
        }
        func append(_ node: Node?) {
            if let node { result.append(node) }
        }
        func appendLeaf(_ node: Node) {
            if !filtering || matches(node.title, filter) { result.append(node) }
        }
        func separatorLine() {
            // 絞り込み中は区切り線を出さない（ヒットだけを詰めて見せる）
            if !filtering { result.append(Node(payload: .separatorLine, title: "",
                                               isSelectable: false)) }
        }

        // 検索置換…（紫ドット＝入れるとカスタム項目になる）
        appendLeaf(Node(payload: .editor, title: String(localized: "Find & Replace…")))
        separatorLine()

        append(category("breaks", String(localized: "Breaks"), [
            leaf(String(localized: "Replace Page Breaks with Empty Lines"),
                 .builtin(.pageBreakToEmptyLine)),
            leaf(String(localized: "Replace Soft Line Breaks with LF"),
                 .builtin(.softLineBreakToLineBreak)),
            leaf(String(localized: "Replace All with LF"), .builtin(.allBreaksToLineBreak)),
        ]))
        append(category("bol", String(localized: "Beginning of Line"), [
            leaf(String(localized: "Delete Whitespaces"), .builtin(.bolDeleteWhitespaces)),
            leaf(String(localized: "Replace Whitespaces with Full One"),
                 .builtin(.bolReplaceWhiteWithFullOne)),
        ]))
        append(category("eol", String(localized: "End of Line"), [
            leaf(String(localized: "Delete Whitespaces"), .builtin(.eolDeleteWhitespaces)),
        ]))
        append(category("bracket", String(localized: "Bracket"), [
            leaf(String(localized: "Replace All to Full"), .builtin(.bracketAllFull)),
            leaf(String(localized: "Replace All to Proportional"), .builtin(.bracketAllProp)),
            leaf(String(localized: "Delete Whitespaces around the Full Bracket"),
                 .builtin(.bracketDelWhiteAround)),
        ]))
        append(category("punctuation", String(localized: "Punctuation"), [
            leaf(String(localized: "Resolve Vertical Punctuation"),
                 .builtin(.resolveVerticalPunctuation)),
        ]))
        append(category("ideograph", String(localized: "Ideograph"), [
            leaf(String(localized: "Resolve CJK Radical and Kangxi Radical"),
                 .builtin(.resolveCJKRadical)),
            leaf(String(localized: "CJK Compatibility Ideograph → SVS Ideograph"),
                 .builtin(.compatToSVS)),
            leaf(String(localized: "SVS Ideograph → CJK Compatibility Ideograph"),
                 .builtin(.svsToCompat)),
            leaf(String(localized: "CJK Compatibility Ideograph → Adobe IVS"),
                 .builtin(.compatToAdobeIVS)),
            leaf(String(localized: "Adobe IVS → CJK Compatibility Ideograph"),
                 .builtin(.adobeIVSToCompat)),
        ]))
        append(category("kana", String(localized: "Kana"), [
            leaf(String(localized: "Replace Halfwidth Kana with Full"), .builtin(.katakanaAllFull)),
            leaf(String(localized: "Fix Dakuten and Handakuten"),
                 .builtin(.kanaFixDakutenHandakuten)),
        ]))
        append(category("alphabet", String(localized: "Alphabet"), [
            leaf(String(localized: "Replace All to Proportional"), .builtin(.alphabetAllProp)),
            leaf(String(localized: "Replace All to Full"), .builtin(.alphabetAllFull)),
            {
                // 「N文字まで全角」＝メニューのサブメニューをサブカテゴリで再現
                let chars = (1...6).map { n in
                    Node(payload: .step(FormatStep(kind: .alphabetFullUpTo(n))),
                         title: String(localized: "\(n) Chars"))
                }
                return Node(payload: .category("alphabetUpTo"),
                            title: String(localized: "Replace Up to N Chars with Full"),
                            isSelectable: false, children: chars)
            }(),
        ]))
        append(category("digit", String(localized: "Digit"), [
            leaf(String(localized: "Replace All to Proportional"), .builtin(.digitAllProp)),
            leaf(String(localized: "Replace All to Full"), .builtin(.digitAllFull)),
            leaf(String(localized: "Replace Only 1 Digit with Full"), .builtin(.digitOnlyOneFull)),
            leaf(String(localized: "Replace Only 2 Digits with Proportional"),
                 .builtin(.digitOnlyTwoProp)),
            leaf(String(localized: "Fix Circled Digits"), .builtin(.digitFixCircled)),
        ]))
        append(category("waoukan", String(localized: "Between Full And Proportional"), [
            leaf(String(localized: "Delete Spaces"), .builtin(.waoukanDelSpace)),
        ]))
        separatorLine()

        appendLeaf(leaf(FormatStep.localizedKindName(.builtin(.composeNFC)),
                        .builtin(.composeNFC)))
        appendLeaf(leaf(FormatStep.localizedKindName(.builtin(.mergeDuplicateRows)),
                        .builtin(.mergeDuplicateRows)))
        append(category("checkup",
                        FormatStep.localizedKindName(.builtin(.checkupWarningChar)),
                        checklistProvider().map { entry in
            var step = FormatStep(kind: .builtin(.checkupWarningChar))
            step.checkupListID = entry.id
            step.checkupListName = entry.name
            return Node(payload: .step(step), title: entry.title)
        }))
        separatorLine()

        // 入れ子参照（整形セット）。フォルダは本物のフォルダアイコン付きサブカテゴリ。
        func setNode(_ entry: UserSetEntry) -> Node {
            Node(payload: .step(FormatStep(kind: .userSet(entry.id))), title: entry.name,
                 isSelectable: entry.isSelectable)
        }
        let userSetChildren: [Node] = userSetProvider().map { item in
            switch item {
            case .set(let entry):
                return setNode(entry)
            case .group(let id, let name, let sets):
                return Node(payload: .category("group:\(id.uuidString)"), title: name,
                            isSelectable: false, showsFolderIcon: true,
                            children: sets.map(setNode))
            }
        }
        append(category("userset", String(localized: "User Set"), userSetChildren))

        return result
    }

    // MARK: - 既存行の差し替えメニュー（パネルの一覧のダブルクリック）

    /// `step` と同じカテゴリの項目を並べたメニュー（2026-10-12 ユーザー要望＝ステップ235 の
    /// 「種別変更の全廃」を、カテゴリ内の差し替えに限って戻した）。中身はカタログ（buildNodes）を
    /// そのまま使う＝並び・項目名・入れ子参照のグレーアウトがライブラリと常に一致する。
    /// 対象＝通常カテゴリ・「特定文字をチェックする」（リスト指定）・入れ子参照（セット）。
    /// カテゴリに属さない項目（結合文字列・重複行）と、項目が1つしかないカテゴリは nil＝何もしない。
    /// 現在の項目にチェックを付ける。選んだら `onChoose`（現在の項目を選び直したときは呼ばない）。
    func replacementMenu(for step: FormatStep,
                         onChoose: @escaping (FormatStep) -> Void) -> NSMenu? {
        guard let category = buildNodes(filter: "").first(where: { node in
            node.categoryKey != nil && Self.leafSteps(of: node).contains { Self.sameFamily($0, step) }
        }), Self.leafSteps(of: category).count > 1 else { return nil }

        let handler = ReplacementMenuHandler(onChoose: onChoose)
        func makeMenu(_ children: [Node]) -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for child in children {
                let item = NSMenuItem(title: child.title, action: nil, keyEquivalent: "")
                switch child.payload {
                case .step(let candidate):
                    let isCurrent = Self.isSameChoice(candidate, step)
                    item.state = isCurrent ? .on : .off
                    item.isEnabled = child.isSelectable
                    if !isCurrent {
                        item.target = handler
                        item.action = #selector(ReplacementMenuHandler.choose(_:))
                        item.representedObject = ReplacementChoice(step: candidate)
                    }
                case .category:
                    if child.showsFolderIcon {
                        item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                    }
                    item.submenu = makeMenu(child.children)
                    item.isEnabled = !child.children.isEmpty
                case .editor, .separatorLine:
                    continue
                }
                menu.addItem(item)
            }
            return menu
        }
        let menu = makeMenu(category.children)
        // メニューはターゲットを弱参照する＝メニューが生きている間ハンドラを保持させる
        objc_setAssociatedObject(menu, &Self.replacementHandlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
        return menu
    }

    private static var replacementHandlerKey: UInt8 = 0

    private static func leafSteps(of node: Node) -> [FormatStep] {
        node.children.flatMap { child -> [FormatStep] in
            if case .step(let step) = child.payload { return [step] }
            return leafSteps(of: child)
        }
    }

    /// 同じカテゴリに属するか（入れ子参照は参照先を問わず同じ家族）
    private static func sameFamily(_ a: FormatStep, _ b: FormatStep) -> Bool {
        if case .userSet = a.kind, case .userSet = b.kind { return true }
        return a.kind == b.kind
    }

    /// 現在の項目そのものか（チェックリストは指定先まで一致して初めて同じ）
    private static func isSameChoice(_ candidate: FormatStep, _ current: FormatStep) -> Bool {
        guard candidate.kind == current.kind else { return false }
        if case .builtin(.checkupWarningChar) = candidate.kind {
            return candidate.checkupListID == current.checkupListID
        }
        return true
    }

    /// 絞り込みの一致判定（大文字小文字は無視。日本語はそのまま部分一致）。
    private func matches(_ title: String, _ filter: String) -> Bool {
        title.localizedCaseInsensitiveContains(filter)
    }

    /// 絞り込みでノードを再帰的に間引く（一致した葉＋一致した子を持つカテゴリだけ残す）。
    private func filterNode(_ node: Node, _ filter: String) -> Node? {
        if node.categoryKey != nil {
            if matches(node.title, filter) {
                return node   // カテゴリ名がヒット＝中身ごと見せる
            }
            let hit = node.children.compactMap { filterNode($0, filter) }
            guard !hit.isEmpty else { return nil }
            return Node(payload: node.payload, title: node.title,
                        isSelectable: node.isSelectable,
                        showsFolderIcon: node.showsFolderIcon, children: hit)
        }
        return matches(node.title, filter) ? node : nil
    }
}

// MARK: - 絞り込み欄（NSSearchField）

extension FormattingLibraryView: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        reloadCatalog()
    }
}

// MARK: - アウトライン

/// ライブラリのアウトライン。開示三角と本文の位置調整はサイドバーと同じ較正値。
/// ドラッグはアプリ内コピーのみ（Finder へ落とす意味がないので外は拒否）。
private final class LibraryOutlineView: NSOutlineView {
    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        frame.origin.x += 4
        return frame
    }
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        frame.origin.x -= 6
        frame.size.width += 6
        return frame
    }
    override func draggingSession(_ session: NSDraggingSession,
                                  sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .copy : []
    }
}

extension FormattingLibraryView: NSOutlineViewDataSource, NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return nodes.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? Node else { return nodes[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? Node else { return false }
        return node.categoryKey != nil && !node.children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        if case .separatorLine = (item as? Node)?.payload { return 9 }
        return 21
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let node = item as? Node else { return false }
        switch node.payload {
        case .editor, .step: return node.isSelectable
        case .category, .separatorLine: return false
        }
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        SidebarRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        if case .separatorLine = node.payload {
            let identifier = NSUserInterfaceItemIdentifier("librarySeparator")
            if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) {
                return reused
            }
            let cell = NSView()
            cell.identifier = identifier
            let line = NSBox()
            line.boxType = .separator
            line.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                line.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                line.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        let identifier = NSUserInterfaceItemIdentifier("libraryCell")
        let cell: LibraryCellView
        if let reused = outlineView.makeView(withIdentifier: identifier,
                                             owner: self) as? LibraryCellView {
            cell = reused
        } else {
            cell = LibraryCellView()
            cell.identifier = identifier
        }
        cell.configure(with: node)
        return cell
    }

    /// 行のセル（マーク＋名前）。マーク＝検索置換はドット・入れ子参照は link
    /// （ステップ一覧の StepKindMark と同じ意味づけ）・フォルダは folder アイコン。
    private final class LibraryCellView: NSTableCellView {
        private let markView = NSImageView()
        private var markWidthConstraint: NSLayoutConstraint!
        private var textGapConstraint: NSLayoutConstraint!

        init() {
            super.init(frame: .zero)
            markView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(markView)
            let field = NSTextField(labelWithString: "")
            field.font = NSFont.systemFont(ofSize: 12)
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.init(100), for: .horizontal)
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
            textField = field
            markWidthConstraint = markView.widthAnchor.constraint(equalToConstant: 0)
            textGapConstraint = field.leadingAnchor.constraint(equalTo: markView.trailingAnchor)
            NSLayoutConstraint.activate([
                markView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                markView.centerYAnchor.constraint(equalTo: centerYAnchor),
                markWidthConstraint,
                textGapConstraint,
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
                field.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        func configure(with node: Node) {
            var mark: NSImage?
            var markTint: NSColor = StepKindMark.color
            var font = NSFont.systemFont(ofSize: 12)
            var color: NSColor = .labelColor
            switch node.payload {
            case .editor:
                mark = StepKindMark.image(for: .findReplace(.pcre))   // 紫ドット＝カスタム項目になる
            case .step(let step):
                if case .userSet = step.kind {
                    mark = StepKindMark.image(for: step.kind)         // link＝入れ子参照
                }
                if !node.isSelectable {
                    color = .tertiaryLabelColor
                    markTint = .tertiaryLabelColor
                }
            case .category:
                font = NSFont.systemFont(ofSize: 12, weight: .bold)
                if node.showsFolderIcon {
                    mark = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
                        .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
                    markTint = .secondaryLabelColor
                }
            case .separatorLine:
                break
            }
            markView.image = mark
            markView.contentTintColor = markTint
            markWidthConstraint.constant = mark == nil ? 0 : StepKindMark.width
            textGapConstraint.constant = mark == nil ? 0 : StepKindMark.textGap
            textField?.stringValue = node.title
            textField?.font = font
            textField?.textColor = color
        }
    }

    // MARK: クリック（カテゴリの開閉）・ダブルクリック（挿入）

    /// 単クリックでカテゴリを開閉する（開示三角だけより的が大きく、メニュー時代の
    /// 「クリックで潜る」感覚に合わせる）。葉のクリックは選択のみ。
    /// ⚠️ 開示三角そのもののクリックは NSOutlineView が先に開閉する＝ここで重ねて
    /// トグルすると即座に元へ戻ってしまうため、三角の領域内のクリックは無視する。
    @objc private func outlineClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node,
              node.categoryKey != nil, !node.children.isEmpty else { return }
        if let event = NSApp.currentEvent {
            let point = outlineView.convert(event.locationInWindow, from: nil)
            if outlineView.frameOfOutlineCell(atRow: row).insetBy(dx: -2, dy: 0)
                .contains(point) { return }
        }
        toggle(node)
    }

    /// カテゴリのダブルクリック＝単クリックの action が2回走った後に届く（AppKit の仕様）
    /// ＝ここでもトグルして「ダブルクリックでも計1回の開閉」に均す（Finder のフォルダ感覚）。
    @objc private func outlineDoubleClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node else { return }
        switch node.payload {
        case .editor:
            onOpenEditor?()
        case .step(let step):
            if node.isSelectable { onInsertStep?(step) }
        case .category:
            if !node.children.isEmpty { toggle(node) }
        case .separatorLine:
            break
        }
    }

    /// 開示三角のクリックと同じくアニメーション付きで開閉する（animator() 経由。
    /// 直接呼ぶと名前クリックだけアニメーションしなかった。2026-10-26 ユーザー指定）
    private func toggle(_ node: Node) {
        if outlineView.isItemExpanded(node) {
            outlineView.animator().collapseItem(node)
        } else {
            outlineView.animator().expandItem(node)
        }
    }

    // MARK: 開閉状態の記憶

    func outlineViewItemDidExpand(_ notification: Notification) {
        rememberExpansion(notification, expanded: true)
        if !isReloading { onContentHeightChange?() }   // reload 中は末尾で1回だけ
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        rememberExpansion(notification, expanded: false)
        if !isReloading { onContentHeightChange?() }
    }

    private func rememberExpansion(_ notification: Notification, expanded isExpanded: Bool) {
        // reloadCatalog 中・絞り込み中の開閉は記憶しない（絞り込みは全部開いて見せるだけ）
        guard !isReloading, filterText.isEmpty,
              let node = notification.userInfo?["NSObject"] as? Node,
              let key = node.categoryKey else { return }
        if isExpanded { expanded.insert(key) } else { expanded.remove(key) }
        // 入れ子参照のフォルダ（"group:"）はセッション内のみ＝UserDefaults へは書かない
        UserDefaults.standard.set(expanded.filter { !$0.hasPrefix("group:") }.sorted(),
                                  forKey: Self.expandedDefaultsKey)
    }

    // MARK: ドラッグ（パネルの一覧へ＝狙った位置に挿入）

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? Node, node.isSelectable else { return nil }
        let pasteboardItem = NSPasteboardItem()
        switch node.payload {
        case .step(let step):
            guard let data = try? JSONEncoder().encode(step) else { return nil }
            pasteboardItem.setData(data, forType: Self.stepDragType)
        case .editor:
            pasteboardItem.setString("editor", forType: Self.editorDragType)
        case .category, .separatorLine:
            return nil
        }
        return pasteboardItem
    }
}

// MARK: - 差し替えメニューのターゲット

private final class ReplacementChoice: NSObject {
    let step: FormatStep
    init(step: FormatStep) { self.step = step }
}

@MainActor
private final class ReplacementMenuHandler: NSObject {
    let onChoose: (FormatStep) -> Void
    init(onChoose: @escaping (FormatStep) -> Void) { self.onChoose = onChoose }
    @objc func choose(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ReplacementChoice else { return }
        onChoose(choice.step)
    }
}
