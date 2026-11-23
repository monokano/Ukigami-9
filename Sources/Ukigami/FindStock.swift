//
//  FindStock.swift
//  Ukigami
//
//  ストック＝**自作の項目の倉庫**（Xojo 版 StockPanel の移植）。ステップ268（2026-08-18）で
//  タブ［整形項目｜チェック項目］の2区画になった:
//  - **整形項目タブ**＝検索置換行（FormatStep。kind＝検索置換3種のみ・Perl も保管できる）の倉庫。
//    検索パネルの ≡▾ 一覧・「ストックへ保管…」と整形パネルとの相互ドラッグはこのタブだけを見る（従来どおり）。
//  - **チェック項目タブ**＝チェックのカスタム項目（◆＝CheckupItem）の倉庫。ステップ254 でチェックパネルの
//    ライブラリ面に置いていた「カスタムチェック項目」カテゴリの後継＝**フォルダで整理できる**。
//    チェックパネルの右ペインとの相互ドラッグ（コピー）・`.checup9` の入出力を受け持つ。
//  - 2つのタブは**同じアウトライン**（`StockTabController`＝1階層フォルダ・並べ替え・Finder 入出力・
//    ダブルクリック編集・[＋ − …]）で、ペイロード固有の部分だけ `StockTabAdapter` に切り出してある。
//    ＋の意味はタブで決まる（整形項目＝行エディタ／チェック項目＝項目シート）。
//  - 違うタブが表示中に相手のタブの型がドラッグされて入ってきたら**タブを自動で切り替える**
//    （型でタブが一意に決まるので拒否しない。`StockOutlineView.onForeignDragEntered`／`StockContentView`）。
//  - 保存先は ~/Library/Application Support/monokano/Ukigami9/Stock.json（**v3＝2区画**。
//    整形項目の区画は v2 のまま無変更＝既存データに波及しない）。
//    **`Checkup.json` には置かない**＝ユーザーが Checkup.json を削除してリセットする運用（254）で
//    ストックまで消えないように。旧ライブラリ倉庫（Checkup.json v5 の libraryItems）は
//    CheckupStore が読み込み時に一度だけここへ渡す（`migrateLegacyLibraryItems`）。
//  - 初回起動時は同梱の DefaultStock.json（既定＝整形項目タブにフォルダ「整形項目サンプル」8 項目、
//    チェック項目タブにフォルダ「チェック項目サンプル」3 項目）を展開する。
//    **既定の同梱形式は本ストア自身の JSON**（2026-08-08 ユーザー確定）。Xojo 版
//    （monokano/Ukigami8/Stock.xml）の自動取り込みは廃止＝設定移行ウィンドウ（LegacyImport）で
//    ユーザーが選んだ項目だけを取り込む（2026-07-12 ユーザー確定）。旧 Swift 版の簡易ストック
//    （UserDefaults "findStockItems"）は同じアプリ内の引き継ぎなので従来どおり自動変換する。
//  - 操作は即時保存（ワーキングコピーにしない）。
//

import AppKit

// MARK: - 倉庫の木（フォルダ1階層＋葉。整形項目・チェック項目で共用）

/// ストックに入る項目の要件＝JSON のキー名を型ごとに変える。
/// 整形項目は v2 形式（`{"type":"step","step":{"id":…,"step":{…}}}`／フォルダの子配列 `steps`）を
/// **そのまま読み書き**するため、キー名を型に持たせる。
protocol StockPayload: Codable, Equatable {
    /// 葉の型タグ＝Entry の "type" 値・葉オブジェクト内のペイロードキー（整形 "step"／チェック "item"）
    static var stockLeafKey: String { get }
    /// フォルダ内の葉配列のキー（整形 "steps"／チェック "items"）
    static var stockLeavesKey: String { get }
}

extension FormatStep: StockPayload {
    static var stockLeafKey: String { "step" }
    static var stockLeavesKey: String { "steps" }
}

extension CheckupItem: StockPayload {
    static var stockLeafKey: String { "item" }
    static var stockLeavesKey: String { "items" }
}

/// フォルダ1階層＋葉のツリー（値型）。並べ替え・出し入れ・挿入・削除の全操作をここに集約し、
/// 整形項目・チェック項目の両タブで共用する。
struct StockTree<Payload: StockPayload>: Codable, Equatable {

    /// 葉＝ペイロードを安定 id で包む（NSOutlineView は項目の同一性が要る）。整形セットの `FormatSet` 相当。
    struct Leaf: Codable, Equatable, Identifiable {
        var id = UUID()
        var payload: Payload

