//
//  CheckupSidebar.swift
//  Ukigami
//
//  チェックパネルのサイドバー（ステップ254・2026-08-13）＝**チェックリスト一覧の専用面**:
//  リスト一覧（クリック＝切替・ダブルクリック＝改名・ドラッグ＝並べ替え／フォルダへの出し入れ）
//  ＋固定ヘッダのタイトル＋下部バー [＋ − …]（＋＝新規リスト〈空〉・−＝削除〈フォルダは中身ごと〉・
//  …＝保存/別名で保存…/名称を変更…/元に戻す ＋ フォルダを追加/書き出し…/読み込み…）。
//  ⚠️ **往復した箇所**＝ステップ254〜2026-08-21 は2面切替【ライブラリ｜チェックリスト】だった。
//    面切替が「リスト一覧とカタログを排他にする」＝実務で煩雑というユーザー判断で、
//    **ライブラリはパネル中段の「…」から開く引き出し（NSPopover）へ移設**し、ヘッダは
//    固定タイトルへ戻した（整形サイドバーと同時・同型）。
//  構造・トーン・較正値は FormattingSetsSidebar（ステップ235/244）の移植。
//  **ステップ271（2026-08-19）でチェックリスト一覧にフォルダ（1階層・Checkup.json v6）を導入**＝
//  それまでのフラット一覧（行の識別＝名前）から、整形サイドバーと同じ「リスト or フォルダ」の
//  アウトライン（行の識別＝ID。フォルダは同名可のため）へ移植した。「…」の下段
//  （フォルダを追加／書き出し…／読み込み…）もこのとき新設。
//

import AppKit
import UniformTypeIdentifiers

@MainActor
final class CheckupSidebar: NSView {

    /// 単独クリックでリストが選ばれた（＝現在リストの切替）
    var onSelectList: ((String) -> Void)?
    /// ＋＝新規チェックリスト…（空で作る。シート表示はパネルの仕事）
    var onNewList: (() -> Void)?
    /// 「…」＝保存／別名で保存…／名称を変更…／元に戻す（対象＝現在リスト）
    var onSave: (() -> Void)?
    var onSaveAs: (() -> Void)?
    var onRename: (() -> Void)?
    var onRevert: (() -> Void)?

    // ※ 第2面＝ライブラリ（ステップ254〜）は **2026-08-21 に廃止**＝ライブラリは
    //   パネル中段の「…」から開く引き出し（NSPopover）へ移った。サイドバーは
    //   **チェックリスト一覧の専用面**になり、ヘッダは固定タイトルへ（整形と同時・同型）。

    static let defaultWidth: CGFloat = 170
    static let minWidth: CGFloat = 130

    private static let dragType = NSPasteboard.PasteboardType("com.monokano.ukigami.checkuplist")

    /// 一覧の行（リスト or フォルダのスナップショット）。
    private final class Node: NSObject {
        let id: UUID
        let isGroup: Bool
        let name: String
        let isDirty: Bool          // リストのみ
        let isExpanded: Bool       // フォルダのみ
        var children: [Node]

        init(id: UUID, isGroup: Bool, name: String,
             isDirty: Bool = false, isExpanded: Bool = false, children: [Node] = []) {
            self.id = id
            self.isGroup = isGroup
            self.name = name
            self.isDirty = isDirty
            self.isExpanded = isExpanded
            self.children = children
        }
    }

    /// 固定ヘッダのタイトル（整形サイドバーの titleLabel と同じ体裁＝11pt・secondary）。
    /// ⚠️ ステップ254〜2026-08-21 は面切替セグメントだった＝**往復した箇所**。
    private let titleLabel: NSTextField = {
        let field = NSTextField(labelWithString: String(localized: "Checklists"))
        field.font = NSFont.systemFont(ofSize: 11)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        // 圧縮抵抗を下げる＝幅不足でウィンドウを押し広げない（実測済みの罠。整形と同じ）
        field.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }()

    private let outlineView: NSOutlineView = CheckupSidebarOutlineView()
    private let listsScroll = NSScrollView()
    private let addRemoveButton = AddRemoveButton()
    private let moreButton = AddRemoveButton.makeFlatButton(
        symbol: "ellipsis",
        accessibilityDescription: String(localized: "More Actions"))
    /// 下部バーの上の線（右ペインの下部バーの線と bottom-28 で一直線に揃う）
    private let barLine = NSBox()
    private var actionsPopover: NSPopover?

