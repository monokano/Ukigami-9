//
//  FormattingEngine.swift
//  Ukigami
//
//  整形エンジン（Swift版整形パネル仕様.md §5。変換内容は Xojo 版 runUserSet/FormattingMethods に忠実）。
//  - 正規表現は同梱 PCRE2（PCRE2Regex は非リテラル時 MULTILINE でコンパイルされる＝ ^ $ は行単位）。
//    改行規約は `regexOptions`＝ANYCRLF（LF・CR・CRLF）。検索パネル・チェックパネルと同じ「行」の定義。
//  - 各ステップは置換・削除の適用回数を返す（実行後の「N 箇所変更」内訳に使う）。
//  - Xojo 版のディスパッチ漏れ（AdobeIVS → 互換漢字が無処理になるバグ）は修正して実装。
//  - CheckupWarningChar は checkupCommon クロージャ（確認パネルの一括判定）を注入して実行する。
//    未注入（CLI ハーネス等）なら従来どおりスキップ。検出時のパネル表示は呼び出し側（UI）が行う。
//    どのチェックリストで判定するかはステップ側の指定（checkupListID/Name。空＝選択中のリスト）で、
//    解決はクロージャの中＝UI 側の仕事（エンジンは CheckupStore を知らない）。
//

import Foundation

struct FormattingEngine {

    /// CheckupWarningChar ステップの一括判定（確認パネルの CheckupCommon 相当）。
    /// UI 側（FormatPanelController）が注入する。プロパティ自体が nil なら該当ステップはスキップ。
    /// 引数＝(本文, チェックリストID, チェックリスト名)。**戻り値の nil は
    /// 「指定されたチェックリストが見つからない」**＝判定していない（`.checkupListMissing`）。
    var checkupCommon: ((String, UUID?, String) -> Bool?)?

    /// 整形の正規表現（検索置換行の PCRE2 と組み込み項目の内部パターン）に共通のオプション。
    /// **LF・CR・CRLF のいずれも改行**＝`^`/`$` がどの行末にも効き、`.` は CR も LF も拾わない
    /// （Xojo 版 makeRegExMBS の NewLineAnyCRLF=true。検索パネル・`CheckupEngine.regexOptions` と同じ）。
    /// ⚠️ ステップ331 まで未指定＝PCRE2 の既定（LF だけ）だった。CRLF の本文では「行末: 空白を削除」が
    /// 最終行にしか効かず、`^(.+)$` が CR を巻き込んでいた（検索パネルとは結果が違った）。
    /// LF だけの本文では結果は1文字も変わらない（実データ 152 通りで確認）。
    /// ※ パターンに `\n` を直接書いた行は、CRLF・CR の本文には当たらないまま（Xojo 版と同じ。`\R` なら当たる）。
    static let regexOptions: PCRE2Regex.Options = [.newlineAnyCRLF]

    // MARK: 結果

    enum StepOutcome {
        /// テキストが変わったか（置換あり/なし）。件数は数えない＝ステップ種別ごとに単位が
        /// 違い合計に意味がなく、perl は件数自体が取れないため。実行前後の比較で一律に判定する。
        case replaced(Bool)
        /// CheckupWarningChar＝特定文字の有無（true なら呼び出し側が確認パネルを表示する）
        case checkup(found: Bool)
        /// CheckupWarningChar で**指定されたチェックリストが見つからない**（＝判定していない）。
        /// 黙って選択中のリストで代用すると意図しないリストでチェックしたことになるため、
        /// 実行せずにこの結果を返す（2026-08-03 ユーザー確定）。
        case checkupListMissing
        /// スキップ（CheckupWarningChar で判定クロージャ未注入のとき）
        case skipped
    }

    struct StepReport {
        let name: String
        let outcome: StepOutcome
    }

    struct RunResult {
        var text: String
        var reports: [StepReport] = []
    }

    /// ステップ実行中のエラー（正規表現の構文エラーなど）。どのステップかを添えて表示する。
    struct StepError: LocalizedError {
        let stepName: String
        let message: String
        var errorDescription: String? {
            String(localized: "Step “\(stepName)”: \(message)")
        }
    }