        init(id: UUID = UUID(), payload: Payload) {
            self.id = id
            self.payload = payload
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            id = try container.decode(UUID.self, forKey: DynamicKey("id"))
            payload = try container.decode(Payload.self, forKey: DynamicKey(Payload.stockLeafKey))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: DynamicKey.self)
            try container.encode(id, forKey: DynamicKey("id"))
            try container.encode(payload, forKey: DynamicKey(Payload.stockLeafKey))
        }
    }

    /// フォルダ（1階層のみ・中身は葉だけ＝フォルダの入れ子はしない）。整形セットの `FormatGroup` 相当。
    struct Folder: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        /// アウトラインでの開閉状態（永続化する）
        var isExpanded: Bool = true
        var leaves: [Leaf] = []

        init(id: UUID = UUID(), name: String, isExpanded: Bool = true, leaves: [Leaf] = []) {
            self.id = id
            self.name = name
            self.isExpanded = isExpanded
            self.leaves = leaves
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            id = try container.decode(UUID.self, forKey: DynamicKey("id"))
            name = try container.decode(String.self, forKey: DynamicKey("name"))
            isExpanded = try container.decodeIfPresent(Bool.self, forKey: DynamicKey("isExpanded")) ?? true
            leaves = try container.decodeIfPresent([Leaf].self,
                                                   forKey: DynamicKey(Payload.stockLeavesKey)) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: DynamicKey.self)
            try container.encode(id, forKey: DynamicKey("id"))
            try container.encode(name, forKey: DynamicKey("name"))
            try container.encode(isExpanded, forKey: DynamicKey("isExpanded"))
            try container.encode(leaves, forKey: DynamicKey(Payload.stockLeavesKey))
        }
    }

    /// トップレベル項目（葉 or フォルダ）。整形セットの `FormattingItem` 相当。
    enum Entry: Codable, Equatable, Identifiable {
        case leaf(Leaf)
        case folder(Folder)

        var id: UUID {
            switch self {
            case .leaf(let leaf): return leaf.id
            case .folder(let folder): return folder.id
            }
        }
        var asLeaf: Leaf? { if case .leaf(let leaf) = self { return leaf }; return nil }
        var asFolder: Folder? { if case .folder(let folder) = self { return folder }; return nil }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            if try container.decode(String.self, forKey: DynamicKey("type")) == "folder" {
                self = .folder(try container.decode(Folder.self, forKey: DynamicKey("folder")))
            } else {
                self = .leaf(try container.decode(Leaf.self, forKey: DynamicKey(Payload.stockLeafKey)))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: DynamicKey.self)
            switch self {
            case .leaf(let leaf):
                try container.encode(Payload.stockLeafKey, forKey: DynamicKey("type"))
                try container.encode(leaf, forKey: DynamicKey(Payload.stockLeafKey))
            case .folder(let folder):
                try container.encode("folder", forKey: DynamicKey("type"))
                try container.encode(folder, forKey: DynamicKey("folder"))
            }
        }
    }

    /// 型ごとに変わるキー名で読み書きするための CodingKey
    struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// 真のデータ＝トップレベル項目の並び。
    var entries: [Entry] = []

    init(entries: [Entry] = []) { self.entries = entries }

    init(from decoder: Decoder) throws {
        entries = try decoder.singleValueContainer().decode([Entry].self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(entries)
    }

    // MARK: 参照

    /// フラット化した全ペイロード（トップレベル→各フォルダ内を出現順に）。
    var allPayloads: [Payload] {
        entries.flatMap { entry -> [Payload] in
            switch entry {
            case .leaf(let leaf): return [leaf.payload]
            case .folder(let folder): return folder.leaves.map(\.payload)
            }
        }
    }

    /// id 指定でペイロードを取り出す（トップレベル／フォルダ内の両方を探す）。
    func payload(withID id: UUID) -> Payload? {
        for entry in entries {
            if let leaf = entry.asLeaf, leaf.id == id { return leaf.payload }
            if let folder = entry.asFolder,
               let leaf = folder.leaves.first(where: { $0.id == id }) { return leaf.payload }
        }
        return nil
    }

    func folder(withID id: UUID) -> Folder? {
        entries.first { $0.asFolder?.id == id }?.asFolder
    }

    private func folderIndex(withID id: UUID) -> Int? {
        entries.firstIndex { $0.asFolder?.id == id }
    }

    // MARK: 変更（すべて mutating。保存・通知は StockStore が行う）

    /// トップレベル末尾へ 1 件追加し、その葉の id を返す（行エディタ・項目シートの新規、
    /// 検索パネルからの保管の着地先＝フォルダ導入後もトップレベル末尾。ユーザー確定 2026-07-13）。
    @discardableResult
    mutating func append(_ payload: Payload) -> UUID {
        let leaf = Leaf(payload: payload)
        entries.append(.leaf(leaf))
        return leaf.id
    }

    /// 指定名のフォルダへまとめて追記する。同名のトップレベルフォルダが既にあればそこへ追加、
    /// なければ末尾に新設（整形セットの appendSets(toGroupNamed:) と同じ流儀＝何度取り込んでも
    /// 同じフォルダに集まる。ユーザー要望 2026-07-19）。
    mutating func append(_ payloads: [Payload], toFolderNamed name: String) {
        guard !payloads.isEmpty else { return }
        let leaves = payloads.map { Leaf(payload: $0) }
        if let index = entries.firstIndex(where: { $0.asFolder?.name == name }),
           var folder = entries[index].asFolder {
            folder.leaves.append(contentsOf: leaves)
            entries[index] = .folder(folder)
        } else {
            entries.append(.folder(Folder(name: name, leaves: leaves)))
        }
    }

    /// id 指定でペイロードを差し替える（トップレベル／フォルダ内の両方を探す）。
    @discardableResult
    mutating func update(id: UUID, payload: Payload) -> Bool {
        if let index = entries.firstIndex(where: { $0.asLeaf?.id == id }) {
            entries[index] = .leaf(Leaf(id: id, payload: payload))
            return true
        }
        for index in entries.indices {
            guard var folder = entries[index].asFolder,
                  let inner = folder.leaves.firstIndex(where: { $0.id == id }) else { continue }
            folder.leaves[inner] = Leaf(id: id, payload: payload)
            entries[index] = .folder(folder)
            return true
        }
        return false
    }

    /// 複数 id をまとめて削除（フォルダはフォルダごと・フォルダ内の葉も id で消す）。
    mutating func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var result: [Entry] = []
        for entry in entries {
            switch entry {
            case .leaf(let leaf):
                if !ids.contains(leaf.id) { result.append(entry) }
            case .folder(var folder):
                if ids.contains(folder.id) { continue }   // フォルダごと削除
                folder.leaves.removeAll { ids.contains($0.id) }
                result.append(.folder(folder))
            }
        }
        entries = result
    }

    /// トップレベルの index 位置へ挿入し、挿入した新 id 群を返す（パネル間ドラッグ・ファイル取り込みの受け側）。
    @discardableResult
    mutating func insert(_ payloads: [Payload], atTopLevel index: Int) -> [UUID] {
        guard !payloads.isEmpty else { return [] }
        let leaves = payloads.map { Leaf(payload: $0) }
        let clamped = max(0, min(index, entries.count))
        entries.insert(contentsOf: leaves.map { Entry.leaf($0) }, at: clamped)
        return leaves.map(\.id)
    }

    /// フォルダ内の index 位置へ挿入し、挿入した新 id 群を返す。
    @discardableResult
    mutating func insert(_ payloads: [Payload], intoFolder folderID: UUID, at index: Int) -> [UUID] {
        guard !payloads.isEmpty, let folderIndex = folderIndex(withID: folderID),
              var folder = entries[folderIndex].asFolder else { return [] }
        let leaves = payloads.map { Leaf(payload: $0) }
        let clamped = max(0, min(index, folder.leaves.count))
        folder.leaves.insert(contentsOf: leaves, at: clamped)
        entries[folderIndex] = .folder(folder)
        return leaves.map(\.id)
    }

    /// トップレベル末尾へ空フォルダを追加し、その id を返す。
    @discardableResult
    mutating func addFolder(name: String) -> UUID {
        let folder = Folder(name: name)
        entries.append(.folder(folder))
        return folder.id
    }

    @discardableResult
    mutating func renameFolder(id: UUID, to name: String) -> Bool {
        guard let index = folderIndex(withID: id), var folder = entries[index].asFolder else { return false }
        folder.name = name
        entries[index] = .folder(folder)
        return true
    }

    /// 開閉状態を記録する。変化があったときだけ true（保存の要否）。
    @discardableResult
    mutating func setFolderExpanded(id: UUID, _ expanded: Bool) -> Bool {
        guard let index = folderIndex(withID: id), var folder = entries[index].asFolder,
              folder.isExpanded != expanded else { return false }
        folder.isExpanded = expanded
        entries[index] = .folder(folder)
        return true
    }

    // MARK: 並べ替え・フォルダ出し入れ（アウトラインのドラッグの受け側）

    /// ドラッグされた全項目を並び順で取り出し、`remaining`（残り）と `moved`（挿入用）に分ける。
    /// フォルダが掴まれていれば中身ごと 1 単位で移す（中の葉を個別に選んでいても二重に扱わない）。
    private func extract(_ draggedIDs: Set<UUID>) -> (remaining: [Entry], moved: [Entry]) {
        var remaining: [Entry] = []
        var moved: [Entry] = []
        for entry in entries {
            switch entry {
            case .leaf(let leaf):
                if draggedIDs.contains(leaf.id) { moved.append(entry) } else { remaining.append(entry) }
            case .folder(var folder):
                if draggedIDs.contains(folder.id) {
                    moved.append(entry)                    // フォルダごと移動＝中身も一緒に
                } else {
                    var kept: [Leaf] = []
                    for leaf in folder.leaves {
                        if draggedIDs.contains(leaf.id) { moved.append(.leaf(leaf)) } else { kept.append(leaf) }
                    }
                    folder.leaves = kept
                    remaining.append(.folder(folder))
                }
            }
        }
        return (remaining, moved)
    }

    /// ドラッグされた項目をまとめてトップレベルの `anchor` の直前へ移す（anchor が nil なら末尾）。
    @discardableResult
    mutating func move(ids draggedIDs: Set<UUID>, toTopLevelBefore anchor: UUID?) -> Bool {
        let (remaining, moved) = extract(draggedIDs)
        guard !moved.isEmpty else { return false }
        var newEntries = remaining
        let insertAt = anchor.flatMap { id in newEntries.firstIndex { $0.id == id } } ?? newEntries.count
        newEntries.insert(contentsOf: moved, at: insertAt)
        entries = newEntries
        return true
    }

    /// ドラッグされた葉をまとめてフォルダ `folderID` の `anchor` の直前へ入れる（anchor が nil なら末尾）。
    /// フォルダが混ざっていれば何もしない（フォルダは入れ子にしない）。
    @discardableResult
    mutating func move(ids draggedIDs: Set<UUID>, intoFolder folderID: UUID, before anchor: UUID?) -> Bool {
        let (remaining, moved) = extract(draggedIDs)
        let movedLeaves = moved.compactMap(\.asLeaf)
        guard movedLeaves.count == moved.count, !movedLeaves.isEmpty else { return false }
        var newEntries = remaining
        guard let folderIndex = newEntries.firstIndex(where: { $0.asFolder?.id == folderID }),
              var folder = newEntries[folderIndex].asFolder else { return false }
        let insertAt = anchor.flatMap { id in folder.leaves.firstIndex { $0.id == id } } ?? folder.leaves.count
        folder.leaves.insert(contentsOf: movedLeaves, at: insertAt)
        newEntries[folderIndex] = .folder(folder)
        entries = newEntries
        return true
    }
}

// MARK: - ストックの保管庫

@MainActor
final class StockStore {

    static let shared = StockStore()
    static let didChangeNotification = Notification.Name("StockStoreDidChange")

    /// 整形項目タブ（検索置換行）の木。検索パネル ≡▾・整形パネル連携・設定移行はこちらだけを見る。
    private(set) var formatTree = StockTree<FormatStep>()
    /// チェック項目タブ（カスタムチェック項目◆）の木。
    private(set) var checkTree = StockTree<CheckupItem>()

    /// フラット化した全検索置換行（外部の読み取り＝検索パネルの ≡ メニュー・重複判定）。
    var steps: [FormatStep] { formatTree.allPayloads }
    /// フラット化した全カスタムチェック項目（重複判定＝CheckupStore.allKnownItems）。
    var checkItems: [CheckupItem] { checkTree.allPayloads }

    /// 初期化（load/移行）が終わるまで didChange 通知を出さない（FormattingStore と同じ再入対策）。
    private var isLoaded = false

    private init() {
        load()
        isLoaded = true
    }

    // MARK: 変更（すべて保存＋通知まで行う）

    /// 整形項目の木を書き換える（保存＋通知は1回）。
    func modifyFormat(_ body: (inout StockTree<FormatStep>) -> Void) {
        body(&formatTree)
        persist()
    }

    /// チェック項目の木を書き換える（保存＋通知は1回）。
    func modifyCheck(_ body: (inout StockTree<CheckupItem>) -> Void) {
        body(&checkTree)
        persist()
    }

    /// 検索パネル「ストックへ保管…」の着地先＝整形項目タブのトップレベル末尾。
    func append(_ step: FormatStep) {
        modifyFormat { $0.append(step) }
    }

    /// 設定移行ウィンドウからの取り込み（整形項目）＝指定名のフォルダへまとめて追記。
    func append(contentsOf newSteps: [FormatStep], toFolderNamed name: String) {
        guard !newSteps.isEmpty else { return }
        modifyFormat { $0.append(newSteps, toFolderNamed: name) }
    }

    /// チェック項目をフォルダへまとめて追記（設定移行「浮紙８チェック項目」・旧ライブラリ倉庫の移行）。
    /// 収納時の正規化（新 ID・ユーザー項目・未チェック）を通す。
    func appendCheckItems(_ items: [CheckupItem], toFolderNamed name: String) {
        guard !items.isEmpty else { return }
        modifyCheck { $0.append(items.map(Self.stockCopy), toFolderNamed: name) }
    }

    /// 旧ライブラリ倉庫（Checkup.json v5 の libraryItems。ステップ254）の中身を
    /// **フォルダ「カスタムチェック項目」へ一度だけ**移す（CheckupStore が読み込み時に呼ぶ）。
    func migrateLegacyLibraryItems(_ items: [CheckupItem]) {
        appendCheckItems(items, toFolderNamed: String(localized: "Custom Check Items"))
    }

