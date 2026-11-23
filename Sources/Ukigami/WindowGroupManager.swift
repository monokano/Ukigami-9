//
//  WindowGroupManager.swift
//  Ukigami
//
//  ウインドウグループ（Xojo 版の移植）＝「表示中の編集ウィンドウ＋各パネル」の位置とサイズを
//  名前を付けて登録し、ショートカット（⇧⌥⌘0〜⇧⌥⌘9・登録順に自動割当）で再現する。
//  - メニュー: ウインドウ > ウインドウグループ（サブメニューは開くたびに menuNeedsUpdate で組み直す）。
//  - 登録…: 編集ウィンドウにシートを出す（グループに必ず編集ウィンドウが含まれるようにするため、
//    編集ウィンドウが無ければグレーアウト）。同名で登録すると既存グループを置き換える（＝更新の手段）。
//  - 適用: 編集ウィンドウがあれば最前面の 1 枚を移動、無ければ新規無題ウィンドウを作って配置。
//    パネルは記録どおりに表示＋位置復元し、記録に無いパネルは隠す。画面構成が変わっていた場合は
//    WindowFrameManager.Coordinator.fitInside で可視領域内へ収める。
//  - 永続化: ~/Library/Application Support/monokano/Ukigami9/WindowGroups.json
//    （ストック・整形セットと同じ置き場・同じ方式）。
//

import AppKit

// MARK: - 対象パネル

/// グループに記録するパネルの種別。各シングルトンコントローラへの橋渡しも担う。
enum WindowPanelKind: String, Codable, CaseIterable {
    case find, format, checkup, codepoint, stock

    @MainActor var panelWindow: NSWindow? {
        switch self {
        case .find: return FindPanelController.shared.window
        case .format: return FormatPanelController.shared.window
        case .checkup: return CheckupPanelController.shared.window
        case .codepoint: return CodepointPanelController.shared.window
        case .stock: return StockPanelController.shared.window
        }
    }

    @MainActor var isVisible: Bool { panelWindow?.isVisible == true }

    @MainActor func show() {
        switch self {
        case .find: FindPanelController.shared.show()
        case .format: FormatPanelController.shared.show()
        case .checkup: CheckupPanelController.shared.show()
        case .codepoint: CodepointPanelController.shared.show()
        case .stock: StockPanelController.shared.show()
        }
    }

    /// 各パネルの正規の「隠す」経路を通す（検索＝ハイライト解除・確認＝初期化、など）。
    @MainActor func hide() {
        guard isVisible else { return }
        switch self {
        case .find: FindPanelController.shared.hidePanel()
        case .format: FormatPanelController.shared.toggleVisibility()
        case .checkup: CheckupPanelController.shared.toggleVisibility()
        case .codepoint: CodepointPanelController.shared.toggleVisibility()
        case .stock: StockPanelController.shared.toggleVisibility()
        }
    }

    /// 開閉を記録するサイドバーを持つパネルだけが値を返す（現在は整形のみ。
    /// チェックのサイドバーはステップ188 で追加→2026-07-30 の再設計で撤去＝記録しない。
    /// 過去のグループに残る checkup の記録値は「再現時に触らない」＝互換のまま無害）。
    // チェックのサイドバーはステップ193 で撤去→ステップ254（2026-08-13）の1パネル統合で
    // 復活＝整形と同様に記録・再現する（193〜254 の間のグループに checkup の記録値は無い
    // ＝nil なら触らない、の互換はそのまま効く）。
    @MainActor var sidebarOpen: Bool? {
        switch self {
        case .format: return FormatPanelController.shared.isSidebarOpen
        case .checkup: return CheckupPanelController.shared.isSidebarOpen
        case .find, .codepoint, .stock: return nil
        }
    }

    @MainActor func setSidebarOpen(_ open: Bool) {
        switch self {
        case .format: FormatPanelController.shared.setSidebarOpen(open)
        case .checkup: CheckupPanelController.shared.setSidebarOpen(open)
        case .find, .codepoint, .stock: break
        }
    }
}

// MARK: - モデル

/// パネル 1 枚の記録（表示されていたパネルだけがグループに入る＝無いものは「隠す」）。
struct WindowPanelPlacement: Codable {
    var kind: WindowPanelKind
    /// NSStringFromRect 形式（WindowFrameStore と同じ表現）。
    var frame: String
    /// サイドバーの開閉（現状は整形パネルのみ）。**nil＝記録なし＝再現時は触らない**
    /// ＝サイドバーを記録する前に登録された既存グループ（WindowGroups.json）との互換。
    var sidebarOpen: Bool?
}

