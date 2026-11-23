//
//  UkigamiPrintView.swift
//  Ukigami
//
//  印刷専用のオフスクリーン NSTextView（仕様: Swift版プリント仕様.md）。
//  画面のエディタは直接印刷しない＝ダークテーマの地色・現在行ハイライト・タブ線・画面幅の
//  折り返し・ズーム量を持ち込まないため、印刷のたびにこのビューを新規に組んで刷る。
//
//  - 文字=黒／地=紙の白 で固定（テーマの色は使わない。フォントはテーマと同ファミリー）。
//  - 文字サイズ・行間は呼び出し側が決めて渡す（既定＝エディタに合わせる／印刷パネルで印刷用の値に
//    切替可＝ユーザー要望 2026-10-13）。印刷パネルでの変更は setTypography で組み直してプレビューへ即反映。
//  - TextKit 1（UkigamiLayoutManager）＝エディタと同構成なので、不可視文字の可視化グリフが
//    そのまま印刷にも描ける（再実装なし）。色だけ印刷用のグレーに差し替える（画面用の淡色は
//    印刷では飛ぶ恐れがあるため）。
//  - 行高さはエディタと同じ「文字サイズ基準の固定値」（NSLayoutManagerDelegate で強制）。
//    固定行高のおかげで改ページが決定的になり、総ページ数を算術で正確に出せる。
//  - ヘッダ（左=ファイル名・右=日付）／フッタ（中央=ページ番号 / 総ページ数）は
//    drawPageBorder のオーバーライドで余白帯の中央に、本文の左右端へそろえて描く（ユーザー確定
//    レイアウト 2026-07-12・区切り罫は既定 OFF）。当初の NSView 標準機構（pageHeader / pageFooter）は
//    位置が「用紙端から余白の 1/4」固定で本文ともずれるため 2026-10-13 に廃止。lockFocus は使わない。
//

import AppKit

final class UkigamiPrintView: NSTextView, NSLayoutManagerDelegate {

    // MARK: - 定数

    /// 行高さの基準係数。⚠️ UkigamiTextView.lineHeightFactor（private）と同値に保つこと。
    /// 印刷は画面と同じ行送りにする（片方を変えるときは両方直す）。
    private static let lineHeightFactor: CGFloat = 1.2

    /// ヘッダ/フッタの文字サイズ（物理 pt。印刷倍率に左右されない）。
    private static let headerFooterFontSize: CGFloat = 9
    /// ヘッダ/フッタの文字色（50% グレー。ユーザー確定 2026-07-12。印刷で飛ばない濃さ）。
    private static let headerFooterColor = NSColor(white: 0.5, alpha: 1)

    /// 不可視文字の印刷色。画面の淡色（本文色を背景へ 32% 寄せ）は印刷では飛ぶ恐れがあるため、
    /// 印刷専用にやや濃いグレーを使う（仕様 §3.3）。
    private static let printInvisiblesColor = NSColor(white: 0.5, alpha: 1)

    // MARK: - 状態

    /// フォント・タブ幅の参照元テーマ（fontSize / lineSpacing は setTypography で差し替える）。
    private var theme: Theme

    /// 固定行高（＝エディタと同じ計算。改ページ・総ページ数の算術の基準）。
    /// ⚠️ nonisolated の行高デリゲートから読むため nonisolated(unsafe)。書き換えは setTypography
    /// （メインスレッド）のみ、読むレイアウトもメインスレッド（印刷は別スレッドを起こさない既定）。
    nonisolated(unsafe) private var fixedLineHeight: CGFloat = 0
    /// 行内ベースライン位置（行フラグメント上端からの距離。エディタと同じ計算）。
    nonisolated(unsafe) private var fixedBaselineOffset: CGFloat = 0
    /// ヘッダ左に刷るファイル名（名前だけ。無題は NSDocument.displayName の localized 名）。
    private let documentName: String
    /// ヘッダ右に刷る日付（印刷ビュー生成時点。書式は現在ロケールの中形式）。
    private let dateString: String

    /// 不可視文字を印刷するか。印刷パネルのアクセサリ（チェックボックス）から切り替わる。
    var printInvisibles: Bool {
        didSet {
            (layoutManager as? UkigamiLayoutManager)?.showsInvisibles = printInvisibles
            needsDisplay = true
        }
    }

    /// ヘッダ（左=ファイル名・右=日付）を印刷するか。アクセサリから切り替わる。
    var printsHeader: Bool { didSet { needsDisplay = true } }
    /// フッタ（中央=ページ番号 / 総ページ数）を印刷するか。アクセサリから切り替わる。
    var printsFooter: Bool { didSet { needsDisplay = true } }

    // MARK: - 生成

