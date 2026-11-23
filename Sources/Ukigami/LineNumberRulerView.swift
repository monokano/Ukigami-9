//
//  LineNumberRulerView.swift
//  Ukigami
//
//  行番号ガター。NSScrollView の縦ルーラーとして NSTextView に取り付ける。
//  NSRulerView を継承することで、スクロール同期・座標変換を標準機能に任せられる。
//
//  番号の付け方（論理行のみ）:
//  改行（LF・CR・CRLF。CRLF は 1 改行）で区切られた論理行の先頭にだけ番号を振る。
//  区切りの定義は検索の `^`/`$`（PCRE2 の ANYCRLF 規約）と一致させる＝行頭は `^`、行末は `$`。
//  そのため NEL(U+0085)・LS(U+2028)・PS(U+2029) は改行として数えない（NSTextView はそこで視覚的に
//  行を折るが、番号上は継続行と同じ扱い＝番号を振らない）。折り返し（ソフトラップ）された
//  継続行にも番号を振らない。各行の Y 位置は layoutManager の lineFragmentRect から
//  取るので、UkigamiTextView 側で固定した行高さにそのまま整列する。
//
//  **末尾が改行で終わる文書では、その改行の直後の空行にも番号を振る**（ステップ296。BBEdit・
//  Visual Studio Code と同じ振る舞い）。この行には文字もグリフも無いため行フラグメントの走査には
//  現れず、NSLayoutManager が「末尾が改行のとき」と「空文書のとき」だけ用意する
//  **余剰行フラグメント**（extraLineFragment）を使って描く。番号は `lineStarts.count`＝
//  ステータスバーの行数（改行の総数 + 1）と一致し、ガター幅もこの行数で算出済み（幅は変わらない）。
//
//  色はテーマから導出する（Theme のスキーマは変更しない）:
//  背景＝本文背景をわずかに調整、文字＝本文色の薄い版。
//
//  **非アクティブのときは番号を一段淡くする**（ステップ302。ウインドウのタイトルが淡くなるのに合わせる）。
//  条件はタイトルと同じ＝最前面の文書ウインドウではない（メインでもキーでもない）か、浮紙が背面のアプリ。
//  パネル操作中は文書がメインのまま＝タイトルも番号も淡くならない。**フローティング中の文書は淡くしない**
//  （他アプリで作業しながら番号を読むため。ユーザー決定 2026-09-22）。帯・罫線は変えない（ステップ299）。
//

import AppKit

final class LineNumberRulerView: NSRulerView {

    /// 番号の文字色（テーマ適用時に更新）。
    var textColor: NSColor = .secondaryLabelColor { didSet { needsDisplay = true } }
    /// ガター背景色（テーマ適用時に更新）。
    var gutterColor: NSColor = .windowBackgroundColor { didSet { needsDisplay = true } }
    /// 番号描画に使うフォント（本文フォントに追従）。
    var font: NSFont = .monospacedSystemFont(ofSize: 11, weight: .regular) {
        didSet { invalidateThickness(); needsDisplay = true }
    }

    /// 現在行のガター帯の色（テーマ適用時に更新）。
    var currentLineBandColor: NSColor = .clear { didSet { needsDisplay = true } }
    /// 現在行の番号色（通常番号より濃い。テーマ適用時に更新）。
    var currentLineTextColor: NSColor = .labelColor { didSet { needsDisplay = true } }
    /// 現在行の帯の上下の罫線のガター側の色（ガターの帯から導出。テーマ適用時に更新）。
    var currentLineRuleColor: NSColor = .clear { didSet { needsDisplay = true } }

