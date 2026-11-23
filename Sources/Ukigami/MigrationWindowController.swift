//
//  MigrationWindowController.swift
//  Ukigami
//
//  設定移行ウィンドウ。前バージョン（Xojo 版＝monokano/Ukigami8）の設定から、
//  ユーザーが選択した項目だけを取り込む（LegacyImport がモデル側）。
//  - 表示しただけでは何も取り込まない。「選択した項目を取り込む」ボタンでのみ実行
//    （勝手に取り込まない＝2026-07-12 ユーザー確定。「表示のみ・実行はボタン」の原則とも同じ）。
//  - 初回起動時はこのウィンドウを出さず案内アラートだけ（LegacyImport 側。いきなり選択を
//    迫らない）。開くのはアプリメニュー「浮紙８の設定を取り込む…」＝いつでも・何度でも。
//  - 一覧はカテゴリ（整形セット／文字クラス／ストック／確認項目）＋項目のチェック式
//    アウトライン。カテゴリのチェックで配下を一括 ON/OFF（部分選択は混合状態表示）。
//

import AppKit

@MainActor
final class MigrationWindowController: NSWindowController,
                                       NSOutlineViewDataSource, NSOutlineViewDelegate {

    static let shared = MigrationWindowController()

    // MARK: ツリーのノード

    private final class ItemNode {
        let title: String
        let toolTip: String?
        /// 浮紙9側に名前・内容が完全一致する項目が既にある＝グレーアウト（チェック不可）
        let isDuplicate: Bool
        var isChecked: Bool
        init(title: String, toolTip: String? = nil, isDuplicate: Bool = false) {
            self.title = title
            self.toolTip = toolTip
            self.isDuplicate = isDuplicate
            self.isChecked = false   // 既定はすべて OFF（取り込む項目はユーザーが選ぶ）
        }
    }

    private final class CategoryNode {
        let title: String
        let items: [ItemNode]
        init(title: String, items: [ItemNode]) {
            self.title = title
            self.items = items
        }
    }

    // MARK: 状態（candidates の各配列と *Nodes は同じ並び＝zip で選択を写像する）

    private var candidates = LegacyImport.Candidates()
    private var categories: [CategoryNode] = []
    private var formattingNodes: [ItemNode] = []
    private var stockNodes: [ItemNode] = []
    private var checkupNodes: [ItemNode] = []

    // MARK: UI 部品

    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private let noteLabel = NSTextField(wrappingLabelWithString: "")
    private let importButton = NSButton(title: "", target: nil, action: nil)

    // MARK: 初期化

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 460),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = String(localized: "Import Ukigami 8 Settings")
        window.contentMinSize = NSSize(width: 420, height: 320)
        super.init(window: window)
        buildUI(in: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 開くたびに前バージョンのファイルを読み直す（選択は毎回すべて OFF に戻る）。
    func show() {
        reload()
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: UI 構築

    private func buildUI(in window: NSWindow) {
        guard let content = window.contentView else { return }

        messageLabel.font = NSFont.systemFont(ofSize: 13)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(messageLabel)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowHeight = 20
        // 縞（行の交互色）＝macOS 26 以降の白いウインドウ地でも一覧の範囲が分かる
        //（ストックパネルと同じ。ユーザー選択 2026-11-22・ステップ403）
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.dataSource = self
        outlineView.delegate = self

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)

        noteLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(noteLabel)

        let cancelButton = NSButton(title: String(localized: "Cancel"),
                                    target: self, action: #selector(cancel(_:)))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(cancelButton)

        importButton.title = String(localized: "Import Selected Items")
        importButton.target = self
        importButton.action = #selector(importSelected(_:))
        importButton.bezelStyle = .rounded
        importButton.keyEquivalent = "\r"
        importButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(importButton)

        NSLayoutConstraint.activate([
            messageLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            messageLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            messageLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            scrollView.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: noteLabel.topAnchor, constant: -10),

            noteLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            noteLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            noteLabel.bottomAnchor.constraint(equalTo: importButton.topAnchor, constant: -12),

            importButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            importButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            cancelButton.trailingAnchor.constraint(equalTo: importButton.leadingAnchor,
                                                   constant: -8),
            cancelButton.bottomAnchor.constraint(equalTo: importButton.bottomAnchor),
        ])
    }

    // MARK: 候補の読み込みとツリー構築

    private func reload() {
        candidates = LegacyImport.loadCandidates()

        // 重複はグレーアウト＝チェック不可。理由はツールチップで示す。
        // 整形セットは「同名あり」（同名セットの存在を完全に防止する大原則のため内容は見ない）、
        // それ以外は「同名・同内容あり」。
        let duplicateToolTip = String(localized: "The same item already exists in Ukigami 9.")
        let sameNameToolTip = String(
            localized: "A formatting set with the same name already exists in Ukigami 9.")
        formattingNodes = candidates.formattingSets.map { candidate in
            // 取り込み先は常に「浮紙8整形セット」フォルダなので、
            // 区切り線由来のフォルダ名（Folder 1 等）は表示しない。
            ItemNode(title: candidate.set.name,
                     toolTip: candidate.isDuplicate ? sameNameToolTip : nil,
                     isDuplicate: candidate.isDuplicate)
        }
        stockNodes = candidates.stockSteps.map {
            ItemNode(title: $0.step.displayName(),
                     toolTip: $0.isDuplicate ? duplicateToolTip
                                             : Self.findReplaceToolTip(for: $0.step),
                     isDuplicate: $0.isDuplicate)
        }
        checkupNodes = candidates.checkupItems.map {
            ItemNode(title: CheckupItem.localizedName(for: $0.item.name),
                     toolTip: $0.isDuplicate ? duplicateToolTip : $0.item.regex,
                     isDuplicate: $0.isDuplicate)
        }

        categories = []
        if !formattingNodes.isEmpty {
            categories.append(CategoryNode(title: String(localized: "Formatting Sets"),
                                           items: formattingNodes))
        }
        if !stockNodes.isEmpty {
            categories.append(CategoryNode(title: String(localized: "Stock"),
                                           items: stockNodes))
        }
        if !checkupNodes.isEmpty {
            categories.append(CategoryNode(title: String(localized: "Check Items"),
                                           items: checkupNodes))
        }

        let readErrors = candidates.readErrors
        if candidates.isEmpty && !readErrors.isEmpty {
            // 存在するのに読めなかった（2026-11-06 外部報告への対応）。エラー詳細を添える。
            var lines = [
                String(localized: "Ukigami 8 settings were found, but they could not be read."),
                String(localized: "Quit Ukigami, open it again, and try importing once more."),
                "",
            ]
            lines += readErrors.map {
                String(localized: "\($0.fileName): \($0.message)",
                       comment: "Legacy import read error. 1: file name, 2: error message")
            }
            messageLabel.stringValue = lines.joined(separator: "\n")
        } else if candidates.isEmpty {
            messageLabel.stringValue =
                String(localized: "No Ukigami 8 settings were found.")
        } else {
            messageLabel.stringValue = String(
                localized: "Select the items to import from Ukigami 8.")
        }
        scrollView.isHidden = candidates.isEmpty

        // 自動修正の注記（当てはまるものだけ。両方なら2行）。`\0` の注記はステップ348 で追加。
        var notes: [String] = []
        let repairedCount = candidates.repairedRegexCount
        if repairedCount > 0 {
            notes.append(String(
                localized: "Hyphens in \(repairedCount) regular expressions will be escaped for PCRE2 compatibility."))
        }
        let rewrittenCount = candidates.rewrittenReplacementCount
        if rewrittenCount > 0 {
            notes.append(String(
                localized: "\\0 in \(rewrittenCount) replacement patterns will be changed to $0 for PCRE2 compatibility."))
        }
        // 一部が読めなかった注記は見逃されやすいので赤字にする（ユーザー指摘 2026-11-06）。
        var errorNote: String?
        if !candidates.isEmpty && !readErrors.isEmpty {
            let files = readErrors.map(\.fileName).joined(separator: ", ")
            errorNote = String(localized: "Some Ukigami 8 settings could not be read: \(files)")
        }
        noteLabel.isHidden = notes.isEmpty && errorNote == nil
        let noteFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let noteText = NSMutableAttributedString()
        if let errorNote {
            noteText.append(NSAttributedString(string: errorNote, attributes: [
                .font: noteFont, .foregroundColor: NSColor.systemRed]))
        }
        if !notes.isEmpty {
            if noteText.length > 0 { noteText.append(NSAttributedString(string: "\n")) }
            noteText.append(NSAttributedString(string: notes.joined(separator: "\n"), attributes: [
                .font: noteFont, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        noteLabel.attributedStringValue = noteText

        outlineView.reloadData()
        outlineView.expandItem(nil, expandChildren: true)
        updateImportButton()
    }

    /// 検索置換行のツールチップ（検索→置換。Perl はスクリプト本体）。
    private static func findReplaceToolTip(for step: FormatStep) -> String? {
        if case .findReplace(.perl) = step.kind { return step.find }
        return step.find.isEmpty ? nil : step.find + " → " + step.replace
    }

    private func updateImportButton() {
        let anyChecked = categories.contains { $0.items.contains { $0.isChecked } }
        importButton.isEnabled = anyChecked
    }

    // MARK: アクション

    @objc private func cancel(_ sender: Any?) {
        close()
    }

    @objc private func importSelected(_ sender: Any?) {
        func selected<T, V>(_ nodes: [ItemNode], _ values: [T],
                            _ transform: (T) -> V) -> [V] {
            zip(nodes, values).filter { $0.0.isChecked }.map { transform($0.1) }
        }
        let count = LegacyImport.apply(
            formattingSets: selected(formattingNodes, candidates.formattingSets) { $0 },
            stockSteps: selected(stockNodes, candidates.stockSteps) { $0.step },
            checkupItems: selected(checkupNodes, candidates.checkupItems) { $0.item })
        close()
        _ = UkigamiAlert.run(title: String(localized: "Import Ukigami 8 Settings"),
                             message: String(localized: "\(count) items imported."),
                             buttons: [String(localized: "OK")],
                             style: .info)   // 完了報告も警告ではなく案内
    }

    /// チェックボックスの変更（カテゴリ＝配下を一括、項目＝カテゴリの混合状態を更新）。
    /// クリック後の state（三状態サイクル）には依存せず、クリック前の論理状態から次の状態を
    /// 決めて reload で表示へ反映する（全 ON→全 OFF、それ以外＝部分/ゼロ→全 ON）。
    @objc private func toggleCheckbox(_ sender: NSButton) {
        guard let cell = sender.superview as? CheckboxCell else { return }
        switch cell.node {
        case let category as CategoryNode:
            // 一括 ON/OFF はグレーアウト（重複）以外の項目だけを対象にする
            let importable = category.items.filter { !$0.isDuplicate }
            let newChecked = !importable.allSatisfy { $0.isChecked }
            for item in importable { item.isChecked = newChecked }
            for item in importable { outlineView.reloadItem(item) }
            outlineView.reloadItem(category)
        case let item as ItemNode:
            item.isChecked.toggle()
            outlineView.reloadItem(item)
            if let category = categories.first(where: { $0.items.contains { $0 === item } }) {
                outlineView.reloadItem(category)
            }
        default:
            break
        }
        updateImportButton()
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return categories.count }
        return (item as? CategoryNode)?.items.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return categories[index] }
        return (item as! CategoryNode).items[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is CategoryNode
    }

    // MARK: NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        false   // 選択は意味を持たない（チェックボックスだけ操作させる）
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("checkboxCell")
        let cell: CheckboxCell
        if let reused = outlineView.makeView(withIdentifier: identifier,
                                             owner: self) as? CheckboxCell {
            cell = reused
        } else {
            cell = CheckboxCell()
            cell.identifier = identifier
            cell.checkbox.target = self
            cell.checkbox.action = #selector(toggleCheckbox(_:))
        }
        switch item {
        case let category as CategoryNode:
            // カテゴリの状態はグレーアウト（重複）以外の項目だけで決める。
            // 全項目が重複ならカテゴリごと操作不可。
            let importable = category.items.filter { !$0.isDuplicate }
            let checkedCount = importable.filter { $0.isChecked }.count
            let state: NSControl.StateValue = checkedCount == 0 ? .off
                : (checkedCount == importable.count ? .on : .mixed)
            cell.configure(node: category, title: category.title, state: state,
                           isCategory: true, isEnabled: !importable.isEmpty, toolTip: nil)
        case let item as ItemNode:
            cell.configure(node: item, title: item.title,
                           state: item.isChecked ? .on : .off,
                           isCategory: false, isEnabled: !item.isDuplicate,
                           toolTip: item.toolTip)
        default:
            return nil
        }
        return cell
    }

    // MARK: チェックボックスセル

    /// チェックボックス 1 個のセル。action ハンドラは sender（checkbox）の superview から
    /// このセルを辿り、node で対象を特定する。
    private final class CheckboxCell: NSTableCellView {

        let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        /// 表示中のノード（CategoryNode か ItemNode）
        var node: AnyObject?

        init() {
            super.init(frame: .zero)
            checkbox.translatesAutoresizingMaskIntoConstraints = false
            addSubview(checkbox)
            NSLayoutConstraint.activate([
                checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                checkbox.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor,
                                                   constant: -4),
                checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        func configure(node: AnyObject, title: String, state: NSControl.StateValue,
                       isCategory: Bool, isEnabled: Bool, toolTip: String?) {
            self.node = node
            checkbox.allowsMixedState = isCategory   // 混合表示はカテゴリ行だけ
            checkbox.title = title
            checkbox.state = state
            checkbox.isEnabled = isEnabled           // 重複項目はグレーアウト＝操作不可
            checkbox.font = isCategory ? NSFont.boldSystemFont(ofSize: 12)
                                       : NSFont.systemFont(ofSize: 12)
            self.toolTip = toolTip
        }
    }
}