    private var nodes: [Node] = []
    /// refresh による選択合わせ・開閉合わせを Store へ流さないためのガード
    private var isRefreshing = false
    /// 一覧に表示中の現在リスト名（ハイライト対象）
    private var currentListName: String?

    private var items: [CheckupListItem] { CheckupStore.shared.items }

    /// ヘッダ（タイトル）の縦中心（パネルが右ペイン上段と横一直線に揃えるために公開）
    var headerButtonCenterY: NSLayoutYAxisAnchor { titleLabel.centerYAnchor }

    /// ヘッダ下の区切り線
    private let headerLine = NSBox()

    // MARK: - 初期化

    init() {
        super.init(frame: .zero)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("checklist"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowHeight = 21
        outlineView.style = .plain
        outlineView.indentationPerLevel = 13
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.allowsMultipleSelection = true
        // ⚠️ 背景は塗らない＝パネルの地のまま（ステップ282・整形サイドバーと同時同型。
        //   トーン差の廃止は**往復した箇所**＝経緯は FormattingSetsSidebar 冒頭コメント）。
        //   既定（`controlBackgroundColor`）では地と別物になるので `.clear` を明示する。
        outlineView.backgroundColor = .clear
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(outlineDoubleClicked(_:))
        outlineView.registerForDraggedTypes([Self.dragType])

        listsScroll.documentView = outlineView
        listsScroll.hasVerticalScroller = true
        listsScroll.autohidesScrollers = true
        listsScroll.borderType = .noBorder
        listsScroll.drawsBackground = false
        // 一覧の上マージンはインセットで取る（スクロールしても先頭行が線に食い込まない）
        listsScroll.automaticallyAdjustsContentInsets = false
        listsScroll.contentInsets = NSEdgeInsets(top: 10, left: 0, bottom: 0, right: 0)
        listsScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(listsScroll)

        headerLine.boxType = .separator
        headerLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerLine)

        addSubview(titleLabel)

        // 下部バー（線＋[＋ − …]）。右ペインの下部バーと同じ高さ 28pt・並び・線は一直線
        barLine.boxType = .separator
        barLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(barLine)
        addRemoveButton.onAdd = { [weak self] in self?.addPressed() }
        addRemoveButton.onRemove = { [weak self] in self?.removeSelected() }
        addRemoveButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(addRemoveButton)
        moreButton.target = self
        moreButton.action = #selector(showActionsPopover(_:))
        addSubview(moreButton)

        // ヘッダの縦位置＝持ち主が headerButtonCenterY への required 制約で決める。
        // 単体使用時のフォールバックを low で置く。
        // ⚠️ 高さはセグメント時代（20pt＋線まで4pt）と揃える＝タイトルはラベル（約14pt）なので
        //   bottom 基準だとヘッダが縮む。**centerY+14** で「20pt のボタンが居たとき」と同じにする
        //   （整形サイドバーと同じ較正）。
        let headerTopFallback = titleLabel.centerYAnchor.constraint(equalTo: topAnchor,
                                                                    constant: 14)
        headerTopFallback.priority = .defaultLow

        NSLayoutConstraint.activate([
            // ヘッダの背景は塗らない＝パネルの地のまま（ステップ282。HeaderBackdropView は廃止）
            headerTopFallback,
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor,
                                                 constant: -10),

            headerLine.topAnchor.constraint(equalTo: titleLabel.centerYAnchor, constant: 14),
            headerLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: trailingAnchor),

            listsScroll.topAnchor.constraint(equalTo: headerLine.bottomAnchor),
            listsScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            listsScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            listsScroll.bottomAnchor.constraint(equalTo: barLine.topAnchor),

            // 下部バー＝28pt（右ペインの bottomBarHeight と同値）
            barLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            barLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            barLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -28),
            addRemoveButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            addRemoveButton.centerYAnchor.constraint(equalTo: barLine.bottomAnchor, constant: 14),
            moreButton.leadingAnchor.constraint(equalTo: addRemoveButton.trailingAnchor,
                                                constant: 8),
            moreButton.centerYAnchor.constraint(equalTo: addRemoveButton.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 28),
            moreButton.heightAnchor.constraint(equalToConstant: 20),
        ])
        updateRemoveEnabled()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // ※ 面切替（faceChanged / applyFace / Face / checkupSidebarFace）は 2026-08-21 に削除。
    //   ライブラリはパネル中段の☰の引き出しへ移り、サイドバーは1面に戻った。
    //   下部バーの `[＋ − …]` は**常に有効**（ライブラリ面のときだけ隠す分岐も一緒に消えた）。

    // MARK: - 表示更新

    /// Store の内容で一覧を組み立て直し、開閉状態を復元して現在リストの行を選択する。
    /// `revealCurrentList` なら、現在リストの所属フォルダがたたまれていても展開して見せる
    /// （サイドバーを開いた瞬間に使う。通常の refresh では開閉状態を尊重する）。
    func refresh(currentListName: String?, revealCurrentList: Bool = false) {
        self.currentListName = currentListName
        isRefreshing = true
        nodes = items.map { item -> Node in
            switch item {
            case .set(let set):
                return Node(id: set.id, isGroup: false, name: set.name, isDirty: set.isDirty)
            case .group(let group):
                let children = group.sets.map {
                    Node(id: $0.id, isGroup: false, name: $0.name, isDirty: $0.isDirty)
                }
                return Node(id: group.id, isGroup: true, name: group.name,
                            isExpanded: group.isExpanded, children: children)
            }
        }
        outlineView.reloadData()
        for node in nodes where node.isGroup {
            if node.isExpanded {
                outlineView.expandItem(node)
            } else {
                outlineView.collapseItem(node)
            }
        }
        if let name = currentListName, let node = findNode(listNamed: name) {
            var row = outlineView.row(forItem: node)
            if row < 0 && revealCurrentList,
               let parent = nodes.first(where: { group in
                   group.children.contains { $0.id == node.id }
               }) {
                outlineView.expandItem(parent)
                CheckupStore.shared.setGroupExpanded(id: parent.id, true)   // 見た目と一致させる
                row = outlineView.row(forItem: node)
            }
            if row >= 0 {
                outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                outlineView.scrollRowToVisible(row)
            } else {
                outlineView.deselectAll(nil)   // たたまれたフォルダの中＝選択表示なし
            }
        } else {
            outlineView.deselectAll(nil)
        }
        isRefreshing = false
        updateRemoveEnabled()
    }

    /// −の有効状態＝何か選択されていれば有効（フォルダも消せる。全削除になる場合は
    /// removeSelected 側で拒否）。
    private func updateRemoveEnabled() {
        addRemoveButton.canRemove = !outlineView.selectedRowIndexes.isEmpty
    }

    private func findNode(id: UUID) -> Node? {
        for node in nodes {
            if node.id == id { return node }
            if let child = node.children.first(where: { $0.id == id }) { return child }
        }
        return nil
    }

    private func findNode(listNamed name: String) -> Node? {
        for node in nodes {
            if !node.isGroup, node.name == name { return node }
            if let child = node.children.first(where: { $0.name == name }) { return child }
        }
        return nil
    }

    private func selectedNodes() -> [Node] {
        outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? Node }
    }

    // MARK: - ＋−（リスト面専用）

    private func addPressed() {
        onNewList?()
    }

    /// 削除（確認付き・複数選択対応・フォルダは中身ごと・最後の1つは守る）。
    private func removeSelected() {
        let selected = selectedNodes()
        guard !selected.isEmpty else { NSSound.beep(); return }
        let selectedGroupIDs = Set(selected.filter(\.isGroup).map(\.id))
        // 削除されるリストの総数（選択リスト＋選択フォルダの中身。二重数えを避ける）
        let directNames = Set(selected.filter { !$0.isGroup }.map(\.name))
        var deletedSetCount = directNames.count
        for node in selected where node.isGroup {
            deletedSetCount += node.children.filter { !directNames.contains($0.name) }.count
        }

        // リストが消えないとき（空フォルダだけの削除）は確認不要＝即実行
        guard deletedSetCount > 0 else {
            CheckupStore.shared.delete(setNames: directNames, groupIDs: selectedGroupIDs)
            return
        }
        guard let window else { NSSound.beep(); return }
        guard CheckupStore.shared.sets.count - deletedSetCount >= 1 else {
            // 全削除＝ポップアップが空になるので拒否（ストア側の防御と同じ）
            NSSound.beep()
            return
        }

        let title: String
        let message: String
        if !selectedGroupIDs.isEmpty {
            // フォルダを含む削除＝リストが消えるので件数を明示（整形サイドバーと同じ文面構成）
            let selectedGroups = selected.filter(\.isGroup)
            if selectedGroups.count == 1, let group = selectedGroups.first {
                title = String(localized: "Delete Folder “\(group.name)”")
            } else {
                title = String(localized: "Delete Folder")
            }
            message = String(localized: """
                Delete the selected items (including \(deletedSetCount) checklists)? \
                This cannot be undone.
                """)
        } else {
            title = String(localized: "Delete Checklist")
            if deletedSetCount == 1, let node = selected.first {
                message = String(localized:
                    "Delete the checklist “\(node.name)”? This cannot be undone.")
            } else {
                message = String(localized:
                    "Delete \(deletedSetCount) checklists? This cannot be undone.")
            }
        }
        UkigamiAlert.beginSheet(on: window, title: title, message: message,
                                buttons: [String(localized: "Delete"),
                                          String(localized: "Cancel")]) { choice in
            guard choice == 0 else { return }
            CheckupStore.shared.delete(setNames: directNames, groupIDs: selectedGroupIDs)
        }
    }

    // MARK: - 「…」ポップオーバー（保存／別名で保存…／名称を変更…／元に戻す＋フォルダ／書き出し／読み込み）

    @objc private func showActionsPopover(_ sender: NSButton) {
        actionsPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        // 上段4つの対象は**現在リスト**＝サイドバーの選択とは無関係（整形ステップ236 と同じ整理）。
        // 下段3つ（フォルダを追加／書き出し…／読み込み…）の対象は**サイドバーの選択**（ステップ271）。
        // **例外＝名称を変更…**: フォルダを1つだけ選んでいるときはそのフォルダを改名する（ステップ344）。
        let current = CheckupStore.shared.currentSet
        let folderToRename = singleSelectedGroup()
        popover.contentViewController = ChecklistActionsViewController(
            hasCurrentList: current != nil,
            canRename: current != nil || folderToRename != nil,
            isCurrentListDirty: current?.isDirty ?? false,
            hasExportableSelection: !selectedListIDs(includeGroupContents: true).isEmpty,
            onSave: { [weak self] in
                self?.actionsPopover?.close()
                self?.onSave?()
            },
            onSaveAs: { [weak self] in
                self?.actionsPopover?.close()
                self?.onSaveAs?()
            },
            onRename: { [weak self] in
                self?.actionsPopover?.close()
                if let folderToRename {
                    self?.renameGroup(folderToRename)
                } else {
                    self?.onRename?()
                }
            },
            onRevert: { [weak self] in
                self?.actionsPopover?.close()
                self?.onRevert?()
            },
            onAddGroup: { [weak self] in
                self?.actionsPopover?.close()
                self?.addGroup()
            },
            onExport: { [weak self] in
                self?.actionsPopover?.close()
                self?.exportSelected()
            },
            onImport: { [weak self] in
                self?.actionsPopover?.close()
                self?.importLists()
            })
        actionsPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// 選択がフォルダ1つだけならそのノード（「名称を変更…」の対象判定）。
    private func singleSelectedGroup() -> Node? {
        let selected = selectedNodes()
        guard selected.count == 1, let node = selected.first, node.isGroup else { return nil }
        return node
    }

    /// フォルダの改名シート。同名チェックはしない＝インライン編集と同じ（空だけ不可）。
    private func renameGroup(_ node: Node) {
        guard let window else { NSSound.beep(); return }
        // シート題は「…」なし（整形パネルと同じ）。「…」はボタン側のキー
        FormattingNameSheet.begin(on: window, title: String(localized: "Change Name"),
                                  initialName: node.name,
                                  placeholder: String(localized: "Folder name"))
        { name in
            guard let name, name != node.name else { return }
            CheckupStore.shared.renameGroup(id: node.id, to: name)   // 通知経由で表示更新
        }
    }

    /// 選択中のリスト ID（出現順）。`includeGroupContents` なら選択フォルダの中身も含める（書き出し用）。
    private func selectedListIDs(includeGroupContents: Bool) -> [UUID] {
        var ids: [UUID] = []
        for node in selectedNodes() {
            if node.isGroup {
                if includeGroupContents {
                    ids.append(contentsOf: node.children.map(\.id))
                }
            } else {
                ids.append(node.id)
            }
        }
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// 新しい空フォルダを追加して、名前のインライン編集を開始する。
    private func addGroup() {
        // 挿入位置＝選択行が属するトップレベル項目の直後（未選択なら末尾）
        var afterItemID: UUID?
        if let node = selectedNodes().last {
            if nodes.contains(where: { $0.id == node.id }) {
                afterItemID = node.id
            } else if let parent = nodes.first(where: { group in
                group.children.contains { $0.id == node.id }
            }) {
                afterItemID = parent.id
            }
        }
        let id = CheckupStore.shared.addGroup(named: String(localized: "New Folder"),
                                              afterItemID: afterItemID)
        // addGroup の didChange 通知で refresh 済み＝行を探して編集に入る
        beginRenaming(itemID: id)
    }

    private func exportSelected() {
        // 選択からフォルダ構造を組み立てる（フォルダ選択はフォルダごと記録され、読み込みで
        // フォルダとして復元される）。フォルダ内のリストを個別にも選択していた場合はフォルダ側に
        // 一本化（二重に書き出さない）。整形サイドバーの exportSelected と同型。
        let selected = selectedNodes()
        var folders: [CheckupStore.ChecklistExportFolder] = []
        var coveredByFolder = Set<UUID>()
        for node in selected where node.isGroup {
            folders.append(.init(name: node.name, checklistIDs: node.children.map(\.id)))
            coveredByFolder.formUnion(node.children.map(\.id))
        }
        var rootIDs: [UUID] = []
        for node in selected where !node.isGroup {
            if !coveredByFolder.contains(node.id) && !rootIDs.contains(node.id) {
                rootIDs.append(node.id)
            }
        }
        let totalCount = rootIDs.count + folders.reduce(0) { $0 + $1.checklistIDs.count }
        guard totalCount > 0, let window else { NSSound.beep(); return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        if folders.isEmpty, rootIDs.count == 1,
           let name = CheckupStore.shared.set(withID: rootIDs[0])?.name {
            panel.nameFieldStringValue = name + ".json"
        } else if folders.count == 1, rootIDs.isEmpty {
            panel.nameFieldStringValue = folders[0].name + ".json"   // フォルダ単体＝フォルダ名
        } else {
            panel.nameFieldStringValue = String(localized: "Checklists") + ".json"
        }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try CheckupStore.shared.exportChecklistData(setIDs: rootIDs,
                                                                       folders: folders)
                try data.write(to: url, options: .atomic)
            } catch {
                UkigamiAlert.beginSheet(on: window, title: String(localized: "Export failed"),
                                        message: error.localizedDescription,
                                        buttons: [String(localized: "OK")]) { _ in }
            }
        }
    }

    private func importLists() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                _ = try CheckupStore.shared.importChecklists(from: url)
            } catch {
                UkigamiAlert.beginSheet(on: window, title: String(localized: "Import failed"),
                                        message: error.localizedDescription,
                                        buttons: [String(localized: "OK")]) { _ in }
            }
        }
    }

    // MARK: - 名称のインライン編集（ダブルクリック）

    @objc private func outlineDoubleClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node else { return }
        beginRenaming(row: row, node: node)
    }

    private func beginRenaming(itemID: UUID) {
        guard let node = findNode(id: itemID) else { return }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        beginRenaming(row: row, node: node)
    }

    /// ⚠️ パネルは becomesKeyOnlyIfNeeded=true＝ダブルクリックだけではキーにならず入力が
    /// 届かない（整形サイドバー・ストックと同じ手当て＝明示的にキーへ）。
    private func beginRenaming(row: Int, node: Node) {
        guard row >= 0 else { return }
        outlineView.scrollRowToVisible(row)
        guard let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true)
                as? NSTableCellView,
              let field = cell.textField else { return }
        field.stringValue = node.name   // 表示用の ● 印を外した素の名前に差し替えて編集に入る
        window?.makeKeyAndOrderFront(nil)
        field.isEditable = true
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }
}

