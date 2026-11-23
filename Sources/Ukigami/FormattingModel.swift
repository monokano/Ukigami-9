//
//  FormattingModel.swift
//  Ukigami
//
//  整形パネルのデータモデル（Swift版整形パネル仕様.md §3）。
//  Xojo 版の SetClass / RowClass に相当。値型で持つ（クラス参照の複製漏れ事故を防ぐ）。
//  kind の文字列表現は Xojo 版の内部キーをそのまま使う＝旧 Formatting.xml と往復できる。
//

import Foundation

// MARK: - ステップ種別

/// 検索置換系ステップのエンジン
enum FindEngine: String, Codable, Equatable {
    /// 単純検索置換（正規表現なし）
    case plain = "non-RegEx"
    /// 同梱 PCRE2 による正規表現置換。
    /// raw value は Xojo 版の内部キーなので **"RegEx: PCRE" のまま固定**（旧 Formatting.xml・
    /// DefaultFormatting.json / DefaultStock.json の識別子。変えると既存データが読めなくなる）。
    /// UI の表示名は "RegEx: PCRE2"＝`localizedKindName` を参照。
    case pcre = "RegEx: PCRE"
    /// 外部 perl -pe にパイプする 1 行スクリプト（find がスクリプト本体）
    case perl = "RegEx: Perl"
}

/// 組み込み変換（パラメータを持たないもの）。raw value は Xojo 版の kind キー。
enum BuiltinKind: String, Codable, Equatable, CaseIterable {
    case composeNFC = "Compose: CombiningCharacterSequence"
    case checkupWarningChar = "CheckupWarningChar"
    case bolDeleteWhitespaces = "BOL: DelWhite"
    case bolReplaceWhiteWithFullOne = "BOL: RepWhiteWithFullOne"
    case eolDeleteWhitespaces = "EOL: DelWhite"
    case katakanaAllFull = "Katakana: RepAllWithFull"
    case kanaFixDakutenHandakuten = "Kana: FixDakutenHandakuten"
    case bracketAllFull = "Bracket: RepAllWithFull"
    case bracketAllProp = "Bracket: RepAllWithProp"
    case bracketDelWhiteAround = "Bracket: DelWhiteFrontAndBack"
    case alphabetAllProp = "Alphabet: RepAllWithProp"
    case alphabetAllFull = "Alphabet: RepAllWithFull"
    case digitAllProp = "Digit: RepAllWithProp"
    case digitAllFull = "Digit: RepAllWithFull"
    case digitOnlyOneFull = "Digit: RepOnlyOneWithFull"
    case digitOnlyTwoProp = "Digit: RepOnlyTwoWithProp"
    case digitFixCircled = "Digit: FixCircledDigits"
    case waoukanDelSpace = "BetweenFullAndProp: DelSpace"
    case pageBreakToEmptyLine = "Breaks: PageBreakToEmptyLine"
    case softLineBreakToLineBreak = "Breaks: SoftLineBreakToLineBreak"
    /// 浮紙独自（Xojo 版に対応する kind は無い＝Xojo 版で開くとこの行は落ちる）。
    case allBreaksToLineBreak = "Breaks: AllToLineBreak"
    case mergeDuplicateRows = "MergeDuplicateRows"
    case resolveCJKRadical = "ResolveCJKRadicalAndKangxiRadical"
    case compatToSVS = "CJKCompatibilityIdeographToSVSIdeograph"
    case svsToCompat = "SVSIdeographToCJKCompatibilityIdeograph"
    case compatToAdobeIVS = "CJKCompatibilityIdeographToAdobeIVS"
    case adobeIVSToCompat = "AdobeIVSToCJKCompatibilityIdeograph"
    case resolveVerticalPunctuation = "ResolveVerticalPunctuation"
}

/// ステップの種別。
/// Xojo 版の「Alphabet: Rep1..6CharWithFull」6 種は 1 種別＋数値パラメータに統合。
enum StepKind: Equatable {
    case findReplace(FindEngine)
    case builtin(BuiltinKind)
    /// アルファベット N 文字まで全角（1...6）
    case alphabetFullUpTo(Int)
    /// 別の整形セットを入れ子実行（実行対象は参照先の「保存済み」定義）
    case userSet(UUID)

    /// Xojo 版の kind キー（"UserSet" 以外は旧 XML と同一表記）
    var xojoKindString: String {
        switch self {
        case .findReplace(let engine): return engine.rawValue
        case .builtin(let kind): return kind.rawValue
        case .alphabetFullUpTo(let n): return "Alphabet: Rep\(n)CharWithFull"
        case .userSet: return "UserSet"
        }
    }

    /// Xojo 版の kind キーから復元（UserSet は参照解決が別途要るので対象外）。
    /// 未知のキー・空文字は nil（＝行ごとスキップ）。
    init?(xojoKindString kind: String) {
        if let engine = FindEngine(rawValue: kind) {
            self = .findReplace(engine)
            return
        }
        if let builtin = BuiltinKind(rawValue: kind) {
            self = .builtin(builtin)
            return
        }
        for n in 1...6 where kind == "Alphabet: Rep\(n)CharWithFull" {
            self = .alphabetFullUpTo(n)
            return
        }
        return nil
    }
}