    /// 倉庫に入れるチェック項目の正規化＝**コピーして新 ID・ユーザー項目・未チェック**にする
    /// （リストへ配ったコピーとは以後無関係＝ストック⇄整形と同じコピー文法）。
    static func stockCopy(_ item: CheckupItem) -> CheckupItem {
        CheckupItem(name: item.name.isEmpty ? "empty" : item.name, regex: item.regex,
                    isDefault: false, isEnabled: false, note: item.note)
    }

    // MARK: 永続化（monokano/Ukigami9/Stock.json。FormattingStore と同じ置き場）

    /// v3＝2区画（items＝整形項目・checkItems＝チェック項目）。v2＝items のみ（＝v3 で checkItems 無し
    /// として読める）。v1＝平坦（steps）＝読み込み時にトップレベルへ展開して格上げ。
    /// 同梱 DefaultStock.json は v3 形式（checkItems にチェック項目サンプル）。
    private struct StoreFileV3: Codable {
        var version = 3
        var items: StockTree<FormatStep>
        var checkItems: StockTree<CheckupItem>?
    }
    private struct StoreFileV1: Codable {
        var version: Int
        var steps: [FormatStep]
    }

    private static var monokanoDirectoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("monokano", isDirectory: true)
    }

    private static var appSupportDirectoryURL: URL {
        monokanoDirectoryURL.appendingPathComponent("Ukigami9", isDirectory: true)
    }

    private static var storeFileURL: URL {
        appSupportDirectoryURL.appendingPathComponent("Stock.json")
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: Self.appSupportDirectoryURL,
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(StoreFileV3(items: formatTree, checkItems: checkTree))
                .write(to: Self.storeFileURL, options: .atomic)
        } catch {
            NSLog("StockStore: failed to save Stock.json: \(error)")
        }
        if isLoaded {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.storeFileURL) {
            // v3/v2（フォルダ対応）を先に試す。旧 v1（平坦）なら全項目をトップレベルへ展開して格上げ。
            if let decoded = try? JSONDecoder().decode(StoreFileV3.self, from: data) {
                formatTree = decoded.items
                checkTree = decoded.checkItems ?? StockTree<CheckupItem>()
                return
            }
            if let decoded = try? JSONDecoder().decode(StoreFileV1.self, from: data) {
                formatTree = StockTree(entries: decoded.steps.map { .leaf(.init(payload: $0)) })
                persist()   // 以後は v3 で保存（isLoaded=false なので通知は出ない）
                return
            }
        }
        // ファイルが無い（初回）か、あるのに読めない。後者は既定で上書きする前に退避する
        // （黙って消さない。ステップ333。以前は何も残さず上書きしていた）。無ければ何もしない。
        // 既定に戻したことはアラートで知らせる（ステップ334）。
        StoreFileBackup.backUpAndNotify(.stock, fileAt: Self.storeFileURL)
        migrateOrInstallDefaults()
    }

    // MARK: 初回展開（同梱既定 → 旧 Swift 簡易ストックを追記。Xojo 版の自動取り込みはしない）

    /// 同梱既定（DefaultStock.json＝本ストアと同じ JSON 形式。フォルダを含む）を展開し、
    /// 旧 Swift 版の簡易ストックがあればトップレベルの末尾へ追記する。
    /// チェック項目タブも同梱の checkItems（フォルダ「チェック項目サンプル」）で作る。
    private func migrateOrInstallDefaults() {
        var installed = StockTree<FormatStep>()
        var installedChecks = StockTree<CheckupItem>()
        if let url = Bundle.main.url(forResource: "DefaultStock", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(StoreFileV3.self, from: data) {
            installed = decoded.items
            installedChecks = decoded.checkItems ?? StockTree<CheckupItem>()
        } else {
            NSLog("StockStore: failed to load bundled DefaultStock.json")
        }
        for step in Self.legacyFindStockSteps() { installed.append(step) }
        formatTree = installed
        checkTree = installedChecks
        persist()
    }

    /// Xojo 版スキーマ（<stock><Row …/></stock>）を FormatStep 列にする。
    /// ストックは検索置換行だけを持つ（他 kind・空行はスキップ）。
    /// internal なのは単体検証（scratchpad ハーネス）から呼ぶため。
    static func parseXojoStockXML(data: Data) -> [FormatStep] {
        guard let document = try? XMLDocument(data: data),
              let root = document.rootElement(), root.name == "stock" else { return [] }
        var steps: [FormatStep] = []
        for row in root.elements(forName: "Row") {
            func attribute(_ name: String) -> String {
                row.attribute(forName: name)?.stringValue ?? ""
            }
            guard let kind = StepKind(xojoKindString: attribute("kind")),
                  case .findReplace = kind else { continue }
            steps.append(FormatStep(
                kind: kind,
                name: FormattingStore.decodeXojoControlChars(attribute("name")),
                find: FormattingStore.decodeXojoControlChars(attribute("find")),
                replace: FormattingStore.decodeXojoControlChars(attribute("replace")),
                ignoresCase: attribute("caseless") == "1",
                note: FormattingStore.decodeXojoControlChars(attribute("note")),
                isEnabled: attribute("use") != "0"))
        }
        return steps
    }

    // MARK: パネル間ドラッグ（ストック⇄整形パネル。Xojo 版 ListBoxMK の DragRow/DropObject 相当）

    /// パネル間ドラッグで FormatStep を受け渡すペーストボードタイプ（中身は Codable の JSON）。
    static let stepPasteboardType =
        NSPasteboard.PasteboardType("com.monokano.ukigami.formatstep.json")

    static func pasteboardData(for step: FormatStep) -> Data? {
        try? JSONEncoder().encode(step)
    }

    /// ペーストボードの JSON から FormatStep を復元する。
    /// **検索置換3種のみ受理**（組み込み・入れ子は nil＝Xojo 版 DropObject と同じフィルタ）。
    static func step(fromPasteboardData data: Data) -> FormatStep? {
        guard let step = try? JSONDecoder().decode(FormatStep.self, from: data),
              case .findReplace = step.kind else { return nil }
        return step
    }

    /// 複数ステップをまとめて運ぶペーストボードタイプ（フォルダを整形パネルへドラッグした際、
    /// 中身を展開して渡すのに使う。中身は Codable の JSON 配列）。
    static let stepsPasteboardType =
        NSPasteboard.PasteboardType("com.monokano.ukigami.formatsteps.json")

    static func pasteboardData(forSteps steps: [FormatStep]) -> Data? {
        let findReplace = steps.filter { if case .findReplace = $0.kind { return true }; return false }
        guard !findReplace.isEmpty else { return nil }
        return try? JSONEncoder().encode(findReplace)
    }

    /// 複数ステップの JSON から検索置換行だけを復元する（それ以外は捨てる）。
    static func steps(fromPasteboardData data: Data) -> [FormatStep]? {
        guard let decoded = try? JSONDecoder().decode([FormatStep].self, from: data) else { return nil }
        let findReplace = decoded.filter { if case .findReplace = $0.kind { return true }; return false }
        return findReplace.isEmpty ? nil : findReplace
    }

    /// 旧 Swift 版（ステップ39）の簡易ストックを FormatStep へ変換する。
    /// 変換後もキーは消さない（新形式 JSON があれば以後は読まれないだけ）。
    private static func legacyFindStockSteps() -> [FormatStep] {
        struct LegacyItem: Codable {
            var name: String
            var search: String
            var replace: String
            var usesRegex: Bool
            var ignoresCase: Bool
        }
        guard let data = UserDefaults.standard.data(forKey: "findStockItems"),
              let decoded = try? JSONDecoder().decode([LegacyItem].self, from: data) else {
            return []
        }
        return decoded.map {
            FormatStep(kind: .findReplace($0.usesRegex ? .pcre : .plain),
                       name: $0.name, find: $0.search, replace: $0.replace,
                       ignoresCase: $0.ignoresCase)
        }
    }
}

// MARK: - 検索履歴

/// 直近の検索置換ペア（自動記録）。ストック＝意図して残す定番、履歴＝その場のやり直し用。
struct FindHistoryItem: Codable, Equatable {
    var search: String
    var replace: String
    var usesRegex: Bool
    var ignoresCase: Bool
}

@MainActor
final class FindHistoryStore {

    static let shared = FindHistoryStore()

    private static let defaultsKey = "findHistoryItems"
    private static let maxCount = 20

    private(set) var items: [FindHistoryItem] = []

    private init() { load() }

