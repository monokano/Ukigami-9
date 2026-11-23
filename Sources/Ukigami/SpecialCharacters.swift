//
//  SpecialCharacters.swift
//  Ukigami
//
//  ツールメニュー「入力」サブメニューで挿入する特殊文字の定義表。
//  スペース類・ハイフン/ダッシュ類など、DTP で明示的に打ちたい不可視・約物系の文字を
//  コードポイント指定でまとめる。メニュー構築は MainMenu.swift（inputMenuItem）、
//  挿入は MenuActions.insertSpecialCharacter(_:) が担当する。
//

import AppKit

/// 「入力」メニューの 1 項目＝挿入する 1 文字と、その表示名・ショートカット。
struct SpecialCharacter {
    /// Unicode スカラー値。挿入する文字と、メニュー先頭の "U+XXXX" 表記の両方をここから作る。
    let value: UInt32
    /// 文字の名称（英語キー。ja は Localizable.xcstrings で訳す）。"U+XXXX " の後ろに付く。
    let name: String
    /// キー等価（空文字＝ショートカットなし）。
    let key: String
    /// キー等価の修飾キー（key が空なら無視される）。
    let modifiers: NSEvent.ModifierFlags

    /// 実際に挿入する文字列。
    var character: String {
        Unicode.Scalar(value).map(String.init) ?? ""
    }

    /// メニュー表示名。例: "U+00A0 分散禁止スペース"（"U+XXXX " はコード生成＝翻訳対象外）。
    var menuTitle: String {
        String(format: "U+%04X %@", value,
               NSLocalizedString(name, comment: "Tools > Input submenu item"))
    }
}

extension SpecialCharacter {
    /// 「入力」メニューの内容。外側＝メニュー全体、内側の各配列＝区切り線で分けるグループ。
    /// スペース類 / ハイフン・ダッシュ類 の 2 グループ（表示順は画像仕様どおり）。
    static let inputGroups: [[SpecialCharacter]] = [
        [
            SpecialCharacter(value: 0x00A0, name: "No-Break Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x2002, name: "En Space", key: "n", modifiers: [.command, .shift]),
            SpecialCharacter(value: 0x2003, name: "Em Space", key: "m", modifiers: [.command, .shift]),
            SpecialCharacter(value: 0x2004, name: "Three-Per-Em Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x2005, name: "Four-Per-Em Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x2006, name: "Six-Per-Em Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x2007, name: "Figure Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x2008, name: "Punctuation Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x2009, name: "Thin Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x200A, name: "Hair Space", key: "", modifiers: []),
            SpecialCharacter(value: 0x200B, name: "Zero-Width Space", key: "", modifiers: []),
        ],
        [
            SpecialCharacter(value: 0x00AD, name: "Soft Hyphen", key: "", modifiers: []),
            SpecialCharacter(value: 0x2011, name: "Non-Breaking Hyphen", key: "", modifiers: []),
            SpecialCharacter(value: 0x2013, name: "En Dash", key: "n", modifiers: [.command, .option]),
            SpecialCharacter(value: 0x2014, name: "Em Dash", key: "m", modifiers: [.command, .option]),
            SpecialCharacter(value: 0x2015, name: "Horizontal Bar", key: "m", modifiers: [.command, .option, .shift]),
            SpecialCharacter(value: 0x2500, name: "Box Drawings Light Horizontal", key: "", modifiers: []),
        ],
    ]
}