    // MARK: - 実行（Xojo 版 runUserSet 相当）

    /// steps を上から順に適用する。`resolveUserSet` は入れ子参照の**保存済み**ステップ列を返すこと
    /// （ドラフトは使わない＝「見えている状態を実行する」原則。仕様 §2.3）。
    func run(text: String, steps: [FormatStep],
             resolveUserSet: (UUID) -> [FormatStep]?) throws -> RunResult {
        var result = RunResult(text: text)
        guard !text.isEmpty else { return result }

        for step in steps where step.isEnabled {
            let outcome = try apply(step, to: &result.text, resolveUserSet: resolveUserSet, depth: 0)
            result.reports.append(StepReport(name: stepDisplayName(step, resolveUserSet: resolveUserSet),
                                             outcome: outcome))
        }
        return result
    }

    private func stepDisplayName(_ step: FormatStep,
                                 resolveUserSet: (UUID) -> [FormatStep]?) -> String {
        if case .userSet(let ref) = step.kind, step.name.isEmpty {
            // 参照先セット名は Store に聞かないと分からないが、エンジンは Store を知らない。
            // 解決可否だけで「削除済み」を出し分ける（正式な名前解決は UI 側表示で行う）。
            return resolveUserSet(ref) != nil
                ? FormatStep.localizedKindName(.userSet(ref))
                : String(localized: "User set deleted")
        }
        return step.displayName()
    }

    // MARK: - 1 ステップの適用

    private static let maxUserSetDepth = 10

    private func apply(_ step: FormatStep, to text: inout String,
                       resolveUserSet: (UUID) -> [FormatStep]?, depth: Int) throws -> StepOutcome {
        // 確認項目はテキストを変えない＝前後比較の対象外（検出の有無を返す）
        if case .builtin(.checkupWarningChar) = step.kind {
            // ⚠️ **入れ子参照（UserSet）の中では実行しない**（ユーザー確定 2026-09-01・ステップ286）。
            // 入れ子ステップの結果は親の reports に出ない＝検出してもチェックパネルは開かないので、
            // 判定しても結果を捨てるだけ（そのぶん全文走査のコストだけ払っていた）。整形仕様 §16.3。
            guard depth == 0 else { return .skipped }
            guard let checkupCommon else { return .skipped }
            guard let found = checkupCommon(text, step.checkupListID, step.checkupListName) else {
                return .checkupListMissing
            }
            return .checkup(found: found)
        }
        let before = text
        do {
            try mutate(step, in: &text, resolveUserSet: resolveUserSet, depth: depth)
        } catch let error as PCRE2Regex.RegexError {
            // 内部パターンの走査エラー（複雑すぎる等。ステップ340）にもステップ名を添える
            throw StepError(stepName: step.displayName(), message: error.message)
        }
        // `!=` は正準等価＝NFC 合成だけの変化を「変化なし」と誤判定する（literallyEqual 参照）
        return .replaced(!Self.literallyEqual(text, before))
    }

    /// 1 ステップの変換本体（置換あり/なしの判定は呼び出し側 `apply` が前後比較で行う）。
    private func mutate(_ step: FormatStep, in text: inout String,
                        resolveUserSet: (UUID) -> [FormatStep]?, depth: Int) throws {
        switch step.kind {

        case .findReplace(.plain):
            guard !step.find.isEmpty else { return }
            _ = replaceLiteral(in: &text, find: step.find, replacement: step.replace,
                               ignoresCase: step.ignoresCase)

        case .findReplace(.pcre):
            guard !step.find.isEmpty else { return }
            do {
                var options = Self.regexOptions
                if step.ignoresCase { options.insert(.caseInsensitive) }
                let regex = try PCRE2Regex(pattern: step.find, options: options)
                let (replaced, _) = try regex.replacingMatches(in: text,
                                                               withTemplate: step.replace)
                text = replaced
            } catch let error as PCRE2Regex.RegexError {
                throw StepError(stepName: step.displayName(), message: error.message)
            }

        case .findReplace(.perl):
            guard !step.find.isEmpty else { return }
            text = try runPerl(script: step.find, input: text, stepName: step.displayName())

        case .alphabetFullUpTo(let n):
            _ = alphabetAllProp(&text)
            _ = try convertBoundedRuns(in: &text, runPattern: "[a-zA-Z]{1,\(n)}",
                                       transform: Self.toFullWidthAlnum)

        case .userSet(let ref):
            guard depth < Self.maxUserSetDepth, let nestedSteps = resolveUserSet(ref) else {
                return   // 参照先なし（削除済み）や過剰な入れ子は無処理
            }
            for nested in nestedSteps where nested.isEnabled {
                _ = try apply(nested, to: &text, resolveUserSet: resolveUserSet, depth: depth + 1)
            }

        case .builtin(let builtin):
            try applyBuiltin(builtin, to: &text, stepName: step.displayName())
        }
    }