    /// 検索実行のたびに呼ばれる。直前と同じなら何もしない。既出なら先頭へ移動（重複させない）。
    func record(search: String, replace: String, usesRegex: Bool, ignoresCase: Bool) {
        guard !search.isEmpty else { return }
        let item = FindHistoryItem(search: search, replace: replace,
                                   usesRegex: usesRegex, ignoresCase: ignoresCase)
        if items.first == item { return }
        items.removeAll { $0 == item }
        items.insert(item, at: 0)
        if items.count > Self.maxCount { items.removeLast(items.count - Self.maxCount) }
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([FindHistoryItem].self, from: data) else { return }
        items = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - タブ（整形項目｜チェック項目）

enum StockTab: String, CaseIterable {
    case format   // 整形項目（●）
    case check    // チェック項目（◆）

    var title: String {
        switch self {
        case .format: return String(localized: "Formatting Items")
        case .check: return String(localized: "Check Items")
        }
    }
}

/// アウトラインの行（葉 or フォルダのスナップショット）。整形セット・サイドバーの Node 相当。
/// ペイロードは持たず、必要なときはアダプタが id で木から引く。
@MainActor
final class StockNode: NSObject {
    let id: UUID
    let isFolder: Bool
    let name: String
    let isExpanded: Bool       // フォルダのみ
    var children: [StockNode]

    init(id: UUID, isFolder: Bool, name: String, isExpanded: Bool = false, children: [StockNode] = []) {
        self.id = id
        self.isFolder = isFolder
        self.name = name
        self.isExpanded = isExpanded
        self.children = children
    }
}

/// タブごとに違う部分（ペイロードの表示・編集・ペーストボード・削除確認の文言）。
/// 木の操作そのものは `StockTree` に集約してあるので、アダプタは Store の木を書き換えるだけ。
@MainActor
protocol StockTabAdapter: AnyObject {
    var tab: StockTab { get }
    /// 自タブ内の並べ替え・フォルダ出し入れに使うペーストボード型
    var reorderDragType: NSPasteboard.PasteboardType { get }
    /// 受け入れる外部の型（登録用。並べ替え型は StockTabController が足す）
    var externalDragTypes: [NSPasteboard.PasteboardType] { get }
    /// シート（行エディタ・削除確認）を掛けるウインドウ
    var windowProvider: () -> NSWindow? { get set }

    /// 一覧の組み立て（Store の木のスナップショット）
    func makeNodes() -> [StockNode]
    /// 葉のマーク（●／◆）
    func markImage(forLeaf id: UUID) -> NSImage?

    // 変更（即保存）
    func remove(ids: Set<UUID>)
    func addFolder(named name: String) -> UUID
    func renameFolder(id: UUID, to name: String)
    func setFolderExpanded(id: UUID, _ expanded: Bool)
    func moveToTopLevel(ids: Set<UUID>, before anchor: UUID?) -> Bool
    func moveIntoFolder(_ folderID: UUID, ids: Set<UUID>, before anchor: UUID?) -> Bool

    /// 編集シート。nil＝新規（トップレベル末尾へ追加）。完了時に選択すべき id を返す（キャンセルは nil）。
    func openEditor(replacing id: UUID?, completion: @escaping (UUID?) -> Void)

    /// ドラッグ書き出し（葉＝Finder へのファイル約束＋相手パネルへのコピーを相乗り／フォルダ＝中身を展開）
    func pasteboardWriter(forLeaf id: UUID, name: String) -> NSPasteboardWriting?
    func pasteboardWriter(forFolder id: UUID, childIDs: [UUID]) -> NSPasteboardWriting?

    /// 外部（相手パネル・Finder）からのドロップ
    func hasExternalPayload(_ info: NSDraggingInfo) -> Bool
    func insertExternal(_ info: NSDraggingInfo, atTopLevel index: Int) -> [UUID]
    func insertExternal(_ info: NSDraggingInfo, intoFolder id: UUID, at index: Int) -> [UUID]

    /// 削除確認の文言（フォルダ選択の有無・件数で出し分け）
    func deletionAlert(folders: [StockNode], leafCount: Int, singleLeafName: String?)
        -> (title: String, message: String)
}

// MARK: - 整形項目タブ（●＝検索置換行）

@MainActor
final class FormatStockAdapter: StockTabAdapter {

    let tab: StockTab = .format
    let reorderDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.stockrow")
    var externalDragTypes: [NSPasteboard.PasteboardType] { [StockStore.stepPasteboardType, .fileURL] }
    var windowProvider: () -> NSWindow? = { nil }

    private var tree: StockTree<FormatStep> { StockStore.shared.formatTree }

    func makeNodes() -> [StockNode] {
        tree.entries.map { entry in
            switch entry {
            case .leaf(let leaf):
                return StockNode(id: leaf.id, isFolder: false, name: leaf.payload.displayName())
            case .folder(let folder):
                return StockNode(id: folder.id, isFolder: true, name: folder.name,
                                 isExpanded: folder.isExpanded,
                                 children: folder.leaves.map {
                                     StockNode(id: $0.id, isFolder: false, name: $0.payload.displayName())
                                 })
            }
        }
    }

    func markImage(forLeaf id: UUID) -> NSImage? {
        guard let step = tree.payload(withID: id) else { return nil }
        return StepKindMark.image(for: step.kind)
    }

    func remove(ids: Set<UUID>) { StockStore.shared.modifyFormat { $0.remove(ids: ids) } }
    func addFolder(named name: String) -> UUID {
        var id = UUID()
        StockStore.shared.modifyFormat { id = $0.addFolder(name: name) }
        return id
    }
    func renameFolder(id: UUID, to name: String) {
        StockStore.shared.modifyFormat { $0.renameFolder(id: id, to: name) }
    }
    func setFolderExpanded(id: UUID, _ expanded: Bool) {
        guard tree.folder(withID: id)?.isExpanded != expanded else { return }
        StockStore.shared.modifyFormat { $0.setFolderExpanded(id: id, expanded) }
    }
    func moveToTopLevel(ids: Set<UUID>, before anchor: UUID?) -> Bool {
        var moved = false
        StockStore.shared.modifyFormat { moved = $0.move(ids: ids, toTopLevelBefore: anchor) }
        return moved
    }
    func moveIntoFolder(_ folderID: UUID, ids: Set<UUID>, before anchor: UUID?) -> Bool {
        var moved = false
        StockStore.shared.modifyFormat { moved = $0.move(ids: ids, intoFolder: folderID, before: anchor) }
        return moved
    }

    /// 行エディタ（整形パネルと共用の FormattingStepEditor）。
    func openEditor(replacing id: UUID?, completion: @escaping (UUID?) -> Void) {
        guard let window = windowProvider() else { completion(nil); return }
        let existing = id.flatMap { tree.payload(withID: $0) }
        FormattingStepEditor.begin(on: window, step: existing) { edited in
            guard let edited else { completion(nil); return }
            if let id {
                StockStore.shared.modifyFormat { $0.update(id: id, payload: edited) }
                completion(id)
            } else {
                var newID: UUID?
                StockStore.shared.modifyFormat { newID = $0.append(edited) }
                completion(newID)
            }
        }
    }

    func pasteboardWriter(forLeaf id: UUID, name: String) -> NSPasteboardWriting? {
        // 葉＝Finder へ .fmtitem9 書き出し／並べ替え／整形パネルへのコピー、を 1 ドラッグに相乗り。
        guard let step = tree.payload(withID: id), let fileData = FormatItemFile.data(for: step) else {
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setString(id.uuidString, forType: reorderDragType)
            return pasteboardItem
        }
        let provider = RowFilePromiseProvider(fileType: UkigamiFileType.formatItem,
                                              delegate: RowFilePromiseDelegate.shared)
        provider.fileData = fileData
        provider.suggestedName = step.displayName() + "." + UkigamiFileType.formatItemExtension
        provider.addString(id.uuidString, forType: reorderDragType)          // 並べ替え・出し入れ相乗り
        if let stockData = StockStore.pasteboardData(for: step) {
            provider.addData(stockData, forType: StockStore.stepPasteboardType)  // 整形パネルへのコピー相乗り
        }
        return provider
    }

    func pasteboardWriter(forFolder id: UUID, childIDs: [UUID]) -> NSPasteboardWriting? {
        // フォルダはファイル化しない（並べ替え／出し入れ＋整形パネルへの展開のみ）
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(id.uuidString, forType: reorderDragType)
        // フォルダ→整形パネルへは中身の検索置換ステップを展開して渡す（ユーザー確定 2026-07-13）
        let steps = childIDs.compactMap { tree.payload(withID: $0) }
        if let data = StockStore.pasteboardData(forSteps: steps) {
            pasteboardItem.setData(data, forType: StockStore.stepsPasteboardType)
        }
        return pasteboardItem
    }

    /// 整形パネル発のペーストボードから検索置換ステップ群を取り出す（単発／フォルダ展開の両対応）。
    private func droppedSteps(_ info: NSDraggingInfo) -> [FormatStep] {
        (info.draggingPasteboard.pasteboardItems ?? []).flatMap { pbItem -> [FormatStep] in
            if let data = pbItem.data(forType: StockStore.stepPasteboardType),
               let step = StockStore.step(fromPasteboardData: data) {
                return [step]
            }
            if let data = pbItem.data(forType: StockStore.stepsPasteboardType),
               let steps = StockStore.steps(fromPasteboardData: data) {
                return steps
            }
            return []
        }
    }

    /// デスクトップからドラッグされた取り込み可能なファイル URL（.fmtitem9 / 浮紙8 .textClipping）。
    private func importURLs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: options) as? [URL] ?? []
        return urls.filter { FormatItemFile.isImportableExtension($0.pathExtension) }
    }

    private func externalSteps(_ info: NSDraggingInfo) -> [FormatStep] {
        var steps = droppedSteps(info)
        if steps.isEmpty {
            steps = importURLs(info).flatMap { FormatItemFile.steps(fromFileAt: $0) }
        }
        return steps
    }

    func hasExternalPayload(_ info: NSDraggingInfo) -> Bool {
        !droppedSteps(info).isEmpty || !importURLs(info).isEmpty
    }

    func insertExternal(_ info: NSDraggingInfo, atTopLevel index: Int) -> [UUID] {
        let steps = externalSteps(info)
        guard !steps.isEmpty else { return [] }
        var ids: [UUID] = []
        StockStore.shared.modifyFormat { ids = $0.insert(steps, atTopLevel: index) }
        return ids
    }