// MARK: - 開示三角の位置調整（較正は整形サイドバーの SidebarOutlineView と同じ）

/// .plain の既定は三角が左端に寄りすぎ・本文が離れすぎ＝三角を +4 右へ・セル本文を −6 左へ
/// （実測較正。値はユーザー指定 2026-07-12。ステップ271 でフォルダ導入に伴い三角の調整も持ち込んだ）。
private final class CheckupSidebarOutlineView: NSOutlineView {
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
}

// MARK: - NSOutlineViewDataSource / Delegate

extension CheckupSidebar: NSOutlineViewDataSource, NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        SidebarRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return nodes.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? Node else { return nodes[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Node)?.isGroup ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        // セルはリスト用／フォルダ用で別（フォルダはフォルダアイコン付き＝レイアウトが違う）
        let identifier = NSUserInterfaceItemIdentifier(
            node.isGroup ? "checklistGroupCell" : "checklistCell")
        let cell: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier,
                                             owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.lineBreakMode = .byTruncatingTail
            field.isEditable = false          // 編集はダブルクリックで明示的に入る
            field.isBordered = false
            field.drawsBackground = false
            field.delegate = self
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            var leading: CGFloat = 2
            if node.isGroup {
                // 「入れ物」であることを一目で伝えるフォルダアイコン
                let icon = NSImageView()
                icon.image = NSImage(systemSymbolName: "folder",
                                     accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
                icon.contentTintColor = .secondaryLabelColor
                icon.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(icon)
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 16),
                ])
                leading = 21
            }
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        if node.isGroup {
            cell.textField?.stringValue = node.name
            cell.textField?.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            cell.textField?.textColor = .labelColor
        } else {
            // 未保存の ● は名前の先頭（整形サイドバーと同じ見せ方）
            cell.textField?.stringValue = (node.isDirty ? "● " : "") + node.name
            cell.textField?.font = NSFont.systemFont(ofSize: 13)
            cell.textField?.textColor = .labelColor
        }
        cell.textField?.isEditable = false
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateRemoveEnabled()   // refresh 中でも−の有効状態は合わせる
        guard !isRefreshing else { return }
        let selected = selectedNodes()
        // 単独選択のリストだけ切替。複数選択・フォルダ選択では現在リストを変えない
        guard selected.count == 1, let node = selected.first, !node.isGroup,
              node.name != currentListName else { return }
        currentListName = node.name
        onSelectList?(node.name)
    }

    // MARK: 開閉状態の保存

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !isRefreshing,
              let node = notification.userInfo?["NSObject"] as? Node, node.isGroup else { return }
        CheckupStore.shared.setGroupExpanded(id: node.id, true)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !isRefreshing,
              let node = notification.userInfo?["NSObject"] as? Node, node.isGroup else { return }
        CheckupStore.shared.setGroupExpanded(id: node.id, false)
    }

    // MARK: 並べ替え・フォルダへの出し入れ（ドラッグ）

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? Node else { return nil }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(node.id.uuidString, forType: Self.dragType)
        return pasteboardItem
    }

    /// ドラッグ中の全ノードを取り出す（複数選択のドラッグに対応）。
    private func draggedNodes(_ info: NSDraggingInfo) -> [Node] {
        guard let pasteboardItems = info.draggingPasteboard.pasteboardItems else { return [] }
        return pasteboardItems.compactMap { pbItem -> Node? in
            guard let string = pbItem.string(forType: Self.dragType),
                  let id = UUID(uuidString: string) else { return nil }
            return findNode(id: id)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard (info.draggingSource as? NSOutlineView) === outlineView else { return [] }
        let dragged = draggedNodes(info)
        guard !dragged.isEmpty else { return [] }
        let draggedIDs = Set(dragged.map(\.id))
        let hasGroup = dragged.contains(where: \.isGroup)

        if item == nil {
            guard index >= 0 else { return [] }
            return .move                                 // トップレベルの行間＝リストもフォルダも置ける
        }
        guard let target = item as? Node, target.isGroup else { return [] }
        if hasGroup {
            // フォルダはフォルダの中に入れられない＝掴んだものにフォルダが含まれるなら、
            // その対象フォルダの直後（トップレベル）へ付け替える（整形サイドバーと同じ）。
            guard !draggedIDs.contains(target.id),
                  let topIndex = nodes.firstIndex(where: { $0.id == target.id }) else { return [] }
            outlineView.setDropItem(nil, dropChildIndex: topIndex + 1)
            return .move
        }
        return .move                                     // すべてリスト → フォルダへ入れられる
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        let dragged = draggedNodes(info)
        guard !dragged.isEmpty else { return false }
        let draggedIDs = Set(dragged.map(\.id))

        if let target = item as? Node, target.isGroup {
            return dropIntoGroup(target, at: index, draggedIDs: draggedIDs)
        }
        guard index >= 0 else { return false }
        return dropAtTopLevel(childIndex: index, draggedIDs: draggedIDs)
    }

    /// ドラッグされた全項目を document 順で取り出し、`remaining`（残り）と `moved`（挿入用）に分ける。
    /// フォルダが掴まれていれば中身ごと 1 単位で移す（中のリストを個別に選んでいても二重に扱わない）。
    private func extractDragged(_ draggedIDs: Set<UUID>)
        -> (remaining: [CheckupListItem], moved: [CheckupListItem]) {
        var remaining: [CheckupListItem] = []
        var moved: [CheckupListItem] = []
        for item in items {
            switch item {
            case .set(let set):
                if draggedIDs.contains(set.id) { moved.append(.set(set)) }
                else { remaining.append(item) }
            case .group(var group):
                if draggedIDs.contains(group.id) {
                    moved.append(.group(group))           // フォルダごと移動＝中身も一緒に
                } else {
                    var kept: [CheckupSet] = []
                    for set in group.sets {
                        if draggedIDs.contains(set.id) { moved.append(.set(set)) }
                        else { kept.append(set) }
                    }
                    group.sets = kept
                    remaining.append(.group(group))
                }
            }
        }
        return (remaining, moved)
    }

    /// トップレベルの childIndex 位置へ、ドラッグされた項目（リスト／フォルダ）を document 順でまとめて移す。
    private func dropAtTopLevel(childIndex index: Int, draggedIDs: Set<UUID>) -> Bool {
        // 挿入位置のアンカー＝index 以降で最初の「ドラッグされていない」トップレベル項目の ID
        var anchorID: UUID?
        if index < nodes.count {
            for j in index..<nodes.count where !draggedIDs.contains(nodes[j].id) {
                anchorID = nodes[j].id
                break
            }
        }
        let (remaining, moved) = extractDragged(draggedIDs)
        guard !moved.isEmpty else { return false }

        var newItems = remaining
        let insertAt = anchorID.flatMap { id in newItems.firstIndex { $0.id == id } } ?? newItems.count
        newItems.insert(contentsOf: moved, at: insertAt)
        CheckupStore.shared.replaceItems(newItems)
        return true
    }

    /// フォルダ target の childIndex 位置へ、ドラッグされたリストをまとめて入れる。
    /// （validateDrop の付け替えにより、ここへ来るのは掴んだものが全てリストのときだけ。）
    private func dropIntoGroup(_ target: Node, at index: Int, draggedIDs: Set<UUID>) -> Bool {
        guard let groupObj = items.first(where: { $0.asGroup?.id == target.id })?.asGroup
        else { return false }
        var anchorID: UUID?
        if index != NSOutlineViewDropOnItemIndex, index >= 0, index < groupObj.sets.count {
            for j in index..<groupObj.sets.count where !draggedIDs.contains(groupObj.sets[j].id) {
                anchorID = groupObj.sets[j].id
                break
            }
        }
        let (remaining, moved) = extractDragged(draggedIDs)
        let movedSets = moved.compactMap(\.asSet)
        guard movedSets.count == moved.count, !movedSets.isEmpty else { return false }

        var newItems = remaining
        guard let groupIndex = newItems.firstIndex(where: { $0.asGroup?.id == target.id }),
              var group = newItems[groupIndex].asGroup else { return false }
        let insertAt = anchorID.flatMap { id in group.sets.firstIndex { $0.id == id } }
            ?? group.sets.count
        group.sets.insert(contentsOf: movedSets, at: insertAt)
        newItems[groupIndex] = .group(group)
        CheckupStore.shared.replaceItems(newItems)
        return true
    }
}

