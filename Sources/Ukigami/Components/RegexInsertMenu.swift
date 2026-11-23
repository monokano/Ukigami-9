//
//  RegexInsertMenu.swift
//  Ukigami
//
//  検索・置換欄への正規表現記法挿入メニュー（InDesign GREP 検索の「@」メニュー相当。
//  ユーザー要望 2026-07-12）。トークン定義・NSMenu 構築・挿入処理をここに集約する。
//  記法は同梱 PCRE2 の実際の挙動に合わせている:
//  - コンパイルは PCRE2_UTF のみ（UCP なし＝ \d\w\s は ASCII 範囲。ユーザー確定仕様）
//  - 置換は PCRE2_SUBSTITUTE_EXTENDED（$1・${name}・\U \L \E の大小変換が有効）
//  検索パネル以外（行エディタ・確認パネルの項目エディタ）へも同じメニューを
//  横展開できるよう、特定のパネルに依存しない作りにする。
//

import AppKit

enum RegexInsertMenu {

    /// メニューの種類（検索欄用／置換欄用で内容が異なる）
    enum Kind {
        case search
        case replace
    }

    /// 挿入されるトークン。
    /// - suffix が nil ＝単純挿入（キャレットは挿入文字列の直後）。
    /// - suffix あり＝wrap 型（グループ等）。選択範囲があれば prefix＋選択＋suffix で包み、
    ///   中身の選択を維持する（続けて別のグループでも包めるように）。選択が無ければ
    ///   prefix＋suffix を挿入してキャレットを間に置く。
    /// - placeholder ＝挿入後に選択させたい prefix 内の範囲（例: (?<name>…) の「name」。
    ///   指定時はキャレット規則より優先。UTF-16 単位・prefix 先頭からのオフセット）。
    struct Token {
        let display: String          // メニューに表示する記法（表示専用。例 "{n,m}"）
        let prefix: String           // 挿入する文字列（wrap 型は開き側）
        let suffix: String?          // wrap 型の閉じ側（nil＝単純挿入）
        let description: String      // ローカライズ済みの説明
        let placeholder: NSRange?    // 挿入後に選択する prefix 内の範囲（省略可）
        let equivalent: String?      // 略記が表す文字クラスの実体（例 \d → "[0-9]"）。表示専用・言語非依存

        init(_ display: String, insert prefix: String? = nil,
             wrap suffix: String? = nil, description: String,
             placeholder: NSRange? = nil, equivalent: String? = nil) {
            self.display = display
            self.prefix = prefix ?? display
            self.suffix = suffix
            self.description = description
            self.placeholder = placeholder
            self.equivalent = equivalent
        }
    }

    /// NSMenuItem.representedObject 用の箱（Token は struct のため）
    final class TokenBox: NSObject {
        let token: Token
        init(_ token: Token) { self.token = token }
    }

    private struct Category {
        let title: String
        let tokens: [Token]
    }

    // MARK: - メニュー構築