    /// theme の fontSize / lineSpacing は「刷る値」（エディタに合わせる場合はズーム込みの値）で渡す。
    init(text: String, theme: Theme, documentName: String,
         printInvisibles: Bool, printsHeader: Bool, printsFooter: Bool) {
        self.theme = theme
        self.documentName = documentName
        self.printInvisibles = printInvisibles
        self.printsHeader = printsHeader
        self.printsFooter = printsFooter

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        self.dateString = formatter.string(from: Date())

        // TextKit 1 スタックをエディタと同構成で組む（UkigamiLayoutManager＝不可視文字を刷れる）。
        let textStorage = NSTextStorage()
        let layoutManager = UkigamiLayoutManager()
        layoutManager.showsInvisibles = printInvisibles
        layoutManager.invisiblesColor = Self.printInvisiblesColor
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer()
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        super.init(frame: NSRect(x: 0, y: 0, width: 480, height: 100), textContainer: textContainer)

        layoutManager.delegate = self

        isEditable = false
        isSelectable = false
        isRichText = false
        drawsBackground = false          // 地は紙の白（塗らない）
        isVerticallyResizable = true
        isHorizontallyResizable = false
        textContainerInset = .zero       // 余白は NSPrintInfo のマージンで管理（改ページ算術も単純になる）
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        textStorage.setAttributedString(NSAttributedString(string: text))
        applyTypography()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - 文字サイズ・行間

    /// 文字サイズ・行間を差し替えて組み直す（印刷パネルのアクセサリから。改ページは次の
    /// knowsPageRange で apply(printInfo:) が取り直す）。
    func setTypography(fontSize: Int, lineSpacing: Int) {
        guard Double(fontSize) != theme.fontSize || Double(lineSpacing) != theme.lineSpacing else { return }
        theme.fontSize = Double(fontSize)
        theme.lineSpacing = Double(lineSpacing)
        applyTypography()
        if let info = NSPrintOperation.current?.printInfo {
            apply(printInfo: info)
        }
        needsDisplay = true
    }

    /// theme の文字サイズ・行間から、行高・ベースライン・タブ間隔・本文属性を決めて全文に当て直す。
    private func applyTypography() {
        // 本文フォント＝テーマと同ファミリー・渡されたサイズ。
        let font = theme.nsFont
        fixedLineHeight = (CGFloat(theme.fontSize) * Self.lineHeightFactor
                           + CGFloat(theme.lineSpacing)).rounded()
        let ascent = font.ascender
        let descent = -font.descender   // descender は負値
        fixedBaselineOffset = ((fixedLineHeight - (ascent + descent)) / 2 + ascent).rounded()

        (layoutManager as? UkigamiLayoutManager)?.invisiblesFontSize = CGFloat(theme.fontSize)

        // 段落スタイル＝エディタと同じタブ停止間隔（Space/½em/1em × タブ幅）。
        let style = NSMutableParagraphStyle()
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        let tabUnit = theme.effectiveTabWidthUnit.unitWidth(fontSize: CGFloat(theme.fontSize),
                                                            spaceWidth: spaceWidth)
        style.defaultTabInterval = max(1, tabUnit * CGFloat(theme.tabWidth))
        style.tabStops = []
        defaultParagraphStyle = style

        // 文字=黒 固定。リガチャ・カーニング無効はエディタと同じ（見た目を一致させる）。
        // 属性の付け替えで layoutManager のレイアウトは無効化される（行高もデリゲートが新値で再適用）。
        guard let textStorage else { return }
        textStorage.setAttributes([
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: style,
            .ligature: 0,
            .kern: 0,
        ], range: NSRange(location: 0, length: textStorage.length))
    }

    // MARK: - レイアウト（用紙幅への折り返し）

    /// 用紙・余白・倍率から本文の折り返し幅を決め、全文レイアウトして高さを確定する。
    /// 印刷はビュー座標が scalingFactor 倍で刷られるため、ビュー幅は (印字可能幅 ÷ 倍率)。
    func apply(printInfo info: NSPrintInfo) {
        let scale = info.scalingFactor > 0 ? info.scalingFactor : 1
        let contentWidth = max(10, (info.paperSize.width - info.leftMargin - info.rightMargin) / scale)
        if abs(frame.width - contentWidth) > 0.01 {
            setFrameSize(NSSize(width: contentWidth, height: frame.height))
        }
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        setFrameSize(NSSize(width: contentWidth, height: max(usedHeight, fixedLineHeight)))
    }

    /// ページ分割の直前に毎回呼ばれる。印刷パネルで用紙・向き・倍率が変わっても
    /// 正しい幅で折り返し直せるよう、ここで現在の printInfo と再同期する。
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        if let info = NSPrintOperation.current?.printInfo {
            apply(printInfo: info)
        }
        return super.knowsPageRange(range)
    }

    // MARK: - 行高さの固定（エディタと同じ行送り）

