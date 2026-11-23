//
//  FontCoverage.swift
//  Ukigami
//
//  フォントの cmap から「そのフォントが収録しているコードポイント」を取り出し、
//  「このフォントにない文字」を検出する否定文字クラスを組み立てる（ステップ197・2026-07-31）。
//
//  用途: ツールメニューの隠し項目「フォントにない文字のチェック項目を作成…」（⌥で出る。
//  FontCheckItemMaker）。従来はフォントごとに手作業で作っていたチェック項目
//  （材料/--チェック項目/「Min2にない文字」等）を、フォントファイルから機械的に作る。
//
//  設計:
//  - **フォントを開くのは CoreText に任せる**（CTFontManagerCreateFontDescriptorsFromURL）＝
//    .otf/.ttf だけでなく .ttc/.otc・.dfont・旧スーツケースも扱え、フェイス列挙も無料で付く。
//    sfnt ヘッダやテーブルディレクトリを自前で舐める必要がない。
//  - **収録判定は cmap を自分で読む**（CTFontCopyTable でテーブルの生バイトを取る）。
//    ⚠️ `CTFontCopyCharacterSet` は近道に見えるが **cmap と一致しない**（実測 2026-07-31＝
//    Min2 で 4,746 対 4,736・ヒラギノ角ゴシック W3 で 13,881 対 13,861 と多めに出る）。
//    「フォントにない文字」の検査は cmap を正とするため使わない。
//  - ロジックは CLI ツール `Tools/font_cmap_regex.py` と同一（あちらは fontTools と
//    全一致を確認済み）。片方だけ直さないこと。
//

import CoreText
import Foundation

/// フォント1フェイスの収録コードポイントと、そこから作る正規表現。
enum FontCoverage {

    // MARK: - 型

    /// フォントファイル内の1フェイス（.ttc は複数持つ）。
    struct Face {
        let descriptor: CTFontDescriptor
        /// 表示名（ローカライズされたフルネーム＝日本語環境では「ヒラギノ角ゴシック W3」）。
        let name: String
    }

    /// cmap から読み取った収録内容。
    struct Coverage {
        /// cmap の Unicode サブテーブルが持つコードポイント（グリフ 0 に落ちるものを除く）。
        var codepoints: Set<UInt32> = []
        /// cmap format 14（異体字セレクタ）に現れる選択子。
        var selectors: Set<UInt32> = []
    }

    enum Failure: LocalizedError {
        case cannotOpen
        case noCharacterMap
        case emptyCoverage

        var errorDescription: String? {
            switch self {
            case .cannotOpen:
                return String(localized: "The font file could not be opened.")
            case .noCharacterMap:
                return String(localized: "This font has no Unicode character map (cmap).")
            case .emptyCoverage:
                return String(localized: "No characters could be read from this font.")
            }
        }
    }

    /// 否定クラスに必ず含める文字＝タブ・LF・CR。
    /// フォントが持っていなくても加える（持たないフォントだと、否定クラスが本文の
    /// 改行・タブを片端から検出してしまい実用にならないため。2026-07-31 ユーザー確定）。
    static let alwaysCovered: [UInt32] = [0x09, 0x0A, 0x0D]

    // MARK: - フェイス列挙

    /// フォントファイル内のフェイスを列挙する（CoreText が開けない形式なら throw）。
    static func faces(at url: URL) throws -> [Face] {
        guard let descriptors =
                CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !descriptors.isEmpty else {
            throw Failure.cannotOpen
        }
        return descriptors.map { descriptor in
            let font = CTFontCreateWithFontDescriptor(descriptor, 0, nil)
            // ローカライズ名を優先（日本語環境なら「ヒラギノ角ゴシック W3」）。
            let localized = CTFontCopyLocalizedName(font, kCTFontFullNameKey, nil) as String?
            let full = CTFontCopyFullName(font) as String
            return Face(descriptor: descriptor, name: localized ?? full)
        }
    }

    // MARK: - 収録コードポイント

