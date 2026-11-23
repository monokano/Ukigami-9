//
//  CheckupStore.swift
//  Ukigami
//
//  チェックリストの永続化（Swift版確認パネル仕様.md §4・§14）。
//  - 保存先: ~/Library/Application Support/monokano/Ukigami9/Checkup.json（整形パネルと同じフォルダ）。
//  - **v5（ステップ254・2026-08-13）＝コピーモデル**: チェックリストが項目そのもの（コピー）と
//    ON/OFF・並び順を所有する（整形セットと同型）。グローバルな項目マスター・フォルダ・
//    既定項目リビジョン（defaultsRevision）は廃止。
//    v4 以前のファイルは**移行しない**（ユーザー確定 2026-08-13＝Checkup.json を削除して起動する）。
//    ただし黙って上書きはせず、.bak として退避してから初期化する
//    （退避先は 271 追記3 で**版ごとの名前**に＝v4 は従来どおり Checkup.v4.bak。同じ版の .bak が
//    既にあれば潰さず `Checkup.unreadable_yyyyMMdd_HHmmss.json` へ＝ステップ333・StoreFileBackup）。
//  - リストの変更（項目の追加・削除・ON/OFF・並べ替え）は**ドラフト**に載る（●印）。
//    保存＝commitCurrentDraft／元に戻す＝discardCurrentDraft（整形パネルと同じ意味）。
//  - ユーザー項目（◆）の倉庫は**ストックパネルの「チェック項目」タブ**（`StockStore.checkTree`。
//    ステップ268・2026-08-18）。254〜267 はここ（`libraryItems`）で永続化していた＝v5 ファイルに残って
//    いれば読み込み時に一度だけ StockStore へ渡し、以後は書かない（`migrateLegacyLibraryItems`）。
//    同梱の既定項目（DefaultCheckup.xml）と同梱ライブラリ（CheckupLibrary.checup9）は
//    読み取り専用のカタログとしてバンドルから読む。
//  - 書き出し／読み込み（拡張子 .checup9）: 書き出しは項目単体（v1・Finder へのドラッグ）。
//    読み込みは v1 / v2（複数項目＋フォルダ）/ Xojo 版 XML の3形式に対応し、
//    フォルダは**畳んで**現在リストへ入れる（リストの中にフォルダは無い）。
//  - **v6（ステップ271・2026-08-19）＝チェックリスト一覧のフォルダ**（整形セットの `FormattingItem` と
//    同型の `items: [CheckupListItem]`。1階層・フォルダは同名可）。`sets` は平坦化した computed に
//    なった＝ポップアップ・整形側のリスト指定・`resolveList` などの読み手はそのまま。
//    **v5 以前は読まない**＝版ごとの名前（`Checkup.v5.bak` 等）で退避してから初期化する
//    （271 では v5 を読む移行経路と旧ビルド向けの `sets` 併記があったが、追記2/3 で両方やめた）。
//    あわせて**チェックリストの書き出し／読み込み**（`.json`・フォルダ込み・整形セット書き出し v2 と同型）を新設。
//

import Foundation

@MainActor
final class CheckupStore {

    static let shared = CheckupStore()
    static let didChangeNotification = Notification.Name("CheckupStoreDidChange")

    /// チェックリスト一覧（リスト or フォルダ。並び＝ポップアップ・サイドバーの表示順）。
    private(set) var items: [CheckupListItem] = []
    /// 現在リスト（名前参照。同名禁止なので一意）
    private(set) var currentSetName: String = ""

    /// 全チェックリスト（フォルダ内も含めた出現順のフラット列）。
    var sets: [CheckupSet] {
        items.flatMap { item -> [CheckupSet] in
            switch item {
            case .set(let set): return [set]
            case .group(let group): return group.sets
            }
        }
    }

    /// 初期化（load）が終わるまで didChange 通知を出さない
    /// （FormattingStore と同じ再入クラッシュ対策）。
    private var isLoaded = false

    private init() {
        load()
        isLoaded = true
    }

    // MARK: - 現在リスト・参照

    var currentSet: CheckupSet? {
        sets.first { $0.name == currentSetName }
    }

    /// リストの位置（トップレベル＝subIndex nil／フォルダ内＝フォルダの itemIndex＋フォルダ内位置）。
    private func locate(setNamed name: String) -> (itemIndex: Int, subIndex: Int?)? {
        for (itemIndex, item) in items.enumerated() {
            switch item {
            case .set(let set) where set.name == name:
                return (itemIndex, nil)
            case .group(let group):
                if let subIndex = group.sets.firstIndex(where: { $0.name == name }) {
                    return (itemIndex, subIndex)
                }
            default:
                break
            }
        }
        return nil
    }

