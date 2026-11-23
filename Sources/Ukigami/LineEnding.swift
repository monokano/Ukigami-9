//
//  LineEnding.swift
//  Ukigami
//
//  改行コードの定義と変換。
//

import Foundation

/// 改行コード。`keep` は「置換しない」（バッファの改行をそのまま使う）。
nonisolated enum LineEnding: String, CaseIterable, Identifiable, Hashable {
    case lf
    case crlf
    case cr
    case keep

    var id: String { rawValue }

    /// 表示名（ローカライズ済み）。
    var displayName: String {
        switch self {
        case .lf:   return String(localized: "LF")
        case .crlf: return String(localized: "CRLF")
        case .cr:   return String(localized: "CR")
        case .keep: return String(localized: "Keep as-is", comment: "Line ending option: do not convert")
        }
    }

    /// 対応する改行文字。`keep` は置換しないため `nil`。
    var newline: String? {
        switch self {
        case .lf:   return "\n"
        case .crlf: return "\r\n"
        case .cr:   return "\r"
        case .keep: return nil
        }
    }

    /// CRLF / CR / LF が混在しうるテキストを、いったん LF に統一する。
    static func normalizedToLF(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// `text` の改行を、この改行コードへ変換する。
    /// `keep` は一切置換せずそのまま返す。それ以外はいったん LF に統一してから適用する。
    func converted(_ text: String) -> String {
        guard let nl = newline else { return text }   // keep
        let lf = LineEnding.normalizedToLF(text)
        return nl == "\n" ? lf : lf.replacingOccurrences(of: "\n", with: nl)
    }
}

/// 「行」の分け方を **CR/LF/CRLF だけ**で決めるユーティリティ（ステップ228）。
///
/// 浮紙の「行頭」「行末」は **正規表現の `^`／`$` にマッチするもの**という定義に従う
/// ＝PCRE2 の `.newlineAnyCRLF`（`CheckupModel.regexOptions`）と同じ範囲。
/// 行番号ルーラ（`LineNumberRulerView.ensureLineStarts`）・行数カウント（`TextCounts.lines`）・
/// 整形項目「重複行をまとめる」も同じ定義で揃っている。
///
/// ⚠️ **Foundation の `NSString.lineRange(for:)` と `enumerateSubstrings(.byLines)` は使えない。**
/// 実測（2026-08-04）では**両方とも NEL(0085)・LS(2028)・PS(2029) でも行が分かれる**
/// ＝この定義より広い。LS は Word の .txt 書き出しで日常的に混入するため、
/// 素で使うと**行番号では1行なのにソートでは別行**という食い違いが出る（ステップ228 で実際に踏んだ）。
/// VT(000B)・FF(000C) では逆に分かれない＝Foundation の判定はどちらの定義とも一致しない。
enum LineSplitter {
    /// UTF-16 コードユニットが CR か LF か。
    nonisolated static func isBreak(_ unit: unichar) -> Bool { unit == 0x000A || unit == 0x000D }

    /// `range` に掛かる行を「行全体」へ広げる（`NSString.lineRange(for:)` の CR/LF/CRLF 限定版）。
    /// 先頭は直前の改行の次まで戻し、末尾はその行の改行を含むところまで進める。
    /// 選択が既に改行の直後で終わっているときはそこで完結する（CRLF の途中で切れていれば LF まで含める）。
    nonisolated static func lineRange(in ns: NSString, for range: NSRange) -> NSRange {
        let length = ns.length
        var start = min(range.location, length)
        while start > 0, !isBreak(ns.character(at: start - 1)) { start -= 1 }

        var end = min(NSMaxRange(range), length)
        if end > range.location, end > 0, isBreak(ns.character(at: end - 1)) {
            // 既に行境界で終わっている。CRLF を割っていたら LF 側も取り込む。
            if ns.character(at: end - 1) == 0x000D, end < length,
               ns.character(at: end) == 0x000A { end += 1 }
        } else {
            while end < length {
                let unit = ns.character(at: end)
                end += 1
                if unit == 0x000A { break }
                if unit == 0x000D {
                    if end < length, ns.character(at: end) == 0x000A { end += 1 }
                    break
                }
            }
        }
        return NSRange(location: start, length: end - start)
    }

    /// 1 始まりの行番号 `line` の行頭（UTF-16 オフセット）。「行へ移動」（⌘J）が使う。
    /// 行の数え方は CR/LF/CRLF＝行番号ガター・文字数ポップオーバーの行数と同じ
    /// （末尾が改行で終わるテキストでは、その後ろの空の最終行も 1 行に数える）。
    /// 範囲外は丸める＝1 未満は 1 行目、最終行を超えたら最終行。
    nonisolated static func startOfLine(_ line: Int, in ns: NSString) -> Int {
        guard line > 1 else { return 0 }
        let length = ns.length
        var current = 1
        var lastStart = 0
        var index = 0
        while index < length {
            let unit = ns.character(at: index)
            index += 1
            guard isBreak(unit) else { continue }
            // CRLF は 1 つの改行
            if unit == 0x000D, index < length, ns.character(at: index) == 0x000A { index += 1 }
            current += 1
            lastStart = index
            if current == line { return index }
        }
        return lastStart
    }

    /// 行に分ける。戻り値は「行の内容」と「その行に続く改行」（末尾行は `""` のこともある）。
    /// 末尾が改行で終わるテキストに**空の最終行は足さない**（`.byLines` と同じ流儀）。
    nonisolated static func lines(in ns: NSString) -> (contents: [String], terminators: [String]) {
        var contents: [String] = []
        var terminators: [String] = []
        let length = ns.length
        var lineStart = 0
        var index = 0
        while index < length {
            let unit = ns.character(at: index)
            guard isBreak(unit) else { index += 1; continue }
            var terminatorEnd = index + 1
            if unit == 0x000D, terminatorEnd < length,
               ns.character(at: terminatorEnd) == 0x000A { terminatorEnd += 1 }
            contents.append(ns.substring(with: NSRange(location: lineStart,
                                                       length: index - lineStart)))
            terminators.append(ns.substring(with: NSRange(location: index,
                                                          length: terminatorEnd - index)))
            lineStart = terminatorEnd
            index = terminatorEnd
        }
        if lineStart < length {
            contents.append(ns.substring(with: NSRange(location: lineStart,
                                                       length: length - lineStart)))
            terminators.append("")
        }
        return (contents, terminators)
    }

    /// 続いている同じ内容の行を1行にまとめて組み立て直す（ツール「選択行の重複をまとめる」。ステップ395）。
    /// 判定は整形項目「重複行をまとめる」と同じ＝**隣り合う行の内容（改行を除く）が同じ**ならまとめ、
    /// 離れた位置の同じ行はまとめない。改行は**まとめた並びの最後の行のもの**を使う＝末尾行に改行が
    /// 無い構造や CRLF/CR をそのまま保つ（整形項目と違い LF に統一しない）。
    nonisolated static func mergingAdjacentDuplicates(contents: [String],
                                                      terminators: [String]) -> String {
        var rebuilt = ""
        var index = 0
        while index < contents.count {
            var last = index
            while last + 1 < contents.count, contents[last + 1] == contents[index] { last += 1 }
            rebuilt += contents[index]
            rebuilt += terminators[last]
            index = last + 1
        }
        return rebuilt
    }
}

/// テキスト内の改行コードの内訳（LF・CRLF・CR の件数）。
/// ステータスバーの「ファイル/保存予定」表示と内訳ツールチップに使う。
nonisolated struct LineEndingCounts: Equatable {
    var lf = 0
    var crlf = 0
    var cr = 0

    var total: Int { lf + crlf + cr }

    /// テキストを1パス走査して内訳を数える。"\r\n" は CRLF として1件（LF/CR に重複計上しない）。
    init(of text: String) {
        var pendingCR = false
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\r":
                if pendingCR { cr += 1 }
                pendingCR = true
            case "\n":
                if pendingCR { crlf += 1; pendingCR = false } else { lf += 1 }
            default:
                if pendingCR { cr += 1; pendingCR = false }
            }
        }
        if pendingCR { cr += 1 }
    }

    /// 全改行を `ending` 1種類へ置き換えたあとの内訳（総数は保たれる）。
    /// 「このテキストを `ending` で保存したあとのファイルの事実」を、テキストを再走査せずに求める。
    /// `keep` は置換しないのでそのまま返す。
    func replacingAll(with ending: LineEnding) -> LineEndingCounts {
        guard ending != .keep else { return self }
        var result = self
        (result.lf, result.crlf, result.cr) = (0, 0, 0)
        switch ending {
        case .lf:   result.lf = total
        case .crlf: result.crlf = total
        case .cr:   result.cr = total
        case .keep: break
        }
        return result
    }

    /// すべての改行が `ending` 1種類に揃っているか（改行なしも真）。`keep` は常に真（揃える必要がない）。
    func isUniform(as ending: LineEnding) -> Bool {
        switch ending {
        case .lf:   return crlf == 0 && cr == 0
        case .crlf: return lf == 0 && cr == 0
        case .cr:   return lf == 0 && crlf == 0
        case .keep: return true
        }
    }

    /// ステータスバー表示名。単一種類ならその名前、複数混在なら「混在」、改行なしなら「—」。
    var displayName: String {
        if total == 0 { return "—" }
        switch (lf > 0, crlf > 0, cr > 0) {
        case (true, false, false):  return String(localized: "LF")
        case (false, true, false):  return String(localized: "CRLF")
        case (false, false, true):  return String(localized: "CR")
        default:                    return String(localized: "Mixed", comment: "Line endings are mixed")
        }
    }

    /// ツールチップ用の内訳（例: "LF 1234 / CRLF 2 / CR 0"）。改行コード名は固有名なので非ローカライズ。
    var breakdown: String {
        "LF \(lf) / CRLF \(crlf) / CR \(cr)"
    }
}