// MARK: - 名称編集の確定（NSTextFieldDelegate）

extension CheckupSidebar: NSTextFieldDelegate {

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        field.isEditable = false
        let row = outlineView.row(for: field)
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // リストの同名は完全に防止（Xojo 版踏襲）: 使用中の名前は拒否して元に戻す。フォルダは同名可
        let takenBySet = !node.isGroup
            && CheckupStore.shared.isSetNameTaken(name, excludingName: node.name)
        if takenBySet { NSSound.beep() }
        if !name.isEmpty, name != node.name, !takenBySet {
            if node.isGroup {
                CheckupStore.shared.renameGroup(id: node.id, to: name)
            } else {
                CheckupStore.shared.renameSet(named: node.name, to: name)   // 通知経由で表示が戻る
            }
        } else {
            let marker = (!node.isGroup && node.isDirty) ? "● " : ""
            field.stringValue = marker + node.name
        }
    }
}

// MARK: - 「…」のアクションポップオーバー

/// 現在リストの操作（保存／別名で保存…／名称を変更…／元に戻す）＋一覧操作（フォルダを追加／
/// 書き出し…／読み込み…）のボタン7つ＝整形サイドバーの `SidebarActionsViewController` と同じ構成
/// （ステップ271 で下段3つを新設。それまでは上段4つだけ）。
/// キー equivalent は付けない＝必ず明示クリック（暴発防止の流儀）。
/// ⚠️ 上段4つは**現在リスト**が対象・下段3つは**サイドバーの選択**が対象＝**対象が違う**ので
/// 10pt 空けて段を分ける。
/// 例外＝「名称を変更…」はフォルダを1つだけ選んでいればそのフォルダが対象（ステップ344）。
@MainActor
private final class ChecklistActionsViewController: NSViewController {