    /// 現在リストを書き換える（フォルダ内でも効く）。無ければ何もしない。
    private func mutateCurrentSet(_ body: (inout CheckupSet) -> Void) -> Bool {
        guard let location = locate(setNamed: currentSetName) else { return false }
        if let subIndex = location.subIndex, var group = items[location.itemIndex].asGroup {
            body(&group.sets[subIndex])
            items[location.itemIndex] = .group(group)
        } else if var set = items[location.itemIndex].asSet {
            body(&set)
            items[location.itemIndex] = .set(set)
        } else {
            return false
        }
        return true
    }

    /// id 指定でチェックリストを取り出す（v4 で追加した安定ID＝改名しても切れない）。
    func set(withID id: UUID) -> CheckupSet? {
        sets.first { $0.id == id }
    }

    /// 整形項目「特定文字をチェックする」のチェックリスト指定を解決する。
    /// - 指定なし（id も名前も無い）＝**選択中のチェックリスト**（従来の挙動）。
    /// - ID で見つかればそれ（改名されていても切れない）。
    /// - ID で見つからなければ**名前で照合**する＝書き出した整形セットを別環境で読み込んだ
    ///   ときのように、同じ内容のリストが別 ID で存在する場合を拾う（2026-08-03 ユーザー要望）。
    /// - どちらでも見つからなければ nil＝「削除済み」扱い（実行はスキップする）。
    func resolveList(id: UUID?, name: String) -> CheckupSet? {
        if id == nil && name.isEmpty { return currentSet }
        if let id, let hit = set(withID: id) { return hit }
        guard !name.isEmpty else { return nil }
        return sets.first { $0.name == name }
    }

    /// そのチェックリストで ON の項目（**ドラフト優先**＝そのリストを選んだときに
    /// パネルで見える状態と一致させる）。
    func enabledItems(in set: CheckupSet) -> [CheckupItem] {
        set.displayItems.filter(\.isEnabled)
    }

    /// 使用中のリスト名か（同名リストの完全防止。改名時は自分自身の現名を除外できる）。
    func isSetNameTaken(_ name: String, excludingName: String? = nil) -> Bool {
        sets.contains { $0.name == name && $0.name != excludingName }
    }

