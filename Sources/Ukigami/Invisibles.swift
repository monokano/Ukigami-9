//
//  Invisibles.swift
//  Ukigami
//
//  不可視文字の可視化に使うデータと専用フォント。
//
//  Xojo 版では、不可視文字（タブ・各種スペース・改行・制御文字など）を専用フォント
//  「Invisibles2-R」のグリフへ差し替えて表示していた。マッピング（不可視文字コード →
//  表示する代替文字）は材料 `不可視文字/InvisiblesMapping.xml` に基づく。
//
//  ここでは:
//  - `substitutions` … XML の全 use=1 エントリ（不可視文字コードポイント → 代替文字コード）。
//  - `activeCodepoints` … 今回（第1段階）実際に描画する対象。字幅を持つ常用の不可視文字に限定。
//    制御文字・ゼロ幅・各種スペースは表には残し、対象に加えるのは次段階。
//  - `InvisiblesFont` … バンドルした otf をシステム登録せず CTFont として直接読む（描画専用）。
//
//  実際の描画は UkigamiLayoutManager（NSLayoutManager サブクラス）が行う。
//

import AppKit
import CoreText

nonisolated enum Invisibles {

    /// 不可視文字のコードポイント → 表示する代替文字のコードポイント（sub）。
    /// 材料 InvisiblesMapping.xml の全 use=1 エントリ。代替文字のグリフは専用フォントが持つ。
    /// これに異体字セレクタ（下の `variationSelectorRanges`）を合成する。
    static let substitutions: [UInt32: UInt32] = {
        var map = mappingXMLEntries
        // 異体字セレクタ（ゼロ幅で存在が見えない）を、他の Cf・ゼロ幅文字と同じ汎用マーカー
        // ¦ (U+00A6) で可視化する。IVS（U+E0100–E01EF）は BMP 外なので描画側でサロゲート
        // ペア処理が要る（UkigamiLayoutManager 参照）。※ U+180E は上の表に別グリフで既出。
        let vsMarker: UInt32 = 0x00A6
        for range in variationSelectorRanges {
            for cp in range { map[cp] = vsMarker }
        }
        // NEL（U+0085・次行）は改行の一種。代替は ↵（U+21B5）。XML には無いのでここで足す。
        map[0x0085] = 0x21B5
        return map
    }()

    /// 異体字セレクタのコードポイント範囲。
    /// - VS1–VS16  : U+FE00–FE0F（SVS＝標準異体字列。絵文字の字形指定 VS15/VS16 を含む）
    /// - VS17–VS256: U+E0100–E01EF（IVS＝表意文字異体字列。追加面＝サロゲートペア）
    /// - 蒙古 FVS  : U+180B–180D, U+180F（FVS1–FVS4。U+180E は母音区切りで別扱い・既出）
    static let variationSelectorRanges: [ClosedRange<UInt32>] = [
        0xFE00...0xFE0F,
        0xE0100...0xE01EF,
        0x180B...0x180D,
        0x180F...0x180F,
    ]

    /// InvisiblesMapping.xml 由来の素の対応表（異体字セレクタ合成前）。
    private static let mappingXMLEntries: [UInt32: UInt32] = [
        0x0001: 0x00A6,  // Cc: Start Of Heading
        0x0002: 0x00A6,  // Cc: Start Of Text
        0x0003: 0x00A6,  // Cc: End Of Text
        0x0004: 0x00A6,  // Cc: End Of Transmission
        0x0005: 0x00A6,  // Cc: Enquiry
        0x0006: 0x00A6,  // Cc: Acknowledge
        0x0007: 0x00A6,  // Cc: Bell
        0x0008: 0x00A6,  // Cc: Backspace
        0x0009: 0x21E5,  // Cc: Tab
        0x000A: 0x00B6,  // Cc: LF
        0x000B: 0x21B5,  // Cc: Line Tabulation (VT) — Word の「任意指定の行区切り」の実体。↵ で他の改行系と
                         //     見分ける（¦ から変更・ステップ65。↵ は NEL と同じだが NEL は実務でほぼ出ない）
        0x000C: 0x00AC,  // Cc: Form Feed (FF) — 改ページ。行送りではないので矢印以外の ¬ で区別
                         //     （¦ から変更・ステップ65）
        0x000D: 0x23CE,  // Cc: CR
        0x000E: 0x00A6,  // Cc: Shift Out
        0x000F: 0x00A6,  // Cc: Shift In
        0x0010: 0x00A6,  // Cc: Data Link Escape
        0x0011: 0x00A6,  // Cc: Device Control One
        0x0012: 0x00A6,  // Cc: Device Control Two
        0x0013: 0x00A6,  // Cc: Device Control Three
        0x0014: 0x00A6,  // Cc: Device Control Four
        0x0015: 0x00A6,  // Cc: Negative Acknowledge
        0x0016: 0x00A6,  // Cc: Synchronous Idle
        0x0017: 0x00A6,  // Cc: End Of Transmission Block
        0x0018: 0x00A6,  // Cc: Cancel
        0x0019: 0x00A6,  // Cc: End Of Medium
        0x001A: 0x00A6,  // Cc: Substitute
        0x001B: 0x00A6,  // Cc: ESCAPE
        0x001C: 0x00A6,  // Cc: Information Separator Four (FS)
        0x001D: 0x00A6,  // Cc: Information Separator Three (GS)
        0x001E: 0x00A6,  // Cc: Information Separator Two (RS)
        0x001F: 0x00A6,  // Cc: Information Separator One (US)
        0x0020: 0x002E,  // Zs: Space
        0x007F: 0x00A6,  // Cc: Delete
        0x00A0: 0x2304,  // Zs: No-Break Space
        0x00AD: 0x00A6,  // Cf: Soft Hyphen
        0x180E: 0x29EB,  // Cf: Mongolian Vowel Separator
        0x2000: 0x00BD,  // Zs: EN Quad
        0x2001: 0x2588,  // Zs: EM Quad
        0x2002: 0x00BD,  // Zs: EN Space
        0x2003: 0x2588,  // Zs: EM Space
        0x2004: 0x2153,  // Zs: Three-Per-Em Space (⅓)
        0x2005: 0x00BC,  // Zs: Four-Per-Em Space (¼)
        0x2006: 0x2159,  // Zs: Six-Per-Em Space (⅙)
        0x2007: 0x00BD,  // Zs: Figure Space
        0x2008: 0x29EB,  // Zs: Punctuation Space
        0x2009: 0x2155,  // Zs: Thin Space (⅕)
        0x200A: 0x215B,  // Zs: Hair Space (⅛)
        0x200B: 0x00A6,  // Cf: Zero Width Space
        0x200C: 0x00A6,  // Cf: Zero Width Non-Joiner
        0x200D: 0x00A6,  // Cf: Zero Width Joiner
        0x200E: 0x00A6,  // Cf: Left-To-Right Mark (LRM)
        0x200F: 0x00A6,  // Cf: Right-To-Left Mark (RLM)
        0x2028: 0x2193,  // Zl: Line Separator
        0x2029: 0x21D3,  // Zp: Paragraph Separator
        0x202A: 0x00A6,  // Cf: Left-To-Right Embedding (LRE)
        0x202B: 0x00A6,  // Cf: Right-To-Left Embedding (RLE)
        0x202C: 0x00A6,  // Cf: Pop Directional Formatting (PDF)
        0x202D: 0x00A6,  // Cf: Left-To-Right Override (LRO)
        0x202E: 0x00A6,  // Cf: Right-To-Left Override (RLO)
        0x202F: 0x2304,  // Zs: Narrow No-Break Space
        0x205F: 0x29EB,  // Zs: Medium Mathematical Space
        0x2060: 0x00A6,  // Cf: Word Joiner
        0x2061: 0x00A6,  // Cf: Function Application
        0x2062: 0x00A6,  // Cf: Invisible Times
        0x2063: 0x00A6,  // Cf: Invisible Separator
        0x2064: 0x00A6,  // Cf: Invisible Plus
        0x2066: 0x00A6,  // Cf: Left-To-Right Isolate
        0x2067: 0x00A6,  // Cf: Right-To-Left Isolate
        0x2068: 0x00A6,  // Cf: First Strong Isolate
        0x2069: 0x00A6,  // Cf: Pop Directional Isolate
        0x206A: 0x00A6,  // Cf: Inhibit Symmetric Swapping (Deprecated)
        0x206B: 0x00A6,  // Cf: Activate Symmetric Swapping (Deprecated)
        0x206C: 0x00A6,  // Cf: Inhibit Arabic Form Shaping (Deprecated)
        0x206D: 0x00A6,  // Cf: Activate Arabic Form Shaping (Deprecated)
        0x206E: 0x00A6,  // Cf: National Digit Shapes (Deprecated)
        0x206F: 0x00A6,  // Cf: Nominal Digit Shapes (Deprecated)
        0x3000: 0x25A1,  // Zs: Ideographic Space
        0xFEFF: 0x00A6,  // Cf: Zero Width No-Break Space
        0xFFF9: 0x00A6,  // Cf: Interlinear Annotation Anchor
        0xFFFA: 0x00A6,  // Cf: Interlinear Annotation Separator
        0xFFFB: 0x00A6,  // Cf: Interlinear Annotation Terminator
    ]

    /// 今回描画する対象。**マッピング表の全コードポイント**を描画する（ユーザー要望 2026-06-29）。
    /// 字幅を持つ文字（各種スペース・タブ・改行）はきれいに収まり、ゼロ幅・制御文字（sub は主に ¦）は
    /// レイアウト幅が 0 のため文字境界に重ねて描かれる（存在の可視化が目的）。
    /// 対象を絞りたくなったら、ここを部分集合に差し替えれば描画対象だけ変えられる。
    static let activeCodepoints: Set<UInt32> = Set(substitutions.keys)

    /// 改行系（行末に置かれ、横方向の中央寄せをしない）。NEL(U+0085) も NSLayoutManager が
    /// 行分割する（実測確認済み 2026-07-06）ので含める。
    static let lineBreakCodepoints: Set<UInt32> = [0x000A, 0x000D, 0x0085, 0x2028, 0x2029]

    // ※ CRLF の合成グリフ（U+E000 `returnsymbol_paragraph`・旧 `crlfSubstitute`）はステップ64で
    //   廃止。CRLF は CR グリフの右に LF グリフをずらして並べる方式に変更（UkigamiLayoutManager）。
    //   U+E000 はフォント U-Invisibles-R に残っているが未使用。

    /// このコードポイントを今回描画するか。
    static func shouldDraw(_ codepoint: UInt32) -> Bool {
        activeCodepoints.contains(codepoint) && substitutions[codepoint] != nil
    }

    /// 専用グリフを持たない不可視文字（フォールバック描画）に使う代替文字コードポイント。
    /// 不可視フォントが U+FFFD を持てばそれを、無ければシステムフォントの � を使う（描画側で解決）。
    static let fallbackSubstitute: UInt32 = 0xFFFD

    /// 専用グリフを持たない「未対応の不可視文字」か。true なら代替として `fallbackSubstitute`（�）を出す。
    /// 判定は Unicode 一般カテゴリで、非表示系だけを対象にする（ユーザー選択 2026-07-06）:
    /// - Cc（制御）／Cf（書式）／Zl（行区切り）／Zp（段落区切り）。
    /// 可視文字・結合マーク（VS 含む）・通常スペース（Zs）は対象外。`substitutions` に既にあるものは
    /// 専用グリフを使うのでここでは false（描画側が shouldDraw を先に振り分ける）。
    /// 単独サロゲート等の不正コードは Scalar 化できないので対象外。
    static func isUnsupportedInvisible(_ codepoint: UInt32) -> Bool {
        guard substitutions[codepoint] == nil,
              let scalar = Unicode.Scalar(codepoint) else { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator:
            return true
        default:
            return false
        }
    }

    // MARK: - ユーザー設定可能なグリフ（設定ウィンドウ「外観」タブ）

    /// ユーザーが代替グリフを選べる不可視文字（よく使うものに限定。仕様確定 2026-07-08）。
    /// 候補は専用フォント U-Invisibles-R に収録済みのグリフだけ（cmap 直接引きのため、
    /// フォントに無い文字は描けない）。ゼロ幅系・制御文字などその他の不可視文字は対象外
    /// （ゼロ幅に耐える収録グリフが ¦ の 1 つしか無いため。既定表のまま固定）。
    struct ConfigurableItem {
        let codepoint: UInt32     // 対象の不可視文字
        let defaultSub: UInt32    // 既定の代替文字（`substitutions` の値と一致させること）
        let candidates: [UInt32]  // 選択候補（既定を含む）
    }

    /// 設定 UI の行順そのまま。候補はグループ（半角系スペース／全角系スペース／タブ／改行系）で共通。
    /// 改行系は LS/PS/VT/FF を追加し、プールに ⇓ を加えた6候補（ステップ65。VT=Word の段落内改行・
    /// FF=改ページが Word 原稿で頻出するため。NEL は実務でほぼ出ないので対象外のまま）。
    static let configurableItems: [ConfigurableItem] = {
        let halfSpace: [UInt32] = [0x0394, 0x002E, 0x2423, 0x2304]                   // Δ . ␣ ⌄
        let fullSpace: [UInt32] = [0x303C, 0x25A0, 0x25A1, 0x23D8, 0x2588]           // 〼 ■ □ ⏘ █
        let tab: [UInt32]       = [0x298A, 0x00AC, 0x21E5]                           // ⦊ ¬ ⇥
        let lineBreak: [UInt32] = [0x00AC, 0x2193, 0x21B5, 0x00B6, 0x23CE, 0x21D3]   // ¬ ↓ ↵ ¶ ⏎ ⇓
        return [
            ConfigurableItem(codepoint: 0x0020, defaultSub: 0x002E, candidates: halfSpace),  // 欧文スペース
            ConfigurableItem(codepoint: 0x00A0, defaultSub: 0x2304, candidates: halfSpace),  // NBSP
            ConfigurableItem(codepoint: 0x3000, defaultSub: 0x25A1, candidates: fullSpace),  // 全角スペース
            ConfigurableItem(codepoint: 0x2003, defaultSub: 0x2588, candidates: fullSpace),  // EMスペース
            ConfigurableItem(codepoint: 0x0009, defaultSub: 0x21E5, candidates: tab),        // タブ
            ConfigurableItem(codepoint: 0x000A, defaultSub: 0x00B6, candidates: lineBreak),  // 改行 LF
            ConfigurableItem(codepoint: 0x000D, defaultSub: 0x23CE, candidates: lineBreak),  // 改行 CR
            ConfigurableItem(codepoint: 0x2028, defaultSub: 0x2193, candidates: lineBreak),  // 行区切り LS
            ConfigurableItem(codepoint: 0x2029, defaultSub: 0x21D3, candidates: lineBreak),  // 段落区切り PS
            ConfigurableItem(codepoint: 0x000B, defaultSub: 0x21B5, candidates: lineBreak),  // 垂直タブ VT
            ConfigurableItem(codepoint: 0x000C, defaultSub: 0x00AC, candidates: lineBreak),  // 改ページ FF
        ]
    }()

    /// グリフ選択の UserDefaults キー（項目ごと）。値は代替文字コードポイント（Int）。未設定／0＝既定。
    static func glyphDefaultsKey(for codepoint: UInt32) -> String {
        String(format: "invisiblesGlyph.%04X", codepoint)
    }

    /// UserDefaults から現在のグリフ上書き（既定と異なる選択のみ）を読む。
    /// 候補に無い値（不正値・古い残骸）は無視して既定扱い＝壊れた設定でも描画は破綻しない。
    static func loadGlyphOverrides(from defaults: UserDefaults = .standard) -> [UInt32: UInt32] {
        var overrides: [UInt32: UInt32] = [:]
        for item in configurableItems {
            let raw = defaults.integer(forKey: glyphDefaultsKey(for: item.codepoint))
            guard raw > 0, let sub = UInt32(exactly: raw) else { continue }
            if sub != item.defaultSub, item.candidates.contains(sub) {
                overrides[item.codepoint] = sub
            }
        }
        return overrides
    }
}

/// 不可視文字描画に使う専用フォント。システムには登録せず、バンドルした otf から
/// CGFont を一度だけ読み、要求サイズごとに CTFont を作る（描画専用）。
nonisolated final class InvisiblesFont {
    static let shared = InvisiblesFont()

    /// バンドルのフォントファイル名（拡張子なし）。
    static let resourceName = "U-Invisibles-R"

    private let cgFont: CGFont?

    private init() {
        if let url = Bundle.main.url(forResource: Self.resourceName, withExtension: "otf"),
           let data = try? Data(contentsOf: url),
           let provider = CGDataProvider(data: data as CFData) {
            cgFont = CGFont(provider)
        } else {
            cgFont = nil
        }
    }

    /// 指定ポイントサイズの CTFont（フォントを読めなければ nil）。
    func ctFont(size: CGFloat) -> CTFont? {
        guard let cgFont else { return nil }
        return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
    }
}
