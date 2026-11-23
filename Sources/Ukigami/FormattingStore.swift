//
//  FormattingStore.swift
//  Ukigami
//
//  整形セットの永続化（Swift版整形パネル仕様.md §4・§7）。
//  - 保存先: ~/Library/Application Support/monokano/Ukigami9/FormattingSets.json
//  - 初回起動時は常に同梱の DefaultFormatting.json（既定＝グループ「浮紙９サンプル」に 4 セット）を
//    展開する。**既定の同梱形式は本ストア自身の JSON**（2026-08-08 ユーザー確定・旧 Xojo 版
//    DefaultFormatting.xml は廃止）＝ユーザーの実データ FormattingSets.json をそのまま同梱でき、
//    UserSet 参照（セット ID）もロスなく保てる。Xojo 版 XML のパーサは設定移行で使うので残す。
//    Xojo 版（monokano/Ukigami8/）の自動取り込みは廃止＝設定移行ウィンドウ
//    （LegacyImport / MigrationWindowController）でユーザーが選んだ項目だけを取り込む
//    （2026-07-12 ユーザー確定）。
//  - セット単体の書き出し（JSON）と読み込み（JSON / Xojo 版 XML）。
//

import Foundation

@MainActor
final class FormattingStore {

    static let shared = FormattingStore()
    static let didChangeNotification = Notification.Name("FormattingStoreDidChange")

    private(set) var items: [FormattingItem] = []

    /// 初期化（load/移行）が終わるまで didChange 通知を出さない。
    /// 通知の受け手（パネル）が `FormattingStore.shared` を参照するため、初期化中に発火すると
    /// 初期化中の `static let shared` へ再入してクラッシュする（実機で確認 2026-07-05）。
    private var isLoaded = false

    private init() {
        load()
        isLoaded = true
    }

    // MARK: - 参照

    /// 全セット（グループ内も含めた出現順のフラット列）。
    var sets: [FormatSet] {
        items.flatMap { item -> [FormatSet] in
            switch item {
            case .set(let set): return [set]
            case .group(let group): return group.sets
            case .separator: return []
            }
        }
    }

    func set(withID id: UUID) -> FormatSet? {
        sets.first { $0.id == id }
    }

    func setName(forID id: UUID) -> String? {
        set(withID: id)?.name
    }

    // MARK: - セット名の一意性（同名セットの存在を完全に防止＝Xojo 版踏襲・2026-07-12）

    /// 指定の名前が既存のセットで使われているか（グループをまたいで全セット横断）。
    /// `excludingID` は名称変更時に自分自身を除外する用。
    func isSetNameTaken(_ name: String, excludingID: UUID? = nil) -> Bool {
        sets.contains { $0.name == name && $0.id != excludingID }
    }