    private func applyBuiltin(_ kind: BuiltinKind, to text: inout String,
                              stepName: String) throws {
        switch kind {

        case .composeNFC:
            text = Self.safeNFC(text)

        case .checkupWarningChar:
            // ここには来ない（テキストを変えないため apply 側で前後比較の前に処理する）。
            break

        case .bolDeleteWhitespaces:
            _ = try regexReplace(in: &text,
                pattern: "^" + FormattingTables.defaultWhitespaces + "+",
                template: "", stepName: stepName)

        case .bolReplaceWhiteWithFullOne:
            _ = try regexReplace(in: &text,
                pattern: "^" + FormattingTables.defaultWhitespaces + "+",
                template: "　", stepName: stepName)

        case .eolDeleteWhitespaces:
            _ = try regexReplace(in: &text,
                pattern: FormattingTables.defaultWhitespaces + "+$",
                template: "", stepName: stepName)

        case .katakanaAllFull:
            _ = replaceTable(in: &text,
                             from: FormattingTables.hankakuKana,
                             to: FormattingTables.zenkakuKana)

        case .kanaFixDakutenHandakuten:
            _ = replaceTable(in: &text,
                             from: FormattingTables.kanaSeparatedDakuten,
                             to: FormattingTables.kanaComposedDakuten)

        case .digitFixCircled:
            _ = replaceTable(in: &text,
                             from: FormattingTables.circledDigitsSansSerif,
                             to: FormattingTables.circledDigitsJapanese)

        case .bracketAllFull:
            _ = replaceTable(in: &text, from: "( ) [ ] { }",
                             to: "（ ） ［ ］ ｛ ｝")

        case .bracketAllProp:
            _ = replaceTable(in: &text, from: "（ ） ［ ］ ｛ ｝",
                             to: "( ) [ ] { }")

        case .bracketDelWhiteAround:
            let white = FormattingTables.defaultWhitespaces
            let leftBracket = "(" + FormattingTables.defaultFullWidthLeftBrackets + ")"
            let rightBracket = "(" + FormattingTables.defaultFullWidthRightBrackets + ")"
            for pattern in [white + "+" + leftBracket, leftBracket + white + "+",
                            white + "+" + rightBracket, rightBracket + white + "+"] {
                _ = try regexReplace(in: &text, pattern: pattern, template: "$1",
                                     stepName: stepName)
            }

        case .alphabetAllProp:
            _ = alphabetAllProp(&text)

        case .alphabetAllFull:
            _ = replaceTable(in: &text,
                             from: FormattingTables.hankakuAlfa,
                             to: FormattingTables.zenkakuAlfa)

        case .digitAllProp:
            _ = replaceTable(in: &text, from: Self.zenkakuDigits,
                             to: Self.hankakuDigits)

        case .digitAllFull:
            _ = replaceTable(in: &text, from: Self.hankakuDigits,
                             to: Self.zenkakuDigits)

        case .digitOnlyOneFull:
            _ = replaceTable(in: &text, from: Self.zenkakuDigits, to: Self.hankakuDigits)
            _ = try convertBoundedRuns(in: &text, runPattern: "[0-9]",
                                       transform: Self.toFullWidthAlnum)

        case .digitOnlyTwoProp:
            _ = replaceTable(in: &text, from: Self.zenkakuDigits, to: Self.hankakuDigits)
            _ = try convertBoundedRuns(in: &text, runPattern: "[0-9]",
                                       transform: Self.toFullWidthAlnum)
            _ = try convertBoundedRuns(in: &text, runPattern: "[0-9]{3,}",
                                       transform: Self.toFullWidthAlnum)

        case .waoukanDelSpace:
            // チェック既定項目「和欧間の欧文スペース」と共通定義（ステップ252）。
            // 全角側にタブだけ足す＝タブを全角文字と同格の「境界」として扱う（旧実装からの踏襲。
            // FormattingTables.swift 冒頭の注記2参照）。
            // 旧実装（負の lookaround の2パス）と違い、両側とも正の lookaround なので
            // 行頭・行末のスペースには反応しない（そこは行頭/行末の空白削除の守備範囲）。
            let full = "[\\x{0009}" + FormattingTables.waoukanFullWidthBody + "]"
            let prop = FormattingTables.waoukanProportional
            _ = try regexReplace(in: &text,
                pattern: "(?<=" + full + ") +(?=" + prop + ")|(?<=" + prop + ") +(?=" + full + ")",
                template: "", stepName: stepName)

        // 改ページ（FF）→空行。Word の改ページがテキスト化されたもの。
        case .pageBreakToEmptyLine:
            _ = replacePairs(in: &text, pairs: [("\u{000C}", "\n\n")])

        // 段落内改行→改行。同じ役割を担う文字をまとめて処理する
        // （LS=Word .txt 書き出し・TextEdit、VT=Word コピー＆ペースト。InDesign は LF＝処理不要）。
        case .softLineBreakToLineBreak:
            _ = replacePairs(in: &text, pairs: [("\u{2028}", "\n"),
                                                ("\u{000B}", "\n")])

        // 改行系文字をすべて改行（LF）にする。改ページ（FF）だけは空行にする。
        // 実装は `Self.allBreaksToLineBreak`＝ツールメニュー ⌥⇧⌘L との**共通実装**
        // （対象文字・順序の理由はそちらのコメントに書いてある。ステップ225／226）。
        case .allBreaksToLineBreak:
            text = Self.allBreaksToLineBreak(text)

        case .mergeDuplicateRows:
            _ = mergeDuplicateRows(&text)

        // 実装は `Self.resolvingCJKRadicals`（⚠️ ステップ275 でチェックパネル側の
        // 「チェック時に…解決する」が廃止され、**いまの呼び手は整形項目だけ**）。
        case .resolveCJKRadical:
            text = Self.resolvingCJKRadicals(text)

        case .compatToSVS:
            _ = replacePairs(in: &text, pairs: Self.svsPairs.map { ($0.1, $0.0) })

        case .svsToCompat:
            _ = replacePairs(in: &text, pairs: Self.svsPairs)

        case .compatToAdobeIVS:
            _ = replacePairs(in: &text, pairs: Self.ivsPairs)

        case .adobeIVSToCompat:
            // Xojo 版はディスパッチ漏れで無処理だった（仕様 ★）。逆引きを正しく実装する。
            _ = replacePairs(in: &text, pairs: Self.ivsPairs.map { ($0.1, $0.0) })

        // 実装は `Self.resolvingVerticalPunctuation`（呼び手は整形項目だけ＝上と同じ理由）。
        case .resolveVerticalPunctuation:
            text = Self.resolvingVerticalPunctuation(text)
        }
    }

