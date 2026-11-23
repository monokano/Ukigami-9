//
//  AppearanceSettingsView.swift
//  Ukigami
//
//  環境設定「外観」タブ。現在のテーマの基本的な見た目を編集する。
//  （複数テーマの管理・ライブプレビュー・不可視文字/タブ線は次段階）
//

import SwiftUI
import AppKit

struct AppearanceSettingsView: View {
    @AppStorage(ThemeLibrary.storageKey) private var libraryJSON = ThemeLibrary.seeded.jsonString

    /// 各ブロックの開閉状態（▶で開閉。次回開いた時も維持されるよう UserDefaults に保存）。
    // ※不可視文字・タブ線の「表示ON/OFF」は設定ウィンドウには持たず、「表示」メニュー（⌥⌘I／⌥⌘T）に一本化。
    //   ここ（外観）はテーマ由来の「色」だけを Colors ブロックで扱う。
    @AppStorage("appearance.fontExpanded")   private var fontExpanded = true
    @AppStorage("appearance.colorsExpanded") private var colorsExpanded = true
    @AppStorage("appearance.layoutExpanded") private var layoutExpanded = true

    /// フォント検索窓の入力（インクリメンタルではなく Return で確定）。
    @State private var fontSearchText = ""
    /// 確定済みの検索クエリ（Return で fontSearchText を反映）。空なら全ファミリーを表示。
    @State private var fontSearchQuery = ""

    /// 表示用にローカライズ名を持つフォントファミリー（FontCatalog.swift の共有ヘルパ）。
    private let families = FontCatalog.families()

    /// 現在のライブラリ（JSON から復元。不正なら初期ライブラリ）。
    private var library: ThemeLibrary { ThemeLibrary(jsonString: libraryJSON) ?? .seeded }

    /// 選択中テーマの編集バインディング。選択中エントリをライブラリ内で書き換える。
    private var theme: Binding<Theme> {
        Binding(
            get: { library.selected },
            set: { newValue in
                // プリセット選択中は UI 側で編集を無効化しているため set は呼ばれない。
                // userThemes に無い id（＝プリセット）なら何もしない（安全側）。
                var lib = library
                if let i = lib.userThemes.firstIndex(where: { $0.id == lib.selectedID }) {
                    lib.userThemes[i] = newValue
                }
                libraryJSON = lib.jsonString
            }
        )
    }

    /// 選択中がプリセット（編集不可）か。
    private var isPresetSelected: Bool { library.selected.isPreset }

