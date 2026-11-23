//
//  BundledFonts.swift
//  Ukigami
//
//  アプリに同梱して配布するフォントの登録。
//   - テーマ等で通常のフォント名解決（NSFont(name:)）に使うフォントを、
//     CTFontManagerRegisterFontsForURL の .process スコープで登録する。
//   - .process スコープなのでシステム（Font Book）にはインストールされず、
//     このアプリのプロセス内でのみ有効。ユーザー環境を汚さない。
//   - 登録に失敗しても致命ではない（Theme.nsFont が等幅システムフォントへ
//     フォールバックする）ため、エラーは無視して続行する。
//
//  ※ 不可視文字用の U-Invisibles-R は描画専用に CGFont を直接読む別経路
//    （InvisiblesFont）であり、ここには含めない。
//
//  同梱フォントのライセンス：
//   - Source Han Code JP（源ノ角ゴシック Code JP）© Adobe。
//     SIL Open Font License 1.1（無改変のまま同梱。ライセンス全文は
//     バンドル内 SourceHanCodeJP-LICENSE.txt）。
//

import AppKit

enum BundledFonts {
    /// 同梱フォントのリソース名（拡張子なし）。
    private static let resourceNames = ["SourceHanCodeJP-Regular"]

    /// 同梱フォント Source Han Code JP の、NSFontManager 上でのファミリー名。
    /// フォントの name テーブルは Family(1)="Source Han Code JP R" だが、macOS は
    /// Typographic Family(16)="Source Han Code JP" で列挙・解決する（実測で確認）。
    /// `availableFontFamilies` にこの名前で載り、`font(withFamily:)` で解決できる。
    /// ローカライズ表示名は「源ノ角ゴシック Code JP」。
    /// 検索パネルの既定フォント（UkigamiSettings.registerDefaults）に使う。
    nonisolated static let sourceHanCodeJPFamily = "Source Han Code JP"

    /// 同梱フォントをプロセススコープで登録する。
    /// 起動時（テーマのフォント解決より前＝applicationWillFinishLaunching）に1回呼ぶ。
    static func register() {
        for name in resourceNames {
            guard let url = Bundle.main.url(forResource: name, withExtension: "otf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