    // MARK: - 置換プリミティブ

    /// 単純検索置換（Xojo ReplaceFastAllB / ReplaceFastAll 相当）。戻り値は置換件数。
    private func replaceLiteral(in text: inout String, find: String, replacement: String,
                                ignoresCase: Bool) -> Int {
        let mutable = NSMutableString(string: text)
        var options: NSString.CompareOptions = [.literal]
        if ignoresCase { options.insert(.caseInsensitive) }
        let count = mutable.replaceOccurrences(of: find, with: replacement, options: options,
                                               range: NSRange(location: 0, length: mutable.length))
        if count > 0 { text = mutable as String }
        return count
    }

    /// 空白区切りの対応表を先頭から順に適用する（順序に意味がある＝カナの濁点合成など）。
    private func replaceTable(in text: inout String, from: String, to: String) -> Int {
        replacePairs(in: &text, pairs: Array(zip(from.split(separator: " ").map(String.init),
                                                 to.split(separator: " ").map(String.init))))
    }

    private func replacePairs(in text: inout String, pairs: [(String, String)]) -> Int {
        var count = 0
        for (find, replacement) in pairs {
            count += replaceLiteral(in: &text, find: find, replacement: replacement,
                                    ignoresCase: false)
        }
        return count
    }

    /// PCRE2 での全置換（MULTILINE・ANYCRLF。エンジン内部パターン用）。戻り値は置換件数。
    private func regexReplace(in text: inout String, pattern: String, template: String,
                              stepName: String) throws -> Int {
        do {
            let regex = try PCRE2Regex(pattern: pattern, options: Self.regexOptions)
            let (replaced, count) = try regex.replacingMatches(in: text, withTemplate: template)
            text = replaced
            return count
        } catch let error as PCRE2Regex.RegexError {
            // エンジン内部パターンのコンパイルに失敗した場合。どのステップかを添えて伝える。
            throw StepError(stepName: stepName, message: error.message)
        }
    }

