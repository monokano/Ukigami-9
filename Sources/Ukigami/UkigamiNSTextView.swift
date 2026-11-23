//
//  UkigamiNSTextView.swift
//  Ukigami
//
//  現在行ハイライト（本文側の帯）を描く NSTextView サブクラス。
//  キャレットのある「論理行」（折り返し全体）に全幅の薄い帯を敷く。
//  ガター側の番号強調は LineNumberRulerView が担当する。
//
//  仕様（ユーザー決定 2026-06-28）:
//  - 帯は論理行全体（折り返したフラグメントすべて）に渡す。
//  - キャレットのみなら1行、範囲選択なら**またがる論理行すべて**に帯を敷き、選択に追従して連続表示
//    （オン/オフの点滅を避けるため抑止はしない。ガター側の番号強調と同じ行範囲）。
//  - **フォーカス非依存**＝パネルや他のウィンドウ・他のアプリにフォーカスが移っても消さない
//    （ユーザー決定 2026-09-19・ステップ299。ガターの帯・番号強調と同じ）。
//    ※ 当初（2026-06-28）は「エディタが第一応答者かつウィンドウがキーのときだけ表示」だった。
//  - 色はテーマから導出（専用テーマ項目は持たない）。
//  - 帯の上端・下端に 1 デバイスピクセルの罫線を引く（ユーザー決定 2026-09-19・ステップ298）。
//    帯の内側に収める（帯の高さは不変・隣の行へ食い込まない）。範囲選択では帯全体の上下だけ。
//    行番号ガターにも同じ高さで通す（LineNumberRulerView が `visibleCurrentLineBandRect` と
//    `bandRuleRects` を使う＝本文とガターで線が 1 本に繋がる）。表示条件は帯と同じ。
//

import AppKit
import QuartzCore   // CATransaction（押した瞬間に画面へ強制フラッシュするため）

final class UkigamiNSTextView: NSTextView {

    /// 現在行ハイライトの有効/無効（将来のトグル用。既定 ON）。
    /// ガターの罫線も連動するのでガターごと再描画する。
    var currentLineHighlightEnabled = true { didSet { refreshHighlight() } }
    /// 帯の色（テーマから導出してセットする）。
    var currentLineBandColor: NSColor = .clear { didSet { needsDisplay = true } }
    /// 帯の上下の罫線の色（テーマから導出してセットする）。
    var currentLineRuleColor: NSColor = .clear { didSet { needsDisplay = true } }

    /// タブ線（タブ位置の等間隔縦罫線グリッド）を表示するか。
    var showsTabGuides = false { didSet { needsDisplay = true } }
    /// タブ線の色（テーマから導出してセットする）。
    var tabGuideColor: NSColor = .clear { didSet { if showsTabGuides { needsDisplay = true } } }
    /// タブ停止の間隔（pt）。= 本文の defaultTabInterval（スペース幅×タブ幅）。
    var tabGuideInterval: CGFloat = 0 { didSet { if showsTabGuides { needsDisplay = true } } }

    /// マウスでの選択操作（ドラッグ・ダブル/トリプルクリック）が確定した＝ボタンを離した直後に
    /// 呼ばれる。「選択でコピー」の確定タイミングとして Coordinator が使う
    /// （super.mouseDown は内部トラッキングで指を離すまでブロックするので、戻った時点＝選択確定）。
    var onMouseSelectionEnd: (() -> Void)?

    /// Esc キーが押された（検索パネルが「すべてハイライト」の解除に使う。ステップ39）。
    static let escapeKeyNotification = Notification.Name("UkigamiNSTextViewEscapeKey")