    /// base から一意なセット名を作る（"X" が使用済みなら "X 2" "X 3" …）。
    /// `reserved` は同時に追加する他セットの名前（ファイル読み込みのバッチ内衝突用）。
    func uniqueSetName(from base: String, reserved: Set<String> = []) -> String {
        func taken(_ name: String) -> Bool { isSetNameTaken(name) || reserved.contains(name) }
        guard taken(base) else { return base }
        var number = 2
        while taken("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    /// セットの位置（トップレベル＝subIndex nil／グループ内＝グループの itemIndex＋グループ内位置）。
    private func locate(setID: UUID) -> (itemIndex: Int, subIndex: Int?)? {
        for (itemIndex, item) in items.enumerated() {
            switch item {
            case .set(let set) where set.id == setID:
                return (itemIndex, nil)
            case .group(let group):
                if let subIndex = group.sets.firstIndex(where: { $0.id == setID }) {
                    return (itemIndex, subIndex)
                }
            default:
                break
            }
        }
        return nil
    }

    // MARK: - 変更（すべて保存＋通知まで行う）

    /// セットの内容を書き戻す（ドラフト更新・名称変更など）。グループ内のセットにも効く。
    func update(_ set: FormatSet) {
        guard let location = locate(setID: set.id) else { return }
        if let subIndex = location.subIndex, var group = items[location.itemIndex].asGroup {
            group.sets[subIndex] = set
            items[location.itemIndex] = .group(group)
        } else {
            items[location.itemIndex] = .set(set)
        }
        persist()
    }

    /// ドラフトを保存済み定義に反映する（「保存」）。
    func commitDraft(setID: UUID) {
        guard var set = set(withID: setID), let draft = set.draftSteps else { return }
        set.savedSteps = draft
        set.draftSteps = nil
        update(set)
    }

    /// ドラフトを破棄する（「元に戻す」）。
    func discardDraft(setID: UUID) {
        guard var set = set(withID: setID), set.draftSteps != nil else { return }
        set.draftSteps = nil
        update(set)
    }

    /// 新しいセットを追加して ID を返す。`afterID` があればその直後（グループ内のセットの直後なら
    /// 同じグループ内）、なければ末尾。
    @discardableResult
    func addSet(named name: String, steps: [FormatStep] = [], afterID: UUID? = nil) -> UUID {
        let newSet = FormatSet(name: name, savedSteps: steps)
        if let afterID, let location = locate(setID: afterID) {
            if let subIndex = location.subIndex, var group = items[location.itemIndex].asGroup {
                group.sets.insert(newSet, at: subIndex + 1)
                items[location.itemIndex] = .group(group)
            } else {
                items.insert(.set(newSet), at: location.itemIndex + 1)
            }
        } else if let afterID, let index = items.firstIndex(where: { $0.id == afterID }) {
            items.insert(.set(newSet), at: index + 1)   // グループ ID 直後（トップレベル）
        } else {
            items.append(.set(newSet))
        }
        persist()
        return newSet.id
    }

    func renameSet(id: UUID, to name: String) {
        guard var set = set(withID: id) else { return }
        set.name = name
        update(set)
    }

    func deleteSet(id: UUID) {
        guard let location = locate(setID: id) else { return }
        if let subIndex = location.subIndex, var group = items[location.itemIndex].asGroup {
            group.sets.remove(at: subIndex)
            items[location.itemIndex] = .group(group)
        } else {
            items.remove(at: location.itemIndex)
        }
        persist()
    }

    /// セット一覧（サイドバー）の並び・削除・グループ編成をまとめて確定する。
    func replaceItems(_ newItems: [FormattingItem]) {
        items = newItems
        persist()
    }

    // MARK: - グループ

    /// 新しい空グループを追加して ID を返す。`afterItemID` があればそのトップレベル項目の直後。
    @discardableResult
    func addGroup(named name: String, afterItemID: UUID? = nil) -> UUID {
        let group = FormatGroup(name: name)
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

    /// グループを中のセットごと削除する（呼び出し側で確認済みの前提）。
    func deleteGroup(id: UUID) {
        items.removeAll { $0.asGroup?.id == id }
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

    // MARK: - 書き出し / 読み込み

    /// v2（2026-07-20）＝`groups` 追加でフォルダ構造を記録する。v1 はフラット（sets のみ）。
    /// v1 ファイルは `groups` 無しでそのまま読める。旧バージョンのアプリが v2 ファイルを
    /// 読んでも未知キーは無視される＝フラットに読み込まれる（壊れない）。
    private struct ExportFile: Codable {
        var version = 2
        var sets: [FormatSet]
        /// 書き出し時に選択されていたフォルダ（中のセットは `sets` の ID で参照）
        var groups: [ExportGroup]?
    }

    private struct ExportGroup: Codable {
        var name: String
        var setIDs: [UUID]
    }

    /// 書き出し用のフォルダ指定（サイドバーが選択から組み立てて渡す）。
    struct ExportFolder {
        var name: String
        var setIDs: [UUID]
    }

    /// セットを JSON に書き出す（複数可）。入れ子参照している先のセットも同梱する
    /// （届いた側で欠けないように）。`folders` を渡すとフォルダ構造も記録される（v2）。
    func exportData(setIDs: [UUID], folders: [ExportFolder] = []) throws -> Data {
        var included: [FormatSet] = []
        var visited = Set<UUID>()
        func collect(_ id: UUID) {
            guard !visited.contains(id), var target = set(withID: id) else { return }
            visited.insert(id)
            target.draftSteps = nil   // 書き出すのは保存済み定義だけ
            included.append(target)
            for step in target.savedSteps {
                if case .userSet(let ref) = step.kind { collect(ref) }
            }
        }
        for id in setIDs { collect(id) }
        for folder in folders {
            for id in folder.setIDs { collect(id) }
        }
        let groups = folders.isEmpty
            ? nil
            : folders.map { ExportGroup(name: $0.name, setIDs: $0.setIDs) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(ExportFile(sets: included, groups: groups))
    }

    func exportData(setID: UUID) throws -> Data {
        try exportData(setIDs: [setID])
    }

    /// JSON（本アプリの書き出し）または Xojo 版 XML からセットを読み込む。戻り値は追加数。
    /// v2 ファイルはフォルダ構造も復元する（記録されたフォルダを作って中にセットを入れる）。
    @discardableResult
    func importSets(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        var imported: [FormatSet]
        var importedGroups: [(name: String, setIDs: [UUID])] = []   // 振り直し後の ID
        if let file = try? JSONDecoder().decode(ExportFile.self, from: data) {
            // UUID を振り直す（同じファイルの再読み込みでも衝突しない）。入れ子参照も追従させる。
            var idMap: [UUID: UUID] = [:]
            for set in file.sets { idMap[set.id] = UUID() }
            imported = file.sets.map { set in
                var copy = set
                copy.id = idMap[set.id]!
                copy.draftSteps = nil
                copy.savedSteps = set.savedSteps.map { step in
                    var step = step
                    if case .userSet(let ref) = step.kind, let mapped = idMap[ref] {
                        step.kind = .userSet(mapped)
                    }
                    return step
                }
                return copy
            }
            // フォルダ構造（v2）。ID はファイル内のセットに解決できたものだけ拾う
            importedGroups = (file.groups ?? []).map { group in
                (group.name, group.setIDs.compactMap { idMap[$0] })
            }
        } else {
            // Xojo 版 XML＝旧 PCRE の正規表現なので、PCRE2 のハイフン手当てを通す
            imported = Self.parseXojoFormattingXML(data: data).compactMap { $0.asSet }
                .map { set in
                    var set = set
                    set.savedSteps = LegacyRegexRepair.repairing(set.savedSteps).steps
                    return set
                }
        }
        guard !imported.isEmpty else {
            throw CocoaError(.fileReadCorruptFile,
                             userInfo: [NSLocalizedDescriptionKey:
                                            String(localized: "No formatting sets found in the file.")])
        }
        // 同名セットを作らない大原則: 衝突したら連番を付けて取り込む（reserved＝バッチ内衝突も防ぐ）
        var reserved = Set<String>()
        imported = imported.map { set in
            var set = set
            set.name = uniqueSetName(from: set.name, reserved: reserved)
            reserved.insert(set.name)
            return set
        }
        // フォルダに属さないセットはルートへ、属するセットは記録どおりフォルダを作って収める
        // （フォルダ名は連番なし＝グループは同名可の従来仕様のまま）
        let groupedIDs = Set(importedGroups.flatMap(\.setIDs))
        var newItems: [FormattingItem] = imported
            .filter { !groupedIDs.contains($0.id) }
            .map { .set($0) }
        let setsByID = Dictionary(uniqueKeysWithValues: imported.map { ($0.id, $0) })
        for group in importedGroups {
            let members = group.setIDs.compactMap { setsByID[$0] }
            newItems.append(.group(FormatGroup(name: group.name, sets: members)))
        }
        items.append(contentsOf: newItems)
        persist()
        return imported.count
    }

    // MARK: - 永続化

    /// version 2 = グループ導入（2026-07-11）。v1（区切り線あり）は読み込み時にグループへ変換。
    private struct StoreFile: Codable {
        var version = 2
        var items: [FormattingItem]
    }

    /// `~/Library/Application Support/monokano/`（Xojo 版と同じ傘下）。
    private static var monokanoDirectoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("monokano", isDirectory: true)
    }

    /// 浮紙（Swift 版＝v9）のデータフォルダ＝`monokano/Ukigami9/`。
    /// バンドル ID（com.tama-san.Ukigami）ではなく、Xojo 版の `Ukigami8` に揃えた命名にする
    /// （monokano 傘下でバージョン番号が 8→9 と並ぶ。ユーザー確定 2026-07-05）。
    private static var appSupportDirectoryURL: URL {
        monokanoDirectoryURL.appendingPathComponent("Ukigami9", isDirectory: true)
    }

    private static var storeFileURL: URL {
        appSupportDirectoryURL.appendingPathComponent("FormattingSets.json")
    }

    private func persist(notify: Bool = true) {
        do {
            try FileManager.default.createDirectory(at: Self.appSupportDirectoryURL,
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(StoreFile(items: items)).write(to: Self.storeFileURL, options: .atomic)
        } catch {
            NSLog("FormattingStore: failed to save FormattingSets.json: \(error)")
        }
        if notify && isLoaded {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.storeFileURL),
           let decoded = try? JSONDecoder().decode(StoreFile.self, from: data) {
            items = Self.convertingSeparatorsToGroups(decoded.items)
            if decoded.version < 2 { persist(notify: false) }   // v1→v2 は変換結果を書き戻す
            return
        }
        // ここへ来るのは「ファイルが無い（初回）」か「あるのに読めない」。後者は既定で上書きする前に
        // 退避する（黙って消さない。ステップ333）。ステップが1つでも読めなければ全体が読めない
        // （FormatStep は知らない種別で throw する）ため、以前は全セットが何も残さず消えていた。
        // 既定に戻したことはアラートで知らせる（ステップ334。表示は読み込みが終わってから）。
        StoreFileBackup.backUpAndNotify(.formattingSets, fileAt: Self.storeFileURL)
        // 初回＝常に同梱既定を展開する（前バージョンの自動取り込みはしない）
        installDefaultSets()
        persist()
    }

    /// 区切り線をグループへ変換する（区切り線廃止＝2026-07-11 ユーザー確定）。
    /// 区切り線で区切られていた各ブロック（2 ブロック目以降）を「グループ N」にする。
    /// 先頭ブロック（最初の区切り線より前）はトップレベルのまま。空グループは作らない。
    static func convertingSeparatorsToGroups(_ source: [FormattingItem]) -> [FormattingItem] {
        let hasSeparator = source.contains { if case .separator = $0 { return true }; return false }
        guard hasSeparator else { return source }
        var result: [FormattingItem] = []
        var currentGroup: FormatGroup?
        var groupCount = 0

        func closeCurrentGroup() {
            if let group = currentGroup, !group.sets.isEmpty {
                result.append(.group(group))
            } else if currentGroup != nil {
                groupCount -= 1   // 空グループは捨てて番号を戻す
            }
            currentGroup = nil
        }

        for item in source {
            switch item {
            case .separator:
                closeCurrentGroup()
                groupCount += 1
                currentGroup = FormatGroup(name: String(localized: "Folder \(groupCount)"))
            case .set(let set):
                if currentGroup != nil {
                    currentGroup?.sets.append(set)
                } else {
                    result.append(.set(set))
                }
            case .group(let group):
                closeCurrentGroup()
                result.append(.group(group))
            }
        }
        closeCurrentGroup()
        return result
    }

    // MARK: - 初回展開と前バージョン取り込み

    /// 同梱既定（DefaultFormatting.json＝本ストアと同じ JSON 形式）を展開する。
    /// セット ID をそのまま採用する＝既定セット間の UserSet 参照を壊さないため。
    private func installDefaultSets() {
        guard let url = Bundle.main.url(forResource: "DefaultFormatting", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(StoreFile.self, from: data) else {
            NSLog("FormattingStore: failed to load bundled DefaultFormatting.json")
            return
        }
        items = Self.convertingSeparatorsToGroups(decoded.items)
    }

    // 旧 legacyXojoFolderURL / hasLegacyXojoData / importLegacyXojoSets（monokano/Ukigami8 の
    // 一点固定・ユーザー確定 2026-07-05）は LegacyImport へ移設した（取り込み経路の一本化）。

    /// 設定移行ウィンドウからの取り込み（追記）。名前が一致する既存のトップレベルグループが
    /// あればその末尾へ、無ければ同名グループを新設して一覧の末尾に追加する。
    func appendSets(_ newSets: [FormatSet], toGroupNamed name: String) {
        guard !newSets.isEmpty else { return }
        if let index = items.firstIndex(where: { $0.asGroup?.name == name }),
           var group = items[index].asGroup {
            group.sets.append(contentsOf: newSets)
            items[index] = .group(group)
        } else {
            items.append(.group(FormatGroup(name: name, sets: newSets)))
        }
        persist()
    }

    // MARK: - Xojo 版 Formatting.xml のパース

    /// Xojo 版スキーマ（<Formatting><Set><Row …/></Set></Formatting>）を FormattingItem 列にする。
    /// ダミー区切りセット（name="-"・行なし）は正式な区切りに変換。
    /// UserSet 行の参照（note=旧 ID）は同じファイル内、なければ `resolvingAgainst` の
    /// legacyID と突き合わせて解決する。解決できなければ「削除済み参照」として残す。
    /// internal なのは単体検証（scratchpad ハーネス）から呼ぶため。
    static func parseXojoFormattingXML(data: Data,
                                       resolvingAgainst existing: [FormatSet] = [])
        -> [FormattingItem] {

        guard let document = try? XMLDocument(data: data),
              let root = document.rootElement(), root.name == "Formatting" else { return [] }

        struct PendingReference { var setID: UUID; var stepIndex: Int; var legacyRef: String }
        var result: [FormattingItem] = []
        var legacyIDMap: [String: UUID] = [:]
        for set in existing {
            if let legacy = set.legacyID { legacyIDMap[legacy] = set.id }
        }
        var pending: [PendingReference] = []

        for setElement in root.elements(forName: "Set") {
            let name = setElement.attribute(forName: "name")?.stringValue ?? ""
            let legacyID = setElement.attribute(forName: "id")?.stringValue ?? ""
            let rowElements = setElement.elements(forName: "Row")

            if name == "-" && rowElements.isEmpty {
                result.append(.separator(UUID()))
                continue
            }

            var newSet = FormatSet(legacyID: legacyID.isEmpty ? nil : legacyID, name: name)
            for row in rowElements {
                func attribute(_ name: String) -> String {
                    row.attribute(forName: name)?.stringValue ?? ""
                }
                let kindString = attribute("kind")
                var kind: StepKind
                if kindString == "UserSet" {
                    kind = .userSet(UUID())   // 仮。あとで note の旧 ID から解決する
                } else if let parsed = StepKind(xojoKindString: kindString) {
                    kind = parsed
                } else {
                    continue   // 空行・未知の kind は持ち込まない
                }
                let note = decodeXojoControlChars(attribute("note"))
                let step = FormatStep(kind: kind,
                                      name: decodeXojoControlChars(attribute("name")),
                                      find: decodeXojoControlChars(attribute("find")),
                                      replace: decodeXojoControlChars(attribute("replace")),
                                      ignoresCase: attribute("caseless") == "1",
                                      // UserSet は note を参照 ID に流用していたので備考にしない
                                      note: kindString == "UserSet" ? "" : note,
                                      isEnabled: attribute("use") != "0")
                if kindString == "UserSet" {
                    pending.append(PendingReference(setID: newSet.id,
                                                    stepIndex: newSet.savedSteps.count,
                                                    legacyRef: note))
                }
                newSet.savedSteps.append(step)
            }
            if !legacyID.isEmpty { legacyIDMap[legacyID] = newSet.id }
            result.append(.set(newSet))
        }

        // UserSet 参照の解決（解決できないものは仮 UUID のまま＝「整形セット削除」表示になる）
        for reference in pending {
            guard let resolved = legacyIDMap[reference.legacyRef],
                  let itemIndex = result.firstIndex(where: { $0.id == reference.setID }),
                  var set = result[itemIndex].asSet else { continue }
            set.savedSteps[reference.stepIndex].kind = .userSet(resolved)
            result[itemIndex] = .set(set)
        }
        return result
    }

    /// Xojo 版の制御文字エンコード `<#☓{16進コードポイント}>` を元の文字に戻す。
    /// internal なのは単体検証（scratchpad ハーネス）から呼ぶため。
    static func decodeXojoControlChars(_ string: String) -> String {
        guard string.contains("<#☓") else { return string }
        var result = ""
        var rest = Substring(string)
        while let start = rest.range(of: "<#☓") {
            result += rest[..<start.lowerBound]
            let afterMarker = rest[start.upperBound...]
            if let end = afterMarker.firstIndex(of: ">"),
               let code = UInt32(afterMarker[..<end], radix: 16),
               let scalar = Unicode.Scalar(code) {
                result.unicodeScalars.append(scalar)
                rest = afterMarker[afterMarker.index(after: end)...]
            } else {
                result += "<#☓"
                rest = afterMarker
            }
        }
        result += rest
        return result
    }
}