    func insertExternal(_ info: NSDraggingInfo, intoFolder id: UUID, at index: Int) -> [UUID] {
        let steps = externalSteps(info)
        guard !steps.isEmpty else { return [] }
        var ids: [UUID] = []
        StockStore.shared.modifyFormat {
            ids = $0.insert(steps, intoFolder: id, at: index)
            $0.setFolderExpanded(id: id, true)
        }
        return ids
    }

    func deletionAlert(folders: [StockNode], leafCount: Int, singleLeafName: String?)
        -> (title: String, message: String) {
        if !folders.isEmpty {
            if folders.count == 1, singleLeafName == nil, leafCount == folders[0].children.count,
               let folder = folders.first {
                return (String(localized: "Delete Folder “\(folder.name)”"),
                        leafCount > 0
                        ? String(localized: "Delete the folder “\(folder.name)” and its \(leafCount) formatting items? This cannot be undone.")
                        : String(localized: "Delete the folder “\(folder.name)”? This cannot be undone."))
            }
            return (String(localized: "Delete Folder"),
                    leafCount > 0
                    ? String(localized: "Delete the selected items, including \(leafCount) formatting items? This cannot be undone.")
                    : String(localized: "Delete the selected folders? This cannot be undone."))
        }
        if leafCount == 1, let name = singleLeafName {
            return (String(localized: "Delete Formatting Item"),
                    String(localized: "Delete the formatting item “\(name)”? This cannot be undone."))
        }
        return (String(localized: "Delete Formatting Item"),
                String(localized: "Delete \(leafCount) formatting items? This cannot be undone."))
    }
}

// MARK: - チェック項目タブ（◆＝カスタムチェック項目）

@MainActor
final class CheckStockAdapter: StockTabAdapter {

    let tab: StockTab = .check
    let reorderDragType = NSPasteboard.PasteboardType("com.monokano.ukigami.stockcheckrow")
    /// 受け＝チェックパネル右ペインの◆行（`CheckupPanelController.itemDragType`）＋ `.checup9` 等のファイル
    var externalDragTypes: [NSPasteboard.PasteboardType] { [CheckupPanelController.itemDragType, .fileURL] }
    var windowProvider: () -> NSWindow? = { nil }

    private var tree: StockTree<CheckupItem> { StockStore.shared.checkTree }

    func makeNodes() -> [StockNode] {
        tree.entries.map { entry in
            switch entry {
            case .leaf(let leaf):
                return StockNode(id: leaf.id, isFolder: false, name: leaf.payload.localizedName)
            case .folder(let folder):
                return StockNode(id: folder.id, isFolder: true, name: folder.name,
                                 isExpanded: folder.isExpanded,
                                 children: folder.leaves.map {
                                     StockNode(id: $0.id, isFolder: false, name: $0.payload.localizedName)
                                 })
            }
        }
    }

    func markImage(forLeaf id: UUID) -> NSImage? { CheckupItemMark.image() }

    func remove(ids: Set<UUID>) { StockStore.shared.modifyCheck { $0.remove(ids: ids) } }
    func addFolder(named name: String) -> UUID {
        var id = UUID()
        StockStore.shared.modifyCheck { id = $0.addFolder(name: name) }
        return id
    }
    func renameFolder(id: UUID, to name: String) {
        StockStore.shared.modifyCheck { $0.renameFolder(id: id, to: name) }
    }
    func setFolderExpanded(id: UUID, _ expanded: Bool) {
        guard tree.folder(withID: id)?.isExpanded != expanded else { return }
        StockStore.shared.modifyCheck { $0.setFolderExpanded(id: id, expanded) }
    }
    func moveToTopLevel(ids: Set<UUID>, before anchor: UUID?) -> Bool {
        var moved = false
        StockStore.shared.modifyCheck { moved = $0.move(ids: ids, toTopLevelBefore: anchor) }
        return moved
    }
    func moveIntoFolder(_ folderID: UUID, ids: Set<UUID>, before anchor: UUID?) -> Bool {
        var moved = false
        StockStore.shared.modifyCheck { moved = $0.move(ids: ids, intoFolder: folderID, before: anchor) }
        return moved
    }

    /// 項目シート（チェックパネルと共用の CheckupItemEditor。倉庫の◆は常に編集可）。
    func openEditor(replacing id: UUID?, completion: @escaping (UUID?) -> Void) {
        guard let window = windowProvider() else { completion(nil); return }
        let existing = id.flatMap { tree.payload(withID: $0) }
        CheckupItemEditor.begin(on: window, name: existing?.name ?? "", regex: existing?.regex ?? "",
                                note: existing?.note ?? "", isReadOnly: false) { result in
            guard let result else { completion(nil); return }
            if let id, var item = existing {
                item.name = result.name.isEmpty ? "empty" : result.name
                item.regex = result.regex
                item.note = result.note
                StockStore.shared.modifyCheck { $0.update(id: id, payload: item) }
                completion(id)
            } else {
                let item = StockStore.stockCopy(CheckupItem(name: result.name, regex: result.regex,
                                                            isDefault: false, isEnabled: false,
                                                            note: result.note))
                var newID: UUID?
                StockStore.shared.modifyCheck { newID = $0.append(item) }
                completion(newID)
            }
        }
    }

    func pasteboardWriter(forLeaf id: UUID, name: String) -> NSPasteboardWriting? {
        // 葉＝Finder へ .checup9 書き出し／並べ替え／チェックパネル右ペインへのコピー、を 1 ドラッグに相乗り。
        guard let item = tree.payload(withID: id),
              let json = try? JSONEncoder().encode(item),
              let fileData = try? CheckupStore.exportData(for: item) else {
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setString(id.uuidString, forType: reorderDragType)
            return pasteboardItem
        }
        let provider = RowFilePromiseProvider(fileType: UkigamiFileType.checkupItem,
                                              delegate: RowFilePromiseDelegate.shared)
        provider.fileData = fileData
        provider.suggestedName = item.localizedName + "." + UkigamiFileType.checkupItemExtension
        provider.addString(id.uuidString, forType: reorderDragType)
        provider.addData(json, forType: CheckupLibraryView.itemDragType)   // 右ペインへのコピー挿入相乗り
        return provider
    }

    func pasteboardWriter(forFolder id: UUID, childIDs: [UUID]) -> NSPasteboardWriting? {
        // フォルダはファイル化しない。右ペインへは中身をまとめて渡す（整形項目タブと同じ流儀）
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(id.uuidString, forType: reorderDragType)
        let items = childIDs.compactMap { tree.payload(withID: $0) }
        if !items.isEmpty, let data = try? JSONEncoder().encode(items) {
            pasteboardItem.setData(data, forType: CheckupLibraryView.itemsDragType)
        }
        return pasteboardItem
    }

    /// 右ペイン発の◆項目（**既定項目のコピーは受けない**＝同梱カタログに常にあるため。ステップ254 のまま）。
    private func droppedItems(_ info: NSDraggingInfo) -> [CheckupItem] {
        (info.draggingPasteboard.pasteboardItems ?? []).compactMap { pbItem in
            guard let data = pbItem.data(forType: CheckupPanelController.itemDragType),
                  let item = try? JSONDecoder().decode(CheckupItem.self, from: data),
                  !item.isDefault else { return nil }
            return item
        }
    }

    /// デスクトップからドラッグされた取り込み可能なファイル URL（.checup9 / .checup / .json / .xml）。
    private func importURLs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: options) as? [URL] ?? []
        return urls.filter { CheckupStore.importableExtensions.contains($0.pathExtension.lowercased()) }
    }

    /// 外部ペイロードを収納用に正規化して集める。ファイルは解析して倉庫へ（フォルダ入りの v2 は畳む。
    /// 失敗分はまとめて知らせ、成功分は活かす＝ステップ254 追記1 と同じ寛容さ）。
    private func externalItems(_ info: NSDraggingInfo) -> [CheckupItem] {
        var items = droppedItems(info)
        var failures: [String] = []
        for url in importURLs(info) {
            do {
                items += try CheckupStore.parseImportedItems(from: url)
            } catch {
                failures.append(url.lastPathComponent + ": " + error.localizedDescription)
            }
        }
        if !failures.isEmpty, let window = windowProvider() {
            UkigamiAlert.beginSheet(on: window, title: String(localized: "Import failed"),
                                    message: failures.joined(separator: "\n"),
                                    buttons: [String(localized: "OK")]) { _ in }
        }
        return items.map(StockStore.stockCopy)
    }

    func hasExternalPayload(_ info: NSDraggingInfo) -> Bool {
        !droppedItems(info).isEmpty || !importURLs(info).isEmpty
    }

    func insertExternal(_ info: NSDraggingInfo, atTopLevel index: Int) -> [UUID] {
        let items = externalItems(info)
        guard !items.isEmpty else { return [] }
        var ids: [UUID] = []
        StockStore.shared.modifyCheck { ids = $0.insert(items, atTopLevel: index) }
        return ids
    }

    func insertExternal(_ info: NSDraggingInfo, intoFolder id: UUID, at index: Int) -> [UUID] {
        let items = externalItems(info)
        guard !items.isEmpty else { return [] }
        var ids: [UUID] = []
        StockStore.shared.modifyCheck {
            ids = $0.insert(items, intoFolder: id, at: index)
            $0.setFolderExpanded(id: id, true)
        }
        return ids
    }

    func deletionAlert(folders: [StockNode], leafCount: Int, singleLeafName: String?)
        -> (title: String, message: String) {
        if !folders.isEmpty {
            if folders.count == 1, singleLeafName == nil, leafCount == folders[0].children.count,
               let folder = folders.first {
                return (String(localized: "Delete Folder “\(folder.name)”"),
                        leafCount > 0
                        ? String(localized: "Delete the folder “\(folder.name)” and its \(leafCount) check items? This cannot be undone.")
                        : String(localized: "Delete the folder “\(folder.name)”? This cannot be undone."))
            }
            return (String(localized: "Delete Folder"),
                    leafCount > 0
                    ? String(localized: "Delete the selected items, including \(leafCount) check items? This cannot be undone.")
                    : String(localized: "Delete the selected folders? This cannot be undone."))
        }
        // 倉庫の削除は即時・不可逆＝「取り消せません」と言う（右ペインの−とはここで文面を分ける。ステップ267）
        if leafCount == 1, let name = singleLeafName {
            return (String(localized: "Delete Check Item"),
                    String(localized: "Delete the check item “\(name)”? This cannot be undone."))
        }
        return (String(localized: "Delete Check Item"),
                String(localized: "Delete \(leafCount) check items? This cannot be undone."))
    }
}

