//
//  UkigamiLayoutManager.swift
//  Ukigami
//
//  不可視文字（タブ・スペース・全角スペース・改行など）を可視化する NSLayoutManager。
//
//  TextKit 1（自前 NSLayoutManager）構成のうえで、通常のグリフ描画のあとに、不可視文字の
//  位置へ専用フォント Invisibles2-R の代替グリフを淡色で重ね描きする（CotEditor と同方式）。
//  既存の行高さ固定デリゲートや現在行ハイライト（本文側の帯）とは独立に動く。
//
//  座標について:
//  - NSTextView は flipped（左上原点・y は下向き）。CoreText のグリフはフォント空間で y が
//    上向きなので、描画時にベースライン位置へ平行移動し y を反転（scaleBy(y: -1)）して描く。
//

import AppKit
import CoreText

nonisolated final class UkigamiLayoutManager: NSLayoutManager {

    /// 不可視文字を表示するか。
    var showsInvisibles = false

    /// 代替グリフの描画色。
    var invisiblesColor: NSColor = .gray

    /// 代替グリフを描くサイズ（本文フォントサイズに合わせる）。サイズが変わるとグリフ送り幅も
    /// 変わるのでキャッシュを捨てる。
    var invisiblesFontSize: CGFloat = 13 {
        didSet {
            if invisiblesFontSize != oldValue {
                subGlyphCache.removeAll()
                fallbackResolved = false   // � の解決（グリフ・送り幅・フォント）もサイズ依存なので捨てる
            }
        }
    }

    /// 代替グリフをベースラインからわずかに持ち上げる量（pt）。フォントサイズ比でスケールさせる。
    /// 見た目の微調整用（ユーザー要望 2026-06-29）。
    private var baselineRaise: CGFloat { invisiblesFontSize * 0.11 }

    /// 代替文字コードポイント（sub）→ (代替グリフ, 送り幅)。サイズ変更時に作り直す。
    /// 多くの不可視文字が同じ sub（例: ¦）を共有するので、sub 側でキャッシュすると無駄がない。
    private var subGlyphCache: [UInt32: (glyph: CGGlyph, advance: CGFloat)] = [:]

    /// ユーザー設定によるグリフ上書き（不可視文字コードポイント → 代替コード）。既定選択の項目は
    /// 含まれない。設定ウィンドウでの変更は UserDefaults 経由で下の監視が拾い、再描画する。
    /// （sub 単位の subGlyphCache は上書きが変わっても他 sub と混ざらないため捨てる必要なし。）
    private var glyphOverrides: [UInt32: UInt32] = Invisibles.loadGlyphOverrides()

    override init() {
        super.init()
        observeGlyphSettings()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        observeGlyphSettings()
    }

    /// 設定ウィンドウ（外観タブ）でのグリフ選択の変更を監視する。
    /// クロージャ版 addObserver は @Sendable 絡みの警告が出るためセレクタ版を使う
    /// （セレクタ版は dealloc 時に自動解除されるので removeObserver も不要）。
    private func observeGlyphSettings() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    /// グリフ選択が変わっていたら反映して全面再描画する。
    /// UserDefaults.didChangeNotification は無関係な設定変更でも届くので、実際に上書き表が
    /// 変わったときだけ動く（比較は 7 項目の辞書同士＝十分軽い）。
    /// 通知は書き込んだスレッドで届く。設定 UI はメインスレッドで書くので、それ以外は無視してよい
    /// （描画系 API をメイン以外から触らないための安全弁）。
    @objc private func userDefaultsDidChange(_ note: Notification) {
        guard Thread.isMainThread else { return }
        let latest = Invisibles.loadGlyphOverrides()
        guard latest != glyphOverrides else { return }
        glyphOverrides = latest
        guard showsInvisibles, let length = textStorage?.length, length > 0 else { return }
        invalidateDisplay(forCharacterRange: NSRange(location: 0, length: length))
    }

    /// コードポイント → 「未対応の不可視文字か（� を出すか）」の判定キャッシュ。Unicode カテゴリ由来で
    /// フォントサイズに依らないため、サイズ変更でも捨てない。可視文字（大量の CJK 等）は false で入り、
    /// 2 回目以降のカテゴリ照会を省く。
    private var unsupportedCache: [UInt32: Bool] = [:]

    /// フォールバックの � グリフ（と送り幅・描画フォント）。不可視フォントに U+FFFD があればそれを、
    /// 無ければシステムフォントの � を使う。一度だけ解決してキャッシュ（サイズ変更で捨てる）。
    private var fallbackGlyphEntry: (glyph: CGGlyph, advance: CGFloat, ctFont: CTFont)?
    private var fallbackResolved = false

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard showsInvisibles else { return }
        drawInvisibles(forGlyphRange: glyphsToShow, at: origin)
    }

    /// 検索の現在マッチ表示中（UkigamiNSTextView.selectionHighlightOverride）は、選択範囲に
    /// かかる背景塗り（選択ハイライトを含む＝全背景塗りがこのプリミティブを通る）をその配色で
    /// 塗り替える。selectedTextAttributes の差し替えと違いウィンドウのキー状態に依らず効く
    /// （非キー時の unemphasized 選択描画は selectedTextAttributes を使わないため、検索/確認
    /// パネルがキーの間は属性差し替えだけだと選択色に戻ってしまう。ステップ159→160）。
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>,
                                          count rectCount: Int,
                                          forCharacterRange charRange: NSRange,
                                          color: NSColor) {
        var fill = color
        MainActor.assumeIsolated {   // 描画は常にメインスレッド
            if let textView = firstTextView as? UkigamiNSTextView,
               let bg = textView.selectionHighlightOverride?[.backgroundColor] as? NSColor,
               NSIntersectionRange(charRange, textView.selectedRange()).length > 0 {
                fill = bg
            }
        }
        fill.setFill()
        super.fillBackgroundRectArray(rectArray, count: rectCount,
                                      forCharacterRange: charRange, color: fill)
    }

    /// 表示範囲の不可視文字を走査し、代替グリフを描く。
    private func drawInvisibles(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let textStorage,
              let ctFont = InvisiblesFont.shared.ctFont(size: invisiblesFontSize),
              let context = NSGraphicsContext.current?.cgContext else { return }

        let string = textStorage.string as NSString
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        context.saveGState()
        context.setFillColor(invisiblesColor.cgColor)

        var charIndex = charRange.location
        let end = NSMaxRange(charRange)
        while charIndex < end {
            let unit = string.character(at: charIndex)

            // CRLF（CR+LF）: レイアウト上 CR と LF は行末の同じ位置に来るため、素朴に描くと重なる。
            // CR のグリフを行末位置に描き、LF のグリフを CR の送り幅ぶん右へずらして並べる。
            //（ステップ64。旧実装＝合成グリフ U+E000 は廃止。ユーザーが選んだ CR/LF グリフの
            //  どの組み合わせでもそのまま並ぶ＝フォント側の合字追加が不要。E000 はフォントに
            //  残っているが未使用。）CR のグリフを引けない異常時はこの分岐を取らず、下の
            //  個別描画（従来どおり重なる）に任せる。
            if unit == 0x000D, charIndex + 1 < end, string.character(at: charIndex + 1) == 0x000A,
               let cr = glyph(for: 0x000D, ctFont: ctFont) {
                drawGlyph(cr.glyph,
                          advance: cr.advance,
                          forCharacterAt: charIndex,
                          isLineBreak: true,
                          ctFont: ctFont,
                          origin: origin,
                          context: context)
                if let lf = glyph(for: 0x000A, ctFont: ctFont) {
                    drawGlyph(lf.glyph,
                              advance: lf.advance,
                              forCharacterAt: charIndex,   // CR と同じ行末位置を基準に
                              isLineBreak: true,
                              ctFont: ctFont,
                              origin: origin,
                              context: context,
                              xOffset: cr.advance)         // CR の送り幅ぶん右へ
                }
                charIndex += 2
                continue
            }

            // 基本は UTF-16 1 単位＝1 コードポイント。ただし IVS（U+E0100–E01EF）など BMP 外の
            // 対象はサロゲートペアなので、上位＋下位を合成して真のコードポイントを得る。
            var codepoint = UInt32(unit)
            var length = 1
            if UTF16.isLeadSurrogate(unit), charIndex + 1 < end {
                let low = string.character(at: charIndex + 1)
                if UTF16.isTrailSurrogate(low) {
                    codepoint = 0x10000
                        + ((UInt32(unit) - 0xD800) << 10)
                        + (UInt32(low) - 0xDC00)
                    length = 2
                }
            }
            if Invisibles.shouldDraw(codepoint) {
                if let entry = glyph(for: codepoint, ctFont: ctFont) {
                    drawGlyph(entry.glyph,
                              advance: entry.advance,
                              forCharacterAt: charIndex,
                              isLineBreak: Invisibles.lineBreakCodepoints.contains(codepoint),
                              ctFont: ctFont,
                              origin: origin,
                              context: context)
                }
            } else if isUnsupportedInvisibleCached(codepoint), let fb = fallbackGlyph() {
                // 専用グリフを持たない非表示系（Cc/Cf/Zl/Zp）は � で存在だけ示す。改行系は既に
                // 専用グリフ対応済みなのでここには来ない＝中央寄せでよい（isLineBreak: false）。
                drawGlyph(fb.glyph,
                          advance: fb.advance,
                          forCharacterAt: charIndex,
                          isLineBreak: false,
                          ctFont: fb.ctFont,
                          origin: origin,
                          context: context)
            }
            charIndex += length
        }

        context.restoreGState()
    }

    /// 1 つの代替グリフを、不可視文字のレイアウト位置に描く。
    /// `xOffset` はレイアウト位置からの右方向の追加ずらし（CRLF の LF を CR の右に並べる用）。
    private func drawGlyph(
        _ subGlyph: CGGlyph,
        advance subAdvance: CGFloat,
        forCharacterAt charIndex: Int,
        isLineBreak: Bool,
        ctFont: CTFont,
        origin: NSPoint,
        context: CGContext,
        xOffset: CGFloat = 0
    ) {
        let glyphIndex = glyphIndexForCharacter(at: charIndex)
        var lineGlyphRange = NSRange(location: 0, length: 0)
        let lineRect = lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineGlyphRange)
        let location = location(forGlyphAt: glyphIndex)   // 行フラグメント原点からの相対（y はベースライン）

        // 横位置: 改行系は行末にそのまま置く。字幅を持つものは、その文字の送り幅の中央へ寄せる。
        var x = origin.x + lineRect.origin.x + location.x + xOffset
        if !isLineBreak {
            let cellAdvance = cellAdvanceForGlyph(at: glyphIndex, lineGlyphRange: lineGlyphRange, glyphX: location.x)
            x += (cellAdvance - subAdvance) / 2
        }
        // flipped 座標では y が小さいほど上。少しだけ持ち上げる。
        let baselineY = origin.y + lineRect.origin.y + location.y - baselineRaise

        // flipped コンテキストでグリフを正立させる（ベースラインへ移動して y を反転）。
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: x, y: baselineY)
        context.scaleBy(x: 1, y: -1)
        var glyph = subGlyph
        var position = CGPoint.zero
        CTFontDrawGlyphs(ctFont, &glyph, &position, 1, context)
        context.restoreGState()
    }

    /// 不可視文字 1 文字分の送り幅（セル幅）。次グリフとの位置差から求め、行末では
    /// 当該グリフ1個のレイアウト矩形（boundingRect）の幅を使う。
    /// 使用矩形（lineFragmentUsedRect）の右端は使わない＝lineFragmentPadding（既定5pt）を
    /// 含んで 5pt 大きく出るため、行末の不可視文字だけ中央寄せが 2.5pt 右へずれる
    /// （ステップ147 で実測。行末＝文書末尾・折り返し位置・全角のみの行のいずれも
    ///  boundingRect が行中と同じ正確なセル幅を返すことを確認済み）。
    private func cellAdvanceForGlyph(at glyphIndex: Int, lineGlyphRange: NSRange, glyphX: CGFloat) -> CGFloat {
        // 送り幅を持たないグリフ（.null＝異体字セレクタなど、直前の字と1クラスタを成す字）はセル幅 0。
        // 行の途中なら下の「次グリフとの位置差」でも 0 になるが、**行末では boundingRect が
        // クラスタ全体（＝直前の字を含む）の矩形を返す**ため、その幅の半分だけ右へずれる
        // （ステップ205。VS16 U+FE0F の直後に文字が無いとき＝文書末・折り返し行末で 12.5pt ずれた）。
        if propertyForGlyph(at: glyphIndex).contains(.null) { return 0 }
        let nextGlyph = glyphIndex + 1
        if nextGlyph < NSMaxRange(lineGlyphRange) {
            return max(0, location(forGlyphAt: nextGlyph).x - glyphX)
        }
        // 行内最後のグリフ: 自身のレイアウト矩形の幅をセル幅とみなす。
        guard let container = textContainer(forGlyphAt: glyphIndex, effectiveRange: nil) else {
            return 0
        }
        return boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1),
                            in: container).width
    }

    /// 不可視文字（source コードポイント）→ 代替グリフ。ユーザー設定の上書きを先に見て、
    /// 無ければ既定表（substitutions）で sub を引いてから取得する。
    private func glyph(for codepoint: UInt32, ctFont: CTFont) -> (glyph: CGGlyph, advance: CGFloat)? {
        guard let subCodepoint = glyphOverrides[codepoint] ?? Invisibles.substitutions[codepoint] else { return nil }
        return subGlyph(subCodepoint, ctFont: ctFont)
    }

    /// 代替文字コードポイント（sub）→ 代替グリフ（と送り幅）。専用（不可視）フォントの cmap 直接引き。
    /// sub コードポイント単位でキャッシュ（呼び出しは常に不可視フォントなのでフォント違いの取り違えなし）。
    private func subGlyph(_ subCodepoint: UInt32, ctFont: CTFont) -> (glyph: CGGlyph, advance: CGFloat)? {
        if let cached = subGlyphCache[subCodepoint] { return cached }
        guard let entry = rawGlyph(subCodepoint, ctFont: ctFont) else { return nil }
        subGlyphCache[subCodepoint] = entry
        return entry
    }

    /// 指定フォントで sub 文字のグリフと送り幅を引く（キャッシュなし）。グリフが無ければ nil。
    private func rawGlyph(_ subCodepoint: UInt32, ctFont: CTFont) -> (glyph: CGGlyph, advance: CGFloat)? {
        guard let scalar = Unicode.Scalar(subCodepoint) else { return nil }
        var utf16 = Array(String(scalar).utf16)   // 代替文字はすべて BMP（1 単位）
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        guard CTFontGetGlyphsForCharacters(ctFont, &utf16, &glyphs, utf16.count),
              let glyph = glyphs.first, glyph != 0 else { return nil }

        var advance = CGSize.zero
        var g = glyph
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &g, &advance, 1)
        return (glyph: glyph, advance: advance.width)
    }

    /// フォールバック（未対応の不可視文字）に描く � の (グリフ, 送り幅, 描画フォント)。
    /// 不可視フォントに U+FFFD があればそれ、無ければシステムフォントの � を使う。一度だけ解決。
    private func fallbackGlyph() -> (glyph: CGGlyph, advance: CGFloat, ctFont: CTFont)? {
        if fallbackResolved { return fallbackGlyphEntry }
        fallbackResolved = true
        let cp = Invisibles.fallbackSubstitute
        // 1) 不可視フォント（あれば将来差し替えたグリフを自動採用）。
        if let ctFont = InvisiblesFont.shared.ctFont(size: invisiblesFontSize),
           let e = rawGlyph(cp, ctFont: ctFont) {
            fallbackGlyphEntry = (e.glyph, e.advance, ctFont)
        } else {
            // 2) システムフォントの �（フォント作業なしで確実に出る）。
            let sysCT = NSFont.systemFont(ofSize: invisiblesFontSize) as CTFont
            if let e = rawGlyph(cp, ctFont: sysCT) {
                fallbackGlyphEntry = (e.glyph, e.advance, sysCT)
            } else {
                fallbackGlyphEntry = nil
            }
        }
        return fallbackGlyphEntry
    }

    /// 「未対応の不可視文字か」をキャッシュ付きで判定（Unicode カテゴリ照会を 1 コードポイント 1 回に）。
    private func isUnsupportedInvisibleCached(_ codepoint: UInt32) -> Bool {
        if let cached = unsupportedCache[codepoint] { return cached }
        let result = Invisibles.isUnsupportedInvisible(codepoint)
        unsupportedCache[codepoint] = result
        return result
    }
}
