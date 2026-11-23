//
//  CheckupModel.swift
//  Ukigami
//
//  確認パネルのデータモデルと検出エンジン（Swift版確認パネル仕様.md §2・§3）。
//  Xojo 版の CheckupClass / MatchClass / RegExMBS_Checkup / CheckupCommon に相当。値型で持つ。
//

import Foundation

// MARK: - 検査項目（Xojo 版 CheckupClass 相当）

struct CheckupItem: Codable, Equatable {
    /// 安定ID。検出結果・UI からの参照はこの ID で行う（index/名前参照は禁止＝
    /// ユーザー項目は同名を許すため曖昧。将来のセット管理でも項目の同一性はこれ）。
    /// ステップ111 で追加。旧 Checkup.json（ID 無し）は読み込み時に新規採番する。
    var id: UUID = UUID()
    /// 内部名（既定項目は英語キー。表示は localizedName で変換）
    var name: String
    /// 検出用の正規表現（PCRE2）
    var regex: String
    /// 既定項目か（既定項目は編集・削除不可）
    var isDefault: Bool
    /// チェック ON＝検査対象
    var isEnabled: Bool
    /// 備考（ステップ135 で追加。整形項目 FormatStep.note と同じ位置づけ。
    /// ユーザー項目のみ編集可＝既定項目は空のまま）
    var note: String = ""

    /// 既定項目の内部名 → 表示名（Xojo 版 Checkup.LocalName 相当。原典 §6.3）。
    /// ユーザー項目の名前はそのまま返す。
    static func localizedName(for name: String) -> String {
        switch name {
        case "CJKCompatibilityIdeograph":
            return String(localized: "CJK Compatibility Ideograph")
        case "CJKRadicalAndKangxiRadical":
            return String(localized: "CJK Radical / Kangxi Radical")
        case "CombiningCharacters":
            return String(localized: "Combining Characters")
        case "ControlCharacters":
            return String(localized: "Control Character excluding a line break and tab")
        case "EmojiModifiers":
            return String(localized: "Emoji Modifier")
        case "EmojiVariationSelector":
            return String(localized: "Emoji Variation Selector")
        case "HalfwidthKana":
            return String(localized: "Halfwidth Kana")
        case "CyrillicLetters":
            return String(localized: "Cyrillic Letters")
        case "GreekLetters":
            return String(localized: "Greek Letters")
        case "RomanNumerals":
            return String(localized: "Roman Numerals")
        // 旧「アルファベットそっくり」3項目（2026-11-22 に上の3項目へ置き換え・同梱からは削除）。
        // 既存リストのコピーは内部名のまま残っている＝中身（厳選版の正規表現）どおりの旧名で出すために残す。
        case "LatinLookalikeCyrillic":
            return String(localized: "Cyrillic Letters Resembling Latin")
        case "LatinLookalikeGreek":
            return String(localized: "Greek Letters Resembling Latin")
        case "LatinLookalikeRomanNumerals":
            return String(localized: "Roman Numerals Resembling Latin")
        case "LatinSpaceBetweenFullAndProp":
            return String(localized: "Latin Space between Full and Proportional")
        case "LatinSpaceBetweenFulls":
            return String(localized: "Latin Space between Full-Width Characters")
        case "NoBreakSpace":
            return String(localized: "No-Break Space")
        case "NoFullWidthSpaceAfterExclamationQuestion":
            return String(localized: "No Full-Width Space after ！ or ？")
        case "PUA":
            return String(localized: "Private Use Area (PUA)")
        case "RegionalIndicatorSymbol":
            return String(localized: "Regional Indicator Symbols")
        case "RepeatedJapanesePunctuation":
            return String(localized: "Repeated Ideographic Full Stop / Comma / Katakana Middle Dot")
        case "RepeatedProlongedSoundMark":
            return String(localized: "Repeated Prolonged Sound Mark")
        case "ReplacementCharacter":
            return String(localized: "Replacement Character (U+FFFD)")
        case "SeparatedVoicedSoundMarks":
            return String(localized: "Separated Voiced / Semi-Voiced Sound Mark")
        case "StraightQuotes":
            return String(localized: "Straight Quotation Marks")
        case "SuspectedProlongedSoundMark":
            return String(localized: "Possible Mistyped Prolonged Sound Mark")
        case "UnpairedSmartDoubleQuotes":
            return String(localized: "Unpaired Smart Double Quotation Marks")
        case "VerticalPunctuation":
            return String(localized: "Vertical Punctuation")
        case "ZeroWidthCharacters":
            return String(localized: "Zero Width Character")
        default:
            return name
        }
    }

