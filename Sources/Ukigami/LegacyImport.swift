//
//  LegacyImport.swift
//  Ukigami
//
//  前バージョン（Xojo 版＝monokano/Ukigami8）設定の取り込み。
//  - 起動時の自動取り込みは廃止（2026-07-12 ユーザー確定）。各ストアの初回ロードは常に
//    同梱既定を展開し、前バージョン設定は設定移行ウィンドウ（MigrationWindowController）で
//    ユーザーが選択した項目だけを「追加」で取り込む（同梱既定は残す。勝手に取り込まない）。
//  - 取り込み元は monokano/Ukigami8 の一点固定（FormattingStore の決め事を踏襲。
//    Ukigami8.debug 等の派生フォルダは対象外）。
//  - LegacyRegexRepair: 前バージョンの PCRE ではリテラル扱いだった文字クラス内の
//    ハイフン（例: [\d-a]）が PCRE2 ではパターンエラーになるため、\- へ自動手当てする。
//

import Foundation
import os

// MARK: - 取り込み候補の読み込みと適用（設定移行ウィンドウのモデル側）

@MainActor
enum LegacyImport {

    // MARK: 取り込み元

    /// 前バージョンのデータフォルダ（既定の場所の一点固定）。
    static var legacyFolderURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("monokano", isDirectory: true)
            .appendingPathComponent("Ukigami8", isDirectory: true)
    }

    private static func legacyFileURL(_ name: String) -> URL {
        legacyFolderURL.appendingPathComponent(name)
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Ukigami", category: "LegacyImport")

    /// 前バージョンのファイルを読む。存在しなければ黙って nil。存在するのに読めなかったら
    /// エラーを記録して nil（「見つからない」と「読めない」を区別するため。2026-11-06
    /// 外部報告＝ダウンロード直後の初回起動で、案内は出るのに取り込み画面が「見つかりません」）。
    private static func readLegacyFile(_ name: String,
                                       recordingErrorsIn errors: inout [ReadError]) -> Data? {
        let url = legacyFileURL(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            logger.error("Failed to read \(url.path, privacy: .public): \(String(describing: error), privacy: .public)")
            errors.append(ReadError(fileName: name, message: error.localizedDescription))
            return nil
        }
    }

    /// 前バージョンの設定ファイルがひとつでもあるか（起動時の提案の条件）。
    static var hasLegacyData: Bool {
        ["Formatting.xml", "Stock.xml", "Checkup.xml"]
            .contains { FileManager.default.fileExists(atPath: legacyFileURL($0).path) }
    }

    // MARK: 起動時の案内（案内だけ。移行ウィンドウはいきなり出さない）

    private static let didOfferKey = "didOfferLegacyImport"

    /// 初回起動時に一度だけ、前バージョン設定があれば「後からいつでも取り込める」案内を出す。
    /// 移行ウィンドウをその場で開かない＝初回起動でいきなり選択を迫るとユーザーが慌てるため、
    /// いつでも・何度でも・アプリメニューから、の案内にとどめる（2026-07-12 ユーザー確定）。
    static func offerImportNoticeOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: didOfferKey) else { return }
        defaults.set(true, forKey: didOfferKey)
        guard hasLegacyData else { return }
        _ = UkigamiAlert.run(
            title: String(localized: "Ukigami 8 Settings Found"),
            message: String(localized: """
                You can import the settings from Ukigami 8 anytime by choosing \
                “Import Ukigami 8 Settings…” from the application menu. \
                You can select which items to import, and redo the import \
                as many times as you like.
                """),
            buttons: [String(localized: "OK")],
            style: .info)   // 警告ではなく案内（ユーザー指摘 2026-07-12）
    }

    // MARK: 取り込み候補

    struct FormattingCandidate {
        var set: FormatSet
        /// 浮紙9側に名前・内容が完全一致する項目が既にある（一覧でグレーアウト＝取り込み不可）
        var isDuplicate = false
    }

    struct StockCandidate {
        var step: FormatStep
        var isDuplicate = false
    }

    struct CheckupCandidate {
        var item: CheckupItem
        var isDuplicate = false
    }

    struct ReadError {
        var fileName: String
        var message: String
    }

    struct Candidates {
        /// 存在するのに読めなかったファイル（ウィンドウで「見つからない」と区別して示す）
        var readErrors: [ReadError] = []
        var formattingSets: [FormattingCandidate] = []
        var stockSteps: [StockCandidate] = []
        var checkupItems: [CheckupCandidate] = []
        /// ハイフン手当した正規表現の数（ウィンドウの注記に出す。重複＝グレーアウトで
        /// 取り込めない候補の分は数えない）
        var repairedRegexCount = 0
        /// 置換欄の `\0` を `$0` へ書き換えた行の数（同上・重複分は数えない。ステップ348）
        var rewrittenReplacementCount = 0

        var isEmpty: Bool {
            formattingSets.isEmpty && stockSteps.isEmpty && checkupItems.isEmpty
        }
    }

    /// 前バージョンのファイルを読んで取り込み候補を作る（この時点ではどのストアにも書かない）。
    /// PCRE 正規表現のハイフン手当はここで済ませる＝候補一覧に見えるものがそのまま入る。
    static func loadCandidates() -> Candidates {
        var result = Candidates()

        // 整形セット。取り込み先は常に「浮紙８整形セット」フォルダにまとめるので（ユーザー確定
        // 2026-07-12）、旧版の区切り線はここでは無視してセットを平らに並べるだけでよい。
        // RecentFormatting.xml の「未保存だった直近状態」は対応するセットのドラフトとして
        // 一緒に取り込む。
        if let data = readLegacyFile("Formatting.xml", recordingErrorsIn: &result.readErrors) {
            let items = FormattingStore.parseXojoFormattingXML(data: data)
            var candidates: [FormattingCandidate] = []
            for item in items {
                switch item {
                case .set(let set):
                    candidates.append(FormattingCandidate(set: set))
                case .group(let group):
                    candidates.append(contentsOf: group.sets.map { FormattingCandidate(set: $0) })
                case .separator:
                    break
                }
            }
            attachRecentDraft(to: &candidates)
            // 重複判定＝**同名の整形セットが浮紙9側にあるか**（内容は見ない・グループも無視）。
            // 同名セットの存在は完全に防止する大原則（Xojo 版踏襲・2026-07-12）のため、
            // 内容が違っても取り込ませない＝グレーアウト。
            let store = FormattingStore.shared
            for index in candidates.indices {
                var repairs = 0
                var rewrites = 0
                let saved = LegacyRegexRepair.repairing(candidates[index].set.savedSteps)
                candidates[index].set.savedSteps = saved.steps
                repairs += saved.repaired
                rewrites += saved.rewrittenReplacements
                if let draft = candidates[index].set.draftSteps {
                    let repairedDraft = LegacyRegexRepair.repairing(draft)
                    candidates[index].set.draftSteps = repairedDraft.steps
                    repairs += repairedDraft.repaired
                    rewrites += repairedDraft.rewrittenReplacements
                }
                if store.isSetNameTaken(candidates[index].set.name) {
                    candidates[index].isDuplicate = true
                } else {
                    result.repairedRegexCount += repairs
                    result.rewrittenReplacementCount += rewrites
                }
            }
            result.formattingSets = candidates
        }

        if let data = readLegacyFile("Stock.xml", recordingErrorsIn: &result.readErrors) {
            // ストックの重複判定は isEnabled を無視（パネル一覧に見えない差で
            // 「同じに見えるのにグレーにならない」を避ける）
            func normalized(_ step: FormatStep) -> FormatStep {
                var step = step
                step.isEnabled = true
                return step
            }
            let existing = StockStore.shared.steps.map(normalized)
            result.stockSteps = StockStore.parseXojoStockXML(data: data).map { step in
                let repaired = LegacyRegexRepair.repairing([step])
                let repairedStep = repaired.steps[0]
                let isDuplicate = existing.contains(normalized(repairedStep))
                if !isDuplicate {
                    result.repairedRegexCount += repaired.repaired
                    result.rewrittenReplacementCount += repaired.rewrittenReplacements
                }
                return StockCandidate(step: repairedStep, isDuplicate: isDuplicate)
            }
        }

        // 確認項目は Xojo 版のユーザー項目のみ候補にする（既定項目は v9 が同梱既定として
        // 展開済みで、取り込むと編集不可の重複になるため）。ON/OFF は引き継ぐ。
        if let data = readLegacyFile("Checkup.xml", recordingErrorsIn: &result.readErrors) {
            // v5（コピーモデル）＝重複判定は「アプリ内のどこかに同内容がある」＝
            // 全リスト（保存済み＋ドラフト）＋ライブラリのカスタム項目に対して行う
            let existing = CheckupStore.shared.allKnownItems
            result.checkupItems = CheckupStore.parseXojoCheckupXML(data: data)
                .filter { !$0.isDefault }
                .map { item in
                    var item = item
                    let repaired = LegacyRegexRepair.repair(item.regex)
                    let wasRepaired = repaired != item.regex
                    item.regex = repaired
                    let isDuplicate = existing.contains {
                        $0.name == item.name && $0.regex == item.regex
                    }
                    if wasRepaired && !isDuplicate { result.repairedRegexCount += 1 }
                    return CheckupCandidate(item: item, isDuplicate: isDuplicate)
                }
        }

        return result
    }

    /// RecentFormatting.xml（未保存だった直近状態）を該当候補セットのドラフトに載せる。
    private static func attachRecentDraft(to candidates: inout [FormattingCandidate]) {
        guard let data = try? Data(contentsOf: legacyFileURL("RecentFormatting.xml")),
              !data.isEmpty else { return }
        let sets = candidates.map(\.set)
        let parsed = FormattingStore.parseXojoFormattingXML(data: data, resolvingAgainst: sets)
        guard let recent = parsed.first?.asSet, let legacyID = recent.legacyID,
              let index = candidates.firstIndex(where: { $0.set.legacyID == legacyID }) else {
            return
        }
        candidates[index].set.setDraft(recent.savedSteps)
    }

    // MARK: 適用（選択された候補だけを各ストアへ「追加」する）

    /// 戻り値は取り込んだ項目数（完了報告用）。
    @discardableResult
    static func apply(formattingSets: [FormattingCandidate],
                      stockSteps: [FormatStep],
                      checkupItems: [CheckupItem]) -> Int {
        var count = 0
        if !formattingSets.isEmpty {
            // 旧区切り線由来のグループ分けは無視し、常に「浮紙８整形セット」グループへ
            // まとめる（同名のトップレベルグループが既にあればそこへ追加。ユーザー確定
            // 2026-07-12）。
            FormattingStore.shared.appendSets(
                formattingSets.map(\.set),
                toGroupNamed: String(localized: "Ukigami 8 Formatting Sets"))
            count += formattingSets.count
        }
        if !stockSteps.isEmpty {
            // 整形セットと同様、常に「浮紙８整形項目」フォルダへまとめる
            // （同名のトップレベルフォルダが既にあればそこへ追加。ユーザー要望 2026-07-19。
            // 旧名「浮紙８ストック項目」→ 2026-08-18 に「ストック項目」表記全廃で改名。旧名の
            // フォルダが既にある環境で再取り込みすると新名の別フォルダに入る＝旧フォルダは触らない）。
            StockStore.shared.append(
                contentsOf: stockSteps,
                toFolderNamed: String(localized: "Ukigami 8 Formatting Items"))
            count += stockSteps.count
        }
        if !checkupItems.isEmpty {
            // 整形項目と同様、常に**ストックパネル（チェック項目タブ）のフォルダ「浮紙８チェック項目」**へ
            // まとめる（同名のトップレベルフォルダが既にあればそこへ追加。ステップ268・2026-08-18
            // ユーザー確定「浮紙8取り込みは整形側と揃えるべき」）。倉庫なので ON/OFF は持たない
            // （リストへ入れるときに ON になる）。
            // 往復＝v4 までは項目マスターの同名フォルダ（2026-07-31）→ ステップ254 で
            // マスター廃止に伴い同名の**チェックリスト**へ → 268 でストックのフォルダへ。
            StockStore.shared.appendCheckItems(
                checkupItems,
                toFolderNamed: String(localized: "Ukigami 8 Check Items"))
            count += checkupItems.count
        }
        return count
    }
}

