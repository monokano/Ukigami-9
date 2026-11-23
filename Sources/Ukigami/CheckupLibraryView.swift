//
//  CheckupLibraryView.swift
//  Ukigami
//
//  チェックパネルの「ライブラリ」面（ステップ254・2026-08-13）＝既定チェック項目のカタログ。
//  整形パネルの FormattingLibraryView（ステップ235）と同じ流儀:
//  - 追加はドラッグ（右ペインの狙った位置へコピー挿入）またはダブルクリック（選択行の直後）。
//  - 先頭「チェック項目…」＝項目シートを開いてから挿入（整形の「検索置換…」と同格）。
//  - カテゴリの開閉は持続（UserDefaults）。絞り込み欄＝カテゴリ横断の検索。
//  チェック独自:
//  - 中身＝同梱の既定項目（DefaultCheckup.xml。フォルダはカテゴリに）＋同梱ライブラリ
//    （CheckupLibrary.checup9＝旧「ライブラリから追加…」シートの吸収）。**組み込みカタログのみ**。
//  - ⚠️ ステップ254〜267 の間はここに**「カスタムチェック項目」カテゴリ（ユーザー項目の倉庫）**があり、
//    右ペインの◆行のドロップ収納・＋−・◆のダブルクリック編集を受け持っていたが、
//    **ステップ268（2026-08-18）でストックパネルの「チェック項目」タブへ移した**
//    （サイドバーは項目数が増えると一覧性に難＝倉庫はフォルダの持てるストックパネルへ。ユーザー判断）。
//    ライブラリ面は整形（ステップ235）と同じ「カタログのみ・ボタン無し」に揃った。
//  依存はクロージャ注入（プロバイダ／コールバック）＝ストアと疎結合にして
//  オフスクリーン検証（ui-snapshot）で単体コンパイルできる形を保つ。
//

import AppKit

@MainActor
final class CheckupLibraryView: NSView {

    // MARK: - 外部インターフェイス

    /// ダブルクリック＝この項目を（パネルが）現在リストの選択行の直後へコピー挿入する
    var onInsertItem: ((CheckupItem) -> Void)?
    /// 「チェック項目…」のダブルクリック＝項目シートを開く（確定時に選択行の直後へ挿入）
    var onOpenEditor: (() -> Void)?

    /// カタログの供給（パネルがストアから配線する）
    var defaultsProvider: @MainActor () -> [CheckupEntry] = { [] }
    var bundledProvider: @MainActor () -> [CheckupEntry] = { [] }

    /// 中身の高さが変わった（開閉・絞り込み・組み立て直し）＝引き出しが高さを合わせ直す
    /// （ステップ329。理由と値の根拠は FormattingLibraryView の同じ箇所を参照）
    var onContentHeightChange: (() -> Void)?

    /// 引き出しに要る高さ＝絞り込み欄＋一覧の全行（init の制約 6・6・インセット4＋末尾の余白6）
    /// 一覧の高さは各行の高さの合計（rect(ofRow:) は展開直後に推定値で短く出る。
    /// FormattingLibraryView の同じ箇所を参照・ステップ355）
    var contentHeight: CGFloat {
        let listHeight = (0..<outlineView.numberOfRows).reduce(CGFloat(0)) { sum, row in
            guard let item = outlineView.item(atRow: row) else { return sum }
            return sum + self.outlineView(outlineView, heightOfRowByItem: item)
                + outlineView.intercellSpacing.height
        }
        return 6 + searchField.intrinsicContentSize.height + 6 + 4 + listHeight + 6
    }

    /// ドラッグで運ぶ型。item＝確定した 1 項目（JSON）／items＝複数項目（JSON 配列。ストックパネルの
    /// チェック項目タブがフォルダを右ペインへ渡すのに使う。ステップ268）／editor＝項目シートを開く印。
    /// 右ペインは item／items を「コピー挿入する項目」として受ける＝ライブラリ発もストック発も同じ型。
    static let itemDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.checkuplibraryitem")
    static let itemsDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.checkuplibraryitems")
    static let editorDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.checkuplibraryeditor")