    var localizedName: String { Self.localizedName(for: name) }

    private enum CodingKeys: String, CodingKey {
        case id, name, regex, isDefault, isEnabled, note
    }

    /// 旧 Checkup.json／.checup（id・note 無し）を読めるよう、id と note は decodeIfPresent
    /// にする（無ければ既定値。encode は合成のまま＝新形式には id・note が入る）。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        regex = try container.decode(String.self, forKey: .regex)
        isDefault = try container.decode(Bool.self, forKey: .isDefault)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    init(name: String, regex: String, isDefault: Bool, isEnabled: Bool, note: String = "") {
        self.name = name
        self.regex = regex
        self.isDefault = isDefault
        self.isEnabled = isEnabled
        self.note = note
    }
}

// MARK: - カタログ・入出力用のフォルダ（v3〜v4 では項目マスターの構造だった）

/// チェック項目のフォルダ（1階層のみ・中身は項目だけ＝フォルダの入れ子はしない）。
/// **v5（ステップ254・2026-08-13）で項目マスターごと廃止**され、現在は
/// 同梱カタログ（DefaultCheckup.xml / CheckupLibrary.checup9）のカテゴリ表現と、
/// 書き出しファイル（.checup9 v2）の構造の読み書きにだけ使う＝**永続データには現れない**。
struct CheckupFolder: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// アウトラインでの開閉状態（永続化する）
    var isExpanded: Bool = true
    var items: [CheckupItem] = []
}

/// カタログ・書き出しファイルのトップレベル項目（項目 or フォルダ）。ストックの `StockTree.Entry`
/// （ステップ268 まで `StockItem`）と同じ流儀。v5 で永続データからは消えた（用途は `CheckupFolder` の
/// コメント参照）。◆の倉庫はストックパネルの「チェック項目」タブ＝`StockTree<CheckupItem>`。
enum CheckupEntry: Codable, Equatable, Identifiable {
    case item(CheckupItem)
    case folder(CheckupFolder)

    var id: UUID {
        switch self {
        case .item(let item): return item.id
        case .folder(let folder): return folder.id
        }
    }

    var asItem: CheckupItem? { if case .item(let item) = self { return item }; return nil }
    var asFolder: CheckupFolder? { if case .folder(let folder) = self { return folder }; return nil }

    private enum CodingKeys: String, CodingKey { case type, item, folder }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "folder":
            self = .folder(try container.decode(CheckupFolder.self, forKey: .folder))
        default:
            self = .item(try container.decode(CheckupItem.self, forKey: .item))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .item(let item):
            try container.encode("item", forKey: .type)
            try container.encode(item, forKey: .item)
        case .folder(let folder):
            try container.encode("folder", forKey: .type)
            try container.encode(folder, forKey: .folder)
        }
    }
}

// MARK: - チェックリスト（v5・ステップ254 でコピーモデル化）

