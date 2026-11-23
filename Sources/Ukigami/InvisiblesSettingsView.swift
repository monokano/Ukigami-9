//
//  InvisiblesSettingsView.swift
//  Ukigami
//
//  環境設定「不可視文字」タブ。よく使う不可視文字の代替グリフをユーザーが選ぶ（ステップ62/63）。
//
//  - 対象と候補は Invisibles.configurableItems（候補は専用フォント U-Invisibles-R の収録グリフのみ。
//    cmap 直接引き描画のためフォントに無い文字は候補にできない＝自由入力は不採用）。
//  - グリフ割り当ては「見た目」ではなく「記号の意味」の設定なので**テーマ非依存**のアプリ全体設定
//    （UserDefaults `invisiblesGlyph.XXXX`・未設定/0=既定）。当初は外観タブ内のグループだったが、
//    テーマ非依存であることと手狭さから専用タブへ独立（ユーザー要望 2026-07-08）。
//  - 表示の ON/OFF は「表示」メニュー（⌥⌘I）、色はテーマ（外観タブ）＝ここでは扱わない。
//  - 変更の本文への反映は UkigamiLayoutManager が UserDefaults 監視で行う（配線不要）。
//

import SwiftUI

/// 不可視文字の代替グリフ設定タブ。
struct InvisiblesSettingsView: View {

    /// スペース系（欧文・NBSP・全角・EM）。
    private var spaceItems: [Invisibles.ConfigurableItem] {
        Invisibles.configurableItems.filter {
            [0x0020, 0x00A0, 0x3000, 0x2003].contains($0.codepoint)
        }
    }

    /// タブ・改行系（LS/PS/VT/FF を含む。FF=改ページも「区切り」の仲間としてここに置く）。
    private var tabAndBreakItems: [Invisibles.ConfigurableItem] {
        Invisibles.configurableItems.filter {
            [0x0009, 0x000A, 0x000D, 0x2028, 0x2029, 0x000B, 0x000C].contains($0.codepoint)
        }
    }

    /// 既定以外のグリフを選んでいる項目があるか＝「デフォルトに戻す」の有効/無効
    /// （ショートカットタブの同名ボタンと同じく、すべて既定ならグレーアウト。ステップ399）。
    @State private var hasCustomGlyphs = InvisiblesSettingsView.computeHasCustomGlyphs()

    /// 行の表示（`InvisibleGlyphRow.selected`）と同じ解釈で判定する＝未設定・0・候補外の不正値・
    /// 既定グリフそのものは「既定」とみなす。
    private static func computeHasCustomGlyphs() -> Bool {
        Invisibles.configurableItems.contains { item in
            let raw = UserDefaults.standard.integer(forKey: Invisibles.glyphDefaultsKey(for: item.codepoint))
            guard raw != 0, let value = UInt32(exactly: raw) else { return false }
            return item.candidates.contains(value) && value != item.defaultSub
        }
    }

    var body: some View {
        Form {
            Section("Spaces") {
                ForEach(spaceItems, id: \.codepoint) { item in
                    InvisibleGlyphRow(item: item)
                }
            }

            Section("Tab and Line Breaks") {
                ForEach(tabAndBreakItems, id: \.codepoint) { item in
                    InvisibleGlyphRow(item: item)
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        for item in Invisibles.configurableItems {
                            UserDefaults.standard.removeObject(
                                forKey: Invisibles.glyphDefaultsKey(for: item.codepoint))
                        }
                    }
                    .disabled(!hasCustomGlyphs)
                }
            } footer: {
                Text("Show or hide invisible characters from the View menu. Their color follows the theme (Appearance tab).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // グリフの選択・リセット（この画面の外の変更も含む）に追従して有効/無効を更新する。
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            hasCustomGlyphs = Self.computeHasCustomGlyphs()
        }
        .onAppear { hasCustomGlyphs = Self.computeHasCustomGlyphs() }
    }
}

/// 不可視文字 1 項目分のグリフ選択行。候補を専用フォント U-Invisibles-R の実グリフで
/// 横並びに描き、クリックで選ぶ（候補は少数なのでポップアップにせず全部見せる）。
/// 選択は UserDefaults（invisiblesGlyph.XXXX・値は代替コードポイント）へ保存。未設定／0＝既定。
/// 既定グリフを選び直したときはキーを 0 に戻す＝「既定のまま」として扱う。
private struct InvisibleGlyphRow: View {
    let item: Invisibles.ConfigurableItem
    @AppStorage private var stored: Int

    init(item: Invisibles.ConfigurableItem) {
        self.item = item
        _stored = AppStorage(wrappedValue: 0, Invisibles.glyphDefaultsKey(for: item.codepoint))
    }

    /// 現在選ばれている代替文字（未設定・候補外の不正値は既定）。
    private var selected: UInt32 {
        guard let raw = UInt32(exactly: stored), item.candidates.contains(raw) else {
            return item.defaultSub
        }
        return raw
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 5) {
                ForEach(item.candidates, id: \.self) { candidate in
                    glyphButton(candidate)
                }
            }
        } label: {
            // 専用タブは余裕があるので、名前に加えて対象のコードポイントも添える。
            Text(title)
            Text(String(format: "U+%04X", item.codepoint))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func glyphButton(_ candidate: UInt32) -> some View {
        let isSelected = candidate == selected
        return Button {
            stored = (candidate == item.defaultSub) ? 0 : Int(candidate)
        } label: {
            Text(Unicode.Scalar(candidate).map(String.init) ?? "")
                .font(Self.glyphFont)
                .frame(width: 32, height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor.opacity(0.22)
                                         : Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.15),
                                lineWidth: isSelected ? 1.5 : 1)
                )
        }
        .buttonStyle(.plain)
        .help(String(format: "U+%04X", candidate))
    }

    /// 候補グリフの表示フォント＝本文描画に使う専用フォントそのもの（見本と実描画を一致させる）。
    /// CTFont は SwiftUI の Font にそのまま渡せる。読めなければシステムフォント（文字自体は
    /// 標準 Unicode なので近い字形で出る）。
    private static let glyphFont: Font = {
        if let ct = InvisiblesFont.shared.ctFont(size: 15) {
            return Font(ct)
        }
        return .system(size: 15)
    }()

    private var title: LocalizedStringKey {
        switch item.codepoint {
        // ※ "Space" はタブ幅単位（TabWidthUnit）のキーとして既存・ja「スペース」なので使わない。
        //   ここは Latin Space（ja 欧文スペース。「半角スペース」はユーザー却下 2026-07-08）。
        case 0x0020: return "Latin Space"
        case 0x00A0: return "No-Break Space"
        case 0x3000: return "Full-Width Space"
        case 0x2003: return "Em Space"
        case 0x0009: return "Tab"
        case 0x000A: return "Line Feed (LF)"
        case 0x000D: return "Carriage Return (CR)"
        case 0x2028: return "Line Separator (LS)"
        case 0x2029: return "Paragraph Separator (PS)"
        case 0x000B: return "Vertical Tab (VT)"
        case 0x000C: return "Form Feed (FF)"
        default:     return LocalizedStringKey(String(format: "U+%04X", item.codepoint))
        }
    }
}