// MARK: - ステップ（Xojo 版 RowClass 相当）

struct FormatStep: Equatable {
    var kind: StepKind
    /// ユーザーが付けた表示名。空なら kind の既定表示名を使う
    var name: String = ""
    /// 検索文字列（findReplace のみ。perl はスクリプト本体）
    var find: String = ""
    /// 置換文字列（findReplace の plain / pcre のみ）
    var replace: String = ""
    /// 大文字小文字を無視（findReplace のみ）
    var ignoresCase: Bool = false
    /// 備考
    var note: String = ""
    /// チェック ON＝実行対象
    var isEnabled: Bool = true

    /// 組み込み `.checkupWarningChar` が使うチェックリストの指定（2026-08-03）。
    /// **nil＝選択中のチェックリスト**（従来の挙動＝指定しなければ今まで通り）。
    var checkupListID: UUID?
    /// 上を指定したときのリスト名。ID が解決できないときの**名前での照合**と、
    /// 見つからないときの表示（「〈名前〉：削除済み」）に使う。ID が生きている間は
    /// 表示に使わない＝改名は解決済みリストの現在名で出る。
    var checkupListName: String = ""

    /// 一覧に出す表示名（name 優先）。UserSet の参照先名は Store 側で解決して渡す。
    func displayName(userSetName: String? = nil) -> String {
        if !name.isEmpty { return name }
        if case .userSet = kind {
            return userSetName ?? String(localized: "User set deleted")
        }
        return Self.localizedKindName(kind)
    }

    /// kind の既定表示名（Xojo 版 getLocalizedNameFromKind 相当。Localizable.xcstrings で ja 訳）
    static func localizedKindName(_ kind: StepKind) -> String {
        switch kind {
        case .findReplace(.plain): return String(localized: "Find & Replace")
        case .findReplace(.pcre): return String(localized: "RegEx: PCRE2")
        case .findReplace(.perl): return String(localized: "RegEx: Perl")
        case .alphabetFullUpTo(let n):
            return String(localized: "Alphabet: Replace Up to \(n) Chars with Full")
        case .userSet: return String(localized: "User Set")
        case .builtin(let builtin):
            switch builtin {
            case .composeNFC:
                return String(localized: "Compose a Combining Character Sequence")
            case .checkupWarningChar:
                return String(localized: "Checkup Warning Characters")
            case .bolDeleteWhitespaces:
                return String(localized: "BOL: Delete Whitespaces")
            case .bolReplaceWhiteWithFullOne:
                return String(localized: "BOL: Replace Whitespaces with Full One")
            case .eolDeleteWhitespaces:
                return String(localized: "EOL: Delete Whitespaces")
            case .katakanaAllFull:
                return String(localized: "Kana: Replace Halfwidth Kana with Full")
            case .kanaFixDakutenHandakuten:
                return String(localized: "Kana: Fix Dakuten and Handakuten")
            case .bracketAllFull:
                return String(localized: "Bracket: Replace All with Full")
            case .bracketAllProp:
                return String(localized: "Bracket: Replace All with Proportional")
            case .bracketDelWhiteAround:
                return String(localized: "Bracket: Delete Whitespaces around the Full Bracket")
            case .alphabetAllProp:
                return String(localized: "Alphabet: Replace All with Proportional")
            case .alphabetAllFull:
                return String(localized: "Alphabet: Replace All with Full")
            case .digitAllProp:
                return String(localized: "Digit: Replace All with Proportional")
            case .digitAllFull:
                return String(localized: "Digit: Replace All with Full")
            case .digitOnlyOneFull:
                return String(localized: "Digit: Replace Only 1 Digit with Full")
            case .digitOnlyTwoProp:
                return String(localized: "Digit: Replace Only 2 Digits with Proportional")
            case .digitFixCircled:
                return String(localized: "Digit: Fix Circled Digits")
            case .waoukanDelSpace:
                return String(localized: "Between Full and Proportional: Delete Spaces")
            case .pageBreakToEmptyLine:
                return String(localized: "Breaks: Replace Page Breaks with Empty Lines")
            case .softLineBreakToLineBreak:
                return String(localized: "Breaks: Replace Soft Line Breaks with LF")
            case .allBreaksToLineBreak:
                return String(localized: "Breaks: Replace All with LF")
            case .mergeDuplicateRows:
                return String(localized: "Merge Duplicate Rows")
            case .resolveCJKRadical:
                return String(localized: "Ideograph: Resolve CJK Radical and Kangxi Radical")
            case .compatToSVS:
                return String(localized: "Ideograph: CJK Compatibility Ideograph → SVS Ideograph")
            case .svsToCompat:
                return String(localized: "Ideograph: SVS Ideograph → CJK Compatibility Ideograph")
            case .compatToAdobeIVS:
                return String(localized: "Ideograph: CJK Compatibility Ideograph → Adobe IVS")
            case .adobeIVSToCompat:
                return String(localized: "Ideograph: Adobe IVS → CJK Compatibility Ideograph")
            case .resolveVerticalPunctuation:
                return String(localized: "Punctuation: Resolve Vertical Punctuation")
            }
        }
    }
}