struct WindowGroup: Codable, Identifiable {
    var id: UUID
    var name: String
    /// 編集ウィンドウのフレーム（NSStringFromRect 形式）。
    var editorFrame: String
    var panels: [WindowPanelPlacement]
}

// MARK: - 永続化

/// グループの一覧と JSON 永続化（操作は即時保存＝ストックパネルと同じ方針）。
@MainActor
final class WindowGroupStore {

    static let shared = WindowGroupStore()

    private(set) var groups: [WindowGroup] = []

    private init() { load() }

    // MARK: 操作（すべて即時保存）

    /// 追加。既に同名のグループがあれば、その位置と id を保ったまま中身を置き換える
    /// （＝同名登録が「グループの更新」になる。登録シート側で置き換えの旨を表示する）。
    func addOrReplace(_ group: WindowGroup) {
        if let index = groups.firstIndex(where: { $0.name == group.name }) {
            var replaced = group
            replaced.id = groups[index].id
            groups[index] = replaced
        } else {
            groups.append(group)
        }
        persist()
    }

    func group(withID id: UUID) -> WindowGroup? {
        groups.first { $0.id == id }
    }

    func rename(id: UUID, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }),
              groups[index].name != name else { return }
        groups[index].name = name
        persist()
    }

    func delete(id: UUID) {
        groups.removeAll { $0.id == id }
        persist()
    }

    /// 並べ替え（＝ショートカット番号の振り直し）。`row` はドロップ先の行位置（NSTableView の acceptDrop 流儀）。
    func move(from source: Int, toRow row: Int) {
        guard groups.indices.contains(source) else { return }
        let destination = row > source ? row - 1 : row
        let moved = groups.remove(at: source)
        groups.insert(moved, at: min(max(destination, 0), groups.count))
        persist()
    }

    // MARK: 永続化（monokano/Ukigami9/WindowGroups.json。StockStore と同じ置き場）

    private struct StoreFile: Codable {
        var version = 1
        var groups: [WindowGroup]
    }

    private static var storeFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("monokano", isDirectory: true)
            .appendingPathComponent("Ukigami9", isDirectory: true)
            .appendingPathComponent("WindowGroups.json")
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: Self.storeFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(StoreFile(groups: groups)).write(to: Self.storeFileURL, options: .atomic)
        } catch {
            NSLog("WindowGroupStore: failed to save WindowGroups.json: \(error)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.storeFileURL),
              let decoded = try? JSONDecoder().decode(StoreFile.self, from: data) else { return }
        groups = decoded.groups
    }
}

// MARK: - メニューと適用

/// 「ウインドウ > ウインドウグループ」サブメニューの構築（NSMenuDelegate）と、
/// 登録・管理・適用アクションの実行。MainMenuBuilder から submenu の delegate として使う。
@MainActor
final class WindowGroups: NSObject {

    static let shared = WindowGroups()
    private override init() { super.init() }

    /// 最前面の編集ウィンドウ（＝文書ウィンドウ）。登録シートの親・適用の移動対象。
    private var frontDocumentWindow: NSWindow? {
        NSApp.orderedWindows.first { $0.windowController?.document is UkigamiNSDocument }
    }

    // MARK: 登録

    @objc func registerGroup(_ sender: Any?) {
        guard let window = frontDocumentWindow else { NSSound.beep(); return }
        WindowGroupNameSheet.begin(on: window, initialName: defaultName()) { name in
            guard let name else { return }
            WindowGroupStore.shared.addOrReplace(self.capture(named: name, editorWindow: window))
        }
    }

    /// 未使用の連番から既定名（「グループ 1」…）を作る。
    private func defaultName() -> String {
        let names = Set(WindowGroupStore.shared.groups.map(\.name))
        var n = 1
        while names.contains(String(localized: "Group \(n)")) { n += 1 }
        return String(localized: "Group \(n)")
    }

    /// 現在のレイアウトを記録する（編集ウィンドウ＋表示中のパネルのみ）。
    private func capture(named name: String, editorWindow: NSWindow) -> WindowGroup {
        let panels = WindowPanelKind.allCases.compactMap { kind -> WindowPanelPlacement? in
            guard kind.isVisible, let window = kind.panelWindow else { return nil }
            return WindowPanelPlacement(kind: kind, frame: NSStringFromRect(window.frame),
                                        sidebarOpen: kind.sidebarOpen)
        }
        return WindowGroup(id: UUID(), name: name,
                           editorFrame: NSStringFromRect(editorWindow.frame), panels: panels)
    }

    // MARK: 管理

