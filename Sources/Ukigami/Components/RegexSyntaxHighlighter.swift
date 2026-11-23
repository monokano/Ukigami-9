import AppKit

extension NSColor {
    /// 検索系フィールド（検索/置換欄・整形/確認の編集シート）の不可視文字の赤。
    /// 正規表現オフのときに使う（着色オンのときはグレー＝tertiaryLabel）。
    /// Xojo 版由来の固定赤（白背景で見える）だが、不可視フォントのグリフを太めにしたぶん
    /// systemRed が強すぎたので透明度を下げて弱める（α0.6 でも強めだったため α0.5 に。
    /// ユーザー確定 2026-07-18）。
    /// α のみ下げるので light/dark の色味は systemRed のまま＝背景に馴染んで薄い赤になる。
    static let ukigamiFieldInvisiblesRed = NSColor.systemRed.withAlphaComponent(0.5)
}

/// 検索系フィールド（NSTextView）の正規表現シンタックスカラーリング。
///
/// 方式: layoutManager の temporary attributes（描画時のみの前景色）で着色する。
/// NSTextStorage・undo・保存内容には一切影響しない（本文エディタのマッチハイライトと同じ流儀）。
/// フィールドは短文前提なので、変更のたびに全文をトークナイズし直す。
///
/// 文法は欄とエンジンで切り替える:
/// - 検索欄（PCRE2）＝検索パターンの文法
/// - 置換欄（PCRE2）＝PCRE2 拡張置換（$1・${name}・\U〜\E など）の文法
/// - Perl＝ワンライナースクリプトの簡易着色（s///・m// の中身はパターンとして着色）
@MainActor
enum RegexSyntaxHighlighter {

    enum Mode {
        case none              // 正規表現オフ＝着色しない
        case pcrePattern       // PCRE2 の検索パターン
        case pcreReplacement   // PCRE2 拡張置換（$1・${name}・\U\L\E・\n など）
        case perlScript        // Perl ワンライナー（簡易着色）
    }

    /// トークン種別ごとの色。システムカラー＝ライト/ダーク両対応。
    /// 着色中は不可視文字がグレーになる（apply 冒頭）ので systemRed も使える。
    /// 文字クラスの変遷: systemOrange（白背景で薄い）→濃い橙 #B45309（赤系と紛らわしい）
    /// → systemRed に確定（ユーザー要望 2026-07-17「赤を使えるようになったのでうまく配色を」）。
    private enum Palette {
        static let structure  = NSColor.systemBlue           // ( ) | ^ $・群参照 $1・Perl の s// 区切り
        static let escape     = NSColor.systemPurple         // \d \x{…} などのエスケープ・.
        static let charClass  = NSColor.systemRed            // 文字クラス [ … ]
        static let quantifier = NSColor.systemGreen          // * + ? {n,m}・正規表現フラグ
        static let comment    = NSColor.secondaryLabelColor  // (?#…)・Perl の # コメント
        static let string     = NSColor.systemBrown          // Perl の文字列リテラル
        static let variable   = NSColor.systemTeal           // Perl の変数 $x @x %x
    }

    private struct Run {
        let range: NSRange
        let color: NSColor
    }