    /// 非アクティブ時の番号色（通常番号を一段淡く。テーマ適用時に更新）。
    var inactiveTextColor: NSColor = .tertiaryLabelColor { didSet { needsDisplay = true } }
    /// 非アクティブ時の現在行の番号色（現在行の番号を一段淡く＝周りより濃いまま。テーマ適用時に更新）。
    var inactiveCurrentLineTextColor: NSColor = .secondaryLabelColor { didSet { needsDisplay = true } }
    /// この文書がフローティング中か（UkigamiNSDocument.isFloating の写し）。true なら非アクティブでも淡くしない。
    var isFloatingWindow: Bool = false {
        didSet { if isFloatingWindow != oldValue { needsDisplay = true } }
    }
    /// ウインドウ・アプリの活性状態の変化を監視するオブザーバ（番号の濃淡を描き直す）。
    private var activeStateObservers: [NSObjectProtocol] = []

    /// 番号の左右パディング（合計幅 = 桁数ぶんの数字幅 + これ）。
    private let horizontalPadding: CGFloat = 8

    /// ガターを隠すか（行番号 OFF）。`ruleThickness` を 0 にして本文が全幅を使えるようにする。
    /// ※ `NSScrollView.rulersVisible` の実行時トグルは documentView の再タイルが不安定で
    ///   本文右側に余白が残る（リサイズでも直らない）。一方 `ruleThickness` の変更は行数の桁数変化で
    ///   普段から走っており確実に再タイルされるため、その経路で幅 0 にして消す。
    var isGutterHidden: Bool = false {
        didSet {
            guard isGutterHidden != oldValue else { return }
            if isGutterHidden {
                savedReservedThickness = reservedThicknessForMarkers
                reservedThicknessForMarkers = 0
                ruleThickness = 0
            } else {
                reservedThicknessForMarkers = savedReservedThickness
                invalidateThickness()
            }
            needsDisplay = true
        }
    }
    /// 非表示にする直前のマーカー予約幅（復帰時に元へ戻す）。
    private var savedReservedThickness: CGFloat = 0

    /// 各論理行の先頭文字オフセットの索引。`lineStarts[k]` は行 (k+1) が始まる文字位置。
    /// 先頭は常に 0。行番号の算出（`lineNumber(at:)`）と行数（幅計算）の両方に使い、
    /// スクロール／描画のたびに文書先頭から改行を数え直す O(N) スキャンを避ける。
    private var lineStarts: [Int] = [0]
    /// テキスト（文字）が変わったので索引を作り直す必要があるか。
    private var lineStartsDirty = true
    /// テキスト変更を監視して索引を無効化するオブザーバ。
    private var storageObserver: NSObjectProtocol?

    private var textView: NSTextView? { clientView as? NSTextView }

    /// 強調すべき論理行番号の範囲（条件を満たさなければ nil）。
    /// キャレットのみなら 1 行、範囲選択ならまたがる論理行すべてを含む。
    /// ガターの番号強調は **本文帯のトグル（`currentLineHighlightEnabled`）とは独立**（＝行ハイライトを
    /// OFF にしても常に機能する。ユーザー決定 2026-07-11）。また **フォーカス非依存**
    /// （非アクティブでも示し続ける。本文の帯もステップ299 で同じになった。非アクティブ時は番号が一段淡くなるが
    /// 周りの番号より濃い関係は保つ＝ステップ302）かつ
    /// **マウスドラッグ中も抑止しない**（選択に追従して連続表示。点滅を避けるため。本文の帯も同じ）。
    private var highlightedLineRange: ClosedRange<Int>? {
        guard let tv = textView,
              tv.selectedRanges.count == 1,
              let storage = tv.textStorage else { return nil }
        let nsString = storage.string as NSString
        let selection = tv.selectedRange()
        let first = lineNumber(at: min(selection.location, nsString.length), in: nsString)
        guard selection.length > 0 else { return first...first }
        // 範囲の最後に含まれる文字の論理行まで（行末の \n はその行に属する）。
        let lastChar = max(0, min(selection.location + selection.length - 1, nsString.length - 1))
        let last = lineNumber(at: lastChar, in: nsString)
        return first...max(first, last)
    }