// MARK: - 1タブぶんの一覧（アウトライン＋操作。整形項目・チェック項目で共用）

@MainActor
final class StockTabController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate,
                                NSTextFieldDelegate {

    let adapter: StockTabAdapter
    let outlineView = StockOutlineView()
    let scrollView = NSScrollView()

    /// 選択の変化（パネルが−ボタンの有効状態を追従させる）
    var onSelectionChanged: (() -> Void)?

    private var nodes: [StockNode] = []
    /// reload による選択合わせ・開閉合わせを Store へ流さないためのガード
    private var isReloading = false

    init(adapter: StockTabAdapter) {
        self.adapter = adapter
        super.init()

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.rowHeight = 20   // 整形パネルのステップ一覧と同じ行高に揃える
        outlineView.indentationPerLevel = 13
        outlineView.autoresizesOutlineColumn = false
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        // 複数選択＝まとめて削除・ドラッグ・フォルダ出し入れ（整理しやすく）
        outlineView.allowsMultipleSelection = true
        // reorderDragType＝並べ替え/フォルダ出し入れ、externalDragTypes＝相手パネル連携＋デスクトップからのファイル取り込み
        outlineView.registerForDraggedTypes([adapter.reorderDragType] + adapter.externalDragTypes)
        outlineView.doubleAction = #selector(outlineDoubleClicked(_:))
        outlineView.target = self

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
    }

    var hasSelection: Bool { !outlineView.selectedRowIndexes.isEmpty }

    // MARK: 表示更新（Store から組み立て直し・開閉と選択を復元）

    /// Store の内容で一覧を組み立て直す。`select` を渡せばその id 群を、無ければ現在の選択を保つ。
    func reload(select ids: Set<UUID>? = nil) {
        let keep = ids ?? Set(selectedNodes().map(\.id))
        isReloading = true
        nodes = adapter.makeNodes()
        outlineView.reloadData()
        for node in nodes where node.isFolder {
            if node.isExpanded { outlineView.expandItem(node) } else { outlineView.collapseItem(node) }
        }
        var rows = IndexSet()
        for id in keep {
            guard let node = findNode(id: id) else { continue }
            let row = outlineView.row(forItem: node)
            if row >= 0 { rows.insert(row) }
        }
        outlineView.selectRowIndexes(rows, byExtendingSelection: false)
        isReloading = false
        onSelectionChanged?()
    }

    private func findNode(id: UUID) -> StockNode? {
        for node in nodes {
            if node.id == id { return node }
            for child in node.children where child.id == id { return child }
        }
        return nil
    }

    /// 選択している最初の行を可視領域へスクロールする（「ストックへ保管」の着地を見せる用）。
    func scrollToSelection() {
        guard let row = outlineView.selectedRowIndexes.min() else { return }
        outlineView.scrollRowToVisible(row)
    }

    private func selectedNodes() -> [StockNode] {
        outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? StockNode }
    }

    private var window: NSWindow? { adapter.windowProvider() }

    /// 指定行のフォルダ名をインライン編集開始する。
    /// ⚠️ パネルは becomesKeyOnlyIfNeeded=true（UkigamiPanelStyle）＝行のダブルクリックだけでは
    /// キーウィンドウにならず、編集中フィールドにキー入力が届かない（カーソルは出るのに入力できない）。
    /// 編集に入る前に明示的にキーにする（＋対象行を可視化する）。
    private func beginRename(row: Int) {
        guard row >= 0 else { return }
        outlineView.scrollRowToVisible(row)
        guard let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true)
                as? StockFolderCellView,
              let field = cell.textField else { return }
        window?.makeKeyAndOrderFront(nil)
        cell.isEditingName = true          // 白文字→濃い文字＋明るい背景（編集中の視認性）
        field.isEditable = true
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    // MARK: アクション（パネルの [＋ − …] とダブルクリックから）

    func addNew() {
        adapter.openEditor(replacing: nil) { [weak self] id in
            guard let self, let id else { return }
            self.reload(select: [id])
        }
    }

    func removeSelected() {
        let selected = selectedNodes()
        guard !selected.isEmpty else { NSSound.beep(); return }
        // フォルダ・項目とも確認（ユーザー要望 2026-07-13）。パネルのシートで出す（2026-07-19）
        confirmDeletion(of: selected) { [weak self] confirmed in
            guard confirmed, let self else { return }
            let ids = Set(selected.map(\.id))
            let firstRow = self.outlineView.selectedRowIndexes.min()
            self.adapter.remove(ids: ids)
            self.reload()
            // 削除後の行選択（Xojo 版踏襲: 最初に消えた位置。無ければ最終行へ）
            let total = self.outlineView.numberOfRows
            if total > 0, let firstRow {
                self.outlineView.selectRowIndexes(IndexSet(integer: min(firstRow, total - 1)),
                                                  byExtendingSelection: false)
            }
        }
    }

    /// 削除確認（フォルダ削除＝中身ごと・項目削除のどちらでも出す）。OK かどうかを completion で返す。
    /// アプリモーダルでなくパネルのシートで出す＝表示中に他のパネルが一斉に消えない（2026-07-19）。
    private func confirmDeletion(of selected: [StockNode], completion: @escaping (Bool) -> Void) {
        let folders = selected.filter(\.isFolder)
        let directLeafIDs = Set(selected.filter { !$0.isFolder }.map(\.id))
        // 削除される項目総数（直接選択＋選択フォルダの中身。二重数えを避ける）
        var leafCount = directLeafIDs.count
        for folder in folders {
            leafCount += folder.children.filter { !directLeafIDs.contains($0.id) }.count
        }
        let singleName = directLeafIDs.count == 1 ? selected.first { !$0.isFolder }?.name : nil
        let (title, message) = adapter.deletionAlert(folders: folders, leafCount: leafCount,
                                                     singleLeafName: folders.isEmpty ? singleName : nil)
        guard let window else { completion(false); return }
        UkigamiAlert.beginSheet(on: window, title: title, message: message,
                                buttons: [String(localized: "Delete"),
                                          String(localized: "Cancel")]) { choice in
            completion(choice == 0)
        }
    }

    /// ダブルクリック＝葉は編集シート、フォルダは名前のインライン編集。
    @objc private func outlineDoubleClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? StockNode else { return }
        if node.isFolder {
            beginRename(row: row)
        } else {
            adapter.openEditor(replacing: node.id) { [weak self] id in
                guard let self, let id else { return }
                self.reload(select: [id])
            }
        }
    }

    /// 「…」＝トップレベル末尾に空フォルダを追加し、名前のインライン編集に入る。
    func addFolder() {
        let id = adapter.addFolder(named: String(localized: "New Folder"))
        reload(select: [id])
        // インライン編集は、保存通知経由の非同期 reload（＝reloadData で編集が終わってしまう）の
        // 後に始める。通知は addFolder の persist 時点で main キューに積まれるので、その後ろへ積む。
        DispatchQueue.main.async { [weak self] in
            guard let self, let node = self.findNode(id: id) else { return }
            self.beginRename(row: self.outlineView.row(forItem: node))
        }
    }

    // MARK: NSOutlineViewDataSource / Delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? StockNode else { return nodes.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? StockNode else { return nodes[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? StockNode)?.isFolder ?? false
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading else { return }
        onSelectionChanged?()
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !isReloading, let node = notification.userInfo?["NSObject"] as? StockNode,
              node.isFolder else { return }
        adapter.setFolderExpanded(id: node.id, true)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !isReloading, let node = notification.userInfo?["NSObject"] as? StockNode,
              node.isFolder else { return }
        adapter.setFolderExpanded(id: node.id, false)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        guard let node = item as? StockNode else { return nil }
        if node.isFolder {
            let identifier = NSUserInterfaceItemIdentifier("stockFolderCell")
            let cell: StockFolderCellView
            if let reused = outlineView.makeView(withIdentifier: identifier, owner: self)
                as? StockFolderCellView {
                cell = reused
            } else {
                cell = StockFolderCellView()
                cell.identifier = identifier
                cell.textField?.delegate = self
            }
            cell.configure(name: node.name)
            cell.toolTip = nil
            return cell
        }
        let identifier = NSUserInterfaceItemIdentifier("stockLeafCell")
        let cell: StockLeafCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self)
            as? StockLeafCellView {
            cell = reused
        } else {
            cell = StockLeafCellView()
            cell.identifier = identifier
        }
        cell.toolTip = nil   // 項目のツールチップは廃止＝閲覧は項目の設定画面のみ（ユーザー決定 2026-07-16）
        cell.configure(name: node.name, mark: adapter.markImage(forLeaf: node.id))
        return cell
    }

    // MARK: ドラッグ（並べ替え・フォルダ出し入れ＋相手パネルとの相互コピー。整形セット・サイドバー流用）

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? StockNode else { return nil }
        if node.isFolder {
            return adapter.pasteboardWriter(forFolder: node.id, childIDs: node.children.map(\.id))
        }
        return adapter.pasteboardWriter(forLeaf: node.id, name: node.name)
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        // 自分発＝並べ替え・フォルダ出し入れ
        if (info.draggingSource as? NSOutlineView) === outlineView {
            let dragged = draggedNodes(info)
            guard !dragged.isEmpty else { return [] }
            let draggedIDs = Set(dragged.map(\.id))
            let hasFolder = dragged.contains(where: \.isFolder)
            if item == nil {
                return index >= 0 ? .move : []                 // トップレベルの行間＝葉もフォルダも置ける
            }
            guard let target = item as? StockNode, target.isFolder else { return [] }
            if hasFolder {
                // フォルダはフォルダの中に入れられない＝対象フォルダの直後（トップレベル）へ付け替える
                guard !draggedIDs.contains(target.id),
                      let topIndex = nodes.firstIndex(where: { $0.id == target.id }) else { return [] }
                outlineView.setDropItem(nil, dropChildIndex: topIndex + 1)
                return .move
            }
            return .move                                       // すべて葉 → フォルダへ入れられる
        }
        // 相手パネル発 or デスクトップのファイル発＝コピー（トップレベルの行間 or フォルダの中）
        guard adapter.hasExternalPayload(info) else { return [] }
        if item == nil { return .copy }
        if let target = item as? StockNode, target.isFolder { return .copy }
        return []
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        // 自分内の並べ替え・フォルダ出し入れ
        if (info.draggingSource as? NSOutlineView) === outlineView {
            let dragged = draggedNodes(info)
            guard !dragged.isEmpty else { return false }
            let draggedIDs = Set(dragged.map(\.id))
            if let target = item as? StockNode, target.isFolder {
                return dropIntoFolder(target, at: index, draggedIDs: draggedIDs)
            }
            guard index >= 0 else { return false }
            return dropAtTopLevel(childIndex: index, draggedIDs: draggedIDs)
        }
        // 相手パネル発 or デスクトップのファイル発＝取り込み（複数行対応・即保存）
        let newIDs: [UUID]
        if let target = item as? StockNode, target.isFolder {
            let at = index == NSOutlineViewDropOnItemIndex ? target.children.count : max(0, index)
            newIDs = adapter.insertExternal(info, intoFolder: target.id, at: at)
        } else {
            newIDs = adapter.insertExternal(info, atTopLevel: max(0, index))
        }
        guard !newIDs.isEmpty else { return false }
        reload(select: Set(newIDs))
        return true
    }

    /// ドラッグ中の全ノードを取り出す（複数選択のドラッグに対応）。
    private func draggedNodes(_ info: NSDraggingInfo) -> [StockNode] {
        (info.draggingPasteboard.pasteboardItems ?? []).compactMap { pbItem -> StockNode? in
            guard let string = pbItem.string(forType: adapter.reorderDragType),
                  let id = UUID(uuidString: string) else { return nil }
            return findNode(id: id)
        }
    }

    /// トップレベルの childIndex 位置へ、ドラッグされた項目をまとめて移す。
    private func dropAtTopLevel(childIndex index: Int, draggedIDs: Set<UUID>) -> Bool {
        var anchorID: UUID?
        if index < nodes.count {
            for j in index..<nodes.count where !draggedIDs.contains(nodes[j].id) {
                anchorID = nodes[j].id
                break
            }
        }
        guard adapter.moveToTopLevel(ids: draggedIDs, before: anchorID) else { return false }
        reload(select: draggedIDs)
        return true
    }

    /// フォルダ target の childIndex 位置へ、ドラッグされた葉をまとめて入れる。
    /// （validateDrop の付け替えにより、ここへ来るのは掴んだものが全て葉のときだけ。）
    private func dropIntoFolder(_ target: StockNode, at index: Int, draggedIDs: Set<UUID>) -> Bool {
        var anchorID: UUID?
        if index != NSOutlineViewDropOnItemIndex, index >= 0, index < target.children.count {
            for j in index..<target.children.count where !draggedIDs.contains(target.children[j].id) {
                anchorID = target.children[j].id
                break
            }
        }
        guard adapter.moveIntoFolder(target.id, ids: draggedIDs, before: anchorID) else { return false }
        reload(select: draggedIDs)
        return true
    }

    // MARK: フォルダ名のインライン編集の確定（NSTextFieldDelegate）

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        field.isEditable = false
        (field.superview as? StockFolderCellView)?.isEditingName = false   // 通常の表示色へ戻す
        let row = outlineView.row(for: field)
        guard row >= 0, let node = outlineView.item(atRow: row) as? StockNode, node.isFolder else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != node.name {
            adapter.renameFolder(id: node.id, to: name)   // 通知経由で表示が戻る
        } else {
            field.stringValue = node.name   // 空・変更なしは元へ戻す
        }
    }
}