    /// フィールドの現在文字列をトークナイズして着色を掛け直す。
    /// 呼びどころ: 初期文字列の設定後・textDidChange・エンジン切替時。
    static func apply(to textView: NSTextView, mode: Mode) {
        guard let layoutManager = textView.layoutManager else { return }

        // 不可視文字の色も連動させる: 着色中は控えめなグレー（固定赤だとトークン色に混ざって
        // どちらも分かりにくい＝ユーザー要望 2026-07-17）。濃さの変遷: tertiaryLabel は実機で
        // 薄すぎた→secondaryLabel（2026-07-17）→不可視フォントのグリフを太めにしたぶん、薄めても
        // 沈まないので tertiaryLabel に戻す（ユーザー確定 2026-07-18）。正規表現オフでは赤だが、
        // 同じくグリフを太くしたぶん強すぎたので薄い赤（ukigamiFieldInvisiblesRed）にした。
        // 非着色（.none）時は既定で薄い赤だが、設定「不可視文字をグレーにする」ON のときは
        // グレーで揃える（着色中は常にグレー固定なので、この設定は非着色時の赤/グレーだけを切替）。
        if let ukigamiLayoutManager = layoutManager as? UkigamiLayoutManager {
            let restingRed = mode == .none && !UkigamiSettings.fieldInvisiblesAlwaysGray
            let invisibles: NSColor = restingRed ? .ukigamiFieldInvisiblesRed : .tertiaryLabelColor
            if ukigamiLayoutManager.invisiblesColor != invisibles {
                ukigamiLayoutManager.invisiblesColor = invisibles
                textView.needsDisplay = true
            }
        }

        let text = textView.string as NSString
        let full = NSRange(location: 0, length: text.length)
        guard full.length > 0 else { return }
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)

