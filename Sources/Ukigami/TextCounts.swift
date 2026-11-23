//
//  TextCounts.swift
//  Ukigami
//
//  ステータスバー左端の文字数ポップオーバーが表示するカウント一式（純粋な値型・SwiftUI 非依存）。
//
//  数え方の規約はエディタの他部分（行番号ガター・検索）と一致させる:
//  - 論理行 = 改行（LF・CR・CRLF。CRLF は 1 改行）で区切られた行。区切りの定義は検索の `^`/`$`
//    ＝ PCRE2 の ANYCRLF 規約に合わせ、NEL(U+0085)・LS(U+2028)・PS(U+2029) は改行として数えない。
//    行数 = 改行の総数 + 1（空文書でも 1）。この値は LineNumberRulerView の lineStarts.count と
//    全ケースで一致する（改行の内訳は LineEndingCounts が単一の真実。ここではそれを再利用する）。
//  - 書記素 = Swift の Character（拡張書記素クラスタ）。"\r\n" は 1 文字、絵文字＋VS や ZWJ 連結も 1 文字。
//  - コードポイント = Unicode スカラー。"\r\n" は 2（CR と LF）。書記素との差が「隠れた VS/ZWJ」の量になる。
//  - 「改行を除く」= 各列から改行ぶんを引く。書記素では改行は 1 文字なので CRLF を −1、
//    コードポイントでは CR と LF の 2 スカラーなので CRLF を −2 する（この差が併記の狙い）。
//

import Foundation

/// 文字数ポップオーバーが表示するカウント一式。文書全体にも選択範囲にも同じ初期化子で使う。
/// 行数は文書全体でのみ表示するが、選択範囲でも同じ規約で算出される（表示側で使わないだけ）。
nonisolated struct TextCounts: Equatable {
    /// 論理行数（ANYCRLF。空文字列でも 1）。
    var lines: Int
    /// 書記素（Swift の Character）の数。
    var graphemes: Int
    /// Unicode スカラー（コードポイント）の数。
    var codePoints: Int
    /// 改行を除いた書記素の数。
    var graphemesNoBreaks: Int
    /// 改行を除いたコードポイントの数。
    var codePointsNoBreaks: Int

    init(of text: String) {
        // 改行の内訳（LF・CRLF・CR の件数）。CRLF は 1 件として数える＝ガター・検索と同じ ANYCRLF 規約。
        let breaks = LineEndingCounts(of: text)
        // 改行が占める書記素数（LF・CR・CRLF はそれぞれ 1 書記素）とスカラー数（CRLF だけ 2 スカラー）。
        let breakGraphemes = breaks.lf + breaks.cr + breaks.crlf
        let breakScalars = breaks.lf + breaks.cr + breaks.crlf * 2

        self.lines = breaks.total + 1
        self.graphemes = text.count
        self.codePoints = text.unicodeScalars.count
        self.graphemesNoBreaks = graphemes - breakGraphemes
        self.codePointsNoBreaks = codePoints - breakScalars
    }
}