    /// base から一意なリスト名を作る（"X" が使用済みなら "X 2" "X 3" …）。
    /// `reserved` は同時に追加する他リストの名前（ファイル読み込みのバッチ内衝突用）。
    func uniqueSetName(from base: String, reserved: Set<String> = []) -> String {
        func taken(_ name: String) -> Bool { isSetNameTaken(name) || reserved.contains(name) }
        guard taken(base) else { return base }
        var number = 2
        while taken("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    // MARK: - 現在リストの内容変更（パネルの操作はすべてここを通る）

    /// リストを id で差し替える（パネルがドラフトを組み立てて渡す＝FormattingStore.update と同型）。
    /// フォルダ内のリストにも効く。
    func update(_ set: CheckupSet) {
        for (itemIndex, item) in items.enumerated() {
            switch item {
            case .set(let existing) where existing.id == set.id:
                items[itemIndex] = .set(set)
                persist()
                return
            case .group(var group):
                if let subIndex = group.sets.firstIndex(where: { $0.id == set.id }) {
                    group.sets[subIndex] = set
                    items[itemIndex] = .group(group)
                    persist()
                    return
                }
            default:
                break
            }
        }
    }

    /// 現在リストの未保存変更を保存する（ドラフト→保存済み）。
    func commitCurrentDraft() {
        guard let draft = currentSet?.draftItems else { return }
        guard mutateCurrentSet({ set in
            set.savedItems = draft
            set.draftItems = nil
        }) else { return }
        persist()
    }

    /// 現在リストの未保存変更を破棄して保存済みの状態に戻す。
    func discardCurrentDraft() {
        guard currentSet?.draftItems != nil else { return }
        guard mutateCurrentSet({ $0.draftItems = nil }) else { return }
        persist()
    }

    // MARK: - チェックリストの管理

    /// リスト切替＝currentSetName を付け替えるだけ（各リストは自分の項目とドラフトを持ったまま
    /// ＝切替元の未保存変更は喪失しない）。
    func applySet(named name: String) {
        guard sets.contains(where: { $0.name == name }) else { return }
        currentSetName = name
        persist()
    }

    /// id 指定でチェックリストへ切り替える（整形の検出後にパネルを合わせる用）。
    func applySet(withID id: UUID) {
        guard let target = set(withID: id) else { return }
        applySet(named: target.name)
    }

    /// リストを新規作成して現在リストにする。**空で開始**（2026-08-13 ユーザー確定＝
    /// 中身はライブラリからドロップして組み立てる）。置き場所はトップレベル末尾。
    func addSet(named name: String) {
        guard !isSetNameTaken(name) else { return }
        items.append(.set(CheckupSet(name: name)))
        currentSetName = name
        persist()
    }

    /// 別名で保存＝見えている状態を新しいリストとして作り、そちらへ切り替える
    /// （新リストは元リストの直後に置く。元がフォルダ内なら同じフォルダ内）。
    ///
    /// ⚠️ **元のリストには触らない**＝未保存の変更（●）があればそのまま残る。
    /// 2026-08-02 ユーザー確定（ステップ214）で整形パネルの saveAs と意味を統一した。
    func saveCurrentAs(named name: String) {
        guard let source = currentSet, !isSetNameTaken(name),
              let location = locate(setNamed: currentSetName) else { return }
        let newSet = CheckupSet(name: name, savedItems: source.displayItems)
        if let subIndex = location.subIndex, var group = items[location.itemIndex].asGroup {
            group.sets.insert(newSet, at: subIndex + 1)
            items[location.itemIndex] = .group(group)
        } else {
            items.insert(.set(newSet), at: location.itemIndex + 1)
        }
        currentSetName = name
        persist()
    }

    /// 現在リストの改名（currentSetName も追随＝名前参照の一貫性）。
    func renameCurrentSet(to name: String) {
        renameSet(named: currentSetName, to: name)
    }

    /// 任意のリストの改名（サイドバーのダブルクリック改名用）。同名は拒否。
    func renameSet(named oldName: String, to name: String) {
        guard var set = sets.first(where: { $0.name == oldName }),
              !isSetNameTaken(name, excludingName: oldName) else { return }
        set.name = name
        if currentSetName == oldName { currentSetName = name }
        update(set)   // persist 込み
    }

    /// リスト・フォルダの一括削除（サイドバーの−用。フォルダは中身ごと）。
    /// 全削除は拒否（最後の1つを守る＝ポップアップを空にしない）。
    /// 現在リストが消えるときは、消えた位置（平坦順）に最も近い生き残りへ切り替える。
    func delete(setNames: Set<String>, groupIDs: Set<UUID>) {
        guard !setNames.isEmpty || !groupIDs.isEmpty else { return }
        let before = sets
        var newItems: [CheckupListItem] = []
        for item in items {
            switch item {
            case .set(let set):
                if !setNames.contains(set.name) { newItems.append(item) }
            case .group(var group):
                guard !groupIDs.contains(group.id) else { continue }
                group.sets.removeAll { setNames.contains($0.name) }
                newItems.append(.group(group))
            }
        }
        let remaining = newItems.flatMap { item -> [CheckupSet] in
            switch item {
            case .set(let set): return [set]
            case .group(let group): return group.sets
            }
        }
        guard !remaining.isEmpty else { return }
        items = newItems
        if !remaining.contains(where: { $0.name == currentSetName }),
           let index = before.firstIndex(where: { $0.name == currentSetName }) {
            // 削除前の平坦インデックスを残り配列にクランプ＝「隣へ切り替える」の複数版
            currentSetName = remaining[min(index, remaining.count - 1)].name
        }
        persist()
    }

    /// 一覧（サイドバー）の並び・フォルダ編成をまとめて確定する（ドラッグの出し入れ用）。
    /// リストの増減はここでは起こさない前提（削除は `delete(setNames:groupIDs:)`）。
    func replaceItems(_ newItems: [CheckupListItem]) {
        items = newItems
        if currentSet == nil, let first = sets.first { currentSetName = first.name }
        persist()
    }

    // MARK: - フォルダ（v6）

    /// 新しい空フォルダを追加して ID を返す。`afterItemID` があればそのトップレベル項目の直後。
    @discardableResult
    func addGroup(named name: String, afterItemID: UUID? = nil) -> UUID {
        let group = CheckupListGroup(name: name)
        if let afterItemID, let index = items.firstIndex(where: { $0.id == afterItemID }) {
            items.insert(.group(group), at: index + 1)
        } else {
            items.append(.group(group))
        }
        persist()
        return group.id
    }

    func renameGroup(id: UUID, to name: String) {
        guard let index = items.firstIndex(where: { $0.asGroup?.id == id }),
              var group = items[index].asGroup else { return }
        group.name = name
        items[index] = .group(group)
        persist()
    }

    /// サイドバーの開閉状態を保存する。表示状態の追従なので didChange 通知は出さない
    /// （通知するとサイドバーの再構築ループになる）。
    func setGroupExpanded(id: UUID, _ expanded: Bool) {
        guard let index = items.firstIndex(where: { $0.asGroup?.id == id }),
              var group = items[index].asGroup, group.isExpanded != expanded else { return }
        group.isExpanded = expanded
        items[index] = .group(group)
        persist(notify: false)
    }

    // MARK: - チェックリストの書き出し / 読み込み（.json・ステップ271）

    /// チェックリストの書き出しファイル（整形セット書き出し v2 と同型）。
    /// `checklists` に本体（保存済みだけ・ドラフトは含めない）、`folders` に書き出し時のフォルダ構造
    /// （中身は `checklists` の ID で参照。空フォルダも記録する）。
    private struct ChecklistExportFile: Codable {
        var version = 1
        var checklists: [CheckupSet]
        var folders: [ChecklistExportFolder]?
    }

    /// 書き出し／読み込みで運ぶフォルダ（サイドバーが選択から組み立てて渡す）。
    struct ChecklistExportFolder: Codable, Equatable {
        var name: String
        var checklistIDs: [UUID]
    }

    /// チェックリストを JSON に書き出す（複数可・フォルダ構造付き）。書き出すのは**保存済み**の内容だけ
    /// （未保存の●は含めない＝整形セットの書き出しと同じ）。項目の ON/OFF・◆/既定・メモはそのまま運ぶ
    /// （リストの複製として復元される。`.checup9` の項目書き出しのような正規化はしない）。
    func exportChecklistData(setIDs: [UUID], folders: [ChecklistExportFolder] = []) throws -> Data {
        var included: [CheckupSet] = []
        var visited = Set<UUID>()
        func collect(_ id: UUID) {
            guard !visited.contains(id), var target = set(withID: id) else { return }
            visited.insert(id)
            target.draftItems = nil
            included.append(target)
        }
        for id in setIDs { collect(id) }
        for folder in folders {
            for id in folder.checklistIDs { collect(id) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(ChecklistExportFile(checklists: included,
                                                     folders: folders.isEmpty ? nil : folders))
    }

    /// 書き出しファイルからチェックリストを読み込む（末尾へ追記・フォルダは記録どおり復元）。
    /// リストの ID は振り直し（同じファイルを2回読んでも衝突しない）、同名なら連番を付ける。
    /// 戻り値＝追加したリスト数。中身が無ければ throw。
    @discardableResult
    func importChecklists(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        guard let file = try? JSONDecoder().decode(ChecklistExportFile.self, from: data),
              !file.checklists.isEmpty else {
            throw CocoaError(.fileReadCorruptFile,
                             userInfo: [NSLocalizedDescriptionKey:
                                            String(localized: "No checklists found in the file.")])
        }
        var idMap: [UUID: UUID] = [:]
        var reserved = Set<String>()
        var imported: [CheckupSet] = []
        for source in file.checklists where idMap[source.id] == nil {
            var copy = source
            copy.id = UUID()
            copy.draftItems = nil
            copy.name = uniqueSetName(from: source.name, reserved: reserved)
            reserved.insert(copy.name)
            idMap[source.id] = copy.id
            imported.append(copy)
        }
        let folders = (file.folders ?? []).map { folder in
            (name: folder.name, ids: folder.checklistIDs.compactMap { idMap[$0] })
        }
        let groupedIDs = Set(folders.flatMap(\.ids))
        var newItems: [CheckupListItem] = imported
            .filter { !groupedIDs.contains($0.id) }
            .map { .set($0) }
        let byID = Dictionary(uniqueKeysWithValues: imported.map { ($0.id, $0) })
        for folder in folders {
            newItems.append(.group(CheckupListGroup(name: folder.name,
                                                    sets: folder.ids.compactMap { byID[$0] })))
        }
        items.append(contentsOf: newItems)
        persist()
        return imported.count
    }

    // MARK: - 同梱カタログ（ライブラリ面の既定項目・同梱ライブラリ）

    /// 同梱 DefaultCheckup.xml の既定項目（フォルダ＝カテゴリ込み・XML の並びのまま）。
    /// ライブラリ面のカタログと、初回起動の「Default」リストの中身に使う。
    /// v4 まであった defaultsRevision（既定項目の自動更新）は**廃止**＝コピーモデルでは
    /// 各リストが独立コピーを持つため、同梱の改訂はカタログに現れるだけ
    /// （既存リストへは配らない＝整形セットと同じ性質。2026-08-13 ユーザー確定）。
    static func bundledDefaults() -> [CheckupEntry] {
        guard let url = Bundle.main.url(forResource: "DefaultCheckup", withExtension: "xml"),
              let data = try? Data(contentsOf: url) else {
            NSLog("CheckupStore: missing DefaultCheckup.xml resource")
            return []
        }
        return parseBundledCheckupXML(data: data)
    }

    /// 同梱ライブラリ `CheckupLibrary.checup9`（書き出し形式 v2）の中身＝フォント別の
    /// 「にない文字」項目群。**同梱だが DefaultCheckup.xml には入れない**（ステップ210 の
    /// 二段構えの理由＝正規表現が巨大で常駐させると Checkup.json が肥大するため。
    /// v5 でも同じ＝リストへ入れた項目だけが保存対象になる）。
    /// 返る枝は取り込みと同じ正規化を通っている＝呼び出しごとに新規採番・未チェック。
    ///
    /// ⚠️ **ここだけ `isDefault = true` に上書きする**（ステップ266・2026-08-18 ユーザー要望
    /// 「フォントにない文字～も規定項目にしてほしい」）＝リストへ入れても**◆が付かない**・
    /// 項目シートは閲覧のみ、と DefaultCheckup.xml 由来の項目と同じ扱いになる。
    /// 取り込み経路（`parseImported`）は「ファイルから来たものはユーザー項目」が原則なので
    /// そちらは false のまま＝**同梱ライブラリという出所が分かっているここで付け直す。**
    /// 名前は日本語のまま出る（`CheckupItem.localizedName` は未登録名をそのまま返す＝
    /// **英語キー＋ローカライズの手当ては不要**、とユーザーが明示的に確定）。
    static func bundledLibrary() -> [CheckupEntry] {
        guard let url = Bundle.main.url(forResource: "CheckupLibrary",
                                        withExtension: UkigamiFileType.checkupItemExtension),
              let data = try? Data(contentsOf: url) else {
            NSLog("CheckupStore: missing CheckupLibrary resource")
            return []
        }
        guard let parsed = try? parseImported(data: data) else {
            NSLog("CheckupStore: failed to parse CheckupLibrary resource")
            return []
        }
        return parsed.entries.map(markAsDefault)
    }

    /// 同梱ライブラリの枝を既定項目（`isDefault = true`）にして返す（`bundledLibrary` 専用）。
    private static func markAsDefault(_ entry: CheckupEntry) -> CheckupEntry {
        func asDefault(_ item: CheckupItem) -> CheckupItem {
            var copy = item
            copy.isDefault = true
            return copy
        }
        switch entry {
        case .item(let item):
            return .item(asDefault(item))
        case .folder(let folder):
            return .folder(CheckupFolder(name: folder.name, items: folder.items.map(asDefault)))
        }
    }

    // MARK: - 書き出し / 読み込み（.checup9）

    /// 読み込み・ドロップで受け付ける拡張子（開くパネル・ドロップ判定で共用）。
    static let importableExtensions = [UkigamiFileType.checkupItemExtension,
                                       "checup", "json", "xml"]

    /// 書き出しファイルの形。
    /// - **v1**＝`item` に 1 項目だけ。**Finder へのドラッグ書き出しはこの形**（1 ファイル＝1 項目）。
    /// - **v2**＝`items` に複数項目＋`folders` にフォルダ構造。v5 では**書かない**
    ///   （書いていた編集ウィンドウ「…」＞「書き出し…」がステップ254 で廃止）が、
    ///   過去に書き出したファイルと同梱ライブラリを読むために解析は残す。
    private struct ExportFile: Codable {
        var version: Int
        var item: CheckupItem?
        var items: [CheckupItem]?
        var folders: [ExportFolder]?
    }

    /// 書き出し／読み込みで運ぶフォルダ（中身は `items` の ID で参照する）。
    struct ExportFolder: Codable, Equatable {
        var name: String
        var itemIDs: [UUID]
    }

    /// 1 項目を新形式 JSON（v1）に書き出す（パネル・ライブラリのドラッグ書き出し・
    /// フォントから作ったチェック項目の保存＝FontCheckItemMaker）。
    static func exportData(for item: CheckupItem) throws -> Data {
        var exported = item
        // 既定項目は**表示名（ローカライズ名）で書き出す**＝取り込むとユーザー項目になるため、
        // 内部名（英語キー）のままだと名前がそのまま見えてしまう（ステップ254 追記1・
        // ユーザー指摘 2026-08-13。複製で既定→ユーザー項目化するときと同じ確定の仕方）。
        if exported.isDefault { exported.name = exported.localizedName }
        exported.isDefault = false     // 既定フラグ・チェック状態は運ばない（Xojo 版踏襲）
        exported.isEnabled = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(ExportFile(version: 1, item: exported))
    }

    /// 取り込み用の正規化＝**新しい ID を振り**、ユーザー項目・未チェックにする。
    /// メモ（note）も引き継ぐ（ステップ195 の修正を維持）。
    private static func imported(_ item: CheckupItem) -> CheckupItem {
        CheckupItem(name: item.name, regex: item.regex, isDefault: false,
                    isEnabled: false, note: item.note)
    }

    /// 解析した取り込み内容（ID は振り直し済み）。
    private struct ImportedCheckup {
        var rootItems: [CheckupItem] = []
        var folders: [CheckupFolder] = []

        var isEmpty: Bool { rootItems.isEmpty && folders.isEmpty }
        /// カタログ用の並び（項目→フォルダ）。
        var entries: [CheckupEntry] {
            rootItems.map { .item($0) } + folders.map { .folder($0) }
        }
        /// フォルダを畳んだ全項目（v5 のリストにフォルダは無い＝取り込みはこれを使う）。
        var flattenedItems: [CheckupItem] { rootItems + folders.flatMap(\.items) }
    }

    /// ファイルを解析して、取り込む項目にする（**フォルダは畳む**）。空なら throw。
    /// 新形式 JSON（v1＝単一項目 / v2＝複数項目＋フォルダ。`.checup9` / `.checup` / `.json`）と
    /// Xojo 版 XML（`<checkup><item …/></checkup>`）の両対応。
    static func parseImportedItems(from url: URL) throws -> [CheckupItem] {
        try parseImported(data: try Data(contentsOf: url)).flattenedItems
    }

    private static func parseImported(data: Data) throws -> ImportedCheckup {
        var result = ImportedCheckup()
        if let file = try? JSONDecoder().decode(ExportFile.self, from: data),
           file.item != nil || file.items != nil || file.folders != nil {
            // ID は必ず振り直す（同じファイルを2回読んでも衝突しない）。フォルダ参照も追従させる
            var renumbered: [UUID: CheckupItem] = [:]
            var order: [UUID] = []
            for source in (file.item.map { [$0] } ?? []) + (file.items ?? []) {
                guard renumbered[source.id] == nil else { continue }
                renumbered[source.id] = imported(source)
                order.append(source.id)
            }
            let inFolder = Set((file.folders ?? []).flatMap(\.itemIDs))
            result.rootItems = order.filter { !inFolder.contains($0) }
                .compactMap { renumbered[$0] }
            result.folders = (file.folders ?? []).map { folder in
                CheckupFolder(name: folder.name,
                              items: folder.itemIDs.compactMap { renumbered[$0] })
            }
        } else {
            // Xojo 版 XML＝旧 PCRE の正規表現なので、PCRE2 のハイフン手当てを通す
            result.rootItems = parseXojoCheckupXML(data: data).map { item in
                var item = imported(item)
                item.regex = LegacyRegexRepair.repair(item.regex)
                return item
            }
        }
        guard !result.isEmpty else {
            throw CocoaError(.fileReadCorruptFile,
                             userInfo: [NSLocalizedDescriptionKey:
                                            String(localized: "No check items found in the file.")])
        }
        return result
    }

    // MARK: - 設定移行（浮紙8）

    /// 重複判定用＝アプリ内に存在する全項目（全リストの保存済み＋ドラフト＋ストックのチェック項目タブ）。
    /// 取り込み先はステップ268 でストックのフォルダ「浮紙８チェック項目」になった
    /// （`StockStore.appendCheckItems(_:toFolderNamed:)`。254〜267 はチェックリストに入れていた）。
    var allKnownItems: [CheckupItem] {
        sets.flatMap { $0.savedItems + ($0.draftItems ?? []) } + StockStore.shared.checkItems
    }

    // MARK: - 永続化

    /// v6（2026-08-19・ステップ271）＝`items`（リスト or フォルダの並び。各リストが項目コピー＋ON/OFF＋
    /// 並びを所有・ドラフトごと永続化）＋currentSetName。
    /// **`libraryItems` は読むだけ**（Optional＝nil のキーは書かれない）＝ステップ268 でストックへ移したので
    /// 書かない（読めたら StockStore へ渡し、次の保存でキーが消える）。
    /// ⚠️ **`sets` キーは持たない。** 271 では ①v5 ファイルを読む移行経路 ②旧ビルドが読んでも初期化に
    /// 落ちないための「平坦化した写し」の書き出し、の2つで使っていたが、**追記2 で②を・追記3 で①を廃止**
    /// （ユーザー確定 2026-08-19＝もう一方の Mac では `Checkup.json` を削除して起動する）＝**往復した箇所**。
    /// **v5 以前とは互換なし**（読み込み時に版ごとの `.bak` へ退避して初期化）。
    private struct StoreFile: Codable {
        var version = 6
        var items: [CheckupListItem]?
        var currentSetName: String?
        var libraryItems: [CheckupItem]?

        init(items: [CheckupListItem], currentSetName: String) {
            self.items = items
            self.currentSetName = currentSetName
            self.libraryItems = nil
        }
    }

    /// バージョン判定だけの先行デコード（v4 以前を v5 の型で読んで
    /// 「空のリスト」に化けさせないための門番）。
    private struct VersionProbe: Codable {
        var version: Int?
    }

    /// `monokano/Ukigami9/`（FormattingStore と同じ場所。仕様 §4.1）。
    private static var appSupportDirectoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("monokano", isDirectory: true)
            .appendingPathComponent("Ukigami9", isDirectory: true)
    }

    private static var storeFileURL: URL {
        appSupportDirectoryURL.appendingPathComponent("Checkup.json")
    }

    /// 読めなかったファイルの退避先＝**版ごとの名前**（`Checkup.v4.bak` / `Checkup.v5.bak` …。
    /// 版が読めなければ `Checkup.old.bak`）。⚠️ 固定名 `Checkup.v4.bak` のままだと、v4→v5 を経た Mac には
    /// 既に同名があり「既にあれば触らない」で **v5 ファイルが退避されずに失われる**（黙って消さない原則に反する）
    /// ＝追記3 で版ごとに分けた。v4 のファイル名は従来と同じなので、既にある退避は上書きされない。
    private static func legacyBackupFileURL(version: Int) -> URL {
        let name = version >= 1 ? "Checkup.v\(version).bak" : "Checkup.old.bak"
        return appSupportDirectoryURL.appendingPathComponent(name)
    }

    private func persist(notify: Bool = true) {
        do {
            try FileManager.default.createDirectory(at: Self.appSupportDirectoryURL,
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(StoreFile(items: items, currentSetName: currentSetName))
                .write(to: Self.storeFileURL, options: .atomic)
        } catch {
            NSLog("CheckupStore: failed to save Checkup.json: \(error)")
        }
        if isLoaded && notify {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.storeFileURL) {
            let version = (try? JSONDecoder().decode(VersionProbe.self, from: data))?.version ?? 0
            if version >= 6,
               let decoded = try? JSONDecoder().decode(StoreFile.self, from: data),
               let decodedItems = Self.itemsFromFile(decoded), !decodedItems.isEmpty {
                items = decodedItems
                if let name = decoded.currentSetName, sets.contains(where: { $0.name == name }) {
                    currentSetName = name
                } else {
                    currentSetName = sets[0].name
                }
                // 旧ライブラリ倉庫（254〜267）が残っていれば**一度だけ**ストックの「チェック項目」タブへ移し、
                // このファイルからは消す（書き戻す。isLoaded 前なので通知は出ない）。ステップ268。
                if let legacy = decoded.libraryItems, !legacy.isEmpty {
                    StockStore.shared.migrateLegacyLibraryItems(legacy)
                    persist()
                }
                return
            }
            // v5 以前（または壊れたファイル）＝移行しない（ユーザー確定 2026-08-13／2026-08-19）。
            // 黙って消さず、退避してから初期化する。
            backupLegacyFile(data: data, version: version)
        } else {
            // ファイルはあるのに中身を読み出せない（無ければ何もしない＝初回）。整形セット・ストックと同じ退避（ステップ333）
            // ＋既定に戻したことのアラート（ステップ334）。
            StoreFileBackup.backUpAndNotify(.checklists, fileAt: Self.storeFileURL)
        }
        installDefaults()
    }

    /// ファイルの一覧を取り出す（v6＝`items` が正）。リストが1つも無ければ nil＝壊れたファイル扱い。
    /// ⚠️ 271 にあった「`items` が無い v5 ファイルは `sets` を全部トップレベルとして読む」移行経路は
    /// **追記3（2026-08-19）で削除**＝v5 ファイルは `Checkup.v5.bak` へ退避して初期化になる。
    private static func itemsFromFile(_ file: StoreFile) -> [CheckupListItem]? {
        guard let items = file.items else { return nil }
        let hasAnySet = items.contains { item in
            switch item {
            case .set: return true
            case .group(let group): return !group.sets.isEmpty
            }
        }
        return hasAnySet ? items : nil
    }

    /// 旧ファイルの内容を版ごとの `.bak` として残す。
    /// 同じ版の `.bak` が既にあるとき（＝2回目以降の失敗）は、それを潰さずに時刻付きの名前で退避する
    /// （`Checkup.unreadable_yyyyMMdd_HHmmss.json`。ステップ333）。以前は「既にあれば何もしない」で、
    /// v6 のファイルが2度目に読めなくなったときは何も残さず初期化していた。
    /// どちらの退避でも、既定に戻したことをアラートで知らせる（ステップ334）。
    private func backupLegacyFile(data: Data, version: Int) {
        let url = Self.legacyBackupFileURL(version: version)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            StoreFileBackup.backUpAndNotify(.checklists, fileAt: Self.storeFileURL)
            return
        }
        let written = (try? data.write(to: url)) != nil
        StoreFileBackup.notifyReset(.checklists, keptAs: written ? url : nil)
    }

    /// 初回展開＝同梱の既定項目（フォルダは畳む・XML の並びと use= の ON/OFF のまま）を
    /// 保存済みに持つ「Default」リストを1つ作る。以後、同梱の改訂はこのリストへ配られない
    /// （カタログ＝ライブラリ面にだけ現れる）。
    private func installDefaults() {
        let items = Self.bundledDefaults().flatMap { entry -> [CheckupItem] in
            switch entry {
            case .item(let item): return [item]
            case .folder(let folder): return folder.items
            }
        }
        let name = String(localized: "Default")
        self.items = [.set(CheckupSet(name: name, savedItems: items))]
        currentSetName = name
        persist()   // isLoaded 前＝通知は出ない（ファイルをこの時点で確定させる）
    }

    // MARK: - 同梱 XML のパース

    /// 同梱 DefaultCheckup.xml を**フォルダ込み**で読む（2026-08-01・ステップ208 のスキーマ拡張）。
    /// トップレベルに `<item>` と `<folder>` が並び、`<folder>` の中には `<item>` だけが入る。
    private static func parseBundledCheckupXML(data: Data) -> [CheckupEntry] {
        guard let document = try? XMLDocument(data: data),
              let root = document.rootElement(), root.name == "checkup" else { return [] }
        return (root.children ?? []).compactMap { node in
            guard let element = node as? XMLElement else { return nil }
            switch element.name {
            case "item":
                return parseItemElement(element).map { .item($0) }
            case "folder":
                let name = element.attribute(forName: "name")?.stringValue ?? ""
                guard !name.isEmpty else { return nil }
                return .folder(CheckupFolder(name: localizedDefaultFolderName(name),
                                             items: element.elements(forName: "item")
                                                 .compactMap(parseItemElement)))
            default:
                return nil
            }
        }
    }

    /// 同梱既定フォルダの内部名 → 表示名（項目の `CheckupItem.localizedName` と同じ流儀）。
    private static func localizedDefaultFolderName(_ name: String) -> String {
        switch name {
        // 旧「アルファベットそっくり」（LatinLookalike）は 2026-11-22 に置き換え。フォルダ名は初回展開時に
        // ただの文字列として確定するので、旧キーの case は不要（同梱 XML からも消えた）。
        case "WritingSystems":
            return String(localized: "Writing Systems")
        default:
            return name
        }
    }

    /// Xojo 版スキーマ（<checkup ver="1"><item name= regex= default= use=/></checkup>）を読む。
    /// 設定移行・.checup 読み込みで共用する。
    static func parseXojoCheckupXML(data: Data) -> [CheckupItem] {
        guard let document = try? XMLDocument(data: data),
              let root = document.rootElement(), root.name == "checkup" else { return [] }
        return root.elements(forName: "item").compactMap(parseItemElement)
    }

    /// `<item name= regex= default= use=/>` 1つ分（同梱既定・Xojo 版 XML で共用）。
    private static func parseItemElement(_ element: XMLElement) -> CheckupItem? {
        func attribute(_ name: String) -> String {
            element.attribute(forName: name)?.stringValue ?? ""
        }
        let name = attribute("name")
        let regex = attribute("regex")
        guard !name.isEmpty || !regex.isEmpty else { return nil }
        return CheckupItem(name: name, regex: regex,
                           isDefault: attribute("default") == "1",
                           isEnabled: attribute("use") == "1")
    }
}