    @objc func manageGroups(_ sender: Any?) {
        guard let window = frontDocumentWindow else { NSSound.beep(); return }
        WindowGroupManageSheet.begin(on: window)
    }

    // MARK: 適用

    @objc func applyGroup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let group = WindowGroupStore.shared.group(withID: id) else { NSSound.beep(); return }
        apply(group)
    }

    private func apply(_ group: WindowGroup) {
        let editorRect = NSRectFromString(group.editorFrame)
        var editorWindow = frontDocumentWindow
        if let window = editorWindow {
            if editorRect.width > 0 {
                window.setFrame(clamped(editorRect, for: window), display: true)
            }
        } else if let document = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(false) {
            // 編集ウィンドウが無い → 新規無題ウィンドウで再現。表示前にフレームを決めて
            // 「保存位置に一瞬出てから移動する」ちらつきを防ぐ（WindowFrameManager の復元より後勝ち）。
            document.makeWindowControllers()
            editorWindow = document.windowControllers.first?.window
            if let window = editorWindow, editorRect.width > 0 {
                window.setFrame(clamped(editorRect, for: window), display: false)
            }
            document.showWindows()
        }

        for kind in WindowPanelKind.allCases {
            if let placement = group.panels.first(where: { $0.kind == kind }) {
                kind.show()
                // サイドバーはフレームより先に反映する。記録フレームは開閉込みの幅なので、
                // 順序が逆だと「開いた状態の contentMinSize」が閉状態の狭いフレームを拒む。
                if let sidebarOpen = placement.sidebarOpen { kind.setSidebarOpen(sidebarOpen) }
                let rect = NSRectFromString(placement.frame)
                if let window = kind.panelWindow, rect.width > 0 {
                    window.setFrame(clamped(rect, for: window), display: true)
                }
            } else {
                kind.hide()
            }
        }

        // フォーカスは編集ウィンドウへ（パネルの show は自分をキーにするため最後に戻す）。
        editorWindow?.makeKeyAndOrderFront(nil)
    }

    /// 記録時と画面構成が違っても、表示先ディスプレイの可視領域からはみ出さないよう収める。
    private func clamped(_ rect: NSRect, for window: NSWindow) -> NSRect {
        let visible = WindowFrameManager.Coordinator.visibleFrame(containing: rect, fallback: window)
        return WindowFrameManager.Coordinator.fitInside(rect, within: visible)
    }
}

// MARK: メニュー構築（開くたびに現状から組み直す）

extension WindowGroups: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let register = NSMenuItem(title: String(localized: "Register…"),
                                  action: #selector(registerGroup(_:)), keyEquivalent: "")
        register.target = self
        menu.addItem(register)

        let manage = NSMenuItem(title: String(localized: "Manage Groups…"),
                                action: #selector(manageGroups(_:)), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)

        let groups = WindowGroupStore.shared.groups
        guard !groups.isEmpty else { return }
        menu.addItem(.separator())
        for (index, group) in groups.enumerated() {
            // ⇧⌥⌘0〜9 を登録順（＝管理シートの並び順）に自動割当（1 個目が 0、10 個目が 9。2026-10-25
            // ユーザー指示で 1 始まり→0 始まり）。11 個目以降はショートカット無し。
            // ⌘1 はパネル（チェック）に譲った（パネルへ譲る決定そのものはユーザー指示 2026-07-16。
            // ⌘2 は 2026-08-02 に一度空いたが、**ステップ269（2026-08-18）でストックが ⌘2 へ**）。⇧⌥ は
            // 「両方まとめて押せば良い」ので ⇧⌘／⌥⌘ のどちらだったか迷わない、というのが選定理由。
            let item = NSMenuItem(title: group.name,
                                  action: #selector(applyGroup(_:)),
                                  keyEquivalent: index < 10 ? "\(index)" : "")
            item.keyEquivalentModifierMask = [.command, .option, .shift]
            item.target = self
            item.representedObject = group.id
            menu.addItem(item)
        }
    }
}

extension WindowGroups: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(registerGroup(_:)):
            // 登録は必ず編集ウィンドウを含める＝無ければグレーアウト（シートの親でもある）。
            return frontDocumentWindow != nil
        case #selector(manageGroups(_:)):
            // 管理シートも編集ウィンドウに出すため、グループ無し・編集ウィンドウ無しでグレーアウト。
            return !WindowGroupStore.shared.groups.isEmpty && frontDocumentWindow != nil
        default:
            return true
        }
    }
}

// MARK: - 登録シート（名前入力）

/// グループ名を入力させて completion に渡す（キャンセルなら nil）。
/// 既存と同名のときは弾かず「置き換え」の旨を表示する（＝同名登録がグループ更新の手段）。
@MainActor
enum WindowGroupNameSheet {

