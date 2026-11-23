//  PCRE2Regex.swift
//  同梱 PCRE2（UTF-16版）の Swift ラッパー。
//
//  マッチ位置は UTF-16 コード単位で返る＝NSString/NSTextView の NSRange と無変換で一致する
//  （サロゲートペア込みで Foundation の range(of:) と一致することを検証済み。HANDOFF.md ステップ38）。
//  文字クラスのセマンティクスは PCRE2 準拠＝ \d \w \s は ASCII のみ（Xojo版と同じ）。

import Foundation

// 正規表現のコンパイル/マッチは純粋な C ラッパー（インスタンスごとに独立・共有可変状態なし）。
// MainActor に縛る理由がなく、ファイルを開くときの NFC 正規化（nonisolated な UkigamiDocument.init）
// からも使うため nonisolated 宣言にする（プロジェクト既定は MainActor 分離）。
nonisolated final class PCRE2Regex {

    struct Options: OptionSet {
        let rawValue: UInt32
        /// 大文字小文字を無視する
        static let caseInsensitive = Options(rawValue: 1 << 0)
        /// パターンを正規表現ではなく文字どおりの文字列として扱う（エスケープ不要のリテラル検索）
        static let literal = Options(rawValue: 1 << 1)
        /// `.` を改行にもマッチさせる（(?s) 相当）
        static let dotMatchesLineSeparators = Options(rawValue: 1 << 2)
        /// LF・CR・CRLF のいずれも改行として扱う（^ $ の行境界判定。既定はビルド時規約＝LF）。
        /// あわせて `\R` も **LF・CR・CRLF だけ**にする（PCRE2_BSR_ANYCRLF。ステップ336）＝浮紙の「行」の定義。
        /// 検索パネル（正規表現モード）・チェックパネル・整形（Xojo 版 NewLineAnyCRLF 相当）が使う
        static let newlineAnyCRLF = Options(rawValue: 1 << 3)
    }

    struct Match {
        /// マッチ全体の範囲（NSTextView にそのまま渡せる）
        let range: NSRange
        /// キャプチャグループ（[0]=全体）。マッチに参加しなかったグループは nil
        let groups: [NSRange?]

        /// 全体範囲と全キャプチャグループを一律 delta だけずらした Match を返す。
        /// 選択範囲（部分文字列）を対象に得たマッチを、文書全体の座標へ写すのに使う。
        func offsetBy(_ delta: Int) -> Match {
            Match(range: NSRange(location: range.location + delta, length: range.length),
                  groups: groups.map { g in
                      g.map { NSRange(location: $0.location + delta, length: $0.length) }
                  })
        }
    }

    struct RegexError: LocalizedError {
        let message: String
        /// コンパイルエラーのときのパターン内位置（UTF-16単位）。実行時エラーでは nil
        let patternOffset: Int?
        var errorDescription: String? { message }
    }

    let pattern: String
    private let code: OpaquePointer
    private let groupCount: Int
    /// 改行規約が CR/CRLF を行末として認識するか（scan の空マッチ前進で CRLF を割らないために使う）
    private let newlineIsCRLFAware: Bool

    init(pattern: String, options: Options = []) throws {
        self.pattern = pattern
        self.newlineIsCRLFAware = options.contains(.newlineAnyCRLF)
        var compileOptions: UInt32 = PCRE2_UTF
        if options.contains(.literal) {
            // PCRE2_LITERAL は MULTILINE 等と併用不可（併用の必要もない）
            compileOptions |= PCRE2_LITERAL
        } else {
            // エディタの検索では ^ $ は行単位が期待値
            compileOptions |= PCRE2_MULTILINE
            if options.contains(.dotMatchesLineSeparators) { compileOptions |= PCRE2_DOTALL }
        }
        if options.contains(.caseInsensitive) { compileOptions |= PCRE2_CASELESS }

        // 改行規約と `\R` の範囲はコンパイルコンテキスト経由でしか指定できない
        var compileContext: OpaquePointer?
        if options.contains(.newlineAnyCRLF) {
            compileContext = pcre2_compile_context_create_16(nil)
            if let compileContext {
                pcre2_set_newline_16(compileContext, UInt32(PCRE2_NEWLINE_ANYCRLF))
                // `\R` の既定（BSR_UNICODE）は VT・FF・NEL・LS・PS も改行に数える＝`\R\R+`→`\n` が
                // Word の段落内改行（VT・LS）まで消す（実測 `a␊[VT][LS]␊␊b`→`a␊b`）。`^`/`$` と同じ
                // CR・LF・CRLF だけに揃える（ステップ336・ストックの空行系パターンを `\R` にしたため）。
                pcre2_set_bsr_16(compileContext, UInt32(PCRE2_BSR_ANYCRLF))
            }
        }
        defer {
            if let compileContext { pcre2_compile_context_free_16(compileContext) }
        }

        let patternUnits = Array(pattern.utf16)
        var errorCode: Int32 = 0
        var errorOffset = 0
        guard let compiled = pcre2_compile_16(patternUnits, patternUnits.count, compileOptions,
                                              &errorCode, &errorOffset, compileContext) else {
            throw RegexError(message: Self.message(for: errorCode), patternOffset: errorOffset)
        }
        code = compiled

        var captures: UInt32 = 0
        pcre2_pattern_info_16(code, UInt32(PCRE2_INFO_CAPTURECOUNT), &captures)
        groupCount = Int(captures)
    }

    deinit {
        pcre2_code_free_16(code)
    }

    // MARK: - 検索

    // ⚠️ 検索系はすべて `throws`（ステップ340）。パターンが複雑すぎて PCRE2 が上限（試行 1000万回など）を
    //    超えたら RegexError を投げる。以前は**黙って打ち切り、途中までの結果を返していた**＝
    //    `X|(a|aa)+$` で本来3件の X が1件、検索パネル「すべて置換」は一部だけ置換して「1件置換」と出ていた。

    /// location（UTF-16オフセット）以降で最初のマッチを返す。「次を検索」用
    func firstMatch(in text: String, from location: Int = 0) throws -> Match? {
        try scan(Array(text.utf16), from: location, single: true).first
    }

    /// 全マッチを返す。「すべてハイライト/すべて置換」用
    func allMatches(in text: String) throws -> [Match] {
        try scan(Array(text.utf16), from: 0, single: false)
    }

    /// location 以降で最初のマッチを返す（UTF-16 配列版）。理由は下の `allMatches(in units:)` と同じ
    func firstMatch(in units: [UInt16], from location: Int = 0) throws -> Match? {
        try scan(units, from: location, single: true).first
    }

    /// 全マッチを返す（UTF-16 配列版）。**同じ subject に対して他の API も呼ぶ場合はこちらを使う**
    /// ＝配列化を1回で済ませられる（`Array(text.utf16)` は subject 長に比例し、
    /// `textView.string` のような遅延ブリッジ NSString ではさらに数倍重い。ステップ185）。
    func allMatches(in units: [UInt16]) throws -> [Match] {
        try scan(units, from: 0, single: false)
    }

    /// 長さ1以上の最初のマッチ（PCRE2_NOTEMPTY）。「何か当たるか」の判定用＝`^` や `x*` のような
    /// 空マッチを「検出」と数えない（チェックの一覧が空マッチを除くのと揃える。ステップ338）。
    func firstNonEmptyMatch(in units: [UInt16]) throws -> Match? {
        try scan(units, from: 0, single: true, baseOptions: PCRE2_NOTEMPTY).first
    }

    private func scan(_ units: [UInt16], from: Int, single: Bool,
                      baseOptions: UInt32 = 0) throws -> [Match] {
        guard from >= 0, from <= units.count else { return [] }
        guard let matchData = pcre2_match_data_create_from_pattern_16(code, nil) else {
            throw RegexError(message: Self.message(for: PCRE2_ERROR_NOMEMORY), patternOffset: nil)
        }
        defer { pcre2_match_data_free_16(matchData) }

        var results: [Match] = []
        var start = from
        // NO_UTF_CHECK 前提: 開始位置がサロゲートペアの中なら次の境界へ送る
        // （従来は PCRE2 が BADUTFOFFSET を返して黙って空を返していた）。
        if start < units.count, UTF16.isTrailSurrogate(units[start]) { start += 1 }
        var matchOptions: UInt32 = 0

        while start <= units.count {
            // Swift の String.utf16 は常に妥当な UTF-16 なので PCRE2 の UTF 再検査は省く。
            // 省かないとマッチのたびに subject 全体が検査され O(文字数×マッチ数) になる
            // （605KB・20万マッチの実測で 44秒 → 0.04秒。HANDOFF ステップ180）。
            let rc = pcre2_match_16(code, units, units.count, start,
                                    matchOptions | baseOptions | PCRE2_NO_UTF_CHECK, matchData, nil)
            if rc == PCRE2_ERROR_NOMATCH {
                if matchOptions == 0 { break }
                // 空マッチ直後のアンカー付き再試行が不発 → 通常再開のため位置を進める。
                if newlineIsCRLFAware, start + 1 < units.count,
                   units[start] == 0x000D, units[start + 1] == 0x000A {
                    // CRLF を割らない。CR と LF の間から再開すると、ANYCRLF では
                    // その LF も行末と認識され ^ $ に余分なマッチが出るため、ペアごと飛ばす。
                    start += 2
                } else {
                    // 1文字進めて通常再開（サロゲートペアを割らない）
                    start += 1
                    if start < units.count, UTF16.isTrailSurrogate(units[start]) { start += 1 }
                }
                matchOptions = 0
                continue
            }
            // マッチ上限超過などの実行時エラー＝途中までの結果は返さない（取りこぼしを黙って渡さない）
            if rc < 0 { throw RegexError(message: Self.message(for: rc), patternOffset: nil) }

            let ovector = pcre2_get_ovector_pointer_16(matchData)!
            let unset = Int(bitPattern: UInt.max) // PCRE2_UNSET
            var groups: [NSRange?] = []
            for i in 0...groupCount {
                if i < Int(rc), ovector[2 * i] != unset {
                    let (s, e) = (ovector[2 * i], ovector[2 * i + 1])
                    groups.append(NSRange(location: s, length: e - s))
                } else {
                    groups.append(nil)
                }
            }
            let whole = groups[0] ?? NSRange(location: start, length: 0)
            results.append(Match(range: whole, groups: groups))
            if single { break }

            if whole.length == 0 {
                // 空マッチ: 同じ位置での無限ループを防ぐため、次はアンカー＋空マッチ禁止で試す
                start = whole.location
                matchOptions = PCRE2_NOTEMPTY_ATSTART | PCRE2_ANCHORED
            } else {
                start = whole.location + whole.length
                matchOptions = 0
            }
        }
        return results
    }

    // MARK: - 置換

    /// テンプレート置換。`$1` `${name}` と `\U…\E`（大文字化）等の PCRE2 拡張記法が使える。
    /// 戻り値は置換後の全文と置換件数
    func replacingMatches(in text: String, withTemplate template: String,
                          replaceAll: Bool = true) throws -> (result: String, count: Int) {
        let units = Array(text.utf16)
        let replacement = Array(template.utf16)
        let options: UInt32 = PCRE2_SUBSTITUTE_EXTENDED
            | PCRE2_SUBSTITUTE_UNSET_EMPTY // 未参加グループは空文字扱い（エラーにしない）
            | PCRE2_SUBSTITUTE_OVERFLOW_LENGTH
            | PCRE2_NO_UTF_CHECK // subject/replacement は Swift 由来＝妥当な UTF-16（scan と同じ理由）
            | (replaceAll ? PCRE2_SUBSTITUTE_GLOBAL : 0)

        var outputLength = units.count + units.count / 2 + 64
        while true {
            var buffer = [UInt16](repeating: 0, count: outputLength)
            var written = outputLength
            let rc = pcre2_substitute_16(code, units, units.count, 0, options,
                                         nil, nil, replacement, replacement.count,
                                         &buffer, &written)
            if rc == PCRE2_ERROR_NOMEMORY { outputLength = written; continue }
            if rc < 0 { throw RegexError(message: Self.message(for: rc), patternOffset: nil) }
            return (String(utf16CodeUnits: buffer, count: written), Int(rc))
        }
    }

    /// text 中の location から始まる最初のマッチに対する「置換文字列だけ」を返す
    /// （PCRE2_SUBSTITUTE_REPLACEMENT_ONLY）。全文＋マッチ位置で展開するのは、
    /// 後読み・先読みがマッチ範囲の外（元テキストの文脈）を参照できるようにするため。
    /// エディタの「1件だけ置換」「すべて置換（後ろから適用）」がこれを使う。
    func replacementString(in text: String, template: String, matchAt location: Int) throws -> String {
        try replacementString(in: Array(text.utf16), templateUnits: Array(template.utf16),
                              matchAt: location)
    }

    /// 上の UTF-16 配列版。**マッチごとに繰り返し呼ぶ「すべて置換」は必ずこちらを使う**
    /// ＝subject とテンプレートの配列化をループの外で1回だけ行うため。
    /// String 版をループ内で呼ぶと O(subject長 × マッチ数) になる（325KB・15,924件で 138秒。ステップ185）。
    func replacementString(in units: [UInt16], templateUnits: [UInt16],
                           matchAt location: Int) throws -> String {
        // テンプレートに `$`（参照）も `\`（\U 等の拡張記法）も無ければ展開結果は字義どおり＝
        // PCRE2 を呼ぶまでもない。空の置換欄・素の文字列が大半なので早道を用意する。
        if !templateUnits.contains(where: { $0 == 0x24 || $0 == 0x5C }) {
            return String(utf16CodeUnits: templateUnits, count: templateUnits.count)
        }
        let replacement = templateUnits
        let options: UInt32 = PCRE2_SUBSTITUTE_EXTENDED
            | PCRE2_SUBSTITUTE_UNSET_EMPTY
            | PCRE2_SUBSTITUTE_OVERFLOW_LENGTH
            | PCRE2_NO_UTF_CHECK // location はマッチ開始位置＝文字境界（scan と同じ理由）
            | PCRE2_SUBSTITUTE_REPLACEMENT_ONLY

        var outputLength = templateUnits.count * 2 + 256
        while true {
            var buffer = [UInt16](repeating: 0, count: outputLength)
            var written = outputLength
            let rc = pcre2_substitute_16(code, units, units.count, location, options,
                                         nil, nil, replacement, replacement.count,
                                         &buffer, &written)
            if rc == PCRE2_ERROR_NOMEMORY { outputLength = written; continue }
            if rc < 0 { throw RegexError(message: Self.message(for: rc), patternOffset: nil) }
            return String(utf16CodeUnits: buffer, count: written)
        }
    }

    // MARK: -

    private static func message(for errorCode: Int32) -> String {
        // 上限超え3種は「パターンが複雑すぎる」の一言に（PCRE2 の英語 "match limit exceeded" 等では
        // 何をすればよいか分からない）。検索パネル・チェックパネル・整形が同じ文言になる（ステップ340）。
        switch errorCode {
        case PCRE2_ERROR_MATCHLIMIT, PCRE2_ERROR_DEPTHLIMIT, PCRE2_ERROR_HEAPLIMIT:
            return String(localized: "The pattern is too complex for this text, so the search was stopped partway.")
        default:
            break
        }
        var buffer = [UInt16](repeating: 0, count: 256)
        let length = pcre2_get_error_message_16(errorCode, &buffer, buffer.count)
        guard length > 0 else { return "PCRE2 error \(errorCode)" }
        return String(utf16CodeUnits: buffer, count: Int(length))
    }
}

