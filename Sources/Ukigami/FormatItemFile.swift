//
//  FormatItemFile.swift
//  Ukigami
//
//  整形項目（＝整形セット内の 1 ステップ）の単体ファイル入出力。
//  - 書き出し: 浮紙9 独自形式 `.fmtitem9`（JSON。中身は FormatStep の配列）。
//  - 読み込み: `.fmtitem9` と、浮紙8（Xojo 版）が作った `.textClipping`。
//
//  受理するのは検索置換 3 種（non-RegEx / RegEx: PCRE / RegEx: Perl）のみ。
//  組み込み変換・入れ子参照はファイル化しない／取り込まない（ストックパネルと同じ制限。
//  ユーザー確定 2026-07-16）。Xojo 由来の正規表現は PCRE2 へ補修する（XML 取り込みと同じ）。
//

import Foundation

// 整形パネル（MainActor）からのみ使う。モデル（FormatStep/StepKind）が MainActor 分離のため
// この型も MainActor（既定）に置く。ファイル書き出しの実体は事前計算した Data を
// RowFilePromiseDelegate がバックグラウンドで書くので、この型は同期経路にしか関わらない。
enum FormatItemFile {

    /// `.fmtitem9` の中身（将来のまとめ書き出しに備えて配列で持つ）。
    private struct File: Codable {
        var version = 1
        var steps: [FormatStep]
    }

    /// 検索置換ステップか（書き出し可否・取り込み可否の判定に使う）。
    static func isFindReplace(_ step: FormatStep) -> Bool {
        if case .findReplace = step.kind { return true }
        return false
    }

    // MARK: - 書き出し

    /// 1 ステップを `.fmtitem9` データにする（検索置換のみ。呼び出し側で絞る想定）。
    static func data(for step: FormatStep) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(File(steps: [step]))
    }

    // MARK: - 読み込み

    /// ファイル（`.fmtitem9` または `.textClipping`）から検索置換ステップを取り出す。
    /// 対象外・解析不能は空配列（呼び出し側でドロップを弾く）。
    static func steps(fromFileAt url: URL) -> [FormatStep] {
        if url.pathExtension.lowercased() == "textclipping" {
            return stepsFromTextClipping(at: url)
        }
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.steps.filter { isFindReplace($0) }
    }

    /// この拡張子をドロップ受理対象とみなすか（内容解析は acceptDrop 側で行う）。
    static func isImportableExtension(_ ext: String) -> Bool {
        [UkigamiFileType.formatItemExtension, "textclipping"].contains(ext.lowercased())
    }

    // MARK: - 浮紙8 テキストクリッピング

    /// Xojo 版 ListBoxMK.DragRow の区切り（"ⵆ" + TAB + "⸬"）。
    /// 8 セル `表示名 / kind / name / find / replace / caseless / note / use` を連結していた。
    private static let clipDelimiter = "\u{2D46}\t\u{2E2C}"

    private static func stepsFromTextClipping(at url: URL) -> [FormatStep] {
        guard let text = plainText(fromClippingAt: url) else { return [] }
        let fields = text.components(separatedBy: clipDelimiter)
        guard fields.count >= 8 else { return [] }

        // 検索置換 3 種のみ受理（組み込み・入れ子は kind が解決できても弾く）。
        guard let kind = StepKind(xojoKindString: fields[1]), isFindReplace(kind) else { return [] }

        // use は末尾に改行が付くことがある（実測）。トリムして判定する。
        func flag(_ raw: String) -> Bool {
            raw.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        }
        let step = FormatStep(kind: kind,
                              name: fields[2],
                              find: fields[3],
                              replace: fields[4],
                              ignoresCase: flag(fields[5]),
                              note: fields[6],
                              isEnabled: flag(fields[7]))
        // Xojo 版の PCRE を PCRE2 へ補修（XML 取り込みと同じ経路）。
        return LegacyRegexRepair.repairing([step]).steps
    }

    private static func isFindReplace(_ kind: StepKind) -> Bool {
        if case .findReplace = kind { return true }
        return false
    }

    /// テキストクリッピング（データフォークの Apple plist）からプレーンテキストを取り出す。
    /// 現代の macOS は `UTI-Data` 辞書に各フレーバを持つ（`public.utf8-plain-text` を優先）。
    /// ごく旧い（リソースフォーク専用）クリッピングは非対応＝nil。
    private static func plainText(fromClippingAt url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data,
                                                                      options: [],
                                                                      format: nil),
              let root = plist as? [String: Any],
              let utiData = root["UTI-Data"] as? [String: Any] else { return nil }

        if let string = utiData["public.utf8-plain-text"] as? String { return string }
        if let data = utiData["public.utf8-plain-text"] as? Data {
            return String(data: data, encoding: .utf8)
        }
        if let data = utiData["public.utf16-plain-text"] as? Data {
            return String(data: data, encoding: .utf16)
        }
        if let string = utiData["public.utf16-plain-text"] as? String { return string }
        return nil
    }
}