    var body: some View {
        let t = theme.wrappedValue
        return Form {
            Section {
                Picker("Theme", selection: selectedIDBinding) {
                    Section("Presets") {
                        ForEach(Theme.presets) { th in Text(th.name).tag(th.id) }
                    }
                    if !library.userThemes.isEmpty {
                        Section("My Themes") {
                            ForEach(library.userThemes) { th in Text(th.name).tag(th.id) }
                        }
                    }
                }
                .labelsHidden()
                TextField("Name", text: nameBinding)
                    .disabled(isPresetSelected)
                HStack(spacing: 4) {
                    // テーマ追加は「選択中を複製」に一本化（プリセット固定では新規＝必ず何かのコピー）。
                    Button(action: duplicateSelected) { Label("Duplicate theme", systemImage: "square.on.square") }
                    Button(action: deleteSelected) { Label("Delete theme", systemImage: "trash") }
                        .disabled(isPresetSelected)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
            } header: {
                Text("Theme")
            } footer: {
                if isPresetSelected {
                    Text("Built-in theme. Duplicate to edit.")
                }
            }

            // 各ブロックは ▶ で開閉できる（DisclosureGroup）。畳むと内容が縮み、ウィンドウも自動で縮む。
            // プリセット選択中でも開閉はできるよう、`.disabled` は**中身（Group）だけ**に当てて
            // 見出し（▶）は常に操作可能にする。
            DisclosureGroup("Font", isExpanded: $fontExpanded) {
                Group {
                    // フォント検索（インクリメンタルではなく Return で確定）。ファミリー名＋ローカライズ名が対象。
                    fontSearchField
                    Picker("Font", selection: familyBinding) {
                        if showsCurrentFamilyAtTop {
                            // 現在テーマのフォントが検索結果に無いとき：先頭にテーマのフォント／区切り線／検索結果。
                            // （Section の区切りが区切り線として描画される。）
                            Section {
                                Text(currentFamilyLocalized).tag(currentFamily)
                            }
                            Section {
                                ForEach(displayedFamilies) { family in
                                    Text(family.localized).tag(family.name)
                                }
                            }
                        } else {
                            ForEach(displayedFamilies) { family in
                                Text(family.localized).tag(family.name)
                            }
                        }
                    }
                    Picker("Style", selection: faceBinding) {
                        ForEach(FontCatalog.faces(of: currentFamily)) { face in
                            Text(face.localizedStyle).tag(face.postScriptName)
                        }
                    }
                    Stepper(value: theme.fontSize, in: 6...96, step: 1) {
                        Text("Size: \(Int(t.fontSize)) pt")
                    }
                }
                .disabled(isPresetSelected)
            }

            DisclosureGroup("Layout", isExpanded: $layoutExpanded) {
                Group {
                    Stepper(value: theme.lineSpacing, in: 0...40, step: 1) {
                        Text("Line spacing: \(Int(t.lineSpacing)) pt")
                    }
                    Stepper(value: theme.tabWidth, in: 1...16, step: 1) {
                        Text("Tab width: \(t.tabWidth)")
                    }
                    Picker("Tab width unit", selection: tabWidthUnitBinding) {
                        ForEach(TabWidthUnit.allCases) { unit in
                            Text(unit.displayName).tag(unit)
                        }
                    }
                }
                .disabled(isPresetSelected)
            }

            DisclosureGroup("Colors", isExpanded: $colorsExpanded) {
                Group {
                    LabeledContent("Text") { ColorWell(color: colorBinding(\.textColor)) }
                    LabeledContent("Background") { ColorWell(color: colorBinding(\.backgroundColor)) }
                    LabeledContent("Cursor") { ColorWell(color: colorBinding(\.cursorColor)) }
                    // 選択色・現在行ハイライトは「自動/システム」トグルと色ウェルを1行に統合。
                    // 自動のときウェルは無効化（淡色）になり、自動色をそのまま示す。
                    LabeledContent("Selection") {
                        AutoColorControl(toggleLabel: "System", isAuto: useSystemSelectionBinding,
                                         color: colorBinding(\.selectionColor))
                    }
                    LabeledContent("Current line highlight") {
                        AutoColorControl(toggleLabel: "Auto", isAuto: currentLineAutoBinding,
                                         color: currentLineColorBinding)
                    }
                    // 不可視文字・タブ線の「色」もテーマ由来なので Colors に統合（表示ON/OFFはメニュー側）。
                    LabeledContent("Invisible Characters") {
                        AutoColorControl(toggleLabel: "Auto", isAuto: invisiblesAutoBinding,
                                         color: invisiblesColorBinding)
                    }
                    LabeledContent("Tab Guides") {
                        AutoColorControl(toggleLabel: "Auto", isAuto: tabGuideAutoBinding,
                                         color: tabGuideColorBinding)
                    }
                }
                .disabled(isPresetSelected)
            }

            // ※ 不可視文字の代替グリフ設定は専用タブ（InvisiblesSettingsView）へ独立（2026-07-08）。
            // ※ 検索パネルのフォント設定はテーマに含まれないため、このタブ（＝テーマ設定）から
            //    検索パネル自身（≡▾ メニュー「フォント…」＝ FindFieldFontView）へ移設（2026-07-10）。
        }
        .formStyle(.grouped)
    }

    /// 「自動/システム」チェックボックスと色ウェルを横並びにした共通コントロール。
    /// 自動のときウェルを無効化（淡色・操作不可）にし、自動導出色を表示する。
    private struct AutoColorControl: View {
        let toggleLabel: LocalizedStringKey
        @Binding var isAuto: Bool
        let color: Binding<Color>

        var body: some View {
            HStack(spacing: 8) {
                Toggle(toggleLabel, isOn: $isAuto).toggleStyle(.checkbox)
                ColorWell(color: color).disabled(isAuto)
            }
        }
    }

    // MARK: - テーマ管理（選択・名前・追加/複製/削除）

    /// 選択中テーマの id（変更でアクティブテーマを切り替える）。
    private var selectedIDBinding: Binding<UUID> {
        Binding(
            get: { library.selectedID },
            set: { newID in
                var lib = library
                lib.selectedID = newID
                libraryJSON = lib.jsonString
            }
        )
    }

    /// 選択中テーマの名前（リネーム）。
    private var nameBinding: Binding<String> {
        Binding(
            get: { library.selected.name },
            set: {
                var updated = theme.wrappedValue
                updated.name = $0
                theme.wrappedValue = updated
            }
        )
    }

    /// 選択中テーマを複製（見た目を引き継ぎ、新しい id・「○○ copy」名で追加して選択する）。
    /// プリセットを複製すると編集可能なユーザーテーマになる（＝プリセットを変えたいときの入口）。
    private func duplicateSelected() {
        var lib = library
        var t = lib.selected
        t.id = UUID()
        t.name = uniqueName(String(localized: "\(lib.selected.name) copy"), in: lib.allThemes)
        lib.userThemes.append(t)
        lib.selectedID = t.id
        libraryJSON = lib.jsonString
    }

    /// 選択中テーマ（ユーザーテーマのみ）を削除し、隣のテーマを選択し直す。
    /// プリセットは UI で削除無効化済み（userThemes に無いので見つからず no-op）。
    private func deleteSelected() {
        var lib = library
        guard let i = lib.userThemes.firstIndex(where: { $0.id == lib.selectedID }) else { return }
        lib.userThemes.remove(at: i)
        if lib.userThemes.isEmpty {
            lib.selectedID = Theme.lightPreset.id
        } else {
            lib.selectedID = lib.userThemes[min(i, lib.userThemes.count - 1)].id
        }
        libraryJSON = lib.jsonString
    }

    /// 同名が無ければそのまま、あれば末尾に連番を付けて一意な名前を返す。
    private func uniqueName(_ base: String, in themes: [Theme]) -> String {
        let names = Set(themes.map(\.name))
        if !names.contains(base) { return base }
        var n = 2
        while names.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: - フォント（ファミリー＋スタイル）

    /// 現在の fontName（PostScript 名 or ファミリー名）から解決した実フォント。
    private var currentFont: NSFont {
        NSFont(name: theme.wrappedValue.fontName, size: theme.wrappedValue.fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: theme.wrappedValue.fontSize, weight: .regular)
    }

    private var currentFamily: String { currentFont.familyName ?? theme.wrappedValue.fontName }

    // MARK: - フォント検索

    /// 小さめのフォント検索窓（虫眼鏡＋テキスト＋クリア。FontCatalog.swift の共有部品）。
    /// Return（`onSubmit`）で確定して Font ポップアップに反映。
    private var fontSearchField: some View {
        FontSearchRow(text: $fontSearchText, query: $fontSearchQuery)
    }

    /// Font ポップアップに出すファミリー一覧（検索クエリで絞り込み）。
    private var displayedFamilies: [FontFamily] {
        FontCatalog.filtered(families, query: fontSearchQuery)
    }

    /// 現在テーマのファミリーが検索結果に含まれないか（＝ポップアップ先頭に現在フォントを別掲＋区切り線）。
    private var showsCurrentFamilyAtTop: Bool {
        !displayedFamilies.contains { $0.name == currentFamily }
    }

    /// 現在テーマのファミリーのローカライズ表示名（別掲用）。
    private var currentFamilyLocalized: String {
        families.first { $0.name == currentFamily }?.localized
            ?? NSFontManager.shared.localizedName(forFamily: currentFamily, face: nil)
    }

    /// ファミリー選択（fontName からファミリー名を導出し、変更時は既定書体を設定）。
    private var familyBinding: Binding<String> {
        Binding(
            get: { currentFamily },
            set: { newFamily in
                var updated = theme.wrappedValue
                updated.fontName = FontCatalog.defaultFace(of: newFamily)
                theme.wrappedValue = updated
            }
        )
    }

    /// スタイル（書体）選択。選択値は PostScript 名。
    private var faceBinding: Binding<String> {
        Binding(
            get: { currentFont.fontName },   // 実フォントの PostScript 名
            set: { postScriptName in
                var updated = theme.wrappedValue
                updated.fontName = postScriptName
                theme.wrappedValue = updated
            }
        )
    }

    // MARK: - 色

    /// 「選択色にシステムカラーを使う」トグル。ONにしたら、カスタムの選択色もシステム選択色に
    /// 合わせる（あとでOFFに戻したとき、ウェルがシステム色から始まって違和感がないように）。
    /// システム色は OS の外観ではなくテーマの明暗で解決する（Theme.resolvedSystemSelectionColor）。
    private var useSystemSelectionBinding: Binding<Bool> {
        Binding(
            get: { theme.wrappedValue.useSystemSelectionColor },
            set: { useSystem in
                var updated = theme.wrappedValue
                updated.useSystemSelectionColor = useSystem
                if useSystem {
                    updated.selectionColor = updated.resolvedSystemSelectionColor
                }
                theme.wrappedValue = updated
            }
        )
    }

    /// 現在行ハイライトを「自動」にするか（自動 = currentLineHighlightColor が nil）。
    /// 自動を外したときは、その時点の自動色を初期値に入れて色が飛ばないようにする。
    private var currentLineAutoBinding: Binding<Bool> {
        Binding(
            get: { theme.wrappedValue.currentLineHighlightColor == nil },
            set: { isAuto in
                var updated = theme.wrappedValue
                updated.currentLineHighlightColor = isAuto ? nil : updated.autoCurrentLineHighlightColor
                theme.wrappedValue = updated
            }
        )
    }

    /// 現在行ハイライトのカスタム色（表示は実効色＝カスタム or 自動）。
    private var currentLineColorBinding: Binding<Color> {
        Binding(
            get: { theme.wrappedValue.effectiveCurrentLineHighlightColor.color },
            set: {
                var updated = theme.wrappedValue
                updated.currentLineHighlightColor = CodableColor($0)
                theme.wrappedValue = updated
            }
        )
    }

    /// 不可視文字の色を「自動」にするか（自動 = invisiblesColor が nil）。
    /// 自動を外したときは、その時点の自動色を初期値に入れて色が飛ばないようにする。
    private var invisiblesAutoBinding: Binding<Bool> {
        Binding(
            get: { theme.wrappedValue.invisiblesColor == nil },
            set: { isAuto in
                var updated = theme.wrappedValue
                updated.invisiblesColor = isAuto ? nil : updated.autoInvisiblesColor
                theme.wrappedValue = updated
            }
        )
    }

    /// 不可視文字のカスタム色（表示は実効色＝カスタム or 自動）。
    private var invisiblesColorBinding: Binding<Color> {
        Binding(
            get: { theme.wrappedValue.effectiveInvisiblesColor.color },
            set: {
                var updated = theme.wrappedValue
                updated.invisiblesColor = CodableColor($0)
                theme.wrappedValue = updated
            }
        )
    }

    /// タブ幅の単位（effective から取り、選択を Theme に書き戻す）。
    private var tabWidthUnitBinding: Binding<TabWidthUnit> {
        Binding(
            get: { theme.wrappedValue.effectiveTabWidthUnit },
            set: {
                var updated = theme.wrappedValue
                updated.tabWidthUnit = $0
                theme.wrappedValue = updated
            }
        )
    }

    /// タブ線の色を「自動」にするか（自動 = tabGuideColor が nil）。
    private var tabGuideAutoBinding: Binding<Bool> {
        Binding(
            get: { theme.wrappedValue.tabGuideColor == nil },
            set: { isAuto in
                var updated = theme.wrappedValue
                updated.tabGuideColor = isAuto ? nil : updated.autoTabGuideColor
                theme.wrappedValue = updated
            }
        )
    }

    /// タブ線のカスタム色（表示は実効色＝カスタム or 自動）。
    private var tabGuideColorBinding: Binding<Color> {
        Binding(
            get: { theme.wrappedValue.effectiveTabGuideColor.color },
            set: {
                var updated = theme.wrappedValue
                updated.tabGuideColor = CodableColor($0)
                theme.wrappedValue = updated
            }
        )
    }

    /// CodableColor サブプロパティを SwiftUI の Color バインディングへ橋渡しする。
    private func colorBinding(_ keyPath: WritableKeyPath<Theme, CodableColor>) -> Binding<Color> {
        Binding(
            get: { theme.wrappedValue[keyPath: keyPath].color },
            set: {
                var updated = theme.wrappedValue
                updated[keyPath: keyPath] = CodableColor($0)
                theme.wrappedValue = updated
            }
        )
    }
}