    // MARK: - ノード

    private final class Node: NSObject {
        enum Payload {
            case editor                            // チェック項目…
            case item(CheckupItem)                 // 挿入できる 1 項目
            case category(String)                  // 開閉カテゴリ（値＝開閉状態の記憶キー）
            case separatorLine                     // 区切り線
        }
        let payload: Payload
        let title: String
        var children: [Node]

        init(payload: Payload, title: String, children: [Node] = []) {
            self.payload = payload
            self.title = title
            self.children = children
        }

        var categoryKey: String? {
            if case .category(let key) = payload { return key }
            return nil
        }
    }

    // MARK: - 状態

    private static let expandedDefaultsKey = "checkupLibraryExpanded"

    private let searchField = NSSearchField()
    private let outlineView: NSOutlineView = CheckupLibraryOutlineView()
    private var nodes: [Node] = []
    private var expanded: Set<String>
    private var isReloading = false
    private var filterText: String { searchField.stringValue }

    // MARK: - 初期化

    init() {
        expanded = Set(UserDefaults.standard.stringArray(forKey: Self.expandedDefaultsKey) ?? [])
        super.init(frame: .zero)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("checkupLibrary"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowHeight = 21
        outlineView.style = .plain
        outlineView.indentationPerLevel = 13
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.allowsMultipleSelection = true   // 複数の組み込み項目をまとめてドラッグできるように
        // ⚠️ 引き出しの中では**背景を塗らない**＝地は矢羽ごと引き出し（LibraryDrawer）が描く。
        //   塗ると本体と矢羽の色が食い違う。理由と経緯は FormattingLibraryView の同じ箇所を参照。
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

    // MARK: - カタログの組み立て

    /// 絞り込みの変化などで組み立て直す。開閉状態は維持される。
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

    /// 並び＝モック確定の構成（2026-08-13）:
    /// チェック項目… ／ 既定項目（フォルダはカテゴリ）／ 同梱ライブラリのカテゴリ
    /// （末尾にあった「カスタムチェック項目」はステップ268 でストックパネルへ移した）
    private func buildNodes(filter: String) -> [Node] {
        var result: [Node] = []
        let filtering = !filter.isEmpty

        func itemLeaf(_ item: CheckupItem) -> Node {
            Node(payload: .item(item), title: item.localizedName)
        }
        func category(_ key: String, _ title: String, _ children: [Node]) -> Node? {
            guard filtering else {
                return Node(payload: .category(key), title: title, children: children)
            }
            if matches(title, filter) {
                return Node(payload: .category(key), title: title, children: children)
            }
            let hit = children.filter { matches($0.title, filter) }
            guard !hit.isEmpty else { return nil }
            return Node(payload: .category(key), title: title, children: hit)
        }
        func append(_ node: Node?) {
            if let node { result.append(node) }
        }
        func appendLeaf(_ node: Node) {
            if !filtering || matches(node.title, filter) { result.append(node) }
        }
        func separatorLine() {
            // 絞り込み中は区切り線を出さない（ヒットだけを詰めて見せる）
            if !filtering { result.append(Node(payload: .separatorLine, title: "")) }
        }

        // チェック項目…（◆＝作るとカスタム項目になる）
        appendLeaf(Node(payload: .editor, title: String(localized: "Check Item…")))
        separatorLine()

        // 既定項目（DefaultCheckup.xml の並びのまま。フォルダはカテゴリに）
        for entry in defaultsProvider() {
            switch entry {
            case .item(let item):
                appendLeaf(itemLeaf(item))
            case .folder(let folder):
                append(category("default:\(folder.name)", folder.name,
                                folder.items.map { itemLeaf($0) }))
            }
        }
        separatorLine()

        // 同梱ライブラリ（フォント別「にない文字」等。フォルダはカテゴリに）
        for entry in bundledProvider() {
            switch entry {
            case .item(let item):
                appendLeaf(itemLeaf(item))
            case .folder(let folder):
                append(category("lib:\(folder.name)", folder.name,
                                folder.items.map { itemLeaf($0) }))
            }
        }

        return result
    }

    /// 絞り込みの一致判定（大文字小文字は無視。日本語はそのまま部分一致）。
    private func matches(_ title: String, _ filter: String) -> Bool {
        title.localizedCaseInsensitiveContains(filter)
    }
}

// MARK: - 絞り込み欄（NSSearchField）

extension CheckupLibraryView: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        reloadCatalog()
    }
}

