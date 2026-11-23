//
//  FindFieldFont.swift
//  Ukigami
//
//  検索置換フィールド共通のフォント設定（検索パネル・ストック/整形の行エディタ・
//  確認項目編集シートで共有）。
//  UserDefaults のキーは検索パネル従来のもの＝≡▾ メニュー「フォント…」ポップオーバー
//  （FindFieldFontView の @AppStorage）と同じ。サイズは 10〜30pt・既定 13
//  （最小はもと 13＝2026-07-22 にユーザー要望で 10 へ）。
//

import AppKit

@MainActor
enum FindFieldFont {

    enum Key {
        /// 検索パネルの文字サイズ。
        static let size           = "findFieldFontSize"
        /// 行エディタ（ストック保管シート）の文字サイズ。検索パネルとは独立
        /// （連動しない＝ユーザー要望 2026-07-11）。
        static let stepEditorSize = "stepEditorFieldFontSize"
        /// 確認項目編集シート（正規表現欄）の文字サイズ。これも独立（2026-07-17）。
        static let checkupEditorSize = "checkupEditorFieldFontSize"
        /// フォントファミリー。空文字＝システムフォント（既定）。ファミリー／スタイルは
        /// 検索パネルと行エディタで共有（サイズだけ別管理）。
        static let family = "findFieldFontFamily"
        /// スタイル（書体）の PostScript 名。空文字＝ファミリーの既定書体。
        static let face   = "findFieldFontFace"
    }

    /// 検索パネルの文字サイズ（表示メニューの 大きく/小さく で変更。10〜30pt・既定 13）。
    static var size: CGFloat {
        get { readSize(forKey: Key.size) }
        set { writeSize(newValue, forKey: Key.size) }
    }

    /// 行エディタの文字サイズ（範囲・既定は検索パネルと同じだが値は独立）。
    static var stepEditorSize: CGFloat {
        get { readSize(forKey: Key.stepEditorSize) }
        set { writeSize(newValue, forKey: Key.stepEditorSize) }
    }

    /// 確認項目編集シートの文字サイズ（範囲・既定は検索パネルと同じだが値は独立）。
    static var checkupEditorSize: CGFloat {
        get { readSize(forKey: Key.checkupEditorSize) }
        set { writeSize(newValue, forKey: Key.checkupEditorSize) }
    }

    private static func readSize(forKey key: String) -> CGFloat {
        let stored = UserDefaults.standard.double(forKey: key)
        return stored == 0 ? 13 : CGFloat(min(max(stored, 10), 30))
    }

    private static func writeSize(_ value: CGFloat, forKey key: String) {
        UserDefaults.standard.set(Double(min(max(value, 10), 30)), forKey: key)
    }

    /// 設定されたフォント（ファミリー＋スタイル）を指定サイズで解決する。
    /// ファミリー空文字＝システムフォント。スタイル（PostScript 名）が指定されていればそれを優先し、
    /// 解決できない（フォントが削除された等）ときはファミリーの既定書体 → システムフォントへ
    /// 順にフォールバック。スタイルはポップオーバー UI がファミリー変更時に空へ戻すので、
    /// 別ファミリーの古い PostScript 名が残ることは通常ない。
    static func resolvedFont(ofSize size: CGFloat) -> NSFont {
        let defaults = UserDefaults.standard
        let family = defaults.string(forKey: Key.family) ?? ""
        guard !family.isEmpty else { return .systemFont(ofSize: size) }
        if let face = defaults.string(forKey: Key.face), !face.isEmpty,
           let font = NSFont(name: face, size: size) {
            return font
        }
        return NSFontManager.shared.font(withFamily: family, traits: [],
                                         weight: 5, size: size)
            ?? .systemFont(ofSize: size)
    }
}