/// チェックリスト＝**チェック項目そのもの（コピー）と ON/OFF・並び順を所有する**
/// （整形セット `FormatSet` と同型。2026-08-13 ユーザー確定＝ステップ253 の設計）。
///
/// ⚠️ **v4 までは「ON にする項目 ID の集合」だけを記憶し、項目の実体は
/// グローバルな項目マスター（CheckupStore.entries）が1つ持っていた**（ステップ120/193）。
/// v5 でマスターごと廃止＝リスト間で項目は共有されない（同じ既定項目も各リストが
/// 独立のコピーを持つ）。これによりステップ193 の「コピー方式は ID 参照モデルと
/// 相性が悪い」という分離根拠が消滅し、1パネル統合が可能になった。
/// 未保存の作業状態はリストごとにドラフトで保持する（`FormatSet.draftSteps` と同式）。
struct CheckupSet: Codable, Equatable, Identifiable {
    /// 安定ID（Checkup.json v4・2026-08-03 追加）。**改名しても切れない参照**が要る所だけが使う
    /// ＝整形項目「特定文字をチェックする」のチェックリスト指定（整形の入れ子参照 UserSet と同じ流儀）。
    /// ストア内部の参照は従来どおり名前（`currentSetName`）のまま＝同名禁止で一意。
    var id = UUID()
    /// リスト名（同名禁止＝名前で一意。currentSetName からの参照も名前）
    var name: String
    /// 保存済みの項目列（コピー。各項目の isEnabled が ON/OFF）
    var savedItems: [CheckupItem] = []
    /// ワーキングコピー（nil＝保存済みと同じ＝変更なし）
    var draftItems: [CheckupItem]?

    /// パネルに見えている状態（＝チェック実行の対象）
    var displayItems: [CheckupItem] { draftItems ?? savedItems }

    var isDirty: Bool { draftItems != nil }

    /// ドラフトを設定する。保存済みと一致したら自動破棄（●印を消す）。
    mutating func setDraft(_ items: [CheckupItem]) {
        draftItems = (items == savedItems) ? nil : items
    }
}

// MARK: - チェックリストのフォルダ（Checkup.json v6・ステップ271）

/// チェックリスト一覧（サイドバー）のフォルダ。**1階層のみ**（フォルダの入れ子はしない）＝
/// 整形セットの `FormatGroup` と同型。フォルダは同名可（リストだけが同名禁止）。
struct CheckupListGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// サイドバーでの開閉状態（永続化する）
    var isExpanded: Bool = true
    var sets: [CheckupSet] = []
}

/// チェックリスト一覧（ポップアップ・サイドバー）の並び＝リスト or フォルダ（`FormattingItem` と同型。
/// 区切り線は整形でも廃止済みなので最初から持たない）。
enum CheckupListItem: Codable, Equatable, Identifiable {
    case set(CheckupSet)
    case group(CheckupListGroup)

    var id: UUID {
        switch self {
        case .set(let set): return set.id
        case .group(let group): return group.id
        }
    }

    var asSet: CheckupSet? { if case .set(let set) = self { return set }; return nil }
    var asGroup: CheckupListGroup? { if case .group(let group) = self { return group }; return nil }

    private enum CodingKeys: String, CodingKey { case type, set, group }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "group":
            self = .group(try container.decode(CheckupListGroup.self, forKey: .group))
        default:
            self = .set(try container.decode(CheckupSet.self, forKey: .set))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .set(let set):
            try container.encode("set", forKey: .type)
            try container.encode(set, forKey: .set)
        case .group(let group):
            try container.encode("group", forKey: .type)
            try container.encode(group, forKey: .group)
        }
    }
}

// MARK: - 検出 1 件（Xojo 版 MatchClass 相当。永続化しない）

struct CheckupMatch {
    /// マッチ範囲（UTF-16 オフセット＝NSTextView にそのまま渡せる）
    let range: NSRange
    /// マッチした文字列（削除・コードポイント表示に使う）
    let matchText: String
    /// 由来項目の内部名
    let itemName: String

    /// コードポイント表示（各スカラーの 16 進をスペース区切り）
    var codepointText: String { Self.codepointText(of: matchText) }

