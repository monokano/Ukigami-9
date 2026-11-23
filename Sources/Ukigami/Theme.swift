//
//  Theme.swift
//  Ukigami
//
//  エディタの外観テーマ。フォント・色・行間・タブ幅などをまとめた名前付きの設定一式。
//  まずは単一のアクティブテーマを UserDefaults に JSON 保存する。
//  （複数テーマの管理・書き出し/読み込み・ライブプレビューは次段階）
//

import SwiftUI
import AppKit

/// Codable な色表現（sRGB）。SwiftUI の Color / AppKit の NSColor と相互変換する。
struct CodableColor: Codable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var opacity: Double

    init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(
            red: Double(ns.redComponent),
            green: Double(ns.greenComponent),
            blue: Double(ns.blueComponent),
            opacity: Double(ns.alphaComponent)
        )
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: opacity) }

    /// base に accent を amount だけ寄せた不透明色（sRGB 線形補間）。
    static func blend(_ accent: CodableColor, into base: CodableColor, amount: Double) -> CodableColor {
        func mix(_ a: Double, _ b: Double) -> Double { b + (a - b) * amount }
        return CodableColor(red: mix(accent.red, base.red),
                            green: mix(accent.green, base.green),
                            blue: mix(accent.blue, base.blue), opacity: 1)
    }
}

/// タブ幅の単位。タブ停止間隔 = この単位幅 × tabWidth。
/// Xojo版踏襲: 「1/2em」「1em」「Space（欧文スペース幅）」から選ぶ。日本語は1em四方なので
/// em 単位だとタブ線が CJK の字面とキレイに揃う（ユーザー指摘 2026-06-29）。
enum TabWidthUnit: String, Codable, CaseIterable, Identifiable {
    case space      // 欧文スペース（半角スペース）の実グリフ幅
    case halfEm     // 1/2em（文字サイズ×0.5）
    case em         // 1em（文字サイズ）

    var id: String { rawValue }

    /// 設定UI表示名（ローカライズ）。
    var displayName: String {
        switch self {
        case .space:  return String(localized: "Space")
        case .halfEm: return String(localized: "1/2 em")
        case .em:     return String(localized: "1 em")
        }
    }

    /// この単位1個分の幅（pt）。
    func unitWidth(fontSize: CGFloat, spaceWidth: CGFloat) -> CGFloat {
        switch self {
        case .space:  return spaceWidth
        case .halfEm: return fontSize * 0.5
        case .em:     return fontSize
        }
    }
}