// MARK: - アウトライン

/// ライブラリのアウトライン。開示三角と本文の位置調整はサイドバーと同じ較正値。
/// ドラッグはコピーのみ（組み込み項目は挿入専用＝Finder へ落としても何も起きない。
/// `.checup9` の書き出しはリストの行かストックパネルの◆から）。
private final class CheckupLibraryOutlineView: NSOutlineView {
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
        .copy
    }
}

extension CheckupLibraryView: NSOutlineViewDataSource, NSOutlineViewDelegate {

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
        case .editor, .item: return true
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
            let identifier = NSUserInterfaceItemIdentifier("checkupLibrarySeparator")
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

        let identifier = NSUserInterfaceItemIdentifier("checkupLibraryCell")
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

    /// 行のセル（マーク＋名前）。◆＝「チェック項目…」（作るとカスタム項目になる）。
    /// 組み込み項目はマークなし（右ペインの見た目と揃える）。
    private final class LibraryCellView: NSTableCellView {
        private let markView = CheckupItemMark.makeImageView()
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
            var showsMark = false
            var font = NSFont.systemFont(ofSize: 12)
            switch node.payload {
            case .editor:
                showsMark = true                    // ◆＝作るとカスタム項目になる
            case .item:
                break                               // 組み込み項目はマークなし
            case .category:
                font = NSFont.systemFont(ofSize: 12, weight: .bold)
            case .separatorLine:
                break
            }
            markView.isHidden = !showsMark
            markWidthConstraint.constant = showsMark ? CheckupItemMark.width : 0
            textGapConstraint.constant = showsMark ? CheckupItemMark.textGap : 0
            textField?.stringValue = node.title
            textField?.font = font
            textField?.textColor = .labelColor
        }
    }

    // MARK: クリック（カテゴリの開閉）・ダブルクリック（挿入）

    /// 単クリックでカテゴリを開閉する。開示三角の領域内のクリックは無視
    /// （NSOutlineView 側の開閉と二重処理になり即座に戻るため＝整形ライブラリと同じ手当て）。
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

    @objc private func outlineDoubleClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node else { return }
        switch node.payload {
        case .editor:
            onOpenEditor?()
        case .item(let item):
            onInsertItem?(item)              // 組み込み＝挿入（整形ライブラリの流儀）
        case .category:
            if !node.children.isEmpty { toggle(node) }
        case .separatorLine:
            break
        }
    }

    /// 開示三角のクリックと同じくアニメーション付きで開閉する（整形のライブラリと同じ）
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
        guard !isReloading, filterText.isEmpty,
              let node = notification.userInfo?["NSObject"] as? Node,
              let key = node.categoryKey else { return }
        if isExpanded { expanded.insert(key) } else { expanded.remove(key) }
        UserDefaults.standard.set(expanded.sorted(), forKey: Self.expandedDefaultsKey)
    }

    // MARK: ドラッグ（右ペインへ＝狙った位置にコピー挿入）

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? Node else { return nil }
        switch node.payload {
        case .item(let checkupItem):
            guard let data = try? JSONEncoder().encode(checkupItem) else { return nil }
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setData(data, forType: Self.itemDragType)
            return pasteboardItem
        case .editor:
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setString("editor", forType: Self.editorDragType)
            return pasteboardItem
        case .category, .separatorLine:
            return nil
        }
    }
}