    /// 「行境界または全角文字」に挟まれた runPattern（英字・数字の連なり）だけを変換する。
    /// Xojo 版の 4 パターン（^…$ / ^…全角 / 全角…$ / 全角…全角）ループと等価。
    private func convertBoundedRuns(in text: inout String, runPattern: String,
                                    transform: (String) -> String) throws -> Int {
        let fullWidth = FormattingTables.defaultFullWidthChars
        let pattern = "(?:^|(?<=" + fullWidth + "))(?:" + runPattern + ")(?=" + fullWidth + "|$)"
        let regex = try PCRE2Regex(pattern: pattern, options: Self.regexOptions)
        let matches = try regex.allMatches(in: text)   // 最後まで走査できなければ throw（ステップ340）
        guard !matches.isEmpty else { return 0 }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let original = mutable.substring(with: match.range)
            mutable.replaceCharacters(in: match.range, with: transform(original))
        }
        text = mutable as String
        return matches.count
    }

    /// アルファベットすべて半角（全角→半角）。
    private func alphabetAllProp(_ text: inout String) -> Int {
        replaceTable(in: &text, from: FormattingTables.zenkakuAlfa,
                     to: FormattingTables.hankakuAlfa)
    }

    // MARK: - 個別処理

    /// 重複行をまとめる（隣接する同一行のみ圧縮。Xojo 版と同じく改行は LF に正規化される）。
    private func mergeDuplicateRows(_ text: inout String) -> Int {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        guard lines.count > 1 else { return 0 }
        var removed = 0
        for index in stride(from: lines.count - 1, through: 1, by: -1)
        where lines[index] == lines[index - 1] {
            lines.remove(at: index)
            removed += 1
        }
        text = lines.joined(separator: "\n")
        return removed
    }

    /// Perl ステップの実行時間の上限（秒）。ユーザー確定 2026-10-21（ステップ335）＝実測の最悪
    /// （2.2MB に「括弧付き数字→括弧数字」で 3.1 秒）の約3倍。待つ間はメインスレッドが止まる＝長くしない。
    private static let perlTimeoutSeconds = 10

    /// perl -CIO -Mutf8 -pe '<script>' に標準入力でテキストを渡す（Xojo 版 Shell 実行の置き換え）。
    private func runPerl(script: String, input: String, stepName: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-CIO", "-Mutf8", "-pe", script]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // 書き込み口は SIGPIPE を出さない（ステップ335）。perl が入力を読み切る前に終わると（構文エラー・
        // 途中の exit・下のタイムアウト）、残りの書き込みで SIGPIPE が飛び**浮紙ごと即終了**していた
        // （64KB 超の本文で再現。終了コード141）。これで書き込みは EPIPE のエラーとして返る。
        _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        do {
            try process.run()
        } catch {
            throw StepError(stepName: stepName, message: error.localizedDescription)
        }
        // 大きな入力でもデッドロックしないよう、書き込みは別スレッドで行う。
        // 例外を投げる版の write(contentsOf:) を使う＝EPIPE で ObjC 例外にならない（旧 write(_:) は落ちる）。
        let inputData = Data(input.utf8)
        DispatchQueue.global().async {
            let handle = stdinPipe.fileHandleForWriting
            try? handle.write(contentsOf: inputData)
            try? handle.close()
        }
        // stdout と stderr は別スレッドで並行して読み切る（ステップ332）。stdout を読み切ってから stderr を
        // 読む順だと、perl が stderr にパイプの容量（64KB）以上書いた時点で互いに相手を待って止まる
        // （警告を毎行出すスクリプト×5000行で再現。メインスレッドなのでアプリごと固まっていた）。
        let outputBuffer = PipeReadBuffer()
        let errorBuffer = PipeReadBuffer()
        let reads = DispatchGroup()
        for (pipe, buffer) in [(stdoutPipe, outputBuffer), (stderrPipe, errorBuffer)] {
            reads.enter()
            DispatchQueue.global().async {
                buffer.data = pipe.fileHandleForReading.readDataToEndOfFile()
                reads.leave()
            }
        }
        // 終わらないスクリプト（無限ループ等）で固まり続けないよう、上限を超えたら止める（ステップ335）。
        // まず SIGTERM、2 秒たっても読み終わらなければ SIGKILL（パイプは perl の終了で閉じる）。
        if reads.wait(timeout: .now() + .seconds(Self.perlTimeoutSeconds)) == .timedOut {
            process.terminate()
            if reads.wait(timeout: .now() + .seconds(2)) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
            }
            process.waitUntilExit()
            throw StepError(stepName: stepName, message: String(
                localized: "perl did not finish within \(Self.perlTimeoutSeconds) seconds, so it was stopped. The text was not changed."))
        }
        let outputData = outputBuffer.data
        let errorData = errorBuffer.data
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8) ?? ""
            throw StepError(stepName: stepName,
                            message: message.isEmpty
                                ? String(localized: "perl exited with an error.") : message)
        }
        return String(data: outputData, encoding: .utf8) ?? input
    }

    /// コード単位（UTF-16）での完全一致比較。Swift の `String ==` は正準等価で比較するため、
    /// NFC 合成のように「正準等価のまま表現だけ変わる」変化を検出できない
    /// （"フ U+30D5 + U+309A" == "プ U+30D7" が true）。変化の有無の判定は必ずこちらを使う。
    nonisolated static func literallyEqual(_ a: String, _ b: String) -> Bool {
        a.utf16.elementsEqual(b.utf16)
    }

    /// 改行系文字をすべて LF にする。**改ページ（FF）だけは空行**にする。
    ///
    /// 整形項目「改行系文字　すべて改行に」（`.allBreaksToLineBreak`）と
    /// ツールメニュー「すべての改行系文字をLFにする」（⌥⇧⌘L）の**共通実装**
    /// ＝片方だけ直して挙動がずれるのを防ぐ（ステップ226。それ以前は別実装だった）。
    ///
    /// 対象＝Unicode 標準 §5.8 Table 5-1 の newline characters（`CharacterSet.newlines` と同じ範囲）。
    /// **FS/GS/RS（U+001C–U+001E）は含めない**＝規格上の行の区切りではなくデータ由来の分離文字のため
    /// （ユーザー判断 2026-08-04）。TAB・全角スペースも対象外。
    ///
    /// ⚠️ **順序に意味がある**:
    ///  1. CRLF を最初に潰す。CR と LF を独立に置換すると CRLF が空行になる
    ///     （＝Windows テキストが全行空行になる事故）。
    ///  2. FF 以外をすべて LF にしてから最後に FF を処理する
    ///     ＝FF の前後の改行が LF に揃うので、literal の「長い順」置換で足りる。
    ///  3. FF は前後の既存改行を吸って**必ず空行1つ**にする。
    ///     既存の `.pageBreakToEmptyLine` は素の FF→"\n\n" なので、FF が単独行だと空行が2つになる
    ///     ＝**そちらとはここだけ意図的に挙動が違う**（ユーザー判断 2026-08-04）。
    nonisolated static func allBreaksToLineBreak(_ text: String) -> String {
        var result = text
        for (find, replacement) in allBreaksToLineBreakPairs {
            let mutable = NSMutableString(string: result)
            let count = mutable.replaceOccurrences(
                of: find, with: replacement, options: [.literal],
                range: NSRange(location: 0, length: mutable.length))
            if count > 0 { result = mutable as String }
        }
        return result
    }

    /// 上の置換表。**並び順が仕様**（`allBreaksToLineBreak` のコメント参照）。
    nonisolated static let allBreaksToLineBreakPairs: [(String, String)] = [
        ("\r\n", "\n"),           // CRLF（必ず最初）
        ("\r", "\n"),             // CR
        ("\u{000B}", "\n"),       // VT（Word のコピー＆ペースト）
        ("\u{0085}", "\n"),       // NEL
        ("\u{2028}", "\n"),       // LS（Word .txt 書き出し・TextEdit）
        ("\u{2029}", "\n"),       // PS（段落区切り。空行にはしない）
        ("\n\u{000C}\n", "\n\n"), // 以下 FF＝改ページ。前後の改行を吸って空行1つに
        ("\n\u{000C}", "\n\n"),
        ("\u{000C}\n", "\n\n"),
        ("\u{000C}", "\n\n"),
    ]

    /// 改行系文字そのもの（LF・CR・VT・FF・NEL・LS・PS）。
    /// **`allBreaksToLineBreakPairs` が対象にするのと同じ範囲**＝FS/GS/RS（U+001C–U+001E）は含めない。
    /// （`allBreaksToLineBreakPairs` の find に現れるスカラーの和集合と一致する。
    ///  ステップ227 の CLI 検証で機械的に突き合わせている＝片方だけ増やすと検出される。）
    nonisolated static let lineSeparatorScalars: Set<Unicode.Scalar> = [
        "\u{000A}",  // LF
        "\u{000B}",  // VT
        "\u{000C}",  // FF（改ページ）
        "\u{000D}",  // CR
        "\u{0085}",  // NEL
        "\u{2028}",  // LS
        "\u{2029}",  // PS
    ]

    /// 改行系文字をすべて取り除く（⇧⌘−「選択範囲内の改行系文字を削除」）。
    ///
    /// **改ページ（FF）も削除する**（ユーザー判断 2026-08-04・ステップ227）。
    /// `allBreaksToLineBreak` と違って**順序を考えなくてよい**＝置換ではなく除去なので、
    /// CRLF を1単位で扱う必要がない（\r と \n を別々に落としても結果は同じ）。
    nonisolated static func removingLineSeparators(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { lineSeparatorScalars.contains($0) }) else {
            return text   // 対象が無ければ原文をそのまま返す（無駄な再構築をしない）
        }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !lineSeparatorScalars.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// 合成除外文字（互換漢字など）を避けて NFC を適用する（Xojo 版 NFC_Safety の再現）。
    /// 除外文字で区切った区間ごとに NFC し、除外文字そのものは触らない。
    /// nonisolated＝整形パネル（MainActor）と「開く時の合成」（nonisolated な UkigamiDocument.init）の
    /// 両方から呼べるようにする。
    nonisolated static func safeNFC(_ text: String) -> String {
        guard let regex = try? PCRE2Regex(pattern: FormattingTables.compositionExclusions) else {
            return text.precomposedStringWithCanonicalMapping
        }
        // 万一最後まで走査できなければ合成しない（全体を合成すると互換漢字まで変わる。ステップ340。
        // パターンは文字クラスだけなので実際には起きない）
        guard let matches = try? regex.allMatches(in: text) else { return text }
        guard !matches.isEmpty else { return text.precomposedStringWithCanonicalMapping }

        let nsText = text as NSString
        var result = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                let segment = nsText.substring(with: NSRange(location: cursor,
                                                             length: match.range.location - cursor))
                result += segment.precomposedStringWithCanonicalMapping
            }
            result += nsText.substring(with: match.range)   // 除外文字はそのまま
            cursor = match.range.upperBound
        }
        if cursor < nsText.length {
            result += nsText.substring(from: cursor).precomposedStringWithCanonicalMapping
        }
        return result
    }

    /// CJK部首補助（U+2E80–）・康煕部首（U+2F00–）を通常の漢字に解決する。
    ///
    /// 整形項目「漢字　CJK部首補助／康煕部首を解決」（`.resolveCJKRadical`）の実装。
    /// ⚠️ ステップ255 ではチェックパネルの「チェック時に…解決する」との共通実装だったが、
    /// **そちらはステップ275（2026-08-25）で設定・処理とも廃止**＝いまの呼び手は整形項目だけ。
    nonisolated static func resolvingCJKRadicals(_ text: String) -> String {
        replacingTable(in: text,
                       from: FormattingTables.cjkRadical,
                       to: FormattingTables.cjkIdeograph)
    }

    /// 縦組用約物（CJK Compatibility Forms 等の縦書き用字形）を通常の約物に解決する。
    /// 整形項目「約物　縦組用約物を解決」（`.resolveVerticalPunctuation`）の実装
    /// （チェックパネル側の呼び出しはステップ275 で廃止＝上と同じ）。
    nonisolated static func resolvingVerticalPunctuation(_ text: String) -> String {
        replacingTable(in: text,
                       from: FormattingTables.punctuationVertical,
                       to: FormattingTables.punctuationNormal)
    }

    /// 空白区切りの対応表を先頭から順に適用する（インスタンス側 `replaceTable` の nonisolated 版）。
    /// 置換は `.literal`＝正準等価で拾わない（`replaceLiteral` と同じ理由）。
    private nonisolated static func replacingTable(in text: String,
                                                   from: String, to: String) -> String {
        var result = text
        for (find, replacement) in zip(from.split(separator: " "), to.split(separator: " ")) {
            let mutable = NSMutableString(string: result)
            let count = mutable.replaceOccurrences(
                of: String(find), with: String(replacement), options: [.literal],
                range: NSRange(location: 0, length: mutable.length))
            if count > 0 { result = mutable as String }
        }
        return result
    }

    // MARK: - テーブル

    private nonisolated static let hankakuDigits = "0 1 2 3 4 5 6 7 8 9"
    private nonisolated static let zenkakuDigits = "０ １ ２ ３ ４ ５ ６ ７ ８ ９"

    /// 半角英数字 → 全角（挟まれ判定で戻すときの変換に使う）
    private nonisolated static let fullWidthAlnumMap: [Character: Character] = {
        var map: [Character: Character] = [:]
        let halves = (hankakuAlfaArray + hankakuDigits.split(separator: " ").map(String.init))
        let fulls = (zenkakuAlfaArray + zenkakuDigits.split(separator: " ").map(String.init))
        for (half, full) in zip(halves, fulls) {
            map[Character(half)] = Character(full)
        }
        return map
    }()

    private nonisolated static let hankakuAlfaArray =
        FormattingTables.hankakuAlfa.split(separator: " ").map(String.init)
    private nonisolated static let zenkakuAlfaArray =
        FormattingTables.zenkakuAlfa.split(separator: " ").map(String.init)

    private nonisolated static func toFullWidthAlnum(_ string: String) -> String {
        String(string.map { fullWidthAlnumMap[$0] ?? $0 })
    }

    /// SVS 対応表（列 0＝SVS 形〔基底漢字＋VS〕、列 1＝互換漢字）
    static let svsPairs: [(String, String)] = loadPairTable(resource: "SVSTable")

    /// IVS 対応表（列 0＝互換漢字、列 1＝Adobe-Japan1 IVS）
    static let ivsPairs: [(String, String)] = loadPairTable(resource: "IVSTable")

    private static func loadPairTable(resource: String) -> [(String, String)] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "tsv"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            NSLog("FormattingEngine: missing table resource \(resource).tsv")
            return []
        }
        return content.split(separator: "\n").compactMap { line in
            let columns = line.split(separator: "\t")
            guard columns.count == 2 else { return nil }
            return (String(columns[0]), String(columns[1]))
        }
    }
}

/// 別スレッドで読み切ったパイプの中身の受け渡し用（runPerl の stdout・stderr）。
/// 書くのは読み取り側のスレッドだけ・読むのは DispatchGroup の wait が成功した後だけ＝同時アクセスは起きない
/// （タイムアウトしたときは読まずに捨てる）。
private nonisolated final class PipeReadBuffer: @unchecked Sendable {
    var data = Data()
}
