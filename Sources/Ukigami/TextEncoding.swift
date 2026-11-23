//
//  TextEncoding.swift
//  Ukigami
//
//  浮紙が扱うテキストエンコーディングの定義と、厳密なエンコード／デコード。
//

import Foundation

/// 浮紙が読み書きできるテキストエンコーディング。
nonisolated enum TextEncoding: String, CaseIterable, Identifiable, Hashable {
    case utf8
    case utf8BOM
    case utf16BOM
    /// BOM なし UTF-16。**開き直し専用**（BOM 無しファイルの救済。ステップ359）。保存では使わず、
    /// `UkigamiDocument.resolvedSaveEncoding` が `.utf16BOM` へ変える（保存パネルにも並べない）。
    case utf16LE
    case utf16BE
    case cp932
    case macJapanese
    case eucJP
    case iso2022JP
    case ascii      // 保存専用（Xojo版踏襲・2026-07-03）。判定・開き直すには出さない

    var id: String { rawValue }

    /// 保存パネルのポップアップ＝「意図の表明」。作る意図が存在しないものは並べない（ユーザー決定 2026-07-03）:
    /// EUC-JP / ISO-2022-JP は DTP30年で外部から来たことがない廃れた遺物のため除外（Xojo版と同じ）。
    /// 代わりに ASCII を置く＝非ASCII文字が混ざっていればエンコード失敗するので「純ASCII保証つき保存」になる。
    static let saveGroups: [[TextEncoding]] = [
        [.utf8, .utf8BOM, .utf16BOM],
        [.cp932, .macJapanese],
        [.ascii],
    ]

    /// 保存パネルに並ぶ＝浮紙が「作る意図がある」エンコーディングか。
    /// 設定「非UnicodeをUTF-8で保存する」が OFF でも、これが false のもの
    /// （EUC-JP / ISO-2022-JP）は維持せず UTF-8 で保存する（ユーザー決定 2026-08-07）。
    var isOfferedForSaving: Bool {
        Self.saveGroups.contains { $0.contains(self) }
    }

    /// 「開き直す」メニュー＝「判定ミスの救済」。外部ファイルには拡張属性が無いので、
    /// 万一の EUC/JIS 入稿の唯一の入口としてすべて残す（ユーザー決定 2026-07-03）。
    /// Unicode系 / シフトJIS系（CP932・MacJapanese）/ その他（区切り線グループはユーザー指定 2026-07-02）。
    /// UTF-8 (with BOM) は置かない（2026-07-03）: BOM 付きファイルは BOM 段で確定して開き直し不可
    /// なので、この項目を選べるのは BOM 無しファイルだけ＝結果は UTF-8 と同一なのに、表示だけ
    /// 「ファイル: UTF-8 (with BOM)（指定）」という事実に反するラベルが残るため。
    /// UTF-16 (with BOM) も同じ理由で置かない（ステップ359）。BOM 無し UTF-16 の救済は LE / BE を
    /// 明示して選ぶ（`String.Encoding.utf16` は BOM が無いと BE 扱いになり、LE ファイルは文字化けする）。
    static let reopenGroups: [[TextEncoding]] = [
        [.utf8, .utf16LE, .utf16BE],
        [.cp932, .macJapanese],
        [.eucJP, .iso2022JP],
    ]

    /// メニュー等に表示する名称（ローカライズ済み）。
    var displayName: String {
        switch self {
        case .utf8:        return String(localized: "UTF-8")
        case .utf8BOM:     return String(localized: "UTF-8 (with BOM)")
        case .utf16BOM:    return String(localized: "UTF-16 (with BOM)")
        case .utf16LE:     return String(localized: "UTF-16 LE")
        case .utf16BE:     return String(localized: "UTF-16 BE")
        case .cp932:       return String(localized: "CP932 (Windows)")
        case .macJapanese: return String(localized: "MacJapanese")
        case .eucJP:       return String(localized: "EUC-JP")
        case .iso2022JP:   return String(localized: "JIS (ISO-2022-JP)")
        case .ascii:       return String(localized: "ASCII")
        }
    }

    /// 対応する Foundation の `String.Encoding`。
    var stringEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16BOM:       return .utf16   // .utf16 はBOMを伴う
        case .utf16LE:        return .utf16LittleEndian
        case .utf16BE:        return .utf16BigEndian
        // ※「Shift JIS」ケースは廃止（2026-07-02）。Foundation の String.Encoding.shiftJIS は
        //   名前に反して実体が kCFStringEncodingDOSJapanese（コードページ932）＝ .cp932 と完全に
        //   同一（rawValue も同じ 8）で、メニューに並べると重複だった。素の Shift_JIS（JIS X 0208
        //   厳密）が将来必要になったら kCFStringEncodingShiftJIS（0x0A01）を割り当てること。
        case .cp932:          return Self.cf(.dosJapanese)   // Windows-31J
        case .macJapanese:    return Self.cf(.macJapanese)
        case .eucJP:          return .japaneseEUC
        case .iso2022JP:      return .iso2022JP
        case .ascii:          return .ascii   // 厳密＝非ASCII文字があればエンコード失敗する
        }
    }

    private static func cf(_ e: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue)))
    }

    /// Unicode 系エンコーディングか（UTF-8 / UTF-8 BOM / UTF-16 BOM）。
    /// 非Unicode系は保存時に UTF-8 への変換を促す対象。
    var isUnicode: Bool {
        switch self {
        case .utf8, .utf8BOM, .utf16BOM, .utf16LE, .utf16BE: return true
        // ASCII は UTF-8 のサブセットだが、非ASCII文字が保存できない制約は同じなので警告対象に含める。
        case .cp932, .macJapanese, .eucJP, .iso2022JP, .ascii: return false
        }
    }

    /// 先頭に付与する BOM。BOM を持たないエンコーディングは空配列。
    var bom: [UInt8] {
        switch self {
        case .utf8BOM:  return [0xEF, 0xBB, 0xBF]
        case .utf16BOM: return [0xFF, 0xFE]   // 保存は LE 限定＝必ずこの BOM になる（付与自体は Foundation が行う）
        default:        return []
        }
    }

    // MARK: - Decode / Encode

    /// `data` をこのエンコーディングで厳密にデコードする。表現できなければ `nil`。
    func decode(_ data: Data) -> String? {
        switch self {
        case .utf16BOM:
            // .utf16 は先頭 BOM を解釈して BE/LE を自動判定するため、元データをそのまま渡す
            // （読みは BE も LE も受け付ける。保存は LE 限定＝encode 参照）。
            return String(data: data, encoding: .utf16)
        case .utf8BOM:
            return String(data: Self.stripUTF8BOM(data), encoding: .utf8)
        default:
            return String(data: data, encoding: stringEncoding)
        }
    }

    /// `text` をこのエンコーディングでエンコードする。表現できない文字があれば `nil`。
    func encode(_ text: String) -> Data? {
        switch self {
        case .utf16BOM:
            // .utf16 は data(using:) が自動で BOM を付与する。
            // ⚠️ 保存は LE 限定（ユーザー決定 2026-10-21）＝`.utf16` はホストのバイト順（Intel／Apple シリコン＝LE）で
            //    `FF FE`＋LE を書く。BE（`FE FF`）で開いたファイルも保存すると LE になる＝意図どおり。
            //    BE/LE を確認できない状態を作るより LE に限定するほうがシンプル、という判断（HANDOFF §5）。
            return text.data(using: .utf16, allowLossyConversion: false)
        case .utf8BOM:
            guard let body = text.data(using: .utf8, allowLossyConversion: false) else { return nil }
            return Data([0xEF, 0xBB, 0xBF]) + body
        default:
            return text.data(using: stringEncoding, allowLossyConversion: false)
        }
    }

    private static func stripUTF8BOM(_ data: Data) -> Data {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        guard data.count >= 3, Array(data.prefix(3)) == bom else { return data }
        return data.subdata(in: 3..<data.count)
    }
}

