//
//  PrintOptions.swift
//  Ukigami
//
//  印刷設定の永続化（仕様: Swift版プリント仕様.md）。
//  - PrintOptions: 印刷専用のオプション（ヘッダ/フッタ/不可視文字のトグル、本文の文字サイズ・行間）。
//    UserDefaults に直接読み書きする（値が無ければ既定値を返すため registerDefaults 不要）。
//  - PrintInfoStore: ページ設定（NSPrintInfo）を**全体で1つ**持ち（書類ごとに持たない。
//    ユーザー決定 2026-07-12）、UserDefaults へアーカイブして次回起動へ引き継ぐ。
//    NSPrintInfo は NSSecureCoding 非対応（NSCoding のみ。CLI で実測確認 2026-07-12）のため
//    requiresSecureCoding = false で読み書きする。
//

import AppKit

/// 印刷専用オプション。印刷パネルのアクセサリ（PrintAccessoryController）が読み書きする。
enum PrintOptions {

    private static let printInvisiblesKey = "printInvisibles"
    private static let printsHeaderKey = "printsHeader"
    private static let printsFooterKey = "printsFooter"

    /// 不可視文字を印刷するか（既定 OFF。画面表示には追従しない＝印刷専用トグル）。
    static var printInvisibles: Bool {
        get { UserDefaults.standard.object(forKey: printInvisiblesKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: printInvisiblesKey) }
    }

    /// ヘッダ（左=ファイル名・右=日付）を印刷するか（既定 ON）。
    static var printsHeader: Bool {
        get { UserDefaults.standard.object(forKey: printsHeaderKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: printsHeaderKey) }
    }

    /// フッタ（中央=ページ番号 / 総ページ数）を印刷するか（既定 ON）。
    static var printsFooter: Bool {
        get { UserDefaults.standard.object(forKey: printsFooterKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: printsFooterKey) }
    }

    private static let matchesEditorTypographyKey = "printMatchesEditorTypography"
    private static let fontSizeKey = "printFontSize"
    private static let lineSpacingKey = "printLineSpacing"

    /// 本文の文字サイズ・行間をエディタに合わせるか（既定 ON＝テーマのサイズ＋ズーム／テーマの行間）。
    /// OFF のときだけ下の印刷用の値を使う（ユーザー決定 2026-10-13）。
    static var matchesEditorTypography: Bool {
        get { UserDefaults.standard.object(forKey: matchesEditorTypographyKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: matchesEditorTypographyKey) }
    }

    /// 印刷用の文字サイズ（pt・6〜96）。未保存なら nil＝初めて OFF にしたときエディタの値から始める。
    static var fontSize: Int? {
        get { UserDefaults.standard.object(forKey: fontSizeKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: fontSizeKey) }
    }

    /// 印刷用の行間（pt・0〜40。テーマの行間と同じく「文字サイズ×1.2 に足す量」）。未保存なら nil。
    static var lineSpacing: Int? {
        get { UserDefaults.standard.object(forKey: lineSpacingKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: lineSpacingKey) }
    }

    /// 文字サイズ・行間の入力範囲（外観タブのテーマ設定と同じ）。
    static let fontSizeRange = 6...96
    static let lineSpacingRange = 0...40
}

/// ページ設定（NSPrintInfo.shared）の永続化。
/// UkigamiNSDocument の printInfo オーバーライドから呼ばれる。
enum PrintInfoStore {

    private static let storageKey = "sharedPrintInfo"
    private static var didRestore = false

    /// 起動後の最初のアクセス時に一度だけ、保存済みのページ設定を NSPrintInfo.shared へ復元する。
    static func restoreIfNeeded() {
        guard !didRestore else { return }
        didRestore = true
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return }
        unarchiver.requiresSecureCoding = false
        if let info = unarchiver.decodeObject(of: NSPrintInfo.self, forKey: NSKeyedArchiveRootObjectKey) {
            NSPrintInfo.shared = info
        }
    }

    /// 現在の NSPrintInfo.shared を保存する（ページ設定の OK で呼ばれる）。
    static func persist() {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: NSPrintInfo.shared,
                                                           requiringSecureCoding: false) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