/// エディタの外観テーマ。
struct Theme: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var fontName: String
    var fontSize: Double
    var textColor: CodableColor
    var backgroundColor: CodableColor
    var cursorColor: CodableColor
    var selectionColor: CodableColor
    var useSystemSelectionColor: Bool
    /// 追加の行間（pt）。
    var lineSpacing: Double
    /// タブ幅（単位の個数）。実際の幅は `tabWidthUnit` × この個数。
    var tabWidth: Int
    /// タブ幅の単位。**nil = 既定（Space）**。Optional なのでキーを持たない保存済みテーマJSONも壊れない。
    var tabWidthUnit: TabWidthUnit?
    /// 現在行ハイライト（本文側の帯）の色。**nil = 自動**（本文色を背景に薄く乗せて導出）。
    /// Optional なので、このキーを持たない保存済みテーマJSONも nil（＝自動）として読める。
    var currentLineHighlightColor: CodableColor?
    /// 不可視文字（代替グリフ）の色。**nil = 自動**（本文色を背景へ寄せた淡色で導出）。
    var invisiblesColor: CodableColor?
    /// タブ線（タブ位置の縦罫線）の色。**nil = 自動**（本文色を背景へごく薄く寄せて導出）。
    var tabGuideColor: CodableColor?

    init(
        id: UUID = UUID(),
        name: String,
        fontName: String,
        fontSize: Double,
        textColor: CodableColor,
        backgroundColor: CodableColor,
        cursorColor: CodableColor,
        selectionColor: CodableColor,
        useSystemSelectionColor: Bool,
        lineSpacing: Double,
        tabWidth: Int,
        tabWidthUnit: TabWidthUnit? = nil,
        currentLineHighlightColor: CodableColor? = nil,
        invisiblesColor: CodableColor? = nil,
        tabGuideColor: CodableColor? = nil
    ) {
        self.id = id
        self.name = name
        self.fontName = fontName
        self.fontSize = fontSize
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.cursorColor = cursorColor
        self.selectionColor = selectionColor
        self.useSystemSelectionColor = useSystemSelectionColor
        self.lineSpacing = lineSpacing
        self.tabWidth = tabWidth
        self.tabWidthUnit = tabWidthUnit
        self.currentLineHighlightColor = currentLineHighlightColor
        self.invisiblesColor = invisiblesColor
        self.tabGuideColor = tabGuideColor
    }

    /// 実際に使うタブ幅の単位（指定があればそれ、無ければ既定 Space）。
    var effectiveTabWidthUnit: TabWidthUnit { tabWidthUnit ?? .space }

    /// 現在行ハイライトの自動色（本文背景に本文色を 8% 乗せた極薄）。
    var autoCurrentLineHighlightColor: CodableColor {
        CodableColor.blend(textColor, into: backgroundColor, amount: 0.05)
    }

    /// 実際に使う現在行ハイライト色（カスタム指定があればそれ、無ければ自動）。
    var effectiveCurrentLineHighlightColor: CodableColor {
        currentLineHighlightColor ?? autoCurrentLineHighlightColor
    }

    /// 不可視文字の自動色（本文色を背景方向へ寄せた淡色。読めるが控えめ）。
    var autoInvisiblesColor: CodableColor {
        CodableColor.blend(textColor, into: backgroundColor, amount: 0.32)
    }

    /// 実際に使う不可視文字色（カスタム指定があればそれ、無ければ自動）。
    var effectiveInvisiblesColor: CodableColor {
        invisiblesColor ?? autoInvisiblesColor
    }

    /// タブ線の自動色（本文色を背景へ寄せた淡色）。既定の黒×白なら amount 0.07＝RGB 0.93、
    /// すなわちグレイスケール93%（白）/7%（黒）の薄いグレー（ユーザー決定 2026-06-29）。
    var autoTabGuideColor: CodableColor {
        CodableColor.blend(textColor, into: backgroundColor, amount: 0.07)
    }

    /// 実際に使うタブ線色（カスタム指定があればそれ、無ければ自動）。
    var effectiveTabGuideColor: CodableColor {
        tabGuideColor ?? autoTabGuideColor
    }

    /// テーマの背景が明るいか（システム選択色のライト/ダークを決める基準。相対輝度 0.5 で判定）。
    private var hasLightBackground: Bool {
        let bg = backgroundColor
        return (0.2126 * bg.red + 0.7152 * bg.green + 0.0722 * bg.blue) > 0.5
    }

    /// 「選択色＝システム」で使う色。OS の外観ではなく**テーマの背景の明暗**で
    /// selectedTextBackgroundColor を解決する（白背景テーマは OS がダークモードでも常にライト用。
    /// そうしないと黒い本文がダークモード用の濃い選択色に埋もれる）。アクセントカラーには追従する。
    var resolvedSystemSelectionColor: CodableColor {
        let appearance = NSAppearance(named: hasLightBackground ? .aqua : .darkAqua)
        // 動的カラーの解決は成分アクセス時に走るため、sRGB 変換までブロック内で行う。
        var resolved: NSColor?
        (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            resolved = NSColor.selectedTextBackgroundColor.usingColorSpace(.sRGB)
        }
        guard let srgb = resolved else {
            return CodableColor(red: 0.70, green: 0.84, blue: 1.0)
        }
        return CodableColor(red: Double(srgb.redComponent), green: Double(srgb.greenComponent),
                            blue: Double(srgb.blueComponent), opacity: Double(srgb.alphaComponent))
    }

    /// 実際に使う選択色（システム指定ならテーマの明暗で解決したシステム色、そうでなければカスタム色）。
    var effectiveSelectionColor: CodableColor {
        useSystemSelectionColor ? resolvedSystemSelectionColor : selectionColor
    }

    /// このテーマを描くべき固定アピアランス（背景の明暗で決める）。エディタのテキストビューに
    /// これをピン留めすると、**非アクティブ時の選択色**（AppKit が自前で描く unemphasized 色）など
    /// アピアランス依存の描画が、OS の外観ではなくテーマの明暗で解決される。これをしないと、
    /// 白背景テーマを OS ダークモードで使ったとき、窓が非アクティブになった瞬間に選択が暗い
    /// グレーになって黒い本文を飲み込む（逆も同様）。
    var preferredAppearance: NSAppearance? {
        NSAppearance(named: hasLightBackground ? .aqua : .darkAqua)
    }

    /// 指定フォントを生成（見つからなければ等幅システムフォントにフォールバック）。
    var nsFont: NSFont {
        NSFont(name: fontName, size: fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    /// 現在のテーマを保存する UserDefaults キー（@AppStorage 用）。
    static let storageKey = "currentTheme"

    // MARK: - 同梱プリセット（ライブラリの初期エントリ）
    // ⚠️ id は JSON に永続化されるため、launch ごとに変わらないよう**固定 UUID** にする
    //    （UUID() を使うと毎回別 id になり、エントリが重複・選択が外れる）。

    /// Light（既定）プリセット。
    /// 現在行ハイライト（淡い黄）と不可視文字（マゼンタ）は、ユーザーが実務で使っていたテーマ
    /// 「Defaultのコピー」の値をそのまま写したもの（ステップ300・2026-09-19。値は保存 JSON から逐語）。
    static let lightPreset = Theme(
        id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
        name: "Default",
        fontName: "SourceHanCodeJP-Regular",
        fontSize: 13,
        textColor: CodableColor(red: 0, green: 0, blue: 0),
        backgroundColor: CodableColor(red: 1, green: 1, blue: 1),
        cursorColor: CodableColor(red: 0, green: 0, blue: 0),
        selectionColor: CodableColor(red: 0.70, green: 0.84, blue: 1.0),
        useSystemSelectionColor: true,
        lineSpacing: 2,
        tabWidth: 4,
        currentLineHighlightColor: CodableColor(red: 0.9995340704917908,
                                                green: 0.9970352053642273,
                                                blue: 0.8496040105819702),
        invisiblesColor: CodableColor(red: 1, green: 0.30000001192092896, blue: 1)
    )

    /// Dark プリセット（淡い文字／暗い背景／落ち着いた青の選択色）。
    /// 現在行ハイライト（グレー）・不可視文字（マゼンタ）・タブ線（グレー）は、ユーザーが実務で使っていた
    /// テーマ「Darkのコピー」の値をそのまま写したもの（ステップ301・2026-09-19。値は保存 JSON から逐語）。
    static let darkPreset = Theme(
        id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
        name: "Dark",
        fontName: "SourceHanCodeJP-Regular",
        fontSize: 13,
        textColor: CodableColor(red: 0.851, green: 0.851, blue: 0.867),
        backgroundColor: CodableColor(red: 0.122, green: 0.122, blue: 0.133),
        cursorColor: CodableColor(red: 0.851, green: 0.851, blue: 0.867),
        selectionColor: CodableColor(red: 0.231, green: 0.365, blue: 0.549),
        useSystemSelectionColor: false,
        lineSpacing: 2,
        tabWidth: 4,
        currentLineHighlightColor: CodableColor(red: 0.19928514957427979,
                                                green: 0.19928514957427979,
                                                blue: 0.19928514957427979),
        invisiblesColor: CodableColor(red: 1, green: 0.06666666269302368, blue: 1),
        tabGuideColor: CodableColor(red: 0.22644490003585815,
                                    green: 0.22644490003585815,
                                    blue: 0.22644490003585815)
    )

    /// Sepia プリセット（暖色の紙・濃い茶の文字）。
    static let sepiaPreset = Theme(
        id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
        name: "Sepia",
        fontName: "SourceHanCodeJP-Regular",
        fontSize: 13,
        textColor: CodableColor(red: 0.231, green: 0.184, blue: 0.141),
        backgroundColor: CodableColor(red: 0.957, green: 0.925, blue: 0.847),
        cursorColor: CodableColor(red: 0.231, green: 0.184, blue: 0.141),
        selectionColor: CodableColor(red: 0.902, green: 0.824, blue: 0.620),
        useSystemSelectionColor: false,
        lineSpacing: 2,
        tabWidth: 4
    )

    /// 同梱プリセット一覧（読み取り専用。コード側で固定定義し、ライブラリには保存しない）。
    static let presets: [Theme] = [lightPreset, darkPreset, sepiaPreset]

    /// プリセットの id 集合（編集可否の判定に使う）。
    static let presetIDs: Set<UUID> = Set(presets.map(\.id))

    /// このテーマが同梱プリセット（編集不可）か。
    var isPreset: Bool { Theme.presetIDs.contains(id) }

    /// 既定テーマ（＝Light プリセット）。フォールバック用。
    static let `default` = lightPreset
}

extension Theme {
    /// id・名前を無視して見た目（フォント・色・レイアウト）が同じか。
    /// 旧ライブラリの移行時に「プリセットと実質同じテーマ」を重複として吸収するのに使う。
    func hasSameAppearance(as other: Theme) -> Bool {
        var normalized = self
        normalized.id = other.id
        normalized.name = other.name
        return normalized == other
    }
}

// @AppStorage には JSON 文字列(String)として保存する。
// ※ Theme を RawRepresentable にすると、Codable 実装が「rawValue を符号化する版」に
//   解決されて `rawValue`→`encode(self)`→`rawValue`… と無限再帰するため避ける。
extension Theme {
    var jsonString: String {
        guard let data = try? JSONEncoder().encode(self),
              let string = String(data: data, encoding: .utf8) else { return "" }
        return string
    }

    init?(jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let theme = try? JSONDecoder().decode(Theme.self, from: data) else { return nil }
        self = theme
    }
}

// MARK: - テーマライブラリ（複数テーマの管理）

/// 名前付きテーマのライブラリ。**プリセットはコード側固定で保存せず、ユーザー作成テーマだけを持つ**。
/// アクティブなテーマ＝`selectedID` のエントリ（プリセット or ユーザーテーマ）。
/// `@AppStorage(ThemeLibrary.storageKey)` に JSON 文字列(String)で保存し、
/// エディタ（ContentView）と環境設定（AppearanceSettingsView）が共有する。
struct ThemeLibrary: Codable {
    /// ユーザー作成テーマ（編集可能）。プリセットは含めない。
    var userThemes: [Theme]
    var selectedID: UUID

    /// ライブラリを保存する UserDefaults キー（@AppStorage 用）。
    static let storageKey = "themeLibrary"

    /// プリセット（固定）＋ユーザーテーマ（表示順）。
    var allThemes: [Theme] { Theme.presets + userThemes }

    /// 選択中テーマ（見つからなければ Light プリセット）。
    var selected: Theme {
        allThemes.first { $0.id == selectedID } ?? Theme.lightPreset
    }

    /// 初期ライブラリ（ユーザーテーマ無し、Light プリセットを選択）。JSON 不正時のフォールバックにも使う。
    static var seeded: ThemeLibrary {
        ThemeLibrary(userThemes: [], selectedID: Theme.lightPreset.id)
    }

    // MARK: - 移行（旧 currentTheme / 旧ライブラリ形式 v1 → 現行 v2）

    /// 旧ライブラリ形式（v1: プリセットも含めて `themes` 配列に持っていた）。移行読み取り用。
    private struct LegacyV1: Codable { var themes: [Theme]; var selectedID: UUID }

    /// 旧形式（v1 ライブラリ or 旧単一テーマ）から現行ライブラリを作る。
    /// プリセットと実質同じテーマは重複として吸収し、独自カスタムだけ userThemes に残す。
    static func fromLegacy(themes: [Theme], selectedID: UUID) -> ThemeLibrary {
        let presetNames = Set(Theme.presets.map(\.name))
        var users: [Theme] = []
        var remap: [UUID: UUID] = [:]   // 旧 id → 移行後の id（プリセット or 新ユーザーテーマ）
        for t in themes {
            // id ではなく**見た目**で判定する。プリセットと実質同じなら重複として吸収（そのプリセットへ）。
            if let preset = Theme.presets.first(where: { $0.hasSameAppearance(as: t) }) {
                remap[t.id] = preset.id
            } else {
                // プリセットを編集していた等で見た目が異なるものは、ユーザーテーマとして残す。
                var kept = t
                kept.id = UUID()   // プリセット id と被らないよう振り直す
                if presetNames.contains(kept.name) { kept.name = String(localized: "\(kept.name) (custom)") }
                users.append(kept)
                remap[t.id] = kept.id
            }
        }
        let validIDs = Set(Theme.presets.map(\.id)).union(users.map(\.id))
        var sel = selectedID
        if let r = remap[sel] { sel = r }
        if !validIDs.contains(sel) { sel = Theme.lightPreset.id }
        return ThemeLibrary(userThemes: users, selectedID: sel)
    }

    /// 起動時に呼ぶ。保存済み JSON が現行(v2)ならそのまま、v1 や旧単一テーマなら現行へ正規化して保存する。
    static func migrateIfNeeded(defaults: UserDefaults = .standard) {
        let json = defaults.string(forKey: storageKey)
        // 既に現行(v2: userThemes 形式)ならそのまま。
        if let json, ThemeLibrary(jsonString: json) != nil { return }

        let lib: ThemeLibrary
        if let json, let data = json.data(using: .utf8),
           let v1 = try? JSONDecoder().decode(LegacyV1.self, from: data) {
            lib = fromLegacy(themes: v1.themes, selectedID: v1.selectedID)
        } else if let oldCurrent = defaults.string(forKey: Theme.storageKey),
                  let current = Theme(jsonString: oldCurrent) {
            lib = fromLegacy(themes: [current], selectedID: current.id)
        } else {
            lib = seeded
        }
        defaults.set(lib.jsonString, forKey: storageKey)
    }
}

extension ThemeLibrary {
    var jsonString: String {
        guard let data = try? JSONEncoder().encode(self),
              let string = String(data: data, encoding: .utf8) else { return "" }
        return string
    }

    init?(jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let lib = try? JSONDecoder().decode(ThemeLibrary.self, from: data) else { return nil }
        self = lib
    }
}