    /// 1フェイスの cmap を読む。
    static func coverage(of face: Face) throws -> Coverage {
        let font = CTFontCreateWithFontDescriptor(face.descriptor, 0, nil)
        guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableCmap),
                                          CTFontTableOptions()) else {
            throw Failure.noCharacterMap
        }
        let coverage = try parseCmap(Data(referencing: table))
        guard !coverage.codepoints.isEmpty else { throw Failure.emptyCoverage }
        return coverage
    }

    /// cmap テーブルを解析する（形式 0/4/6/12/13 ＋ 14）。
    ///
    /// - Unicode を持つサブテーブルは**すべて読んで和集合**（platform 0 の enc 5 以外＋
    ///   platform 3 の enc 1/10）。platform 1（Mac ローマ字・形式2 等）は Unicode ではないので読まない。
    /// - **グリフ ID 0（.notdef）に落ちるコードポイントは収録に数えない**＝未収録文字を
    ///   .notdef へ写している cmap があり、数えると「フォントにある」＝検出漏れになる。
    static func parseCmap(_ data: Data) throws -> Coverage {
        let reader = Reader(data)
        guard let subtableCount = reader.u16(2) else { throw Failure.noCharacterMap }
        var coverage = Coverage()
        var parsedOffsets = Set<Int>()

        for index in 0..<Int(subtableCount) {
            let record = 4 + 8 * index
            guard let platform = reader.u16(record),
                  let encoding = reader.u16(record + 2),
                  let rawOffset = reader.u32(record + 4) else { continue }
            let offset = Int(rawOffset)
            guard let format = reader.u16(offset) else { continue }

            if format == 14 {
                coverage.selectors.formUnion(parseFormat14(reader, offset))
                continue
            }
            guard isUnicodeSubtable(platform: platform, encoding: encoding) else { continue }
            guard parsedOffsets.insert(offset).inserted else { continue }  // 同一実体の重複参照

            switch format {
            case 0:  coverage.codepoints.formUnion(parseFormat0(reader, offset))
            case 4:  coverage.codepoints.formUnion(parseFormat4(reader, offset))
            case 6:  coverage.codepoints.formUnion(parseFormat6(reader, offset))
            case 12: coverage.codepoints.formUnion(parseFormat12(reader, offset))
            case 13: coverage.codepoints.formUnion(parseFormat13(reader, offset))
            default: break   // 形式2（旧 CJK。Unicode ではない）等は読まない
            }
        }
        guard !coverage.codepoints.isEmpty else { throw Failure.emptyCoverage }
        return coverage
    }

    /// Unicode をコードとして持つサブテーブルか。
    /// (3,0) のシンボル cmap は Unicode ではない（F020〜 の私用領域）ので対象外。
    private static func isUnicodeSubtable(platform: UInt16, encoding: UInt16) -> Bool {
        switch platform {
        case 0:  return encoding != 5      // 0/5 は異体字セレクタ（format 14）＝別扱い
        case 3:  return encoding == 1 || encoding == 10
        default: return false
        }
    }

    // MARK: - 正規表現

    /// 「このフォントにない文字」を検出する否定文字クラスを作る。
    /// - `includeSelectors`: 異体字セレクタ（format 14）を収録扱いにする（既定 true）。
    static func negatedClass(for coverage: Coverage, includeSelectors: Bool = true) -> String {
        var scalars = coverage.codepoints
        if includeSelectors { scalars.formUnion(coverage.selectors) }
        scalars.formUnion(alwaysCovered)
        // サロゲート符号位置は文字ではない（cmap にあっても出さない）
        scalars = scalars.filter { !(0xD800...0xDFFF).contains($0) }
        return "[^" + escapedRanges(of: scalars) + "]"
    }

    /// 連続するコードポイントをレンジにまとめて `\x{XXXX}` / `\x{XXXX}-\x{XXXX}` に整形する。
    static func escapedRanges(of scalars: Set<UInt32>) -> String {
        var text = ""
        var start: UInt32?
        var previous: UInt32?

        func flush() {
            guard let first = start, let last = previous else { return }
            text += escaped(first)
            if last > first { text += "-" + escaped(last) }
        }

        for scalar in scalars.sorted() {
            if let last = previous, scalar == last + 1 {
                previous = scalar
                continue
            }
            flush()
            start = scalar
            previous = scalar
        }
        flush()
        return text
    }

    private static func escaped(_ scalar: UInt32) -> String {
        String(format: "\\x{%04X}", scalar)
    }

    // MARK: - cmap 各形式

    /// 範囲外アクセスを nil で返す読み取り器（壊れたフォントでも落ちないように）。
    private struct Reader {
        let data: Data
        init(_ data: Data) { self.data = data }

        func u8(_ offset: Int) -> UInt8? {
            guard offset >= 0, offset < data.count else { return nil }
            return data[data.startIndex + offset]
        }
        func u16(_ offset: Int) -> UInt16? {
            guard let high = u8(offset), let low = u8(offset + 1) else { return nil }
            return UInt16(high) << 8 | UInt16(low)
        }
        func u24(_ offset: Int) -> UInt32? {
            guard let high = u8(offset), let mid = u8(offset + 1), let low = u8(offset + 2) else {
                return nil
            }
            return UInt32(high) << 16 | UInt32(mid) << 8 | UInt32(low)
        }
        func u32(_ offset: Int) -> UInt32? {
            guard let high = u16(offset), let low = u16(offset + 2) else { return nil }
            return UInt32(high) << 16 | UInt32(low)
        }
    }

    /// 形式0＝1バイト。グリフ 0 は数えない。
    private static func parseFormat0(_ reader: Reader, _ offset: Int) -> Set<UInt32> {
        var result = Set<UInt32>()
        for code in 0..<256 where (reader.u8(offset + 6 + code) ?? 0) != 0 {
            result.insert(UInt32(code))
        }
        return result
    }

    /// 形式4＝BMP のセグメント方式。idRangeOffset 経由でも実際にグリフを引いて 0 を捨てる。
    private static func parseFormat4(_ reader: Reader, _ offset: Int) -> Set<UInt32> {
        guard let segCountX2 = reader.u16(offset + 6) else { return [] }
        let segments = Int(segCountX2) / 2
        let endOffset = offset + 14
        let startOffset = endOffset + Int(segCountX2) + 2
        let deltaOffset = startOffset + Int(segCountX2)
        let rangeOffset = deltaOffset + Int(segCountX2)
        var result = Set<UInt32>()

        for segment in 0..<segments {
            guard let end = reader.u16(endOffset + 2 * segment),
                  let start = reader.u16(startOffset + 2 * segment),
                  let delta = reader.u16(deltaOffset + 2 * segment),
                  let idRangeOffset = reader.u16(rangeOffset + 2 * segment),
                  start <= end else { continue }
            if start == 0xFFFF && end == 0xFFFF { continue }   // 形式上の番兵

            for code in start...end {
                let glyph: UInt16
                if idRangeOffset == 0 {
                    glyph = code &+ delta
                } else {
                    let at = rangeOffset + 2 * segment + Int(idRangeOffset) + 2 * Int(code - start)
                    guard let raw = reader.u16(at), raw != 0 else { continue }
                    glyph = raw &+ delta
                }
                if glyph != 0 { result.insert(UInt32(code)) }
            }
        }
        return result
    }

    /// 形式6＝連続範囲のグリフ配列。
    private static func parseFormat6(_ reader: Reader, _ offset: Int) -> Set<UInt32> {
        guard let first = reader.u16(offset + 6), let count = reader.u16(offset + 8) else { return [] }
        var result = Set<UInt32>()
        for index in 0..<Int(count) where (reader.u16(offset + 10 + 2 * index) ?? 0) != 0 {
            result.insert(UInt32(first) + UInt32(index))
        }
        return result
    }

    /// 形式12＝グループ方式（BMP 外を含む）。startGlyphID が 0 のときは先頭1文字だけ .notdef。
    private static func parseFormat12(_ reader: Reader, _ offset: Int) -> Set<UInt32> {
        guard let groups = reader.u32(offset + 12) else { return [] }
        var result = Set<UInt32>()
        for index in 0..<Int(groups) {
            let at = offset + 16 + 12 * index
            guard var start = reader.u32(at), let rawEnd = reader.u32(at + 4),
                  let glyph = reader.u32(at + 8), rawEnd >= start, start <= 0x10FFFF else { continue }
            let end = min(rawEnd, 0x10FFFF)
            if glyph == 0 { start += 1 }
            if start <= end { result.formUnion(start...end) }
        }
        return result
    }

    /// 形式13＝グループ内の全コードが同一グリフ（0 ならグループごと捨てる）。
    private static func parseFormat13(_ reader: Reader, _ offset: Int) -> Set<UInt32> {
        guard let groups = reader.u32(offset + 12) else { return [] }
        var result = Set<UInt32>()
        for index in 0..<Int(groups) {
            let at = offset + 16 + 12 * index
            guard let start = reader.u32(at), let rawEnd = reader.u32(at + 4),
                  let glyph = reader.u32(at + 8), glyph != 0,
                  rawEnd >= start, start <= 0x10FFFF else { continue }
            result.formUnion(start...min(rawEnd, 0x10FFFF))
        }
        return result
    }

    /// 形式14＝異体字セレクタ。ここでは選択子（E0100〜 等）だけを取る。
    private static func parseFormat14(_ reader: Reader, _ offset: Int) -> Set<UInt32> {
        guard let records = reader.u32(offset + 6) else { return [] }
        var result = Set<UInt32>()
        for index in 0..<Int(records) {
            let at = offset + 10 + 11 * index
            guard let selector = reader.u24(at) else { continue }
            result.insert(selector)
        }
        return result
    }
}