    static func codepointText(of string: String) -> String {
        string.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: " ")
    }

    /// 異体字セレクタを含むか（結果リストの「, VS」表示）。
    /// Xojo 版の範囲（180B–180D / FE00–FE0F / E0100–E01EF）に 180F（FVS4）を加え、
    /// 不可視文字表示（ステップ54）の定義と揃える（仕様 §9 決定 6）。
    var containsVariationSelector: Bool {
        matchText.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x180B...0x180D, 0x180F, 0xFE00...0xFE0F, 0xE0100...0xE01EF:
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - 検出エンジン

enum CheckupEngine {

    /// 正規表現オプション（原典 §2.6 makeRegExMBS 相当）:
    /// Multiline（PCRE2Regex の既定）・最長一致（既定）・LF/CR/CRLF いずれも改行扱い。
    /// 原典にあった大小無視は付けない。CASELESS は Unicode 折り畳みで文字クラスを
    /// 見えない形で広げるため（Μ U+039C が μ U+03BC や µ U+00B5 にもマッチ）、
    /// 特定文字を狙い撃つ確認項目と相性が悪い。必要な項目はパターン側の (?i) で指定する。
    static let regexOptions: PCRE2Regex.Options = [.newlineAnyCRLF]

    /// 走査対象の本文を、**複数項目で使い回せる形**に一度だけ整えたもの。
    /// `Array(text.utf16)` は本文長に比例し、`textView.string`（遅延ブリッジ NSString）では
    /// さらに数倍重い（325KB で 8.7 ms。QUIRKS 参照）。項目ごとに作り直すと
    /// O(本文長 × 項目数) になるため、検出のループの外で1つ作って渡す（ステップ186）。
    struct Subject {
        let nsText: NSString
        let units: [UInt16]

        init(_ text: String) {
            nsText = text as NSString      // ブリッジのコストなし
            units = Array(text.utf16)      // ここが本文長に比例する＝1回だけ
        }

        var isEmpty: Bool { units.isEmpty }
    }

    /// 1 項目分の全マッチ（Xojo 版 RegExMBS_Checkup 相当）。
    /// コンパイル失敗と、パターンが複雑すぎて最後まで走査できないとき（ステップ340）は throw
    /// （呼び出し側でアラート表示して項目をスキップする）。
    /// **複数項目を続けて走らせるときは `Subject` を1つ作って使い回すこと。**
    static func matches(in subject: Subject, item: CheckupItem) throws -> [CheckupMatch] {
        guard !subject.isEmpty, !item.regex.isEmpty else { return [] }
        let regex = try PCRE2Regex(pattern: item.regex, options: regexOptions)
        return try regex.allMatches(in: subject.units).compactMap { match in
            guard match.range.length > 0 else { return nil }   // 空マッチは検出として意味がない
            return CheckupMatch(range: match.range,
                                matchText: subject.nsText.substring(with: match.range),
                                itemName: item.name)
        }
    }

    /// 上の String 版（単発の呼び出し用）。ループで使わないこと。
    static func matches(in text: String, item: CheckupItem) throws -> [CheckupMatch] {
        try matches(in: Subject(text), item: item)
    }

    /// ON の項目のどれかにマッチするか（Xojo 版 CheckupCommon 相当）。
    /// 整形の CheckupWarningChar ステップ（と将来のオープン時警告）が使う。
    /// コンパイルできない項目は判定から外す（警告用途なのでエラーは出さない）。
    static func hasAnyMatch(in text: String, items: [CheckupItem]) -> Bool {
        guard !text.isEmpty else { return false }
        let subject = Subject(text)   // 項目ごとに作り直さない（上記の理由）
        for item in items where item.isEnabled && !item.regex.isEmpty {
            guard let regex = try? PCRE2Regex(pattern: item.regex, options: regexOptions) else {
                continue
            }
            // 空マッチは数えない＝`matches` が空マッチを除くのと揃える（ステップ338。以前は `^` や `x*` を
            // 含む自作項目で「検出」になり、開くときの警告・整形の判定が中身の無いパネルを開いていた）
            // パターンが複雑すぎて最後まで調べられなかった＝「なし」とは言えない→「検出」扱い（ステップ340）。
            // 呼び手はチェックパネルを開いて検出まで走らせる＝そこでエラーが見える（「なし」と黙るより安全）。
            // ⚠️ `try?` は使わない＝Swift 5 では Optional が平らになり「該当なし」と「エラー」を区別できない。
            do {
                if try regex.firstNonEmptyMatch(in: subject.units) != nil { return true }
            } catch {
                return true
            }
        }
        return false
    }
}