    init(scrollView: NSScrollView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = scrollView.documentView
        ruleThickness = 40
        // 自身の幅（ruleThickness）の外へ描画がはみ出して本文を覆わないようにする。
        clipsToBounds = true
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) }
        activeStateObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - 活性状態（非アクティブ時の淡色）

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeActiveState()
    }

    /// 自ウインドウのメイン／キーの出入りと、アプリのアクティブ化／非アクティブ化を監視する
    /// （いずれもタイトルの濃淡が変わる契機。ウインドウが替わったら張り直す）。
    private func observeActiveState() {
        let center = NotificationCenter.default
        activeStateObservers.forEach { center.removeObserver($0) }
        activeStateObservers = []
        guard let window else { return }
        let windowEvents: [Notification.Name] = [
            NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
        ]
        let appEvents: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
        ]
        for name in windowEvents {
            activeStateObservers.append(center.addObserver(forName: name, object: window, queue: .main) {
                [weak self] _ in self?.needsDisplay = true
            })
        }
        for name in appEvents {
            activeStateObservers.append(center.addObserver(forName: name, object: NSApp, queue: .main) {
                [weak self] _ in self?.needsDisplay = true
            })
        }
    }

    /// 番号を淡色で描くか＝タイトルが淡くなる状態（アプリが背面、または自ウインドウがメインでもキーでもない）
    /// で、かつフローティング中でない。キーだけ見るとパネル操作中にも淡くなり、タイトルと食い違う。
    private var usesInactiveColors: Bool {
        guard let window, !isFloatingWindow else { return false }
        return !(NSApp.isActive && (window.isMainWindow || window.isKeyWindow))
    }

    // MARK: - 行頭索引（行番号・行数の高速化）

    /// テキストストレージの文字変更を監視し、変更時に索引を無効化する（初回だけ登録）。
    /// 属性のみの変更（テーマ適用など）は行構成を変えないので無視する。
    private func ensureObserving(_ storage: NSTextStorage) {
        guard storageObserver == nil else { return }
        storageObserver = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification,
            object: storage,
            queue: .main
        ) { [weak self] note in
            guard let s = note.object as? NSTextStorage,
                  s.editedMask.contains(.editedCharacters) else { return }
            self?.lineStartsDirty = true
        }
    }

    /// 索引が古ければ作り直す。`character(at:)` の逐次呼び出しではなく `getCharacters` で
    /// 64K 単位に一括読みして改行を数えるので、大きな文書でも一度の走査で速い。
    /// 改行は LF・CR・CRLF のみを対象とし（`^`/`$` の ANYCRLF 規約に合わせる。NEL/LS/PS は数えない）、
    /// **CRLF は 1 改行**として扱う（CR の直後が LF ならその CR では行頭を立てず、LF 側で立てる）。
    private func ensureLineStarts(_ string: NSString) {
        guard lineStartsDirty else { return }
        var starts = [0]
        let len = string.length
        let chunk = 1 << 16
        var buffer = [unichar](repeating: 0, count: chunk)
        var base = 0
        var sawCR = false   // 直前が CR。CRLF かどうか未確定（チャンク境界もまたいで持ち越す）。
        while base < len {
            let n = min(chunk, len - base)
            string.getCharacters(&buffer, range: NSRange(location: base, length: n))
            for k in 0..<n {
                let c = buffer[k]
                if sawCR {
                    // 直前 CR：今回が LF なら CRLF（行頭は LF 側で立てる）、それ以外は CR 単独改行。
                    if c != 0x000A { starts.append(base + k) }   // 単独 CR：行頭は CR の次＝この位置
                    sawCR = false
                }
                switch c {
                case 0x000A: starts.append(base + k + 1)
                case 0x000D: sawCR = true
                default: break
                }
            }
            base += n
        }
        if sawCR { starts.append(len) }   // 末尾が単独 CR：その次（＝文末）が新しい行頭
        lineStarts = starts
        lineStartsDirty = false
    }

    // MARK: - 幅

    /// 最大行番号の桁数からガター幅を算出して反映する。
    func invalidateThickness() {
        guard !isGutterHidden else { return }   // 非表示中は幅 0 のまま据え置く
        guard let textView, let storage = textView.textStorage else { return }
        ensureObserving(storage)
        ensureLineStarts(storage.string as NSString)
        let lineCount = lineStarts.count        // 行頭の個数 = 論理行数（空文書でも [0] で 1）
        let digits = max(2, String(lineCount).count)
        let sample = String(repeating: "0", count: digits)
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        let thickness = (width + horizontalPadding).rounded(.up)
        if abs(thickness - ruleThickness) > 0.5 {
            ruleThickness = thickness
        }
    }

    // MARK: - 描画

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard !isGutterHidden else { return }   // 非表示中は何も描かない
        guard let textView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer,
              let storage = textView.textStorage else { return }

        ensureObserving(storage)   // テキスト変更で行頭索引を無効化する監視を保証

        // 背景を塗る（自身の領域だけ。rect は dirtyRect なので bounds を使う）。
        gutterColor.setFill()
        bounds.fill()

        let nsString = storage.string as NSString
        let inset = textView.textContainerInset.height
        // ルーラー上端と documentView の対応（スクロール量）。
        let relativePoint = convert(NSPoint.zero, from: textView)
        let visibleRect = textView.visibleRect

        // 非アクティブ時は番号を一段淡く（現在行も周りより濃いまま一段淡く）。帯・罫線の色は変えない。
        let inactive = usesInactiveColors
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inactive ? inactiveTextColor : textColor,
        ]
        let highlightedAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inactive ? inactiveCurrentLineTextColor : currentLineTextColor,
        ]
        let highlightedRange = highlightedLineRange

        // 可視範囲のグリフ範囲を取得し、行フラグメント単位で走査する。
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
        var glyphIndex = visibleGlyphRange.location

        // 可視範囲の先頭フラグメントの論理行番号を一度だけ算出し、以降は持ち回る
        // （行頭ごとに先頭から数え直すと可視行数×文字数で重くなるのを避ける）。
        let firstCharIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        var currentLine = lineNumber(at: firstCharIndex, in: nsString)

        while glyphIndex < NSMaxRange(visibleGlyphRange) {
            var effectiveRange = NSRange(location: 0, length: 0)
            let fragmentRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex,
                                                              effectiveRange: &effectiveRange)
            let charRange = layoutManager.characterRange(forGlyphRange: effectiveRange,
                                                         actualGlyphRange: nil)

            // この行フラグメントが論理行の先頭か（直前文字が改行、または文書先頭）。
            // CRLF は 1 改行だが、次フラグメントの直前文字は LF なのでこの判定でも二重にならない。
            let prevChar = charRange.location > 0
                ? nsString.character(at: charRange.location - 1) : 0
            let isLineStart = charRange.location == 0
                || prevChar == 0x000A || prevChar == 0x000D

            let isCurrent = highlightedRange?.contains(currentLine) ?? false

            // 現在行は、折り返しの全フラグメントに渡って帯を敷く（本文側の帯と高さを合わせる）。
            if isCurrent {
                let bandY = fragmentRect.minY + inset + relativePoint.y
                currentLineBandColor.setFill()
                NSRect(x: 0, y: bandY, width: bounds.width, height: fragmentRect.height).fill()
            }

            if isLineStart {
                let label = String(currentLine) as NSString
                let lineAttrs = isCurrent ? highlightedAttrs : attrs
                let size = label.size(withAttributes: lineAttrs)

                let y = fragmentRect.minY + inset + relativePoint.y
                    + (fragmentRect.height - size.height) / 2
                let x = ruleThickness - size.width - horizontalPadding / 2
                label.draw(at: NSPoint(x: x, y: y), withAttributes: lineAttrs)
            }

            // このフラグメントに含まれる改行ぶん、次フラグメント先頭の行番号を進める。
            // CR は +1、LF は直前が CR（＝CRLF の後半）でなければ +1（CRLF は 1 改行）。索引側と定義を揃える。
            for i in charRange.location..<NSMaxRange(charRange) {
                switch nsString.character(at: i) {
                case 0x000A:
                    if !(i > 0 && nsString.character(at: i - 1) == 0x000D) { currentLine += 1 }
                case 0x000D:
                    currentLine += 1
                default:
                    break
                }
            }

            glyphIndex = NSMaxRange(effectiveRange)
        }

        // 末尾の改行より後ろの空行にも番号を振る（BBEdit・VS Code と同じ）。
        // この行には文字もグリフも無いので上の走査には現れない＝NSLayoutManager が
        // 「末尾が改行のとき」と「空文書のとき」だけ用意する余剰行フラグメントに描く。
        // ⚠️ 末尾が改行でないときは rect に古い値が残る（CLI 実測: "abc\ndef" で (0,18,0,0)）。
        //    必ず extraLineFragmentTextContainer の有無で判定すること。
        //    CRLF・単独 CR でも余剰行は 1 つだけ＝番号が二重に振られることはない（同上）。
        if layoutManager.extraLineFragmentTextContainer != nil {
            let fragmentRect = layoutManager.extraLineFragmentRect
            // 可視範囲に入っているときだけ描く（本文座標に直して比較＝インセットぶんずらす）。
            // 巨大文書で余剰行が画面外のときの無駄描画を避ける。
            let viewY = fragmentRect.minY + inset
            if viewY < visibleRect.maxY, viewY + fragmentRect.height > visibleRect.minY {
                // 文末が属する論理行＝最終行（末尾改行の直後の空行）の番号。
                let lastLine = lineNumber(at: nsString.length, in: nsString)
                let isCurrent = highlightedRange?.contains(lastLine) ?? false
                let bandY = viewY + relativePoint.y
                if isCurrent {
                    currentLineBandColor.setFill()
                    NSRect(x: 0, y: bandY, width: bounds.width, height: fragmentRect.height).fill()
                }
                let label = String(lastLine) as NSString
                let lineAttrs = isCurrent ? highlightedAttrs : attrs
                let size = label.size(withAttributes: lineAttrs)
                let y = bandY + (fragmentRect.height - size.height) / 2
                let x = ruleThickness - size.width - horizontalPadding / 2
                label.draw(at: NSPoint(x: x, y: y), withAttributes: lineAttrs)
            }
        } else if storage.length == 0 {
            // 保険: 余剰行フラグメントがまだ用意されていない空文書でも 1 行目を出す。
            let label = "1" as NSString
            let size = label.size(withAttributes: attrs)
            let y = inset + relativePoint.y + (font.pointSize * 1.2 - size.height) / 2
            let x = ruleThickness - size.width - horizontalPadding / 2
            label.draw(at: NSPoint(x: x, y: max(y, inset + relativePoint.y)), withAttributes: attrs)
        }

        // 本文の帯の上下の罫線をガターにも通す（ステップ298。本文と 1 本の線に見せる）。
        // 高さと表示条件（行ハイライト ON。フォーカスは問わない＝ステップ299）は本文の帯そのものから取る。
        // ガターの帯・番号強調はこれとは独立に常時表示のまま（ユーザー決定 2026-07-11）。
        if let bodyView = textView as? UkigamiNSTextView,
           let band = bodyView.visibleCurrentLineBandRect {
            currentLineRuleColor.setFill()
            for rule in UkigamiNSTextView.bandRuleRects(bandMinY: band.minY + relativePoint.y,
                                                        bandMaxY: band.maxY + relativePoint.y,
                                                        width: bounds.width,
                                                        scale: bodyView.backingScale) {
                rule.fill()
            }
        }
    }

    /// 指定文字位置が属する論理行の番号（1 始まり）。
    /// 行頭索引を二分探索し、`charIndex` 以下の行頭の個数を返す（＝その位置の論理行番号）。
    private func lineNumber(at charIndex: Int, in string: NSString) -> Int {
        ensureLineStarts(string)
        // lineStarts のうち値が charIndex 以下であるものの個数（upper bound）。
        var lo = 0
        var hi = lineStarts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lineStarts[mid] <= charIndex { lo = mid + 1 } else { hi = mid }
        }
        return max(1, lo)   // lineStarts[0] == 0 なので通常 lo >= 1
    }
}