    nonisolated func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        // 固定値の書き換えはメインスレッドの setTypography のみ（レイアウトも同スレッド）。
        lineFragmentRect.pointee.size.height = fixedLineHeight
        lineFragmentUsedRect.pointee.size.height = fixedLineHeight
        baselineOffset.pointee = fixedBaselineOffset
        return true
    }

    // MARK: - ヘッダ・フッタ

    /// 総ページ数。固定行高＋インセット 0 なので算術で正確に出る:
    /// 1ページの行数 = floor(印字可能高さ ÷ 行高)、総行数 = ceil(レイアウト高さ ÷ 行高)。
    /// （NSTextView の自動改ページは行の途中で切らず行境界へ詰めるため、この式と一致する。）
    private func totalPages(printInfo info: NSPrintInfo, scale: CGFloat) -> Int {
        guard let layoutManager, let textContainer else { return 1 }
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        let totalLines = max(1, Int((usedHeight / fixedLineHeight).rounded()))
        let bodyHeight = (info.paperSize.height - info.topMargin - info.bottomMargin) / scale
        let linesPerPage = max(1, Int(bodyHeight / fixedLineHeight))
        return max(1, Int(ceil(Double(totalLines) / Double(linesPerPage))))
    }

    /// ヘッダ/フッタ共通の文字属性。
    private static func headerFooterAttributes(lineBreakMode: NSLineBreakMode = .byClipping)
        -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lineBreakMode
        return [
            .font: NSFont.systemFont(ofSize: Self.headerFooterFontSize),
            .foregroundColor: Self.headerFooterColor,
            .paragraphStyle: style,
        ]
    }

    /// ヘッダ（左=ファイル名・右=日付）とフッタ（中央=ページ番号 / 総ページ数）を各ページの余白帯に描く
    /// （ユーザー確定レイアウト 2026-07-12）。
    ///
    /// NSView 標準のヘッダ/フッタ機構（pageHeader / pageFooter）は使わない（2026-10-13 に切替）:
    /// 標準機構は用紙の端から「余白の 1/4」（56pt なら 14pt）に描き、幅は本文幅のまま左へずれる
    /// ＝ヘッダが本文より 42pt 左・日付が本文右端より 42pt 内側・ページ番号が中央より 42pt 左になり、
    /// 位置も変えられない（PDF 実測。QUIRKS 参照）。
    ///
    /// ここでは:
    /// - 左右＝本文の左右端（leftMargin / 用紙幅 − rightMargin）と中央にそろえる。
    /// - 上下＝上下の余白帯の中央。ただしプリンタの印刷可能範囲（imageablePageBounds）の外に出るなら
    ///   内側へ寄せる（ユーザー決定 2026-10-13）。本文には食い込ませない（余白帯の内側が優先）。
    /// - drawPageBorder の描画先は用紙座標（原点=用紙左下・非フリップ）で、CTM に印刷倍率が掛かっている
    ///   （macOS 15 実測）。逆倍率を掛けて物理 pt で描く＝倍率に左右されない。lockFocus は不要。
    override func drawPageBorder(with borderSize: NSSize) {
        guard printsHeader || printsFooter, let operation = NSPrintOperation.current else { return }
        let info = operation.printInfo
        let scale = info.scalingFactor > 0 ? info.scalingFactor : 1
        let paper = info.paperSize
        let left = info.leftMargin
        let right = paper.width - info.rightMargin
        guard right > left else { return }
        let imageable = info.imageablePageBounds

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let unscale = NSAffineTransform()
        unscale.scale(by: 1 / scale)
        unscale.concat()

        let attrs = Self.headerFooterAttributes()
        let lineHeight = NSAttributedString(string: "0", attributes: attrs).size().height

        if printsHeader {
            // 上の余白帯（用紙上端〜本文上端）の中央。印刷可能範囲の上端を越えるなら下げ、本文上端は越えない。
            let bodyTop = paper.height - info.topMargin
            var y = bodyTop + (info.topMargin - lineHeight) / 2
            if imageable.height > 0 { y = min(y, imageable.maxY - lineHeight) }
            y = max(y, bodyTop)

            let date = NSAttributedString(string: dateString, attributes: attrs)
            let dateWidth = date.size().width
            date.draw(at: NSPoint(x: right - dateWidth, y: y))
            // ファイル名は日付と重ならない幅で中間省略。
            let nameWidth = right - left - dateWidth - Self.headerFooterFontSize * 2
            if nameWidth > 0 {
                NSAttributedString(string: documentName,
                                   attributes: Self.headerFooterAttributes(lineBreakMode: .byTruncatingMiddle))
                    .draw(in: NSRect(x: left, y: y, width: nameWidth, height: lineHeight))
            }
        }

        if printsFooter {
            // 下の余白帯（用紙下端〜本文下端）の中央。印刷可能範囲の下端より下なら上げ、本文下端は越えない。
            let bodyBottom = info.bottomMargin
            var y = (bodyBottom - lineHeight) / 2
            if imageable.height > 0 { y = max(y, imageable.minY) }
            y = min(y, bodyBottom - lineHeight)

            let total = totalPages(printInfo: info, scale: scale)
            let footer = NSAttributedString(string: "\(operation.currentPage) / \(total)", attributes: attrs)
            footer.draw(at: NSPoint(x: (left + right - footer.size().width) / 2, y: y))
        }
    }
}