    /// 検索の「すべてハイライト」中、現在マッチの選択をハイライトと同じ配色（黄地＋黒文字）で
    /// 描くための選択色オーバーライド。実際の塗り替えは UkigamiLayoutManager.fillBackgroundRectArray
    /// が行う（selectedTextAttributes の差し替えでは、ウィンドウが非キーのとき＝検索/確認パネルが
    /// キーの間の unemphasized 選択描画に効かない）。selectedTextAttributes には触れないので、
    /// テーマ適用・コピー点滅とは衝突しない。
    var selectionHighlightOverride: [NSAttributedString.Key: Any]? {
        didSet { needsDisplay = true }   // 選択済み範囲を新しい配色で描き直す
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)

        // タブ線は最背面寄り（現在行の帯より下）に描く。
        if showsTabGuides { drawTabGuides(in: rect) }

        guard let lineRect = visibleCurrentLineBandRect else { return }
        currentLineBandColor.setFill()
        lineRect.intersection(rect).fill()
        currentLineRuleColor.setFill()
        for rule in Self.bandRuleRects(bandMinY: lineRect.minY, bandMaxY: lineRect.maxY,
                                       width: bounds.width, scale: backingScale) {
            rule.intersection(rect).fill()
        }
    }

    /// 本文の帯が表示される状態なら、その矩形（ビュー座標）。表示されないなら nil。
    /// 行番号ガターが罫線を本文と同じ高さ・同じ表示条件で引くのにも使う。
    /// 表示条件は行ハイライト ON だけ（フォーカスは問わない。ステップ299）。
    var visibleCurrentLineBandRect: NSRect? {
        guard currentLineHighlightEnabled else { return nil }
        return currentLineRect()
    }

    /// 描画先の倍率（Retina＝2・非Retina＝1）。罫線を 1 デバイスピクセルにするのに使う。
    var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
    }

    /// 帯の上端・下端に引く罫線（各 1 デバイスピクセル）の矩形。帯の内側に収め、
    /// ピクセル境界に揃える（端数だと 2 ピクセルに滲む）。x は 0 から `width`。
    /// 本文とガターが同じ関数で引く＝両者の線が同じ高さで 1 本に繋がる。
    static func bandRuleRects(bandMinY: CGFloat, bandMaxY: CGFloat,
                              width: CGFloat, scale: CGFloat) -> [NSRect] {
        let pixel = 1 / scale
        func snap(_ y: CGFloat) -> CGFloat { (y * scale).rounded() / scale }
        return [NSRect(x: 0, y: snap(bandMinY), width: width, height: pixel),
                NSRect(x: 0, y: snap(bandMaxY) - pixel, width: width, height: pixel)]
    }

    /// タブ位置の等間隔縦罫線グリッドを、ビュー全幅・全高（dirty rect 範囲）に薄く描く。
    /// 本文の開始 x は textContainerInset.width＋テキストコンテナの lineFragmentPadding（既定5pt）。
    /// タブ停止はその開始位置を基準に defaultTabInterval の倍数なので、x = 開始 + n×interval に
    /// 1pt の縦線を引く（n=0＝本文左端にも引く）。padding を足さないと約5px 左へずれる。
    private func drawTabGuides(in rect: NSRect) {
        guard tabGuideInterval > 0 else { return }
        let startX = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0)
        tabGuideColor.setFill()
        var n = 0
        var x = startX + tabGuideInterval * CGFloat(n)
        while x <= rect.maxX {
            if x >= rect.minX {
                NSRect(x: x.rounded(), y: rect.minY, width: 1, height: rect.height).fill()
            }
            n += 1
            x = startX + tabGuideInterval * CGFloat(n)
        }
    }

    /// 選択がまたがる論理行（キャレットのみなら1行）の帯（全幅・ビュー座標）。表示すべきでなければ nil。
    private func currentLineRect() -> NSRect? {
        // textContainer 自体は使わないが、レイアウトが成立していることの確認として見る
        // （帯の矩形は lineFragmentRect の合併で求める＝コンテナ引数は要らない）。
        guard let layoutManager, textContainer != nil,
              selectedRanges.count == 1 else { return nil }

        let nsString = string as NSString
        let selection = selectedRange()
        // 選択の先頭・末尾が属する論理行から、またがる行すべての文字範囲を作る。
        // 行の定義は検索の `^`/`$`（ANYCRLF）＝行番号ガターと同じ LF・CR・CRLF のみ。
        // NSString.lineRange(for:) は NEL(U+0085)/LS(U+2028)/PS(U+2029) でも区切ってしまい
        // 行番号と帯がずれるので使わない。行末の改行（CRLF は2文字とも）はその行に属する。
        let startChar = min(selection.location, nsString.length)
        let endChar = selection.length > 0
            ? max(startChar, min(selection.location + selection.length - 1, nsString.length - 1))
            : startChar
        let lineStart = Self.logicalLineStart(before: startChar, in: nsString)
        let lineEnd = Self.logicalLineEnd(from: max(0, endChar), in: nsString)
        let lineRange = NSRange(location: lineStart, length: lineEnd - lineStart)
        let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange,
                                                  actualCharacterRange: nil)

        var rect: NSRect
        if glyphRange.length == 0 {
            // 空行（末尾の空行を含む）は追加行フラグメントを使う。
            if layoutManager.extraLineFragmentTextContainer != nil {
                rect = layoutManager.extraLineFragmentRect
            } else if glyphRange.location > 0 {
                // 直前グリフ（キャレット行なので可視＝レイアウト済み）のフラグメントを使う。
                // numberOfGlyphs は参照すると全文レイアウトを強制するので使わない（noncontiguous 対応）。
                rect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location - 1,
                                                      effectiveRange: nil)
            } else {
                return nil
            }
        } else {
            // 行フラグメントを1つずつ合併する（折り返したフラグメントも全部含む）。
            // ⚠️ boundingRect(forGlyphRange:in:) は使わない＝**文書末尾の改行**を含む範囲だと、
            //    その後ろの余剰行フラグメント（改行直後の空行）まで巻き込んで
            //    帯が2行ぶんの高さになる（ステップ297。CLI 実測: "\n\n\n" の3行目・
            //    "abc\ndef\n" の2行目とも高さ32pt＝2行。行の途中や末尾改行なしでは1行で正しい）。
            //    行番号ガターの帯も lineFragmentRect を使っている＝これで両者が同じ矩形になる。
            var union = CGRect.null
            var glyph = glyphRange.location
            while glyph < NSMaxRange(glyphRange) {
                var effectiveRange = NSRange(location: 0, length: 0)
                let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph,
                                                              effectiveRange: &effectiveRange)
                union = union.union(fragment)
                glyph = max(NSMaxRange(effectiveRange), glyph + 1)   // 前進を保証（無限ループ避け）
            }
            guard !union.isNull else { return nil }
            rect = union
        }

        // コンテナ座標 → ビュー座標（インセット分ずらす）。帯は全幅に伸ばす。
        rect.origin.y += textContainerInset.height
        rect.origin.x = 0
        rect.size.width = bounds.width
        return rect
    }

    /// 論理行の区切りとみなす改行（LF・CR のみ。NEL/LS/PS は含めない＝`^`/`$` の ANYCRLF 規約）。
    private static let hardLineBreaks = CharacterSet(charactersIn: "\n\r")

    /// `index` の直前で最も近い LF/CR を後方検索し、その次＝論理行頭を返す（無ければ 0）。
    /// 後方検索なので CRLF の CR 単独に当たることはない（LF 側が先に見つかる）。
    private static func logicalLineStart(before index: Int, in nsString: NSString) -> Int {
        guard index > 0 else { return 0 }
        let found = nsString.rangeOfCharacter(from: hardLineBreaks, options: .backwards,
                                              range: NSRange(location: 0, length: index))
        guard found.location != NSNotFound else { return 0 }
        return found.location + 1
    }

    /// `index` 以降で最初の LF/CR を前方検索し、改行を含めた論理行末を返す（無ければ文末）。
    /// CR の直後が LF なら CRLF＝2文字ともこの行に属する。
    private static func logicalLineEnd(from index: Int, in nsString: NSString) -> Int {
        let len = nsString.length
        guard index < len else { return len }
        let found = nsString.rangeOfCharacter(from: hardLineBreaks,
                                              range: NSRange(location: index, length: len - index))
        guard found.location != NSNotFound else { return len }
        let p = found.location
        if nsString.character(at: p) == 0x000D, p + 1 < len,
           nsString.character(at: p + 1) == 0x000A {
            return p + 2
        }
        return p + 1
    }

    /// 本文の帯とガターの番号強調をまとめて再描画する。
    private func refreshHighlight() {
        needsDisplay = true
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    // マウスのドラッグ選択中は選択が setSelectedRanges(_:affinity:stillSelecting:) の
    // stillSelecting == true で更新され、この「まだ選択中」の更新では textViewDidChangeSelection
    // 通知が飛ばない（通知は指を離して選択が確定した瞬間だけ）。そのため選択の一次ソースである
    // このメソッドを override し、ドラッグ中にも帯（本文）とガターの番号強調を追従させて、その場で
    // 画面へフラッシュする。super.mouseDown のトラッキング中でも即反映されるよう、mouseDown と同じ
    // displayIfNeeded()＋CATransaction.flush() を使う。確定時（stillSelecting == false）は従来どおり
    // textViewDidChangeSelection が担うので、ここでは何もしない。
    override func setSelectedRanges(_ ranges: [NSValue],
                                    affinity: NSSelectionAffinity,
                                    stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        guard stillSelectingFlag else { return }
        refreshHighlight()
        displayIfNeeded()
        enclosingScrollView?.verticalRulerView?.displayIfNeeded()
        CATransaction.flush()
    }

    // Esc は検索ハイライトの解除に使う（通知を投げるだけ。既定の Esc＝補完リスト表示は
    // プレーンテキスト用途では不要なので抑止する）。IME 変換中の Esc（変換取り消し）は
    // 入力コンテキストに渡すため素通しする。
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !hasMarkedText() {   // 53 = Esc
            // コピー時の空白文字警告が出ていれば、まずそれを閉じる。
            if ClipboardWhitespaceWarning.shared.handleEscapeKey(in: window) { return }
            NotificationCenter.default.post(name: Self.escapeKeyNotification, object: self)
            return
        }
        // Return＝コピー時の空白文字警告が出ていれば「削除」（修飾キーなしのみ。IME 確定は素通し）。
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if event.keyCode == 36 || event.keyCode == 76, modifiers.isEmpty, !hasMarkedText(),   // 36 = Return, 76 = テンキー Enter
           ClipboardWhitespaceWarning.shared.handleReturnKey(in: window) {
            return
        }
        super.keyDown(with: event)
    }

    // プレーンテキストエディタなので、カラーパネル由来の文字色変更は受け付けない（無効化）。
    // これをしないと、設定の色ウェルで色を選んだままエディタをクリックしたとき、共有 NSColorPanel から
    // changeColor: が飛んで本文の文字色が選択色に変わってしまう（テキスト以外の色を選んだときに発生）。
    override func changeColor(_ sender: Any?) { }

    // コピー／カットの直後にクリップボードの先頭・末尾の空白文字を判定する
    //（⌘C・⌘X・右クリック・「選択でコピー」はすべてここを通る）。
    override func copy(_ sender: Any?) {
        let changeCount = NSPasteboard.general.changeCount
        super.copy(sender)
        ClipboardWhitespaceWarning.shared.textWasCopied(in: window, previousChangeCount: changeCount)
    }

    override func cut(_ sender: Any?) {
        let changeCount = NSPasteboard.general.changeCount
        super.cut(sender)
        ClipboardWhitespaceWarning.shared.textWasCopied(in: window, previousChangeCount: changeCount)
    }

    override func mouseDown(with event: NSEvent) {
        // 押した瞬間にその行を強調する。
        // super.mouseDown は指を離すまで内部の選択トラッキングでブロックし、その間 needsDisplay は
        // 画面へフラッシュされない（静止していると離すまで反映されない）。そこで super に渡す前に、
        // クリック位置の論理行へキャレットを置いて同期描画し、CATransaction.flush() で即コミットする。
        // shift 併用（範囲拡張）は通常処理に任せる（アンカーを壊さない）。
        if !event.modifierFlags.contains(.shift) {
            let point = convert(event.locationInWindow, from: nil)
            let index = characterIndexForInsertion(at: point)
            setSelectedRange(NSRange(location: index, length: 0))
            refreshHighlight()
            displayIfNeeded()
            enclosingScrollView?.verticalRulerView?.displayIfNeeded()
            CATransaction.flush()
        }
        super.mouseDown(with: event)
        onMouseSelectionEnd?()
    }

    /// **自分の frame が変わっただけでスクロール位置を動かさない**（先頭に居るときに限る）。
    ///
    /// AppKit の `NSTextView` は frame サイズが変わるたび挿入点を可視化し直す
    /// （`_setFrameSize:forceScroll:` → `_centeredScrollRectToVisible` → `scrollRectToVisible`）。
    /// このとき合わせるのは**行フラグメントの上端**なので、キャレットが先頭にあっても
    /// `textContainerInset.height`（＝6pt）ぶん下へずれる＝**上の余白が切れて「完全な先頭ではない」**状態になる。
    /// ファイルを開くと必ず起きる: 窓が保存フレームへリサイズされ（clip 高が変わる）、
    /// さらに Noncontiguous Layout が進んで文書高が伸びるたびに frame が変わるため、
    /// **開いた後に一度スクロールを直しても、その後の frame 変化でまた 6pt 下げられる**
    /// （実測 2026-08-14: `scroll(.zero)` の16ms後に 0.0→6.0 へ戻された）。
    /// → 一度きりの補正ではなく、ずらされる当の経路（frame 変化）で押さえる。
    ///
    /// 条件を「**変化前がちょうど先頭**（0）で、**ずれ幅が上インセット以内**」に絞ってあるので、
    /// ユーザーのスクロール・検索のマッチへのジャンプ・末尾で打鍵したときの追従は一切妨げない
    /// （それらは frame 変化以外の経路、または 0 以外からの移動）。
    override func setFrameSize(_ newSize: NSSize) {
        let clipView = enclosingScrollView?.contentView
        let wasAtTop = clipView?.bounds.origin.y == 0
        super.setFrameSize(newSize)
        guard wasAtTop, let clipView else { return }
        let y = clipView.bounds.origin.y
        guard y > 0, y <= textContainerInset.height else { return }
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: 0))
        enclosingScrollView?.reflectScrolledClipView(clipView)
    }

    // ※ 帯がフォーカス連動だった頃（〜ステップ298）は、become/resignFirstResponder の override と
    //   自ウィンドウのキー状態通知で帯を描き直していた。フォーカス非依存にしたので撤去（ステップ299）。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setUpUndoViewportObserversIfNeeded()
    }

    deinit {
        undoViewportObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - Undo/Redo の表示位置維持（ステップ109）

    /// 「印」の付いた一括編集（整形パネル「実行」・検索パネル「すべて置換」）の Undo/Redo でだけ、
    /// 「見えていた内容が同じ画面位置に来る」ように合わせ直す。タイピング等ふつうの Undo は
    /// AppKit 既定（変更箇所へスクロール）のまま＝トレードオフなし（ユーザー要望 2026-07-13）。
    /// Undo を実行するのは NSUndoManager なので置換のような割り込み点がないが、
    /// will/did 通知が**同期的に**（＝描画の前に）飛ぶことを利用する：
    /// will でアンカー＋全文スナップショットを記録 → did で「印」が立っていれば前後テキストから
    /// TextLocationMapper を作って復元。did は Undo 完了直後・同じイベントサイクル内なので、
    /// NSTextView 自身のスクロール（変更範囲へのジャンプ）を描画前に上書きできる＝フリッカーは出ない
    /// （✅実機確認済み 2026-07-13）。
    private var undoViewportAnchor: ViewportAnchor?
    private var undoSnapshotText: String?
    private var undoSnapshotSelection: NSRange?
    private var viewportPreservingUndoFlag = false
    private var undoViewportObservers: [NSObjectProtocol] = []

    /// いま登録中の編集（＝現在の Undo グループ）の Undo/Redo で表示位置を維持するよう印を付ける。
    /// 一括編集の実行側が、本文変更の登録と**同じ Undo グループ内**（同じイベントサイクル）で呼ぶこと。
    /// 実体は「フラグを立てるだけの取り消しアクション」の同居＝Undo 実行中にフラグが立ち、
    /// did 通知の復元処理がそれを消費する。アクションは Redo 側にも自己再登録するので何往復でも効く。
    func markUndoGroupAsViewportPreserving() {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.viewportPreservingUndoFlag = true
            target.markUndoGroupAsViewportPreserving()   // 逆方向（Redo/Undo）にも印を付け直す
        }
    }

    private func setUpUndoViewportObserversIfNeeded() {
        guard undoViewportObservers.isEmpty else { return }
        let center = NotificationCenter.default
        // 自分の undoManager はウィンドウ/文書由来で差し替わりうるので、object 指定でなく
        // 通知ごとに「発行元 === 現在の self.undoManager」を確認する（他パネルのフィールド
        // エディタ等、無関係な undo manager の通知を除外）。
        for name in [NSNotification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange] {
            undoViewportObservers.append(
                center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                    guard let self, (note.object as AnyObject?) === self.undoManager else { return }
                    self.viewportPreservingUndoFlag = false   // 印は Undo 実行中のアクションが立てる
                    self.undoViewportAnchor = self.viewportAnchor()
                    self.undoSnapshotText = self.string
                    self.undoSnapshotSelection = self.selectedRange()
                }
            )
        }
        for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            undoViewportObservers.append(
                center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                    guard let self, (note.object as AnyObject?) === self.undoManager else { return }
                    let shouldRestore = self.viewportPreservingUndoFlag
                    self.viewportPreservingUndoFlag = false
                    defer {
                        self.undoViewportAnchor = nil
                        self.undoSnapshotText = nil
                        self.undoSnapshotSelection = nil
                    }
                    // 印のない Undo（タイピング等）は AppKit 既定のまま。
                    // このビューの本文が変わらない Undo（他オブジェクトの変更等）も触らない。
                    guard shouldRestore,
                          let anchor = self.undoViewportAnchor,
                          let oldText = self.undoSnapshotText else { return }
                    let newText = self.string
                    // `!=` は正準等価＝NFC 合成の Undo（プ→フ+U+309A）を「本文が変わらない」と
                    // 誤判定して復元ごと手を引いてしまう（FormattingEngine.literallyEqual 参照）
                    guard !FormattingEngine.literallyEqual(oldText, newText) else { return }
                    let map = TextLocationMapper.make(
                        range: NSRange(location: 0, length: (oldText as NSString).length),
                        oldTarget: oldText, newTarget: newText)
                    // Undo 既定の「復元した範囲を選択」（全文置換の Undo だと全選択）を上書きし、
                    // Undo 前の選択を内容上の位置で復元する（両端を写像・逆転はキャレットに潰す）。
                    if let selection = self.undoSnapshotSelection {
                        let newLength = (newText as NSString).length
                        let start = min(max(0, map(selection.location)), newLength)
                        let end = min(max(start, map(selection.upperBound)), newLength)
                        self.setSelectedRange(NSRange(location: start, length: end - start))
                    }
                    self.restoreViewport(anchor, mappedBy: map)
                }
            )
        }
    }
}