    /// 挿入メニューを構築する。カテゴリごとにサブメニューを作る（ユーザー要望 2026-07-12）。
    /// 項目の action は target へ送られ、sender.representedObject に TokenBox が入る。
    static func makeMenu(kind: Kind, target: AnyObject, action: Selector) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for category in categories(for: kind) {
            let parent = NSMenuItem(title: category.title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: category.title)
            submenu.autoenablesItems = false
            for token in category.tokens {
                let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
                item.target = target
                item.representedObject = TokenBox(token)
                item.attributedTitle = attributedTitle(for: token)
                submenu.addItem(item)
            }
            parent.submenu = submenu
            menu.addItem(parent)
        }
        return menu
    }

    /// 「記法 — 説明 [実体]」（記法・実体は等幅・説明はシステムフォント。
    /// 実体は文字クラス略記のときだけ付く＝略記が表す文字集合を示す。ステップ116）
    private static func attributedTitle(for token: Token) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: token.display,
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)])
        result.append(NSAttributedString(
            string: "\u{2002}— \(token.description)",   // EN SPACE で記法と僅かに空ける
            attributes: [.font: NSFont.menuFont(ofSize: 13),
                         .foregroundColor: NSColor.secondaryLabelColor]))
        if let equivalent = token.equivalent {
            result.append(NSAttributedString(
                string: "\u{2002}",                     // EN SPACE で説明と僅かに空ける
                attributes: [.font: NSFont.menuFont(ofSize: 13),
                             .foregroundColor: NSColor.secondaryLabelColor]))
            result.append(NSAttributedString(
                string: equivalent,                     // 実体は正規表現なので等幅（薄いグレー）
                attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                             .foregroundColor: NSColor.secondaryLabelColor]))
        }
        return result
    }

    // MARK: - 挿入

    /// トークンを textView のキャレット位置（または選択範囲）へ挿入する。
    /// NSTextView.insertText(_:replacementRange:) 経由＝Undo・delegate 通知は標準の
    /// 編集経路に乗る（呼び出し側での追加処理は不要）。
    static func insert(_ token: Token, into textView: NSTextView) {
        let selection = textView.selectedRange()
        let selectedText = selection.length > 0
            ? (textView.string as NSString).substring(with: selection) : ""

        let insertion: String
        if let suffix = token.suffix {
            insertion = token.prefix + selectedText + suffix
        } else {
            insertion = token.prefix
        }
        textView.insertText(insertion, replacementRange: selection)

        // キャレット位置の調整（insertText 直後は挿入末尾にある）
        let base = selection.location
        let prefixLength = (token.prefix as NSString).length
        if let placeholder = token.placeholder {
            textView.setSelectedRange(NSRange(location: base + placeholder.location,
                                              length: placeholder.length))
        } else if token.suffix != nil {
            // wrap 型: 包んだ中身を選択のまま維持（選択なしはキャレットを間へ）
            textView.setSelectedRange(NSRange(location: base + prefixLength,
                                              length: selection.length))
        }
    }

    // MARK: - トークン定義

    private static func categories(for kind: Kind) -> [Category] {
        switch kind {
        case .search: return searchCategories
        case .replace: return replaceCategories
        }
    }

    private static var searchCategories: [Category] {
        [
            Category(title: String(localized: "Character Classes"), tokens: [
                Token(".", description: String(localized: "Any Character")),
                Token("\\d", description: String(localized: "Digit"), equivalent: "[0-9]"),
                Token("\\D", description: String(localized: "Not a Digit"), equivalent: "[^0-9]"),
                Token("\\w", description: String(localized: "Word Character"),
                      equivalent: "[A-Za-z0-9_]"),
                Token("\\W", description: String(localized: "Not a Word Character"),
                      equivalent: "[^A-Za-z0-9_]"),
                Token("\\s", description: String(localized: "Whitespace"),
                      equivalent: "[ \\t\\n\\v\\f\\r]"),
                Token("\\S", description: String(localized: "Not Whitespace"),
                      equivalent: "[^ \\t\\n\\v\\f\\r]"),
                Token("[…]", insert: "[", wrap: "]",
                      description: String(localized: "Character Set")),
                Token("[^…]", insert: "[^", wrap: "]",
                      description: String(localized: "Negated Character Set")),
            ]),
            Category(title: String(localized: "Repetition"), tokens: [
                Token("*", description: String(localized: "Zero or More Times")),
                Token("+", description: String(localized: "One or More Times")),
                Token("?", description: String(localized: "Zero or One Time")),
                Token("{n}", insert: "{}",
                      description: String(localized: "Exactly n Times"),
                      placeholder: NSRange(location: 1, length: 0)),
                Token("{n,}", insert: "{,}",
                      description: String(localized: "n or More Times"),
                      placeholder: NSRange(location: 1, length: 0)),
                Token("{n,m}", insert: "{,}",
                      description: String(localized: "n to m Times"),
                      placeholder: NSRange(location: 1, length: 0)),
                Token("*?", description: String(localized: "Zero or More Times (Lazy)")),
                Token("+?", description: String(localized: "One or More Times (Lazy)")),
            ]),
            Category(title: String(localized: "Position"), tokens: [
                Token("^", description: String(localized: "Start of Line")),
                Token("$", description: String(localized: "End of Line")),
                Token("\\A", description: String(localized: "Start of Text")),
                Token("\\z", description: String(localized: "End of Text")),
                Token("\\b", description: String(localized: "Word Boundary")),
                Token("\\B", description: String(localized: "Not a Word Boundary")),
            ]),
            Category(title: String(localized: "Groups"), tokens: [
                Token("(…)", insert: "(", wrap: ")",
                      description: String(localized: "Capture Group")),
                Token("(?:…)", insert: "(?:", wrap: ")",
                      description: String(localized: "Non-capturing Group")),
                Token("(?<name>…)", insert: "(?<name>", wrap: ")",
                      description: String(localized: "Named Group"),
                      placeholder: NSRange(location: 3, length: 4)),
                Token("|", description: String(localized: "Alternation (Or)")),
            ]),
            Category(title: String(localized: "Lookaround"), tokens: [
                Token("(?<=…)", insert: "(?<=", wrap: ")",
                      description: String(localized: "Lookbehind")),
                Token("(?<!…)", insert: "(?<!", wrap: ")",
                      description: String(localized: "Negative Lookbehind")),
                Token("(?=…)", insert: "(?=", wrap: ")",
                      description: String(localized: "Lookahead")),
                Token("(?!…)", insert: "(?!", wrap: ")",
                      description: String(localized: "Negative Lookahead")),
            ]),
            Category(title: String(localized: "Special Characters"), tokens: [
                Token("\\t", description: String(localized: "Tab")),
                Token("\\n", description: String(localized: "Line Feed (LF)")),
                Token("\\r", description: String(localized: "Carriage Return (CR)")),
                Token("\\R", description: String(localized: "Line Break (CR, LF, CRLF)")),
                Token("\\\\", description: String(localized: "Backslash")),
            ]),
            Category(title: String(localized: "Unicode"), tokens: [
                Token("\\x{…}", insert: "\\x{", wrap: "}",
                      description: String(localized: "Code Point")),
                Token("\\p{Lu}", description: String(localized: "Uppercase Letter")),
                Token("\\p{Ll}", description: String(localized: "Lowercase Letter")),
                Token("\\p{…}", insert: "\\p{", wrap: "}",
                      description: String(localized: "Unicode Property")),
            ]),
        ]
    }

    private static var replaceCategories: [Category] {
        [
            Category(title: String(localized: "Group References"), tokens: [
                Token("$0", description: String(localized: "Whole Match")),
                Token("$1", description: String(localized: "Group 1")),
                Token("$2", description: String(localized: "Group 2")),
                Token("$3", description: String(localized: "Group 3")),
                Token("${name}", insert: "${name}",
                      description: String(localized: "Named Group Reference"),
                      placeholder: NSRange(location: 2, length: 4)),
            ]),
            Category(title: String(localized: "Special Characters"), tokens: [
                Token("\\t", description: String(localized: "Tab")),
                Token("\\n", description: String(localized: "Line Feed (LF)")),
                Token("\\r", description: String(localized: "Carriage Return (CR)")),
                Token("$$", description: String(localized: "Dollar Sign")),
                Token("\\\\", description: String(localized: "Backslash")),
            ]),
        ]
    }
}