// MARK: - セル

/// 葉の行セル。整形パネルと同じ紫マーク（●＝`StepKindMark`／◆＝`CheckupItemMark`）＋黒文字。
/// マークは backgroundStyle に追従し、選択行では白に反転する。
private final class StockLeafCellView: NSTableCellView {

    private let markView = NSImageView()

    init() {
        super.init(frame: .zero)
        markView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(markView)
        let field = NSTextField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.font = NSFont.systemFont(ofSize: 12)
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        textField = field
        NSLayoutConstraint.activate([
            markView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            markView.centerYAnchor.constraint(equalTo: centerYAnchor),
            markView.widthAnchor.constraint(equalToConstant: StepKindMark.width),
            field.leadingAnchor.constraint(equalTo: markView.trailingAnchor,
                                           constant: StepKindMark.textGap),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(name: String, mark: NSImage?) {
        textField?.stringValue = name
        markView.image = mark
        applyColors()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let selected = backgroundStyle == .emphasized
        textField?.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        markView.contentTintColor = selected ? .alternateSelectedControlTextColor
                                             : StepKindMark.color
    }
}

/// フォルダ行セル。フォルダアイコン＋semibold の名前（整形セット・サイドバーと同じ流儀）。
/// 名前はダブルクリックでインライン編集する（`isEditable` は編集時だけ true にする）。
private final class StockFolderCellView: NSTableCellView {

    private let iconView = NSImageView()
    /// 名前のインライン編集中は選択ハイライトの白文字をやめ、フィールドエディタ用に
    /// 濃い文字＋明るい背景にする（選択行＝emphasized のまま編集に入ると白文字が
    /// 白い編集背景に沈んで見えなくなるため。ユーザー指摘 2026-07-13）。
    var isEditingName = false { didSet { applyColors() } }

    init() {
        super.init(frame: .zero)
        iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        let field = NSTextField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        field.isEditable = false
        field.isBordered = false
        field.drawsBackground = false
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        textField = field
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            field.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(name: String) {
        textField?.stringValue = name
        applyColors()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        if isEditingName {
            // フィールドエディタが載る＝白背景・濃い文字にして視認性を確保（テーマ追従）
            textField?.drawsBackground = true
            textField?.backgroundColor = .textBackgroundColor
            textField?.textColor = .controlTextColor
            iconView.contentTintColor = .secondaryLabelColor
            return
        }
        textField?.drawsBackground = false
        let selected = backgroundStyle == .emphasized
        textField?.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        iconView.contentTintColor = selected ? .alternateSelectedControlTextColor
                                              : .secondaryLabelColor
    }
}

// MARK: - ストックパネル（タブ2枚の管理。Xojo 版 StockPanel 相当）

@MainActor
final class StockPanelController: NSWindowController {

    static let shared = StockPanelController()

    private static let tabDefaultsKey = "stockPanelTab"

    private let tabControl: NSSegmentedControl
    private let tabs: [StockTab: StockTabController]
    private let addRemoveButton = AddRemoveButton()
    private let moreButton = AddRemoveButton.makeFlatButton(
        symbol: "ellipsis",
        accessibilityDescription: String(localized: "More Actions"))
    private var storeObserver: NSObjectProtocol?

    /// 表示中のタブ（UserDefaults に**名前文字列**で記憶＝セグメントの並び替えで記憶が反転しない。ステップ244 の教訓）
    private var currentTab: StockTab {
        get {
            StockTab(rawValue: UserDefaults.standard.string(forKey: Self.tabDefaultsKey) ?? "") ?? .format
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.tabDefaultsKey) }
    }

    private var currentController: StockTabController { tabs[currentTab]! }

    private init() {
        // パネル共通仕様（細いタイトルバー・Dock収納可・フルスクリーン無効・フローティング等）
        // ＝ UkigamiPanelStyle.swift（ユーザー決定 2026-07-10）。
        // フローティングは検索パネルの下に潜り込まないためにも必要（同じ浮き方で揃える）。
        let panel = UkigamiPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 400),
                                 styleMask: NSPanel.ukigamiPanelStyleMask,
                                 backing: .buffered, defer: false)
        panel.title = String(localized: "Stock")
        panel.applyUkigamiPanelBehavior()
        // 最小高はタブ（セグメント 24pt＋間隔 8pt）ぶん旧 220 から上げる（ステップ268）
        panel.contentMinSize = NSSize(width: 300, height: 250)

        tabControl = NSSegmentedControl(labels: StockTab.allCases.map(\.title),
                                        trackingMode: .selectOne, target: nil, action: nil)
        let format = FormatStockAdapter()
        let check = CheckStockAdapter()
        tabs = [.format: StockTabController(adapter: format),
                .check: StockTabController(adapter: check)]
        super.init(window: panel)
        format.windowProvider = { [weak self] in self?.window }
        check.windowProvider = { [weak self] in self?.window }
        buildUI(in: panel)
        // 位置とサイズの記憶＋初回のみ画面中央（左下隅に出るのを防ぐ。2026-08-08）
        shouldCascadeWindows = false
        window?.applyUkigamiFrameAutosave("UkigamiStockPanel")

        storeObserver = NotificationCenter.default.addObserver(
            forName: StockStore.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadAll() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
        reloadAll()
    }

    func toggleVisibility() {
        if window?.isVisible == true {
            window?.orderOut(nil)
        } else {
            show()
        }
    }

    var isPanelVisible: Bool { window?.isVisible == true }

    /// 保管の着地を見せる＝そのタブを出し、渡された id 群を選択してスクロールする
    /// （整形／チェックパネルの「…」＞「ストックへ保管」から呼ばれる。ステップ270）。
    /// パネルが閉じていれば開く＝**保管したのに何も起きないように見える状態を作らない**
    /// （落ちた先がその場で見えるので、フォルダへ動かしたければ続けてドラッグできる）。
    func reveal(tab: StockTab, select ids: Set<UUID>) {
        guard let controller = tabs[tab] else { return }
        currentTab = tab
        applyTab(tab)
        window?.makeKeyAndOrderFront(nil)
        // ストア変更の didChange は main キューへ非同期に積まれる＝この後で走る reloadAll は
        // 「現在の選択」を保つので、ここで選択しておけば維持される。
        controller.reload(select: ids)
        controller.scrollToSelection()
    }

    private func buildUI(in panel: NSPanel) {
        // コンテンツビューは自前＝タブ外の余白へ相手タブの型がドラッグされて入ってきても自動切替できるように
        let content = StockContentView()
        content.onForeignDragEntered = { [weak self] info in self?.switchTabIfForeign(info) }
        panel.contentView = content

        // ── タブ＝セグメント［整形項目｜チェック項目］（サイドバーの［ライブラリ｜整形セット］と同じ流儀＝
        //    幅いっぱい・等幅。大きさは .regular＝「ここは目立つくらいがちょうどいい」ユーザー確定 2026-08-18。
        //    左右余白は一覧のベゼルと面を揃えて 10pt）
        tabControl.controlSize = .regular
        tabControl.segmentDistribution = .fillEqually
        // 圧縮抵抗を下げる＝幅不足でウインドウを押し広げない（サイドバーのセグメントと同じ手当）
        tabControl.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        tabControl.target = self
        tabControl.action = #selector(tabChanged(_:))
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabControl)

        // ＋（編集シートで新規追加）と −（選択項目を削除）。右に「…」（フォルダを追加）。対象は表示中のタブ。
        addRemoveButton.onAdd = { [weak self] in self?.currentController.addNew() }
        addRemoveButton.onRemove = { [weak self] in self?.currentController.removeSelected() }
        addRemoveButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(addRemoveButton)

        moreButton.target = self
        moreButton.action = #selector(showActionsPopover(_:))
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(moreButton)

        NSLayoutConstraint.activate([
            tabControl.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            tabControl.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            tabControl.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),

            addRemoveButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            addRemoveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),

            // 「…」は＋−の右に寄せる（[＋− …]＝整形パネルのフッタと同じ並び。右端配置に
            // 機能的な意味はなく、操作ボタンをまとめる方が分かりやすい＝ユーザー確定 2026-07-19）
            moreButton.centerYAnchor.constraint(equalTo: addRemoveButton.centerYAnchor),
            moreButton.leadingAnchor.constraint(equalTo: addRemoveButton.trailingAnchor,
                                                constant: 8),
            moreButton.widthAnchor.constraint(equalToConstant: 28),
            moreButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        // 2枚の一覧は同じ位置に重ね、表示中のタブだけ見せる
        for tab in StockTab.allCases {
            let controller = tabs[tab]!
            controller.onSelectionChanged = { [weak self] in self?.updateCanRemove() }
            controller.outlineView.onForeignDragEntered = { [weak self] info in
                self?.switchTabIfForeign(info)
            }
            let scroll = controller.scrollView
            content.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 8),
                scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
                scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
                // 一覧の下端＝＋−ボタンの 8pt 上（ボタンは固有サイズ・下端固定なので top は張らない）
                scroll.bottomAnchor.constraint(equalTo: addRemoveButton.topAnchor, constant: -8),
            ])
        }
        applyTab(currentTab)
        reloadAll()
    }

    // MARK: タブ

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        guard let tab = StockTab.allCases[safe: sender.selectedSegment] else { return }
        currentTab = tab
        applyTab(tab)
    }

    private func applyTab(_ tab: StockTab) {
        tabControl.selectedSegment = StockTab.allCases.firstIndex(of: tab) ?? 0
        for (kind, controller) in tabs {
            controller.scrollView.isHidden = kind != tab
        }
        updateCanRemove()
    }

    /// 相手タブの型がドラッグされて入ってきたらタブを切り替える（ペーストボードの型で一意に決まる）。
    /// 自タブの型・どちらでもない型は何もしない。切り替え後はカーソル下の一覧が次の更新でドロップ先になる。
    private func switchTabIfForeign(_ info: NSDraggingInfo) {
        guard let tab = Self.tab(matching: info.draggingPasteboard), tab != currentTab else { return }
        currentTab = tab
        applyTab(tab)
    }

    /// ペーストボードの中身が属するタブ。整形項目＝整形パネル発の FormatStep JSON／`.fmtitem9`・
    /// 浮紙8 `.textClipping`。チェック項目＝チェックパネル右ペイン発の項目 JSON／`.checup9` 等。
    static func tab(matching pasteboard: NSPasteboard) -> StockTab? {
        let types = pasteboard.types ?? []
        if types.contains(StockStore.stepPasteboardType) || types.contains(StockStore.stepsPasteboardType) {
            return .format
        }
        if types.contains(CheckupPanelController.itemDragType) { return .check }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        if urls.contains(where: { FormatItemFile.isImportableExtension($0.pathExtension) }) { return .format }
        if urls.contains(where: { CheckupStore.importableExtensions.contains($0.pathExtension.lowercased()) }) {
            return .check
        }
        return nil
    }

    // MARK: 表示更新

    private func reloadAll() {
        for controller in tabs.values { controller.reload() }
        updateCanRemove()
    }

    private func updateCanRemove() {
        addRemoveButton.canRemove = currentController.hasSelection
    }

    // MARK: 「…」

    @objc private func showActionsPopover(_ sender: Any?) {
        let controller = StockActionsViewController(
            onAddFolder: { [weak self] in self?.currentController.addFolder() })
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: moreButton.bounds, of: moreButton, preferredEdge: .maxY)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - 「…」のアクションポップオーバー（フォルダを追加）
// ※ 複製は 2026-07-20 に撤去（ユーザー指定。整形セット・サイドバーの複製撤去と同じ整理）。