/// 拡張属性 `com.apple.TextEncoding` の読み書き（TextEdit・CotEditor と同じ流儀）。
/// 値の形式は「IANA名;CFStringEncoding値」（例 "utf-8;134217984"）。どちらか片方だけでも解釈する。
/// - 読み: 開く時の判定カスケードの BOM の次で使う（EncodingDetector。復号検証つき）。
/// - 書き: 保存成功時。設定「拡張属性を追加」ON なら書き、OFF なら既存属性を削除する
///   （保存でバイト列が変わった後に古い属性が残ると「嘘のメタデータ」になるため。ユーザー決定 2026-07-03）。
nonisolated enum TextEncodingXattr {
    static let attributeName = "com.apple.TextEncoding"

    /// ファイルの拡張属性から TextEncoding を読む。無い・解釈できない場合は nil。
    static func read(from url: URL?) -> TextEncoding? {
        guard let path = url?.path else { return nil }
        let length = getxattr(path, attributeName, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard getxattr(path, attributeName, &buffer, length, 0, 0) == length,
              let value = String(bytes: buffer, encoding: .utf8) else { return nil }
        return encoding(fromAttributeValue: value)
    }

    /// 保存したファイルに拡張属性を書く。
    static func write(_ encoding: TextEncoding, to url: URL) {
        let value = Array(attributeValue(for: encoding).utf8)
        setxattr(url.path, attributeName, value, value.count, 0, 0)
    }

    /// 既存の拡張属性を削除する（無ければ何も起きない）。
    static func remove(from url: URL) {
        removexattr(url.path, attributeName, 0)
    }

    // MARK: - 値の解釈・生成

    /// "IANA名;CFStringEncoding値" → TextEncoding。数値を優先し、無ければ IANA 名で解決する。
    static func encoding(fromAttributeValue value: String) -> TextEncoding? {
        let parts = value.split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count >= 2, let code = UInt32(parts[1]) {
            if let enc = encoding(fromCF: CFStringEncoding(code)) { return enc }
        }
        if let name = parts.first, !name.isEmpty {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId, let enc = encoding(fromCF: cf) { return enc }
        }
        return nil
    }

    /// TextEncoding → "IANA名;CFStringEncoding値"。
    static func attributeValue(for encoding: TextEncoding) -> String {
        let cf = cfEncoding(for: encoding)
        let name = (CFStringConvertEncodingToIANACharSetName(cf) as String?) ?? ""
        return "\(name);\(cf)"
    }

    /// CFStringEncoding → 浮紙の TextEncoding。
    /// BOM の有無は属性では表現できないため Unicode 系は BOM 無し側（utf8）に寄せる
    /// （BOM があれば判定カスケードの BOM 段が先に拾う）。
    /// 素の Shift_JIS・Shift_JIS X0213 は CP932 として扱う（ステップ29 と同じ判断。復号検証が守る）。
    private static func encoding(fromCF cf: CFStringEncoding) -> TextEncoding? {
        switch cf {
        case CFStringBuiltInEncodings.UTF8.rawValue:
            return .utf8
        case CFStringBuiltInEncodings.UTF16.rawValue:
            return .utf16BOM
        // LE / BE を明示した属性は BOM 無しファイルの印（BOM 付きなら BOM 段が先に拾う）。
        // ここを .utf16BOM にしていた頃は BOM 無し LE を BE として読み、文字化けしていた（ステップ359）。
        case CFStringBuiltInEncodings.UTF16LE.rawValue:
            return .utf16LE
        case CFStringBuiltInEncodings.UTF16BE.rawValue:
            return .utf16BE
        case CFStringEncoding(CFStringEncodings.dosJapanese.rawValue),
             CFStringEncoding(CFStringEncodings.shiftJIS.rawValue),
             CFStringEncoding(CFStringEncodings.shiftJIS_X0213.rawValue):
            return .cp932
        case CFStringEncoding(CFStringEncodings.macJapanese.rawValue):
            return .macJapanese
        case CFStringEncoding(CFStringEncodings.EUC_JP.rawValue):
            return .eucJP
        case CFStringEncoding(CFStringEncodings.ISO_2022_JP.rawValue):
            return .iso2022JP
        case CFStringBuiltInEncodings.ASCII.rawValue:
            return .ascii
        default:
            return nil
        }
    }

    /// 浮紙の TextEncoding → 属性に書く CFStringEncoding。
    private static func cfEncoding(for encoding: TextEncoding) -> CFStringEncoding {
        switch encoding {
        case .utf8, .utf8BOM: return CFStringBuiltInEncodings.UTF8.rawValue
        case .utf16BOM:       return CFStringBuiltInEncodings.UTF16.rawValue
        case .utf16LE:        return CFStringBuiltInEncodings.UTF16LE.rawValue
        case .utf16BE:        return CFStringBuiltInEncodings.UTF16BE.rawValue
        case .cp932:         return CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)
        case .macJapanese:    return CFStringEncoding(CFStringEncodings.macJapanese.rawValue)
        case .eucJP:          return CFStringEncoding(CFStringEncodings.EUC_JP.rawValue)
        case .iso2022JP:      return CFStringEncoding(CFStringEncodings.ISO_2022_JP.rawValue)
        case .ascii:          return CFStringBuiltInEncodings.ASCII.rawValue
        }
    }
}