extension PCRE2Regex.RegexError {

    /// パターンエラーの表示用メッセージと、パターン内で選択して示すべき範囲
    /// （検索パネル・行エディタ・確認パネルの編集シートで共通の流儀）。
    /// エラー位置（patternOffset）が無い、またはパターンが空なら selection は nil。
    /// ⚠️ 「閉じ括弧が無い」等はパターンを最後まで読んで発覚するため erroroffset＝パターン長
    ///    （末尾）になる。ゼロ長選択は見えないので、その場合は最後の1文字を選択して示す。
    /// 位置表示は文字数ベース・1始まり（UTF-16単位のままだとサロゲートで人間の数えとずれる）。
    func displayMessageAndSelection(inPattern pattern: NSString)
        -> (message: String, selection: NSRange?) {
        guard let offset = patternOffset, pattern.length > 0 else {
            return (String(localized: "Pattern error: \(message)"), nil)
        }
        let utf16Offset = min(offset, pattern.length)
        let selection = utf16Offset < pattern.length
            ? pattern.rangeOfComposedCharacterSequence(at: utf16Offset)
            : pattern.rangeOfComposedCharacterSequence(at: pattern.length - 1)
        let position = pattern.substring(to: selection.location).count + 1
        return (String(localized: "Pattern error at \(position): \(message)"), selection)
    }
}