/// キー equivalent は付けない＝必ず明示クリック（整形セット・サイドバーと同じ流儀）。
@MainActor
private final class StockActionsViewController: NSViewController {

    private let onAddFolder: () -> Void

    init(onAddFolder: @escaping () -> Void) {
        self.onAddFolder = onAddFolder
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let folderButton = NSButton(title: String(localized: "Add Folder"),
                                    target: self, action: #selector(addFolderPressed))
        folderButton.bezelStyle = .rounded

        let stack = NSStackView(views: [folderButton])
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
            folderButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        view = container
    }

    @objc private func addFolderPressed(_ sender: Any?) { onAddFolder() }
}

/// ドラッグ挙動を調整した NSOutlineView。
/// ※かつて ⌘D（複製）の keyDown を持っていたが撤去（パネルの複製ショートカット全廃＝
///   ユーザー確定 2026-07-19。ツールメニュー「クリップボードのテキストをトリム」⌘D が
///   先取りするため元々効いていなかった）。複製機能自体も 2026-07-20 に撤去。
final class StockOutlineView: NSOutlineView {

    /// 自分が受け付けない型のドラッグが入ってきた（＝相手タブの型かもしれない）。パネルがタブを切り替える。
    var onForeignDragEntered: ((NSDraggingInfo) -> Void)?

    /// 外部（Finder）へは .copy（ファイル書き出し）、アプリ内は .move（並べ替え）＋.copy を許可する。
    /// 既定では外部への .copy が拒否され、Finder へ落としてもファイル約束が成立しない（整形/確認パネルと同じ）。
    override func draggingSession(_ session: NSDraggingSession,
                                 sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.move, .copy]
    }

    /// 例＝整形項目タブに `.checup9` を持ち込む（.fileURL で自分に入るが受け付けない）。
    /// validateDrop が拒否した入場を相手タブの型かどうかパネルに判定させる。
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        if operation.isEmpty { onForeignDragEntered?(sender) }
        return operation
    }
}

/// パネルのコンテンツビュー＝一覧の外側（セグメント・余白）へ相手タブの型がドラッグされて入ってきたときの受け皿。
/// 自分は何も受け取らない（常に []）が、入場をパネルへ知らせてタブを切り替える。
private final class StockContentView: NSView {

    var onForeignDragEntered: ((NSDraggingInfo) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([StockStore.stepPasteboardType, StockStore.stepsPasteboardType,
                                 CheckupPanelController.itemDragType, .fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onForeignDragEntered?(sender)
        return []
    }
}