        let runs: [Run]
        switch mode {
        case .none:
            return
        case .pcrePattern:
            runs = patternRuns(in: text, range: full)
        case .pcreReplacement:
            runs = replacementRuns(in: text, range: full)
        case .perlScript:
            runs = perlRuns(in: text)
        }
        // 重なる Run は後勝ち（文字クラス全体→内部のエスケープ、の順で上塗りする）。
        for run in runs where run.range.length > 0 {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: run.color,
                                                forCharacterRange: run.range)
        }
    }

    // MARK: - PCRE2 検索パターン

    /// PCRE2 検索パターンのトークン列。range 内だけを走査する
    /// （Perl の s/…/…/・m/…/ の中身からも再利用する）。
    private static func patternRuns(in text: NSString, range: NSRange) -> [Run] {
        var runs: [Run] = []
        var i = range.location
        let end = range.location + range.length

        while i < end {
            let c = text.character(at: i)
            if c == u("\\") {
                if i + 1 < end, text.character(at: i + 1) == u("Q") {
                    i = quotedLiteralEnd(text, at: i, end: end, into: &runs)
                } else {
                    let length = escapeLength(text, at: i, end: end)
                    runs.append(Run(range: NSRange(location: i, length: length),
                                    color: Palette.escape))
                    i += length
                }
            } else if c == u("[") {
                let (classRange, innerEscapes) = characterClass(text, at: i, end: end)
                runs.append(Run(range: classRange, color: Palette.charClass))
                for escape in innerEscapes {
                    runs.append(Run(range: escape, color: Palette.escape))
                }
                i = classRange.location + classRange.length
            } else if c == u("(") {
                let (length, isComment) = groupOpener(text, at: i, end: end)
                runs.append(Run(range: NSRange(location: i, length: length),
                                color: isComment ? Palette.comment : Palette.structure))
                i += length
            } else if c == u(")") || c == u("|") || c == u("^") || c == u("$") {
                runs.append(Run(range: NSRange(location: i, length: 1), color: Palette.structure))
                i += 1
            } else if c == u("*") || c == u("+") || c == u("?") {
                runs.append(Run(range: NSRange(location: i, length: 1), color: Palette.quantifier))
                i += 1
            } else if c == u("{") {
                if let length = braceQuantifierLength(text, at: i, end: end) {
                    runs.append(Run(range: NSRange(location: i, length: length),
                                    color: Palette.quantifier))
                    i += length
                } else {
                    i += 1
                }
            } else if c == u(".") {
                runs.append(Run(range: NSRange(location: i, length: 1), color: Palette.escape))
                i += 1
            } else {
                i += characterLength(c)
            }
        }
        return runs
    }

    /// `\` から始まるエスケープの長さ（\x{…} \p{…} \g{…} のような複合形も 1 トークン）。
    private static func escapeLength(_ text: NSString, at i: Int, end: Int) -> Int {
        guard i + 1 < end else { return 1 }
        let c = text.character(at: i + 1)
        let j = i + 2

        // { … } / < … > / ' … ' で囲まれた続きを読む（閉じ忘れは末尾まで）。
        func braced(_ open: unichar, _ close: unichar) -> Int? {
            guard j < end, text.character(at: j) == open else { return nil }
            var k = j + 1
            while k < end {
                if text.character(at: k) == close { return k + 1 - i }
                k += 1
            }
            return end - i
        }

        if c == u("x") || c == u("o") || c == u("N") {
            if let length = braced(u("{"), u("}")) { return length }
            if c == u("x") {
                var k = j   // \x41 形式（braces なし＝16進を最大2桁）
                while k < end, k - j < 2, isHexDigit(text.character(at: k)) { k += 1 }
                return k - i
            }
            return 2
        }
        if c == u("p") || c == u("P") {
            if let length = braced(u("{"), u("}")) { return length }
            if j < end, isAlpha(text.character(at: j)) { return 3 }   // \pL
            return 2
        }
        if c == u("g") || c == u("k") {
            if let length = braced(u("{"), u("}")) { return length }
            if let length = braced(u("<"), u(">")) { return length }
            if let length = braced(u("'"), u("'")) { return length }
            if c == u("g") {
                var k = j   // \g1 \g-1
                if k < end, text.character(at: k) == u("-") { k += 1 }
                while k < end, isDigit(text.character(at: k)) { k += 1 }
                if k > j { return k - i }
            }
            return 2
        }
        if isDigit(c) {
            var k = j   // \1〜\99 の後方参照（8進エスケープも見た目は同じでよい）
            while k < end, isDigit(text.character(at: k)), k - (i + 1) < 2 { k += 1 }
            return k - i
        }
        return 1 + characterLength(c)
    }

    /// \Q…\E（引用＝中身は文字どおり）。\Q の位置で呼ぶと \Q・\E だけ着色して \E の次を返す。
    private static func quotedLiteralEnd(_ text: NSString, at i: Int, end: Int,
                                         into runs: inout [Run]) -> Int {
        runs.append(Run(range: NSRange(location: i, length: 2), color: Palette.escape))
        let rest = NSRange(location: i + 2, length: end - (i + 2))
        let endMark = text.range(of: "\\E", options: .literal, range: rest)
        guard endMark.location != NSNotFound else { return end }
        runs.append(Run(range: endMark, color: Palette.escape))
        return endMark.location + endMark.length
    }

    /// `[` から対応する `]` までの文字クラス。内部のエスケープは別色で上塗りするため位置も返す。
    private static func characterClass(_ text: NSString, at i: Int, end: Int)
        -> (NSRange, [NSRange]) {
        var j = i + 1
        var escapes: [NSRange] = []
        if j < end, text.character(at: j) == u("^") { j += 1 }
        if j < end, text.character(at: j) == u("]") { j += 1 }   // 先頭の ] はリテラル
        while j < end {
            let c = text.character(at: j)
            if c == u("\\") {
                let length = escapeLength(text, at: j, end: end)
                escapes.append(NSRange(location: j, length: length))
                j += length
            } else if c == u("["), j + 1 < end, text.character(at: j + 1) == u(":") {
                // POSIX クラス [:alpha:] の ] でクラスは閉じない
                let rest = NSRange(location: j + 2, length: end - (j + 2))
                let close = text.range(of: ":]", options: .literal, range: rest)
                j = close.location == NSNotFound ? end : close.location + 2
            } else if c == u("]") {
                j += 1
                break
            } else {
                j += characterLength(c)
            }
        }
        return (NSRange(location: i, length: j - i), escapes)
    }

    /// `(` から始まるグループ開始トークンの長さ。(?i)・(?<name> のような拡張形は
    /// ひとかたまりで構造色にする。(?#…) はコメント（isComment=true）。
    private static func groupOpener(_ text: NSString, at i: Int, end: Int)
        -> (length: Int, isComment: Bool) {
        guard i + 1 < end, text.character(at: i + 1) == u("?") else { return (1, false) }
        guard i + 2 < end else { return (2, false) }
        let c = text.character(at: i + 2)

        func upto(_ close: unichar, from start: Int) -> Int {
            var k = start
            while k < end {
                if text.character(at: k) == close { return k + 1 - i }
                k += 1
            }
            return end - i
        }

        if c == u("#") { return (upto(u(")"), from: i + 3), true) }
        if c == u(":") || c == u("|") || c == u(">") || c == u("=") || c == u("!") {
            return (3, false)
        }
        if c == u("<") {
            if i + 3 < end {
                let d = text.character(at: i + 3)
                if d == u("=") || d == u("!") { return (4, false) }   // 後読み
            }
            return (upto(u(">"), from: i + 3), false)   // (?<name>
        }
        if c == u("'") { return (upto(u("'"), from: i + 3), false) }   // (?'name'
        if c == u("P") {
            if i + 3 < end, text.character(at: i + 3) == u("<") {
                return (upto(u(">"), from: i + 4), false)   // (?P<name>
            }
            return (upto(u(")"), from: i + 3), false)       // (?P=name) (?P>name)
        }
        if c == u("R") || c == u("&") || c == u("+") || c == u("-") || isDigit(c) {
            // 再帰・サブルーチン呼び出し (?R) (?1) (?&name)・フラグ否定 (?-i) は ) まで一括
            return (upto(u(")"), from: i + 3), false)
        }
        if isAlpha(c) || c == u("^") {
            // インラインフラグ (?imsx) (?i: ＝英字・^ を読み、) か : まで含める
            var k = i + 2
            while k < end {
                let f = text.character(at: k)
                if isAlpha(f) || f == u("-") || f == u("^") { k += 1; continue }
                if f == u(")") || f == u(":") { k += 1 }
                break
            }
            return (k - i, false)
        }
        return (2, false)
    }

    /// `{` が量指定子 {n} {n,} {n,m} {,m} なら全体の長さ、そうでなければ nil（リテラル）。
    private static func braceQuantifierLength(_ text: NSString, at i: Int, end: Int) -> Int? {
        var k = i + 1
        var sawDigit = false
        while k < end, isDigit(text.character(at: k)) { sawDigit = true; k += 1 }
        if k < end, text.character(at: k) == u(",") {
            k += 1
            while k < end, isDigit(text.character(at: k)) { sawDigit = true; k += 1 }
        }
        guard sawDigit, k < end, text.character(at: k) == u("}") else { return nil }
        return k + 1 - i
    }

    // MARK: - PCRE2 拡張置換（置換欄）

    /// PCRE2 拡張置換（PCRE2_SUBSTITUTE_EXTENDED）のトークン列。
    /// 群参照（$1・${name}・$$）とエスケープ（\n・\U〜\E など）だけ着色する。
    private static func replacementRuns(in text: NSString, range: NSRange) -> [Run] {
        var runs: [Run] = []
        var i = range.location
        let end = range.location + range.length
        while i < end {
            let c = text.character(at: i)
            if c == u("$") {
                let k = i + 1
                if k < end, text.character(at: k) == u("$") {   // $$＝リテラルの $
                    runs.append(Run(range: NSRange(location: i, length: 2),
                                    color: Palette.structure))
                    i = k + 1
                } else if k < end, text.character(at: k) == u("{") {   // ${name}
                    var j = k + 1
                    while j < end, text.character(at: j) != u("}") { j += 1 }
                    if j < end { j += 1 }
                    runs.append(Run(range: NSRange(location: i, length: j - i),
                                    color: Palette.structure))
                    i = j
                } else {
                    var j = k   // $1 $12
                    while j < end, isDigit(text.character(at: j)) { j += 1 }
                    if j > k {
                        runs.append(Run(range: NSRange(location: i, length: j - i),
                                        color: Palette.structure))
                        i = j
                    } else {
                        i += 1
                    }
                }
            } else if c == u("\\") {
                if i + 1 < end, text.character(at: i + 1) == u("Q") {
                    i = quotedLiteralEnd(text, at: i, end: end, into: &runs)
                } else {
                    let length = escapeLength(text, at: i, end: end)
                    runs.append(Run(range: NSRange(location: i, length: length),
                                    color: Palette.escape))
                    i += length
                }
            } else {
                i += characterLength(c)
            }
        }
        return runs
    }

    // MARK: - Perl ワンライナー（簡易着色）

    /// クオート系演算子（s/// m// qr// tr/// y/// q qq qw）。
    private enum QuoteLikeOp: Equatable {
        case substitute      // s/// ＝パターン＋置換
        case match           // m// qr// と裸の /…/ ＝パターンのみ
        case transliterate   // tr/// y/// ＝2部だが正規表現ではない
        case quote           // q qq qw ＝文字列

        init?(word: String) {
            switch word {
            case "s": self = .substitute
            case "m", "qr": self = .match
            case "tr", "y": self = .transliterate
            case "q", "qq", "qw": self = .quote
            default: return nil
            }
        }

        var partCount: Int { self == .substitute || self == .transliterate ? 2 : 1 }
    }

    /// Perl ワンライナーの簡易着色。s///・m// の中身はパターンとして着色し、
    /// 他は文字列・変数・コメントだけ拾う。本格的な Perl パーサではない（見た目の目安が目的）。
    private static func perlRuns(in text: NSString) -> [Run] {
        var runs: [Run] = []
        var i = 0
        let end = text.length
        /// 直前の「意味のある」文字（空白以外）。裸の / が正規表現か除算かの判別に使う。
        /// 値の終わり（識別子・数値・変数・閉じ括弧）の後なら除算とみなす。
        var previous: unichar?

        while i < end {
            let c = text.character(at: i)

            if c == u("#") {   // コメント（行末まで。$# は変数側で消費されるのでここには来ない）
                let rest = NSRange(location: i, length: end - i)
                let newline = text.range(of: "\n", options: .literal, range: rest)
                let stop = newline.location == NSNotFound ? end : newline.location
                runs.append(Run(range: NSRange(location: i, length: stop - i),
                                color: Palette.comment))
                i = stop
                continue
            }

            if c == u("'") || c == u("\"") {   // 文字列リテラル
                let stop = skipDelimited(text, from: i + 1, end: end, close: c)
                runs.append(Run(range: NSRange(location: i, length: stop - i),
                                color: Palette.string))
                i = stop
                previous = c
                continue
            }

            if c == u("$") || c == u("@") || c == u("%") {   // 変数
                if let length = variableLength(text, at: i, end: end) {
                    runs.append(Run(range: NSRange(location: i, length: length),
                                    color: Palette.variable))
                    i += length
                    previous = u("a")   // 変数の直後の / は除算
                    continue
                }
                previous = c
                i += 1
                continue
            }

            if isIdentStart(c) {   // 識別子＝クオート系演算子かどうか
                var k = i + 1
                while k < end, isIdentChar(text.character(at: k)) { k += 1 }
                let word = text.substring(with: NSRange(location: i, length: k - i))
                if let op = QuoteLikeOp(word: word), k < end,
                   isDelimiter(text.character(at: k)) {
                    i = appendQuoteLike(op, text, nameRange: NSRange(location: i, length: k - i),
                                        delimiterAt: k, end: end, into: &runs)
                    previous = u("a")
                    continue
                }
                // split /…/ などキーワードの直後の / は正規表現（値の終わりではない）
                previous = keywordsBeforeRegex.contains(word) ? u("(") : u("a")
                i = k
                continue
            }

            if c == u("/"), startsRegex(after: previous) {   // 裸の /…/
                i = appendQuoteLike(.match, text, nameRange: NSRange(location: i, length: 0),
                                    delimiterAt: i, end: end, into: &runs)
                previous = u("a")
                continue
            }

            if !isWhitespace(c) { previous = c }
            i += characterLength(c)
        }
        return runs
    }

    /// クオート系演算子（s/…/…/ 等）全体を着色して、直後の走査位置を返す。
    /// 区切りは任意の記号。ペア括弧 ( ) { } [ ] < > はネスト対応＋第2部は別の区切りでもよい。
    private static func appendQuoteLike(_ op: QuoteLikeOp, _ text: NSString,
                                        nameRange: NSRange, delimiterAt: Int, end: Int,
                                        into runs: inout [Run]) -> Int {
        if nameRange.length > 0 {
            runs.append(Run(range: nameRange, color: Palette.structure))
        }
        let open = text.character(at: delimiterAt)
        let close = pairedCloser(for: open)

        runs.append(Run(range: NSRange(location: delimiterAt, length: 1),
                        color: Palette.structure))
        let part1 = scanPart(text, from: delimiterAt + 1, end: end, open: open, close: close)
        switch op {
        case .substitute, .match:
            runs.append(contentsOf: patternRuns(in: text, range: part1.interior))
        case .transliterate, .quote:
            runs.append(Run(range: part1.interior, color: Palette.string))
        }
        guard let closer1 = part1.closer else { return end }
        runs.append(Run(range: NSRange(location: closer1, length: 1), color: Palette.structure))
        var next = closer1 + 1

        if op.partCount == 2 {
            var open2 = open
            var close2 = close
            var start2 = next
            if open != close {
                // ペア括弧のときは空白を挟んで第2部の区切り（別の文字でもよい）が来る
                while start2 < end, isWhitespace(text.character(at: start2)) { start2 += 1 }
                guard start2 < end, isDelimiter(text.character(at: start2)) else { return next }
                open2 = text.character(at: start2)
                close2 = pairedCloser(for: open2)
                runs.append(Run(range: NSRange(location: start2, length: 1),
                                color: Palette.structure))
                start2 += 1
            }
            let part2 = scanPart(text, from: start2, end: end, open: open2, close: close2)
            if op == .substitute {
                runs.append(contentsOf: substitutionPartRuns(in: text, range: part2.interior))
            } else {
                runs.append(Run(range: part2.interior, color: Palette.string))
            }
            guard let closer2 = part2.closer else { return end }
            runs.append(Run(range: NSRange(location: closer2, length: 1),
                            color: Palette.structure))
            next = closer2 + 1
        }

        // 末尾のフラグ（英字）
        var flagsEnd = next
        while flagsEnd < end, isAlpha(text.character(at: flagsEnd)) { flagsEnd += 1 }
        if flagsEnd > next {
            runs.append(Run(range: NSRange(location: next, length: flagsEnd - next),
                            color: Palette.quantifier))
        }
        return flagsEnd
    }

    /// s/// の置換部＝変数参照とエスケープだけ着色（中身はほぼ文字列なので基調は素のまま）。
    private static func substitutionPartRuns(in text: NSString, range: NSRange) -> [Run] {
        var runs: [Run] = []
        var i = range.location
        let end = range.location + range.length
        while i < end {
            let c = text.character(at: i)
            if c == u("$") || c == u("@") {
                if let length = variableLength(text, at: i, end: end) {
                    runs.append(Run(range: NSRange(location: i, length: length),
                                    color: Palette.variable))
                    i += length
                    continue
                }
                i += 1
            } else if c == u("\\") {
                let length = escapeLength(text, at: i, end: end)
                runs.append(Run(range: NSRange(location: i, length: length),
                                color: Palette.escape))
                i += length
            } else {
                i += characterLength(c)
            }
        }
        return runs
    }

    /// from から close 区切りまで読む（\ エスケープ対応・ペア括弧はネスト対応）。
    /// 戻り値: (中身の範囲, 閉じ区切りの位置。見つからなければ nil＝末尾まで中身)。
    private static func scanPart(_ text: NSString, from: Int, end: Int,
                                 open: unichar, close: unichar)
        -> (interior: NSRange, closer: Int?) {
        var k = from
        var depth = 1
        let paired = open != close
        while k < end {
            let c = text.character(at: k)
            if c == u("\\") { k += 2; continue }
            if paired, c == open { depth += 1; k += 1; continue }
            if c == close {
                depth -= 1
                if depth == 0 { return (NSRange(location: from, length: k - from), k) }
            }
            k += 1
        }
        return (NSRange(location: from, length: end - from), nil)
    }

    /// 引用符 close まで読み飛ばす（\ エスケープ対応）。戻り値は閉じ引用符の次（無ければ末尾）。
    private static func skipDelimited(_ text: NSString, from: Int, end: Int,
                                      close: unichar) -> Int {
        var k = from
        while k < end {
            let c = text.character(at: k)
            if c == u("\\") { k += 2; continue }
            if c == close { return k + 1 }
            k += 1
        }
        return end
    }

    /// Perl 変数の長さ（$x・$1・$_・${x}・$#x・$&・@x・%x）。変数でなければ nil。
    private static func variableLength(_ text: NSString, at i: Int, end: Int) -> Int? {
        guard i + 1 < end else { return nil }
        let sigil = text.character(at: i)
        var k = i + 1
        if sigil == u("$"), text.character(at: k) == u("#") { k += 1 }   // $#array
        guard k < end else { return nil }
        let c = text.character(at: k)
        if c == u("{") {
            while k < end, text.character(at: k) != u("}") { k += 1 }
            return (k < end ? k + 1 : end) - i
        }
        if isIdentStart(c) {
            k += 1
            while k < end, isIdentChar(text.character(at: k)) { k += 1 }
            return k - i
        }
        if sigil == u("$") {
            if isDigit(c) {
                k += 1
                while k < end, isDigit(text.character(at: k)) { k += 1 }
                return k - i
            }
            // 1文字の特殊変数（$& $` $' $/ $\ $, $. $; $! など。ざっくりでよい）
            if "&`'+/\\,.;!?<>".utf16.contains(c) { return k + 1 - i }
        }
        return nil
    }

    /// 裸の / が正規表現の開始とみなせる文脈か（直前が値の終わりなら除算）。
    private static func startsRegex(after previous: unichar?) -> Bool {
        guard let previous else { return true }   // スクリプト先頭
        return "(,=~!&|;{:?".utf16.contains(previous)
    }

    /// 直後の裸 / を正規表現とみなす Perl キーワード（split /,/ など）。
    private static let keywordsBeforeRegex: Set<String> = [
        "split", "grep", "map", "if", "unless", "while", "until", "and", "or", "not", "return",
    ]

    /// クオート系演算子の区切りになり得るか（英数・空白・誤検出しやすい記号・非ASCIIを除く）。
    private static func isDelimiter(_ c: unichar) -> Bool {
        if isIdentChar(c) || isWhitespace(c) || c > 127 { return false }
        return !"=,;)}]>&".utf16.contains(c)
    }

    /// ペア括弧の閉じ側（ペアでなければ同じ文字＝同一区切り）。
    private static func pairedCloser(for open: unichar) -> unichar {
        if open == u("(") { return u(")") }
        if open == u("[") { return u("]") }
        if open == u("{") { return u("}") }
        if open == u("<") { return u(">") }
        return open
    }

    // MARK: - UTF-16 走査の小道具

    /// ASCII 文字の UTF-16 値（走査はすべて UTF-16 単位。比較対象が ASCII なので
    /// サロゲート片と衝突しない）。
    private static func u(_ scalar: Unicode.Scalar) -> unichar { unichar(scalar.value) }

    private static func isDigit(_ c: unichar) -> Bool { (48...57).contains(c) }          // 0-9
    private static func isAlpha(_ c: unichar) -> Bool {
        (65...90).contains(c) || (97...122).contains(c)                                  // A-Z a-z
    }
    private static func isHexDigit(_ c: unichar) -> Bool {
        isDigit(c) || (65...70).contains(c) || (97...102).contains(c)                    // A-F a-f
    }
    private static func isIdentStart(_ c: unichar) -> Bool { isAlpha(c) || c == u("_") }
    private static func isIdentChar(_ c: unichar) -> Bool { isIdentStart(c) || isDigit(c) }
    private static func isWhitespace(_ c: unichar) -> Bool {
        c == 32 || c == 9 || c == 10 || c == 13
    }
    /// 次の1文字ぶんの UTF-16 長（サロゲートペアは 2）。
    private static func characterLength(_ c: unichar) -> Int {
        (0xD800...0xDBFF).contains(c) ? 2 : 1
    }
}