    private let hasCurrentList: Bool
    private let canRename: Bool
    private let isCurrentListDirty: Bool
    private let hasExportableSelection: Bool
    private let onSave: () -> Void
    private let onSaveAs: () -> Void
    private let onRename: () -> Void
    private let onRevert: () -> Void
    private let onAddGroup: () -> Void
    private let onExport: () -> Void
    private let onImport: () -> Void

    init(hasCurrentList: Bool, canRename: Bool, isCurrentListDirty: Bool, hasExportableSelection: Bool,
         onSave: @escaping () -> Void, onSaveAs: @escaping () -> Void,
         onRename: @escaping () -> Void, onRevert: @escaping () -> Void,
         onAddGroup: @escaping () -> Void,
         onExport: @escaping () -> Void, onImport: @escaping () -> Void) {
        self.hasCurrentList = hasCurrentList
        self.canRename = canRename
        self.isCurrentListDirty = isCurrentListDirty
        self.hasExportableSelection = hasExportableSelection
        self.onSave = onSave
        self.onSaveAs = onSaveAs
        self.onRename = onRename
        self.onRevert = onRevert
        self.onAddGroup = onAddGroup
        self.onExport = onExport
        self.onImport = onImport
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        func button(_ title: String, _ action: Selector, enabled: Bool = true) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.isEnabled = enabled
            return button
        }
        let saveButton = button(String(localized: "Save"),
                                #selector(savePressed), enabled: isCurrentListDirty)
        let saveAsButton = button(String(localized: "Save As…"),
                                  #selector(saveAsPressed), enabled: hasCurrentList)
        let renameButton = button(String(localized: "Change Name…"),
                                  #selector(renamePressed), enabled: canRename)
        let revertButton = button(String(localized: "Revert"),
                                  #selector(revertPressed), enabled: isCurrentListDirty)
        let groupButton = button(String(localized: "Add Folder"), #selector(addGroupPressed))
        let exportButton = button(String(localized: "Export…"),
                                  #selector(exportPressed), enabled: hasExportableSelection)
        let importButton = button(String(localized: "Import…"), #selector(importPressed))

        let buttons = [saveButton, saveAsButton, renameButton, revertButton,
                       groupButton, exportButton, importButton]
        let stack = NSStackView(views: buttons)
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 6
        stack.setCustomSpacing(10, after: revertButton)   // 対象が変わる境目
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        var constraints = [
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(equalToConstant: 150),
        ]
        constraints += buttons.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) }
        NSLayoutConstraint.activate(constraints)
        view = container
    }

    @objc private func savePressed(_ sender: Any?) { onSave() }
    @objc private func saveAsPressed(_ sender: Any?) { onSaveAs() }
    @objc private func renamePressed(_ sender: Any?) { onRename() }
    @objc private func revertPressed(_ sender: Any?) { onRevert() }
    @objc private func addGroupPressed(_ sender: Any?) { onAddGroup() }
    @objc private func exportPressed(_ sender: Any?) { onExport() }
    @objc private func importPressed(_ sender: Any?) { onImport() }
}