// MARK: FormatStep の Codable（kind は Xojo 互換の文字列＋パラメータで持つ）

extension FormatStep: Codable {

    private enum CodingKeys: String, CodingKey {
        case kind, ref, name, find, replace, ignoresCase, note, isEnabled
        case checkupListID, checkupListName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kindString = try container.decode(String.self, forKey: .kind)
        if kindString == "UserSet" {
            let ref = try container.decode(UUID.self, forKey: .ref)
            kind = .userSet(ref)
        } else if let parsed = StepKind(xojoKindString: kindString) {
            kind = parsed
        } else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container,
                                                   debugDescription: "unknown kind: \(kindString)")
        }
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        find = try container.decodeIfPresent(String.self, forKey: .find) ?? ""
        replace = try container.decodeIfPresent(String.self, forKey: .replace) ?? ""
        ignoresCase = try container.decodeIfPresent(Bool.self, forKey: .ignoresCase) ?? false
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        checkupListID = try container.decodeIfPresent(UUID.self, forKey: .checkupListID)
        checkupListName = try container.decodeIfPresent(String.self, forKey: .checkupListName) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.xojoKindString, forKey: .kind)
        if case .userSet(let ref) = kind {
            try container.encode(ref, forKey: .ref)
        }
        if !name.isEmpty { try container.encode(name, forKey: .name) }
        if !find.isEmpty { try container.encode(find, forKey: .find) }
        if !replace.isEmpty { try container.encode(replace, forKey: .replace) }
        if ignoresCase { try container.encode(true, forKey: .ignoresCase) }
        if !note.isEmpty { try container.encode(note, forKey: .note) }
        try container.encode(isEnabled, forKey: .isEnabled)
        if let checkupListID { try container.encode(checkupListID, forKey: .checkupListID) }
        if !checkupListName.isEmpty {
            try container.encode(checkupListName, forKey: .checkupListName)
        }
    }
}

// MARK: - 整形セット（Xojo 版 SetClass 相当＋ワーキングコピー）

struct FormatSet: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Xojo 版の SQLDateTime 形式 ID（移行時の UserSet 参照解決・Recent 照合に使用）
    var legacyID: String?
    var name: String
    /// 保存済み定義
    var savedSteps: [FormatStep] = []
    /// ワーキングコピー（nil＝保存済みと同じ＝変更なし）
    var draftSteps: [FormatStep]?

    /// パネルに見えている状態（＝実行対象）
    var displaySteps: [FormatStep] { draftSteps ?? savedSteps }

    /// 保存済みと異なる状態か
    var isDirty: Bool { draftSteps != nil }

    /// ドラフトを設定する。保存済みと一致したら自動破棄（●印を消す）。
    mutating func setDraft(_ steps: [FormatStep]) {
        draftSteps = (steps == savedSteps) ? nil : steps
    }

    /// このセットが UserSet 行（入れ子参照）を含むか（入れ子の入れ子を防ぐ判定に使う）
    var containsUserSetReference: Bool {
        displaySteps.contains { if case .userSet = $0.kind { return true } else { return false } }
    }
}

// MARK: - グループ（セットのフォルダ。入れ子は 1 階層のみ＝グループの中はセットだけ）

/// セットのグループ（仕様 §12.5。2026-07-11 ユーザー確定: 1 階層のみ・区切り線を置き換え）。
struct FormatGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// サイドバーでの開閉状態（永続化する）
    var isExpanded: Bool = true
    var sets: [FormatSet] = []
}

// MARK: - セット一覧の項目（セット or グループ）

/// セット一覧（ポップアップ・サイドバー）の並び。
/// `.separator` は旧形式（v1）とXojo 版 XML の読み込み専用＝実行時の items には残さない
/// （FormattingStore が読み込み時にグループへ変換する。2026-07-11 区切り線廃止）。
enum FormattingItem: Codable, Equatable, Identifiable {
    case set(FormatSet)
    case group(FormatGroup)
    case separator(UUID)

    var id: UUID {
        switch self {
        case .set(let set): return set.id
        case .group(let group): return group.id
        case .separator(let id): return id
        }
    }

    var asSet: FormatSet? {
        if case .set(let set) = self { return set }
        return nil
    }

    var asGroup: FormatGroup? {
        if case .group(let group) = self { return group }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case type, set, group, id }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "separator":
            self = .separator(try container.decode(UUID.self, forKey: .id))
        case "group":
            self = .group(try container.decode(FormatGroup.self, forKey: .group))
        default:
            self = .set(try container.decode(FormatSet.self, forKey: .set))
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
        case .separator(let id):
            try container.encode("separator", forKey: .type)
            try container.encode(id, forKey: .id)
        }
    }
}