    static func begin(on window: NSWindow, initialName: String,
                      completion: @escaping (String?) -> Void) {
        let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 128),
                            styleMask: [.titled], backing: .buffered, defer: false)
        guard let content = sheet.contentView else { return }

        let label = NSTextField(labelWithString: String(localized: "Register Window Group"))
        label.font = NSFont.boldSystemFont(ofSize: 13)
        let field = NSTextField(string: initialName)
        field.placeholderString = String(localized: "Group name")
        // 同名グループがあるときだけ現す情報ラベル（普段は透明のまま行だけ確保）。
        let replaceLabel = NSTextField(
            labelWithString: String(localized: "Replaces the existing group with the same name."))
        replaceLabel.font = NSFont.systemFont(ofSize: 11)
        replaceLabel.textColor = .secondaryLabelColor
        replaceLabel.isHidden = true
        let cancelButton = NSButton(title: String(localized: "Cancel"), target: nil, action: nil)
        cancelButton.keyEquivalent = "\u{1b}"
        let registerButton = NSButton(title: String(localized: "Register"), target: nil, action: nil)
        registerButton.keyEquivalent = "\r"

        for view in [label, field, replaceLabel, cancelButton, registerButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            replaceLabel.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 4),
            replaceLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            replaceLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor,
                                                   constant: -16),
            registerButton.topAnchor.constraint(equalTo: replaceLabel.bottomAnchor, constant: 10),
            registerButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            registerButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: registerButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: registerButton.leadingAnchor, constant: -8),
        ])

        let watcher = NameWatcher(field: field, replaceLabel: replaceLabel,
                                  registerButton: registerButton)
        watcher.update()

        let handler = WindowGroupSheetHandler(sheet: sheet, parent: window)
        cancelButton.target = handler
        cancelButton.action = #selector(WindowGroupSheetHandler.cancel(_:))
        registerButton.target = handler
        registerButton.action = #selector(WindowGroupSheetHandler.confirm(_:))
        handler.onFinish = { [watcher] confirmed in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            completion(confirmed && !name.isEmpty ? name : nil)
            _ = watcher   // シート表示中の寿命保持
        }
        window.beginSheet(sheet) { _ in }
        sheet.makeFirstResponder(field)
    }

    /// 入力のたびに「同名グループの置き換えになるか」の表示と、空名の登録ボタン無効化を更新する。
    private final class NameWatcher: NSObject, NSTextFieldDelegate {
        private let field: NSTextField
        private let replaceLabel: NSTextField
        private let registerButton: NSButton

        init(field: NSTextField, replaceLabel: NSTextField, registerButton: NSButton) {
            self.field = field
            self.replaceLabel = replaceLabel
            self.registerButton = registerButton
            super.init()
            field.delegate = self
        }

        func controlTextDidChange(_ obj: Notification) { update() }

        func update() {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let taken = WindowGroupStore.shared.groups.contains { $0.name == name }
            replaceLabel.isHidden = !taken
            registerButton.isEnabled = !name.isEmpty
        }
    }
}

/// シートの終了処理（FormattingSheets の SheetHandler と同型の小物）。
@MainActor
private final class WindowGroupSheetHandler: NSObject {
    private let sheet: NSPanel
    private let parent: NSWindow
    var onFinish: ((Bool) -> Void)?
    private static var retained: [WindowGroupSheetHandler] = []   // シート表示中は自分を生かしておく

    init(sheet: NSPanel, parent: NSWindow) {
        self.sheet = sheet
        self.parent = parent
        super.init()
        Self.retained.append(self)
    }

    @objc func cancel(_ sender: Any?) { finish(false) }
    @objc func confirm(_ sender: Any?) { finish(true) }

    private func finish(_ confirmed: Bool) {
        parent.endSheet(sheet)
        sheet.orderOut(nil)
        onFinish?(confirmed)
        Self.retained.removeAll { $0 === self }
    }
}

// MARK: - 管理シート（名称変更・削除・並べ替え）

/// グループ一覧の管理。名前はセルで直接編集、並べ替えはドラッグ（＝ショートカット番号の振り直し）、
/// 削除は選択して「削除」。操作は即時保存（ストックパネルと同じ方針）で、「完了」は閉じるだけ。
@MainActor
final class WindowGroupManageSheet: NSObject {

    private static var retained: [WindowGroupManageSheet] = []
    private static let dragType = NSPasteboard.PasteboardType("com.monokano.ukigami.windowGroupRow")