// MARK: - PCRE→PCRE2 のハイフン手当て

/// 前バージョン同梱の PCRE は、文字クラス内でクラス略記（\d 等）が範囲の端点位置に来た
/// ハイフンをリテラル扱いにするが、PCRE2 は「invalid range」のパターンエラーにする
/// （例: [\d-a]・[a-\d]）。取り込み時にそのハイフンだけを \- へエスケープして、
/// 意味（リテラルのハイフン）を保ったまま PCRE2 で通るようにする。
/// クラス先頭・末尾のハイフン（[-\d]・[\d-]）は PCRE2 でもリテラル扱いで合法なので触らない。
/// 純粋関数（値のみ扱う）なので nonisolated＝scratchpad ハーネスから単体検証できる。
nonisolated enum LegacyRegexRepair {

    /// パターン全体を走査して手当てした文字列を返す（変更が無ければ元の文字列のまま）。
    /// `startingInClass` は文字クラスの中身だけを持つ断片（文字クラス設定の各欄）用。
    static func repair(_ pattern: String, startingInClass: Bool = false) -> String {
        let chars = Array(pattern)
        var escapePositions: [Int] = []   // \- にするハイフンの位置
        var index = 0
        var inClass = startingInClass
        /// クラス開始（^ の処理後）からのトークン数。0 のうちの '-' はクラス先頭＝リテラル
        var classTokenCount = 0
        /// 直前のトークンがクラス略記（範囲の端点にできないもの）か
        var previousWasClassEscape = false

        func isClassEscapeLetter(_ char: Character) -> Bool {
            "dDwWsShHvV".contains(char)
        }

        while index < chars.count {
            let char = chars[index]

            // \Q...\E（リテラル引用。中身はすべてリテラル）
            if char == "\\", index + 1 < chars.count, chars[index + 1] == "Q" {
                var end = index + 2
                while end + 1 < chars.count, !(chars[end] == "\\" && chars[end + 1] == "E") {
                    end += 1
                }
                index = min(end + 2, chars.count)
                if inClass {
                    previousWasClassEscape = false
                    classTokenCount += 1
                }
                continue
            }

            if char == "\\" {
                // エスケープ列＝1 トークン。\x{…} 等の後続（{3000} など）はリテラル文字として
                // 流れても '-' 判定に影響しないので、\p{…}/\P{…} 以外は 2 文字で進めてよい。
                if inClass, index + 1 < chars.count {
                    let next = chars[index + 1]
                    if next == "p" || next == "P" {
                        previousWasClassEscape = true
                        classTokenCount += 1
                        if index + 2 < chars.count, chars[index + 2] == "{" {
                            var end = index + 3
                            while end < chars.count, chars[end] != "}" { end += 1 }
                            index = min(end + 1, chars.count)
                        } else {
                            index += 3   // \pL 形式
                        }
                        continue
                    }
                    previousWasClassEscape = isClassEscapeLetter(next)
                    classTokenCount += 1
                }
                index += 2
                continue
            }

            if !inClass {
                if char == "[" {
                    inClass = true
                    classTokenCount = 0
                    previousWasClassEscape = false
                    index += 1
                    if index < chars.count, chars[index] == "^" { index += 1 }
                    if index < chars.count, chars[index] == "]" {   // クラス先頭の ] はリテラル
                        classTokenCount = 1
                        index += 1
                    }
                    continue
                }
                index += 1
                continue
            }

            // ここからクラス内
            if char == "]" {
                inClass = false
                index += 1
                continue
            }
            if char == "[", index + 1 < chars.count, chars[index + 1] == ":" {
                // POSIX クラス（[:alpha:] 等）＝範囲の端点にできない 1 トークン
                var end = index + 2
                while end + 1 < chars.count, !(chars[end] == ":" && chars[end + 1] == "]") {
                    end += 1
                }
                index = end + 1 < chars.count ? end + 2 : chars.count
                previousWasClassEscape = true
                classTokenCount += 1
                continue
            }
            if char == "-" {
                // 範囲演算子の位置（クラス先頭でなく、次が ] やパターン末尾でもない）で、
                // どちらかの端点がクラス略記ならエスケープ対象。
                let isRangePosition = classTokenCount > 0
                    && index + 1 < chars.count && chars[index + 1] != "]"
                if isRangePosition {
                    var nextIsClassEscape = false
                    if chars[index + 1] == "\\", index + 2 < chars.count {
                        let next = chars[index + 2]
                        nextIsClassEscape = isClassEscapeLetter(next) || next == "p" || next == "P"
                    } else if chars[index + 1] == "[", index + 2 < chars.count,
                              chars[index + 2] == ":" {
                        nextIsClassEscape = true
                    }
                    if previousWasClassEscape || nextIsClassEscape {
                        escapePositions.append(index)
                    }
                }
                previousWasClassEscape = false
                classTokenCount += 1
                index += 1
                continue
            }
            // その他＝リテラル 1 文字トークン
            previousWasClassEscape = false
            classTokenCount += 1
            index += 1
        }

        guard !escapePositions.isEmpty else { return pattern }
        var repaired = chars
        for position in escapePositions.reversed() {
            repaired.insert("\\", at: position)
        }
        return String(repaired)
    }

    /// 検索置換行の列をまとめて手当てする（PCRE 種別のみ。plain はそもそも正規表現
    /// でなく、Perl はスクリプト本体なので触らない）。find はハイフン手当て、replace は
    /// `\0` の書き換え（`replacingWholeMatchEscape`）。戻り値＝(手当て後, ハイフン手当てした行数,
    /// `\0` を書き換えた行数)＝移行ウィンドウの注記2種の件数（`\0` の注記はステップ348 で追加）。
    static func repairing(_ steps: [FormatStep])
        -> (steps: [FormatStep], repaired: Int, rewrittenReplacements: Int) {
        var repairedCount = 0
        var rewrittenCount = 0
        let repairedSteps = steps.map { step -> FormatStep in
            guard case .findReplace(.pcre) = step.kind else { return step }
            var step = step
            let fixed = repair(step.find)
            if fixed != step.find {
                step.find = fixed
                repairedCount += 1
            }
            let rewritten = replacingWholeMatchEscape(step.replace)
            if rewritten != step.replace {
                step.replace = rewritten
                rewrittenCount += 1
            }
            return step
        }
        return (repairedSteps, repairedCount, rewrittenCount)
    }

    /// 置換文字列の `\0`（前バージョンの PCRE では一致全体）を PCRE2 の `$0` へ書き換える。
    /// PCRE2 の拡張置換では `\0` は8進エスケープ＝**U+0000 が挿入される**（同梱 10.47 で実測）。
    /// `\1`〜`\9` は PCRE2 でもグループ参照なので触らない。`\\` の対は字義どおりのバックスラッシュ
    /// なので読み飛ばす（`\\0` は変えない）。直後が数字なら `${0}`＝`$01` はグループ1と解釈されるため。
    /// 浮紙８由来のデータを読む経路すべてで効く＝`repairing` を通る設定移行ウィンドウ・整形セットの
    /// 「読み込み…」（Xojo 版 XML）・浮紙８ .textClipping のドロップ。既存の浮紙９データは変えない
    /// （ユーザー確定 2026-10-24・ステップ348）。
    static func replacingWholeMatchEscape(_ replacement: String) -> String {
        let chars = Array(replacement)
        var result = ""
        var index = 0
        while index < chars.count {
            let char = chars[index]
            guard char == "\\", index + 1 < chars.count else {
                result.append(char)
                index += 1
                continue
            }
            let next = chars[index + 1]
            if next == "0" {
                let followedByDigit = index + 2 < chars.count && chars[index + 2].isASCII
                    && chars[index + 2].isNumber
                result += followedByDigit ? "${0}" : "$0"
            } else {
                result.append(char)
                result.append(next)
            }
            index += 2
        }
        return result
    }
}