    private let sheet: NSPanel
    private let parent: NSWindow
    private let table = NSTableView()
    private let deleteButton = NSButton(title: String(localized: "Delete"), target: nil, action: nil)
    private let doneButton = NSButton(title: String(localized: "Done"), target: nil, action: nil)

    static func begin(on window: NSWindow) {
        let manager = WindowGroupManageSheet(parent: window)
        retained.append(manager)
        window.beginSheet(manager.sheet) { _ in }
    }

    private init(parent: NSWindow) {
        self.parent = parent
        sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                        styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        buildUI()
    }

    private func buildUI() {
        guard let content = sheet.contentView else { return }

        let label = NSTextField(labelWithString: String(localized: "Manage Window Groups"))
        label.font = NSFont.boldSystemFont(ofSize: 13)

        // ショートカット列＋名前列（ヘッダ無し）。並び順がそのまま ⇧⌥⌘0〜⇧⌥⌘9 の割当になる。
        // 幅は "⇧⌥⌘9" の実測 fittingSize=43pt に余裕を足した値（⌘1 だけの頃は 36pt だった）。
        let shortcutColumn = NSTableColumn(identifier: .init("shortcut"))
        shortcutColumn.width = 48
        let nameColumn = NSTableColumn(identifier: .init("name"))
        nameColumn.width = 280
        table.addTableColumn(shortcutColumn)
        table.addTableColumn(nameColumn)
        table.headerView = nil
        table.rowHeight = 20
        // 縞（行の交互色）＝macOS 26 以降の白いウインドウ地でも一覧の範囲が分かる
        //（ストックパネルと同じ。ユーザー選択 2026-11-22・ステップ403）
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        // ダブルクリックで名前セルを編集開始。ドラッグ並べ替え対応のためクリックが
        // セルの NSTextField まで届かず、doubleAction が無いと編集に入れなかった。
        table.target = self
        table.doubleAction = #selector(editNameOfClickedRow(_:))
        table.registerForDraggedTypes([Self.dragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        deleteButton.target = self
        deleteButton.action = #selector(deleteSelected(_:))
        deleteButton.isEnabled = false
        doneButton.target = self
        doneButton.action = #selector(done(_:))
        doneButton.keyEquivalent = "\r"

        for view in [label, scroll, deleteButton, doneButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            doneButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            doneButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            doneButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            deleteButton.centerYAnchor.constraint(equalTo: doneButton.centerYAnchor),
            deleteButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
        ])
    }

    @objc private func editNameOfClickedRow(_ sender: Any?) {
        let row = table.clickedRow
        guard row >= 0, table.clickedColumn == 1 else { return }
        table.editColumn(1, row: row, with: nil, select: true)
    }

    @objc private func deleteSelected(_ sender: Any?) {
        let row = table.selectedRow
        let groups = WindowGroupStore.shared.groups
        guard groups.indices.contains(row) else { return }
        WindowGroupStore.shared.delete(id: groups[row].id)
        table.reloadData()
        deleteButton.isEnabled = false
    }

    @objc private func done(_ sender: Any?) {
        parent.endSheet(sheet)
        sheet.orderOut(nil)
        Self.retained.removeAll { $0 === self }
    }
}

extension WindowGroupManageSheet: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        WindowGroupStore.shared.groups.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        let groups = WindowGroupStore.shared.groups
        guard groups.indices.contains(row) else { return nil }
        if tableColumn?.identifier.rawValue == "shortcut" {
            let label = NSTextField(labelWithString: row < 10 ? "⇧⌥⌘\(row)" : "")
            label.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize,
                                                          weight: .regular)
            label.textColor = .secondaryLabelColor
            return label
        }
        // 名前セル＝直接編集で名称変更（controlTextDidEndEditing で即保存）。
        let field = NSTextField(string: groups[row].name)
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        deleteButton.isEnabled = table.selectedRow >= 0
    }

    // MARK: ドラッグで並べ替え

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.dragType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        dropOperation == .above ? .move : []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let string = info.draggingPasteboard.string(forType: Self.dragType),
              let source = Int(string) else { return false }
        WindowGroupStore.shared.move(from: source, toRow: row)
        table.reloadData()
        return true
    }
}

extension WindowGroupManageSheet: NSTextFieldDelegate {
    /// 名前セルの編集確定＝即保存（空名は元に戻す）。
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let row = table.row(for: field)
        let groups = WindowGroupStore.shared.groups
        guard groups.indices.contains(row) else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            field.stringValue = groups[row].name
        } else {
            WindowGroupStore.shared.rename(id: groups[row].id, to: name)
        }
    }
}
