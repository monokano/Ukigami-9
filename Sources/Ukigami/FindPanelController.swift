//
//  FindPanelController.swift
//  Ukigami
//
//  検索置換パネル（Xojo版準拠・ステップ39）。
//  - 検索/置換フィールドは複数行の NSTextView。エディタと同じ UkigamiLayoutManager で
//    不可視文字を常時可視化する（全角スペース・タブの見分けは DTP の検索で必須）。
//  - エンジンは同梱 PCRE2（PCRE2Regex）。「正規表現」OFF は同エンジンのリテラルモード。
//  - 「前へ」は全マッチから選ぶ方式（PCRE2 に後方検索は無い）。
//  - 置換のテンプレート展開は全文＋マッチ位置で行う（後読み・先読みがマッチ範囲の外の
//    文脈を参照できるようにするため）。「正規表現」OFF のときは置換文字列を字義どおり使う。
//  - 「選択範囲のみ」は検索と置換（次へ/前へ・置換・すべて置換）の範囲を選択に限定する
//    （activeSearchScope。「次へ」で選択がマッチへ潰れても元の選択範囲を固定スコープとして保つ）。
//  - 対象は常に最前面の文書ウィンドウ（パネルは NSPanel なので main にならず、
//    NSDocumentController.currentDocument が文書を指し続ける）。設定ウインドウ等が main のときは
//    いちばん手前の文書ウインドウへフォールバック（UkigamiNSDocument.frontmostForPanels。ステップ326）。
//

import AppKit
import SwiftUI   // フォント設定ポップオーバー（FindFieldFontView）のホスト用

/// 検索マッチ以外を半透明グレーで覆い、マッチ箇所を「窓」として際立たせるオーバーレイ
/// （NSTextView 標準検索の演出の再現。標準のものは NSTextFinder のプライベート実装で、
/// NSTextFinder 自体が正規表現に使えないため自前で描く）。イベントは全て透過する。
final class FindDimmingOverlay: NSView {

    /// 窓を開けるマッチ範囲（本文の UTF-16 範囲）。矩形は描画のたびに現在のレイアウトから計算する
    /// （リサイズによる折り返し変化に自動追従）。
    var matchRanges: [NSRange] = [] { didSet { needsDisplay = true } }

    /// NSTextView と座標系を合わせる（左上原点）。
    override var isFlipped: Bool { true }

    /// クリック・ドラッグは下のテキストビューへ素通し。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// スクロール（bounds 原点）／リサイズ（frame サイズ）追従用の監視。
    private var observers: [NSObjectProtocol] = []

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// 覆いは本文全体ではなく「可視領域だけ」を覆う。こうすると Noncontiguous Layout のまま
    /// 全文レイアウトを強制せずに済む（本文全高に依存しない＝「次へ」で全文を組む必要がない）。
    /// スーパービュー（本文ビュー）に付いた/外れたら、可視領域追従の監視を張り直す。
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        guard let textView = superview as? NSTextView,
              let clipView = textView.enclosingScrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true
        syncToVisibleRect()
        let center = NotificationCenter.default
        // スクロール（bounds 原点の変化）に追従。
        observers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main
        ) { [weak self] _ in
            self?.syncToVisibleRect()
        })
        // リサイズ（frame サイズの変化）に追従。本文の再折り返しが通知の後に反映されることがあるので、
        // 次ランループでもう一度合わせ直す（＝リサイズ直後の穴ズレを解消）。
        observers.append(center.addObserver(
            forName: NSView.frameDidChangeNotification, object: clipView, queue: .main
        ) { [weak self] _ in
            self?.syncToVisibleRect()
            DispatchQueue.main.async { self?.syncToVisibleRect() }
        })
    }

    /// フレームを可視領域へ合わせて再描画する（スクロール・リサイズのたび）。
    private func syncToVisibleRect() {
        guard let textView = superview as? NSTextView else { return }
        frame = textView.visibleRect
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView = superview as? NSTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        // 覆い全面（＝可視領域）を塗るパスに、マッチ矩形（角丸）を even-odd で「穴」として抜く。
        let path = NSBezierPath(rect: bounds)
        path.windingRule = .evenOdd
        let inset = textView.textContainerInset
        let origin = frame.origin   // 本文ビュー座標での覆いの原点（可視領域の左上）

        // 画面内のマッチだけ穴を計算する（画面外のマッチには触れず、レイアウトを誘発しない）。
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: frame, in: textContainer)
        let visibleCharRange = layoutManager.characterRange(forGlyphRange: visibleGlyphRange,
                                                            actualGlyphRange: nil)
        for range in matchRanges where range.length > 0 {
            let clipped = NSIntersectionRange(range, visibleCharRange)
            guard clipped.length > 0 else { continue }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: clipped,
                                                      actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: textContainer
            ) { rect, _ in
                // 本文ビュー座標 → 覆い座標（可視領域の原点ぶん引く）。
                let window = rect.offsetBy(dx: inset.width, dy: inset.height)
                    .insetBy(dx: -2, dy: -1)
                    .offsetBy(dx: -origin.x, dy: -origin.y)
                path.append(NSBezierPath(roundedRect: window, xRadius: 3, yRadius: 3))
            }
        }
        NSColor(white: 0, alpha: 0.20).setFill()   // マッチ以外の覆い（ほんの少し薄く。ユーザー要望 2026-07-15）
        path.fill()
    }
}

/// Esc で閉じるパネル（1段目のハイライト解除は UkigamiPanel が担い、
/// ここには2段目＝閉じ方だけを書く）。
final class FindPanel: UkigamiPanel {
    override func closeFromEscape() {
        if let controller = windowController as? FindPanelController {
            controller.hidePanel()   // 検索スコープの解除も一緒に
        } else {
            orderOut(nil)
        }
    }
}

/// 空のときだけプレースホルダーを薄い色で描く NSTextView（検索/置換欄用）。
/// NSTextField と違い NSTextView に標準のプレースホルダー API は無いため自前描画。
/// 表示は「空なら常に表示」＝フォーカス中も入力までは見える（macOS 標準の流儀。
/// パネルを開いた直後は検索欄にフォーカスが当たるため、フォーカスで消す方式だと
/// ラベル代わりの役目を果たせない。ユーザー決定 2026-07-04）。
final class PlaceholderTextView: NSTextView {

    var placeholderString: String = "" { didSet { needsDisplay = true } }

    /// 実テキストとベースラインを揃えるためのオフセット（行高さ固定の値。
    /// FindPanelController.applyFieldFont() が fieldBaselineOffset を設定する）。
    var placeholderBaselineOffset: CGFloat = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !placeholderString.isEmpty, string.isEmpty else { return }
        let font = (typingAttributes[.font] as? NSFont)
            ?? .systemFont(ofSize: NSFont.systemFontSize)
        // 実テキストの描画開始位置（コンテナ原点＋行断片パディング）に合わせ、
        // ベースラインを実テキストと揃える（draw(at:) の指定点は左上）。
        let origin = NSPoint(
            x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerOrigin.y + max(placeholderBaselineOffset - font.ascender, 0))
        (placeholderString as NSString).draw(
            at: origin,
            withAttributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor])
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true   // 全文削除で空に戻ったときの再表示を確実にする
    }
}

@MainActor
final class FindPanelController: NSWindowController, NSTextViewDelegate, NSMenuDelegate,
                                 NSLayoutManagerDelegate, NSWindowDelegate {

    static let shared = FindPanelController()

    private enum DefaultsKey {
        static let usesRegex       = "findUsesRegex"
        static let ignoresCase     = "findIgnoresCase"
        static let wrapsAround     = "findWrapsAround"
        static let inSelection     = "findInSelectionOnly"
        // 検索欄・置換欄のテキストも記憶し、次回起動でパネルを開いたときに復元する
        // （ユーザー要望 2026-07-15・ステップ116）。
        static let searchString    = "findSearchText"
        static let replaceString   = "findReplaceText"
        // フォント設定（サイズ/ファミリー/スタイル）のキーは FindFieldFont.Key
        // （ストック/整形の行エディタと共有）。
    }

    // MARK: UI 部品

    private var searchTextView: NSTextView!
    private var replaceTextView: NSTextView!
    private var regexCheckbox: NSButton!
    private var ignoreCaseCheckbox: NSButton!
    private var wrapCheckbox: NSButton!
    private var inSelectionCheckbox: NSButton!
    private var statusLabel: NSTextField!
    private var stockMenu: NSMenu!
    private var historyMenu: NSMenu!
    /// ≡▾ ボタン（右上。ストック関連メニュー）。
    private var stockMenuButton: MenuButton!
    /// 右下の「…」＝検索置換欄のフォント設定ポップオーバーの入口（2026-08-18 ユーザー要望で
    /// ≡▾ メニューの「フォント…」から移設）。他パネルのフッタ「…」と同じ部品・同じ見た目。
    /// ※ ラベルは他パネルの「…」と同じ "More Actions" ではなく**何が出るか**にした
    ///   （現状この「…」の中身はフォント設定だけ＝メニューから移して入口が1つになったので、
    ///   ホバーで中身が分かるほうが見つけやすい。項目が増えたら "More Actions" へ戻す）。
    private let moreButton = AddRemoveButton.makeFlatButton(
        symbol: "ellipsis",
        accessibilityDescription: String(localized: "Find & Replace Field Font"))
    /// フォント設定ポップオーバー（表示中の toggle 用に保持）。
    private var fontPopover: NSPopover?
    /// @ ボタン（正規表現記法の挿入。検索欄用／置換欄用。「正規表現」OFF で無効化）。
    private var searchInsertButton: HoverIconButton!
    private var replaceInsertButton: HoverIconButton!
    /// 挿入メニュー（内容は固定なので構築は一度だけ）。
    private var searchInsertMenu: NSMenu!
    private var replaceInsertMenu: NSMenu!

    /// 検索欄・置換欄の Undo は別々のスタック（ユーザー要望 2026-07-03）。
    /// ⌘Z はフォーカスされている（キャレットが点滅している）フィールドにだけ効く。
    /// 同じウィンドウの NSTextView は既定ではウィンドウの UndoManager を共有してしまうため、
    /// delegate の undoManager(for:) でフィールドごとに供給する。
    private let searchUndoManager = UndoManager()
    private let replaceUndoManager = UndoManager()

    /// 行高さ固定（エディタと同じ方式＝文字サイズ×1.2 をフォントに依らず強制）。
    /// applyFieldFont() が計算し、NSLayoutManagerDelegate が全行へ適用する。
    private var fieldLineHeight: CGFloat = 0
    private var fieldBaselineOffset: CGFloat = 0

    /// 直近に適用したフォントファミリー／スタイル（設定変更の検出用。サイズは自パネル内
    /// でしか変わらない＝行エディタのシートとは別キーで独立）。
    private var appliedFontFamily: String?
    private var appliedFontFace: String?
    /// 適用済みの「正規表現をカラーリングする」設定（UserDefaults.didChange の間引き用）。
    private var appliedRegexColoring: Bool?
    /// 適用済みの「不可視文字をグレーにする」設定（同・間引き用）。
    private var appliedFieldInvisiblesGray: Bool?
    /// 設定（UserDefaults）変更の監視。
    private var defaultsObserver: NSObjectProtocol?

    /// 「すべてハイライト」中のエディタと、その解除トリガ（本文編集・Esc）の監視。
    private weak var highlightedTextView: NSTextView?
    private var highlightObservers: [NSObjectProtocol] = []
    /// 現在貼ってあるハイライトの範囲群（貼り直し要否の判定用）。
    private var appliedHighlightRanges: [NSRange] = []
    /// 現在のハイライトが外部パネル（確認パネル）から張られたものか。
    /// 外部からの解除要求は外部が張ったときだけ従う（検索パネル自身のものは消さない）。
    private var highlightsAreExternal = false
    /// マッチ以外を暗くするオーバーレイ（ハイライトと同時に付け外しする）。
    private weak var dimmingOverlay: FindDimmingOverlay?
    /// 「ポヨン」演出中のチップ（現在マッチのスナップショット）。
    private var matchPopViews: [NSView] = []

    /// 直近の全マッチのキャッシュ。連続「次へ/前へ」で同じ全文走査を繰り返さないための保持
    /// （とくに大きな文書＝Noncontiguous を使う場面で効く）。検索条件（文字列・オプション・
    /// 対象エディタ）が変わればキー比較で外れ、本文が編集されれば cacheInvalidationObserver で捨てる。
    private var cachedMatches: [PCRE2Regex.Match]?
    private weak var cachedTextView: NSTextView?   // 弱参照＝閉じた文書のアドレス再利用による誤ヒットを防ぐ
    private var cachedSearchString: String?
    private var cachedUsesRegex = false
    private var cachedIgnoresCase = false
    private var cachedScope: NSRange?   // 「選択範囲のみ」の対象範囲（nil＝文書全体）。変わればキャッシュを外す
    /// キャッシュ対象エディタの本文編集を監視して無効化する（ハイライトの有無に依らず張る）。
    private var cacheInvalidationObserver: NSObjectProtocol?

    /// 直近に「次へ/前へ」等で示した現在マッチ（選択とは別に記録する）。書記素クラスタ内部の
    /// マッチ（ZWJ・異体字セレクタ等）では setSelectedRange が選択をクラスタ全体へスナップする
    /// ため、選択から現在マッチを復元できない（「次へ」が折り返しで1件目に戻り続ける・「置換」の
    /// 一致判定が通らない。ステップ89の陥穽の検索パネル版）。
    private var lastShownMatch: NSRange?
    private weak var lastShownMatchTextView: NSTextView?
    /// 記録直後の実際の選択（スナップ後）。選択がここから動いたら記録は無効＝選択基準に戻る。
    private var selectionAfterShowingMatch: NSRange?

    /// 「選択範囲のみ」で検索・置換の対象にする、固定された選択範囲（文書座標）。
    /// ユーザーが選択した瞬間に捕らえ、その後は「次へ」で選択が現在マッチへ潰れても保持する
    /// （現在マッチの選択かどうかは selectionAfterShowingMatch で判定）。本文編集で位置がずれた
    /// ときは置換側が張り直す。「選択範囲のみ」OFF・パネルを閉じたとき・選択の作り直しで解除。
    private var lockedSearchScope: NSRange?
    private weak var lockedSearchScopeTextView: NSTextView?

    /// フィールドの文字サイズ（⌘+ / ⌘- で変更。13〜30pt・既定 13。FindFieldFont で共有）。
    private var fieldFontSize: CGFloat {
        get { FindFieldFont.size }
        set {
            FindFieldFont.size = newValue
            applyFieldFont()
        }
    }

    // MARK: 初期化

    /// 生成済みのインスタンス（⌘+/⌘- の振り分け判定用。shared と違い、参照しても生成しない）。
    private static weak var current: FindPanelController?

    /// 検索パネルがキーウィンドウのときだけ返す（⌘+/⌘- をフィールド文字サイズへ振り向ける判定）。
    static var keyInstance: FindPanelController? {
        guard let current, current.window?.isKeyWindow == true else { return nil }
        return current
    }

    /// パネル上で押された Esc の1段目（UkigamiPanel.cancelOperation から呼ばれる）:
    /// 本文のハイライト演出（検索パネル自身・確認パネル由来とも）が生きていれば解除して
    /// true を返す。無ければ false ＝ 呼び出し元が2段目（閉じる）へ進む。
    /// 未生成なら生成せず false（shared に触れると生成してしまうため current で見る）。
    static func clearHighlightsForPanelEscape() -> Bool {
        guard let current,
              current.highlightedTextView != nil || current.dimmingOverlay != nil
        else { return false }
        current.clearHighlights()
        return true
    }

    private init() {
        // パネル共通仕様（細いタイトルバー・Dock収納可・フルスクリーン無効・フローティング等）
        // ＝ UkigamiPanelStyle.swift（ユーザー決定 2026-07-10）。
        // 高さ 210 ＝@ ボタン列が間隔 0 の連続列になる最小高さ（ユーザー確定 2026-07-12）
        let panel = FindPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 210),
                              styleMask: NSPanel.ukigamiPanelStyleMask,
                              backing: .buffered, defer: false)
        panel.title = String(localized: "Find")
        panel.applyUkigamiPanelBehavior()
        panel.contentMinSize = NSSize(width: 540, height: 210)
        super.init(window: panel)
        panel.delegate = self   // 閉じるボタン・⌘W でもハイライトを消すため（windowWillClose）
        buildUI(in: panel)
        // 位置とサイズの記憶＋初回のみ画面中央（左下隅に出るのを防ぐ。2026-08-08）
        shouldCascadeWindows = false
        window?.applyUkigamiFrameAutosave("UkigamiFindPanel")
        Self.current = self

        // ≡▾ メニュー「フォント…」ポップオーバーでのフォント変更をライブ反映する。
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fieldFontMayHaveChanged() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let cacheInvalidationObserver { NotificationCenter.default.removeObserver(cacheInvalidationObserver) }
        highlightObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// パネルを隠す（Esc・⌘W 相当）。ハイライトも一緒に解除する。
    func hidePanel() {
        clearHighlights()
        clearSearchScope()
        window?.orderOut(nil)
    }

    /// 閉じるボタン（赤丸）・⌘W でパネルを閉じたときもハイライトを解除する。
    /// Esc は hidePanel（orderOut）経由なので willClose は飛ばず、二重解除にはならない。
    func windowWillClose(_ notification: Notification) {
        clearHighlights()
        clearSearchScope()
    }

    // MARK: 外部から呼ばれる入口（メニュー・ストックパネル）

    func show() {
        window?.makeKeyAndOrderFront(nil)
        // 開いた直後は検索フィールドへフォーカスする。全選択はしない（選択・カーソル位置は
        // 触らない＝もとは selectAll していたがユーザー要望で撤去。2026-07-22）。
        window?.makeFirstResponder(searchTextView)
    }

    /// ⌘E（選択文字列を検索欄へ）。パネルが閉じていても検索文字列だけ差し替える（標準挙動）。
    func useSelectionForFind() {
        guard let textView = targetTextView else { NSSound.beep(); return }
        let range = textView.selectedRange()
        guard range.length > 0 else { NSSound.beep(); return }
        setSearchString((textView.string as NSString).substring(with: range))
    }

    func setSearchString(_ string: String) {
        searchTextView.string = string
        applyFieldFont()
        clearStatus()
        persistFieldText()   // 文字列変更（.string 直接代入）は textDidChange が飛ばないので明示的に保存
    }

    func findNextFromMenu()     { findNext(self) }
    func findPreviousFromMenu() { findPrevious(self) }

    /// 検索パネルの現在の内容（検索/置換/オプション）から検索置換行のドラフトを作る。
    /// 検索欄が空なら nil（＝保管・追加の対象がない）。
    private func currentDraftStep() -> FormatStep? {
        let search = searchTextView.string
        guard !search.isEmpty else { return nil }
        return FormatStep(
            kind: .findReplace(regexCheckbox.state == .on ? .pcre : .plain),
            find: search,
            replace: replaceTextView.string,
            ignoresCase: ignoreCaseCheckbox.state == .on)
    }

    /// 現在の検索・置換内容をストックへ保管する（≡▾ メニュー）。
    /// Xojo 版と同じく行エディタ（FormatSheet 相当）を検索パネルの内容で開き、保存で追加する。
    func saveCurrentToStock(from parentWindow: NSWindow?) {
        guard let draft = currentDraftStep(),
              let parent = parentWindow ?? window else { NSSound.beep(); return }
        FormattingStepEditor.begin(on: parent, step: draft) { edited in
            guard let edited else { return }
            StockStore.shared.append(edited)
        }
    }

    /// 現在の検索・置換内容を整形パネルで選択中のセットへ追加する
    /// （≡▾ メニュー「“セット名”に追加…」＝Xojo 版 fsTargetWin=4 の移植）。
    /// 流れは「ストックへ保管…」と同じ＝行エディタで確認・編集してから追加。
    @objc private func addToFormattingSetFromMenu(_ sender: Any?) {
        guard let draft = currentDraftStep(), let parent = window else { NSSound.beep(); return }
        FormattingStepEditor.begin(on: parent, step: draft) { edited in
            guard let edited else { return }
            FormatPanelController.shared.appendStepFromFindPanel(edited)
        }
    }

    // MARK: UI 構築

    private func buildUI(in panel: NSPanel) {
        guard let content = panel.contentView else { return }
        let defaults = UserDefaults.standard

        // ラベルは置かず、フィールド内のプレースホルダーが「検索/置換」を示す
        // （欄を左いっぱいまで広げる。ユーザー要望 2026-07-04）。
        let (searchScroll, searchView) = makeField(placeholder: String(localized: "Search"))
        let (replaceScroll, replaceView) = makeField(placeholder: String(localized: "Replace"))
        searchTextView = searchView
        replaceTextView = replaceView

        // 前回終了時の検索欄・置換欄の内容を復元する（オプションは下でチェックボックスへ復元）。
        // フォントは末尾の applyFieldFont() が全文へ適用する。
        searchTextView.string = defaults.string(forKey: DefaultsKey.searchString) ?? ""
        replaceTextView.string = defaults.string(forKey: DefaultsKey.replaceString) ?? ""
        // .string 代入後は選択が末尾に残り、表示時に末尾へスクロールされてしまう＝先頭へ戻す
        //（チェック項目編集シートと同じ手当て）。
        searchTextView.setSelectedRange(NSRange(location: 0, length: 0))
        replaceTextView.setSelectedRange(NSRange(location: 0, length: 0))

        // 右上のメニューボタン2つ＝App-components の MenuButton（自前描画）。
        // 縦積みで上＝3本線（ストック）・下＝ゲージ（履歴）。履歴の分離とも ユーザー要望 2026-07-04。
        // ≡▾→3本線ハンバーガーへ変更＝整形パネルと統一・ゲージとサイズを揃えた 2026-07-11。
        // 上下の並びは 2026-08-04 に反転（旧＝上ゲージ・下3本線。ユーザー要望）。
        // クリックでボタンの直下に NSMenu をポップアップ（内容は開くたびに menuNeedsUpdate で組み直す）。
        let menuButton = MenuButton()
        menuButton.icon = .hamburger
        stockMenuButton = menuButton
        stockMenu = NSMenu()
        stockMenu.delegate = self
        stockMenu.autoenablesItems = false
        menuButton.onAction = { [weak self, weak menuButton] _ in
            guard let self, let menuButton else { return }
            self.stockMenu.popUp(positioning: nil,
                                 at: NSPoint(x: 0, y: -4),   // 非フリップ座標＝ボタン下端のすぐ下
                                 in: menuButton)
        }

        let historyButton = MenuButton()
        historyButton.icon = .gaugeWithNeedle   // gauge.with.needle は macOS 14+ のため自前描画
        historyButton.toolTip = String(localized: "History")
        historyMenu = NSMenu()
        historyMenu.delegate = self
        historyMenu.autoenablesItems = false
        historyButton.onAction = { [weak self, weak historyButton] _ in
            guard let self, let historyButton else { return }
            self.historyMenu.popUp(positioning: nil,
                                   at: NSPoint(x: 0, y: -4),
                                   in: historyButton)
        }

        // @ ボタン（正規表現記法の挿入。InDesign GREP 検索の @ メニュー相当＝2026-07-12）。
        // 記法カタログ・挿入処理は RegexInsertMenu（共有部品）。内容固定なので構築は一度。
        let searchInsert = HoverIconButton(
            symbolName: "at",
            accessibilityDescription: String(localized: "Insert Pattern"),
            pointSize: 11, weight: .light)   // 線を少し細く＋隣の≡/ゲージとサイズを揃えて少し小さく
        searchInsert.toolTip = String(localized: "Insert Pattern")
        searchInsert.target = self
        searchInsert.action = #selector(showSearchInsertMenu(_:))
        searchInsertButton = searchInsert
        let replaceInsert = HoverIconButton(
            symbolName: "at",
            accessibilityDescription: String(localized: "Insert Pattern"),
            pointSize: 11, weight: .light)   // 線を少し細く＋隣の≡/ゲージとサイズを揃えて少し小さく
        replaceInsert.toolTip = String(localized: "Insert Pattern")
        replaceInsert.target = self
        replaceInsert.action = #selector(showReplaceInsertMenu(_:))
        replaceInsertButton = replaceInsert
        searchInsertMenu = RegexInsertMenu.makeMenu(kind: .search, target: self,
                                                    action: #selector(insertRegexToken(_:)))
        replaceInsertMenu = RegexInsertMenu.makeMenu(kind: .replace, target: self,
                                                     action: #selector(insertRegexToken(_:)))

        regexCheckbox = NSButton(checkboxWithTitle: String(localized: "Regular Expression"),
                                 target: self, action: #selector(optionChanged(_:)))
        ignoreCaseCheckbox = NSButton(checkboxWithTitle: String(localized: "Ignore Case"),
                                      target: self, action: #selector(optionChanged(_:)))
        wrapCheckbox = NSButton(checkboxWithTitle: String(localized: "Wrap Around"),
                                target: self, action: #selector(optionChanged(_:)))
        inSelectionCheckbox = NSButton(checkboxWithTitle: String(localized: "In Selection Only"),
                                       target: self, action: #selector(optionChanged(_:)))
        // 既定値: 正規表現 ON・折り返す ON（Xojo版の見た目に合わせる）。registerDefaults は
        // 使わず「未保存なら ON」で判定する（bool(forKey:) は未保存で false のため）。
        regexCheckbox.state = (defaults.object(forKey: DefaultsKey.usesRegex) as? Bool ?? true) ? .on : .off
        ignoreCaseCheckbox.state = defaults.bool(forKey: DefaultsKey.ignoresCase) ? .on : .off
        wrapCheckbox.state = (defaults.object(forKey: DefaultsKey.wrapsAround) as? Bool ?? true) ? .on : .off
        inSelectionCheckbox.state = defaults.bool(forKey: DefaultsKey.inSelection) ? .on : .off
        updateInsertButtonsEnabled()   // @ ボタンは「正規表現」ON のときだけ有効

        let status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        statusLabel = status

        let nextButton = NSButton(title: String(localized: "Next"),
                                  target: self, action: #selector(findNext(_:)))
        let previousButton = NSButton(title: String(localized: "Previous"),
                                      target: self, action: #selector(findPrevious(_:)))
        let replaceButton = NSButton(title: String(localized: "Replace"),
                                     target: self, action: #selector(replaceCurrent(_:)))
        let replaceFindButton = NSButton(title: String(localized: "Replace & Find Next"),
                                         target: self, action: #selector(replaceAndFindNext(_:)))
        let replaceAllButton = NSButton(title: String(localized: "Replace All"),
                                        target: self, action: #selector(replaceAll(_:)))

        let optionsRow = NSStackView(views: [regexCheckbox, ignoreCaseCheckbox,
                                             wrapCheckbox, inSelectionCheckbox])
        optionsRow.orientation = .horizontal
        optionsRow.spacing = 10

        // ボタンは固定幅・左詰め（パネルをリサイズしても伸びない。ユーザー要望 2026-07-03）。
        // 幅は文言なり（短いものだけ最低幅で揃える）。
        let buttonsRow = NSStackView(views: [nextButton, previousButton, replaceButton,
                                             replaceFindButton, replaceAllButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.spacing = 8
        for button in [nextButton, previousButton, replaceButton, replaceFindButton, replaceAllButton] {
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
            button.setContentHuggingPriority(.required, for: .horizontal)
        }

        // 右下の「…」＝検索置換欄のフォント設定（ポップオーバー）。
        moreButton.target = self
        moreButton.action = #selector(showFontPopover(_:))
        moreButton.toolTip = String(localized: "Find & Replace Field Font")

        for view in [searchScroll, replaceScroll, historyButton, menuButton,
                     searchInsert, replaceInsert, optionsRow, status, buttonsRow,
                     moreButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }

        NSLayoutConstraint.activate([
            // 右のボタン列（上から ≡ ストック／履歴（ゲージ）／検索@／置換@。2026-07-12。
            // ストックと履歴の上下は 2026-08-04 に反転＝メニューボタンが最上段）:
            // - ストック・履歴＝**上固定**（パネル高さに連動しない）。位置は最小高さ 210 の
            //   とき下の @2個と間隔 0 の連続列になる値（最上段 top=11。欄は最小時 54pt＝
            //   縦連鎖の余りを2欄が吸収するため 44 にはならない。オフスクリーン実測）。
            // - @2個だけ欄に連動: 検索@＝検索欄下端の 5pt 下・置換@＝置換欄上端の 5pt 上
            //   （欄間 10pt に 5pt ずつ食い込み＝@同士は常に間隔 0）。パネルを高くすると
            //   欄が伸び、履歴と検索@ の間だけが開く（ユーザー確定仕様）。
            menuButton.topAnchor.constraint(equalTo: content.topAnchor, constant: 11),
            menuButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            historyButton.topAnchor.constraint(equalTo: menuButton.bottomAnchor),
            historyButton.trailingAnchor.constraint(equalTo: menuButton.trailingAnchor),
            searchInsert.trailingAnchor.constraint(equalTo: menuButton.trailingAnchor),
            searchInsert.bottomAnchor.constraint(equalTo: searchScroll.bottomAnchor, constant: 5),
            replaceInsert.trailingAnchor.constraint(equalTo: menuButton.trailingAnchor),
            replaceInsert.topAnchor.constraint(equalTo: replaceScroll.topAnchor, constant: -5),
            // 検索@ が履歴に重ならない下限（ステップ402）。macOS 26 以降は下の行（チェックボックス・
            // ボタン）の背が高く、最小高さ 210 では欄が 52pt に縮んで 2pt 重なった（15 以前は 54pt で
            // ちょうど接する）。required なのでパネルの最小高さがこの制約から決まる＝15 以前は 210 の
            // まま、26 以降は 214（どちらも連続列になる。オフスクリーン実測）。
            searchInsert.topAnchor.constraint(greaterThanOrEqualTo: historyButton.bottomAnchor),

            searchScroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            // 左マージンは 16pt（12pt では狭い＝ユーザー要望 2026-07-04）。
            searchScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            searchScroll.trailingAnchor.constraint(equalTo: searchInsert.leadingAnchor, constant: -6),
            searchScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),

            replaceScroll.topAnchor.constraint(equalTo: searchScroll.bottomAnchor, constant: 10),
            replaceScroll.leadingAnchor.constraint(equalTo: searchScroll.leadingAnchor),
            replaceScroll.trailingAnchor.constraint(equalTo: searchScroll.trailingAnchor),
            replaceScroll.heightAnchor.constraint(equalTo: searchScroll.heightAnchor),

            optionsRow.topAnchor.constraint(equalTo: replaceScroll.bottomAnchor, constant: 10),
            optionsRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            optionsRow.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor,
                                                 constant: -12),

            status.topAnchor.constraint(equalTo: optionsRow.bottomAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),

            buttonsRow.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            buttonsRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            buttonsRow.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor,
                                                 constant: -8),
            buttonsRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),

            // 右下の「…」（フォント設定）＝ボタン列と同じ段・右端。trailing/bottom 基準の
            // ボタン列とこの制約でつながっているので、パネルをリサイズしても右下に追随する
            // （ユーザー要望 2026-08-18）。
            // - 横＝右上の ≡／ゲージ／@ の**列と中心を揃える**（frame の右端合わせだと幅の差の
            //   ぶんグリフがずれる）。**サイズは 20×20**＝この列と同寸。他パネルのフッタ「…」は
            //   28×20 だが、ここでそれをやると中心合わせで右へ2pt はみ出す（実測。content 540 に
            //   対し 514…542）。ellipsis のグリフは 16pt で 18×5 なので 20 幅に収まる。
            // - 縦＝ボタン列の中心にそのまま合わせる。**NSStackView の frame は
            //   alignmentRect（＝見えているボタン面）と一致**するので、.rounded の 7/5pt insets を
            //   足し引きする補正は要らない（実測＝行 frame y12…32・可視面も y12…32）。
            moreButton.centerXAnchor.constraint(equalTo: menuButton.centerXAnchor),
            moreButton.centerYAnchor.constraint(equalTo: buttonsRow.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 20),
            moreButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        applyFieldFont()
    }

    /// 不可視文字を可視化する複数行フィールドを作る（エディタと同じ UkigamiLayoutManager 構成）。
    private func makeField(placeholder: String) -> (NSScrollView, NSTextView) {
        let storage = NSTextStorage()
        let layoutManager = UkigamiLayoutManager()
        layoutManager.showsInvisibles = true
        layoutManager.invisiblesColor = .ukigamiFieldInvisiblesRed   // Xojo版準拠の固定赤を薄めたもの（正規表現オフ時。ハイライタが着色オンでグレーへ切替）
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer()
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        layoutManager.delegate = self   // 行高さ固定（エディタと同じ方式）

        let textView = PlaceholderTextView(frame: .zero, textContainer: container)
        textView.placeholderString = placeholder
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFontPanel = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        // maxSize 既定値は生成時 frame（.zero）由来＝ビューが内容の高さまで伸びられず
        // 末尾までスクロールできなくなる（チェック項目編集シートと同じ手当て。2026-07-22）。
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 2, height: 4)
        // 地色は InputFieldScrollView が決める（macOS 26 以降は薄いグレー。ステップ386）
        textView.delegate = self

        // 本文エディタと同じく「賢い」自動変換は無効化（パターンが化けるのは致命的）。
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false

        let scroll = InputFieldScrollView()   // 枠と地色（ステップ386）
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        return (scroll, textView)
    }

    /// フォント設定（ファミリー／スタイル）が変わったときだけ再適用する（UserDefaults.didChange は
    /// 無関係な設定変更でも飛んでくるため、値の変化を見て間引く）。
    private func fieldFontMayHaveChanged() {
        let defaults = UserDefaults.standard
        let family = defaults.string(forKey: FindFieldFont.Key.family) ?? ""
        let face = defaults.string(forKey: FindFieldFont.Key.face) ?? ""
        if family != appliedFontFamily || face != appliedFontFace {
            applyFieldFont()   // 末尾で refreshRegexHighlighting() も掛かる
            return
        }
        // 設定「正規表現をカラーリングする」「不可視文字をグレーにする」の変更もライブ反映する
        // （パネルを開いたまま切替可）。
        if UkigamiSettings.regexSyntaxColoring != appliedRegexColoring
            || UkigamiSettings.fieldInvisiblesAlwaysGray != appliedFieldInvisiblesGray {
            refreshRegexHighlighting()
        }
    }

    /// フィールドのフォント（ファミリー＋サイズ）を両フィールドへ反映する。
    /// 不可視文字グリフのサイズと、行高さ固定（文字サイズ×1.2）も連動して更新する。
    private func applyFieldFont() {
        let font = FindFieldFont.resolvedFont(ofSize: fieldFontSize)
        appliedFontFamily = UserDefaults.standard.string(forKey: FindFieldFont.Key.family) ?? ""
        appliedFontFace = UserDefaults.standard.string(forKey: FindFieldFont.Key.face) ?? ""

        // エディタと同じ行高さ固定（フォントの自然な行高さに左右されない。行間加算は 0）。
        fieldLineHeight = (fieldFontSize * 1.2).rounded()
        let ascent = font.ascender
        let descent = -font.descender   // descender は負値
        fieldBaselineOffset = ((fieldLineHeight - (ascent + descent)) / 2 + ascent).rounded()

        for textView in [searchTextView, replaceTextView] {
            guard let textView else { continue }
            textView.font = font
            textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
            if let storage = textView.textStorage {
                let full = NSRange(location: 0, length: storage.length)
                storage.addAttribute(.font, value: font, range: full)
                storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: full)
            }
            (textView as? PlaceholderTextView)?.placeholderBaselineOffset = fieldBaselineOffset
            (textView.layoutManager as? UkigamiLayoutManager)?.invisiblesFontSize = fieldFontSize
            // 行高さの変更を全行へ反映させる。
            if let layoutManager = textView.layoutManager, let container = textView.textContainer {
                let length = textView.textStorage?.length ?? 0
                layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length),
                                               actualCharacterRange: nil)
                layoutManager.ensureLayout(for: container)
            }
            textView.needsDisplay = true
        }
        refreshRegexHighlighting()   // .string 直接代入の後は必ずここを通るので着色もここで掛け直す
    }

    /// 検索欄＝PCRE2 パターン、置換欄＝PCRE2 拡張置換の文法でシンタックスカラーリングする
    /// （「正規表現」オフ時は無色）。temporary attributes なので内容・undo には影響しない。
    /// 設定「正規表現をカラーリングする」が OFF なら常に .none＝着色を除去し
    /// 不可視文字色も通常（赤）へ戻す（apply(.none) がその両方を行う）。
    private func refreshRegexHighlighting() {
        let coloringEnabled = UkigamiSettings.regexSyntaxColoring
        appliedRegexColoring = coloringEnabled
        appliedFieldInvisiblesGray = UkigamiSettings.fieldInvisiblesAlwaysGray
        let usesRegex = regexCheckbox?.state == .on && coloringEnabled
        if let searchTextView {
            RegexSyntaxHighlighter.apply(to: searchTextView,
                                         mode: usesRegex ? .pcrePattern : .none)
        }
        if let replaceTextView {
            RegexSyntaxHighlighter.apply(to: replaceTextView,
                                         mode: usesRegex ? .pcreReplacement : .none)
        }
    }

    /// 各行の高さを固定値に強制する（UkigamiTextView.Coordinator と同じ仕組み）。
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard fieldLineHeight > 0 else { return false }
        lineFragmentRect.pointee.size.height = fieldLineHeight
        lineFragmentUsedRect.pointee.size.height = fieldLineHeight
        baselineOffset.pointee = fieldBaselineOffset
        return true
    }

    // MARK: フィールドのキー操作（Return=次へ／⌥Return=改行／Tab=フォーカス移動／Esc=閉じる）

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSStandardKeyBindingResponding.insertNewline(_:)):
            findNext(textView)
            return true
        case #selector(NSStandardKeyBindingResponding.insertTab(_:)),
             #selector(NSStandardKeyBindingResponding.insertBacktab(_:)):
            // 検索欄⇔置換欄を直接トグル（ユーザー要望 2026-07-04。以前の selectNextKeyView は
            // キービューループがチェックボックス等へ流れて行き来にならなかった）。
            // 移動先は全選択（フィールドへ Tab で入ったときの標準挙動に合わせる）。
            let other = (textView === searchTextView) ? replaceTextView : searchTextView
            if let other, window?.makeFirstResponder(other) == true {
                other.selectAll(nil)
                // 移動元の選択は解除してキャレットだけ残す（フォーカスが外れても選択の
                // 灰色表示が残るため。行エディタのシートと同じ＝ユーザー要望 2026-07-11）。
                textView.setSelectedRange(
                    NSRange(location: textView.selectedRange().upperBound, length: 0))
            }
            return true
        case #selector(NSStandardKeyBindingResponding.cancelOperation(_:)),
             #selector(NSStandardKeyBindingResponding.complete(_:)):
            // Esc（NSTextView では complete: に割り当てられている）。フィールド編集中は
            // Esc がここで消費されパネルの cancelOperation に届かないため、UkigamiPanel と
            // 同じ2段階をここにも入れる: 1段目＝ハイライト解除、2段目＝パネルを閉じる。
            if Self.clearHighlightsForPanelEscape() { return true }
            hidePanel()
            return true
        default:
            return false
        }
    }

    func textDidChange(_ notification: Notification) {
        clearStatus()
        persistFieldText()   // 入力のたびに保存＝終了時点の内容が残る
        refreshRegexHighlighting()
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        view === searchTextView ? searchUndoManager : replaceUndoManager
    }

    // MARK: 右上のメニュー2つ＝≡▾ ストック／ゲージ 履歴（開くたびに組み直す）

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === historyMenu {
            rebuildHistoryMenu(menu)
            return
        }

        menu.removeAllItems()

        // 整形セットに追加（Xojo 版 fsTargetWin=4 の移植）。整形パネルが開いていて
        // セットが選択されているときだけ有効＋「“セット名”に追加…」表記になる。
        let setName = FormatPanelController.shared.currentSetNameForExternalAdd
        let addToSetTitle = setName.map { String(localized: "Add to “\($0)”…") }
            ?? String(localized: "Add to Formatting Set…")
        let addToSetItem = NSMenuItem(title: addToSetTitle,
                                      action: #selector(addToFormattingSetFromMenu(_:)), keyEquivalent: "")
        addToSetItem.target = self
        addToSetItem.isEnabled = setName != nil && !searchTextView.string.isEmpty
        menu.addItem(addToSetItem)

        // 以下はストック関連をひとまとめの節に（区切りで整形セット追加と分ける。2026-07-12 ユーザー指定）:
        // ストック ▸ / ストックへ保管… / ストックを編集…
        menu.addItem(.separator())

        // ストック一覧はサブメニュー「ストック（整形項目）」にまとめ、フォルダは入れ子のサブメニューにする
        // （フォルダ対応 2026-07-13。旧称「ストック項目」→「ストック」2026-08-18＝ストックに入って
        // いるのは整形項目であり「ストック項目」という語は全廃）。
        // **表記は「ストック（整形項目）」**（ステップ271・2026-08-25）＝ステップ268 でストックが
        // ●◆の2タブになったため、ここに出るのが整形項目タブだけであることを名前で示す
        // （◆の一覧・保管を ≡▾ へ足す案はユーザー却下＝メニューがごちゃごちゃになる。
        // 「ストックへ保管…」＝整形項目タブへの保管も表記変更なし）。
        // ⚠️ キーは専用の "Stock (Formatting Items)"。**"Stock" は流用しない**＝そちらは
        // ストックパネルのタイトル（`FindStock.swift`）と設定移行のカテゴリ名
        // （`MigrationWindowController.swift`）が共用しており、●◆両方の倉庫を指す正しい名前。
        // Perl 行は検索/置換フィールドに読み込めないので**隠さず**、
        // 「Perl:」を先頭に付けてグレーアウト表示する（フォルダの中身が分かり、少なく見える誤解を
        // 避けるため。ユーザー要望 2026-07-13）。tag はフラット化した StockStore.shared.steps の
        // 添字（applyStockItem がこれで引く）＝空名だけ出さない（flatIndex は全項目で消費）。
        // 空フォルダ（項目0）だけ親をグレーアウト。
        let stockParent = NSMenuItem(title: String(localized: "Stock (Formatting Items)"),
                                     action: nil, keyEquivalent: "")
        let stockSubmenu = NSMenu()
        stockSubmenu.autoenablesItems = false
        var flatIndex = 0
        var anyListed = false
        // 1項目をメニューへ追加する（何か足したら true）。Perl は選択不可＝グレーアウト＋「Perl:」冠。
        func addStepItem(_ step: FormatStep, index: Int, to submenu: NSMenu) -> Bool {
            guard !step.displayName().isEmpty else { return false }
            let isPerl: Bool
            if case .findReplace(.perl) = step.kind { isPerl = true } else { isPerl = false }
            let title = isPerl ? String(localized: "Perl: \(step.displayName())") : step.displayName()
            let menuItem = NSMenuItem(title: title,
                                      action: #selector(applyStockItem(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.tag = index
            menuItem.isEnabled = !isPerl   // Perl は検索パネルで使えないのでグレーアウト
            submenu.addItem(menuItem)
            return true
        }
        // 一覧はストックの**整形項目タブ**（formatTree）だけ＝チェック項目タブ（◆）は出さない。
        // ⚠️ 理由は **UI 上の判断であって技術的制約ではない**（ステップ278 で訂正）＝
        // ◆の `CheckupItem.regex` は PCRE2 で検索パネルの正規表現エンジンと同じなので、
        // **技術的には検索欄に入れられる**（●の Perl 行のような「入れられない」制約は◆には無い）。
        // ◆の一覧・保管を ≡▾ に足す案は**ユーザー却下＝メニューがごちゃごちゃになる**（ステップ278）。
        // 代わりにサブメニュー名を「ストック（整形項目）」にして、ここが整形項目タブだけであることを示す。
        for entry in StockStore.shared.formatTree.entries {
            switch entry {
            case .leaf(let leaf):
                if addStepItem(leaf.payload, index: flatIndex, to: stockSubmenu) { anyListed = true }
                flatIndex += 1
            case .folder(let folder):
                let folderMenu = NSMenu()
                folderMenu.autoenablesItems = false
                var folderHasItems = false
                for inner in folder.leaves {
                    if addStepItem(inner.payload, index: flatIndex, to: folderMenu) {
                        folderHasItems = true
                        anyListed = true
                    }
                    flatIndex += 1
                }
                let folderItem = NSMenuItem(title: folder.name, action: nil, keyEquivalent: "")
                folderItem.submenu = folderMenu
                folderItem.image = NSImage(systemSymbolName: "folder",   // サイドバーと同じフォルダアイコン
                                           accessibilityDescription: nil)
                folderItem.isEnabled = folderHasItems   // 項目0の空フォルダだけグレーアウト（開けない）
                stockSubmenu.addItem(folderItem)
            }
        }
        stockParent.submenu = stockSubmenu
        stockParent.isEnabled = anyListed
        menu.addItem(stockParent)

        let saveItem = NSMenuItem(title: String(localized: "Save to Stock…"),
                                  action: #selector(saveToStockFromMenu(_:)), keyEquivalent: "")
        saveItem.target = self
        saveItem.isEnabled = !searchTextView.string.isEmpty
        menu.addItem(saveItem)

        // ⚠️ このメニューから撤去したもの（いずれもユーザー要望・2026-08-18）:
        // - **「フォント…」→ 右下の「…」ボタンへ移設**（ステップ264）。設定ウィンドウの「外観」に
        //   置かない理由（テーマの一部と誤解される・テーマ非依存の設定なのでパネル自身に置く。
        //   ユーザー決定 2026-07-10）は変わらない。
        // - **「ストックを編集…」→ 削除**（ステップ265）＝ストックパネルを表示するだけの項目は
        //   メニューに置くほどではない、という判断。ストックパネルは **ツール > ストックパネル
        //   ⌘2**（ステップ269。それ以前は ⇧⌘0）で開ける（`showStockPanel` もこの項目専用だったので
        //   併せて削除した）。
    }

    /// 検索置換欄のフォント設定ポップオーバーを右下の「…」ボタンから出す（表示中なら閉じる）。
    @objc private func showFontPopover(_ sender: Any?) {
        if let fontPopover, fontPopover.isShown {
            fontPopover.close()
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient   // 外側クリックで閉じる
        let hosting = NSHostingController(rootView: FindFieldFontView())
        // 表示前にサイズを確定させる。SwiftUI 側のサイズ確定が表示後になると、表示時点の
        // 仮サイズで位置決め→リサイズで位置が飛ぶ（パネルが画面下方にあるときの位置ズレの一因）。
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        // アンカーは右下の「…」。**`.maxY` は「ボタンの下」**＝ここでは**パネルの下**に出る
        // （NSButton は isFlipped == true。HoverIconButton でも実測 true。QUIRKS.md
        // 「NSButton は flipped＝preferredEdge: .maxY は『ボタンの下』」。`.minY` が上）。
        // **下**を選ぶ理由: ①ストックパネル等のフッタ「…」と同じ向きで一貫、
        // ②検索・置換欄を隠さない＝フォント変更のライブ反映（defaultsObserver）が見える。
        // 画面下端で余白が無いときは NSPopover が自動で上へ反転する。
        popover.show(relativeTo: moreButton.bounds, of: moreButton, preferredEdge: .maxY)
        fontPopover = popover
    }

    /// 履歴メニュー（自動記録の直近20件。ストック＝意図して残す定番、履歴＝その場のやり直し用）。
    /// 元は ≡▾ 内のサブメニューだったが、専用ボタン（ゲージ）へ分離（ユーザー要望 2026-07-04）。
    private func rebuildHistoryMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let history = FindHistoryStore.shared.items
        if history.isEmpty {
            let empty = NSMenuItem(title: String(localized: "No History"),
                                   action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for (index, item) in history.enumerated() {
                let menuItem = NSMenuItem(title: Self.historyTitle(for: item),
                                          action: #selector(applyHistoryItem(_:)), keyEquivalent: "")
                menuItem.target = self
                menuItem.tag = index
                menu.addItem(menuItem)
            }
            menu.addItem(.separator())
            let clearItem = NSMenuItem(title: String(localized: "Clear History"),
                                       action: #selector(clearHistory(_:)), keyEquivalent: "")
            clearItem.target = self
            menu.addItem(clearItem)
        }
    }

    /// 履歴メニューの表示タイトル（1行に整形。「検索 → 置換」・各20字で省略）。
    private static func historyTitle(for item: FindHistoryItem) -> String {
        func oneLine(_ string: String) -> String {
            let flat = string.replacingOccurrences(of: "\n", with: "⏎")
            return flat.count > 20 ? String(flat.prefix(20)) + "…" : flat
        }
        return item.replace.isEmpty
            ? oneLine(item.search)
            : "\(oneLine(item.search)) → \(oneLine(item.replace))"
    }

    @objc private func applyHistoryItem(_ sender: NSMenuItem) {
        let items = FindHistoryStore.shared.items
        guard items.indices.contains(sender.tag) else { return }
        let item = items[sender.tag]
        applyPair(search: item.search, replace: item.replace,
                  usesRegex: item.usesRegex, ignoresCase: item.ignoresCase)
    }

    @objc private func clearHistory(_ sender: Any?) {
        FindHistoryStore.shared.clear()
    }

    @objc private func saveToStockFromMenu(_ sender: Any?) {
        saveCurrentToStock(from: window)
    }

    @objc private func applyStockItem(_ sender: NSMenuItem) {
        let steps = StockStore.shared.steps
        guard steps.indices.contains(sender.tag) else { return }
        let step = steps[sender.tag]
        var usesRegex = false
        if case .findReplace(let engine) = step.kind { usesRegex = engine != .plain }
        applyPair(search: step.find, replace: step.replace,
                  usesRegex: usesRegex, ignoresCase: step.ignoresCase)
    }

    /// 検索置換ペア（ストック・履歴）をフィールドとオプションへ復元する共通処理。
    private func applyPair(search: String, replace: String, usesRegex: Bool, ignoresCase: Bool) {
        searchTextView.string = search
        replaceTextView.string = replace
        regexCheckbox.state = usesRegex ? .on : .off
        ignoreCaseCheckbox.state = ignoresCase ? .on : .off
        persistOptions()
        persistFieldText()   // 履歴/ストック復元も .string 直接代入なので明示的に保存
        applyFieldFont()
        clearStatus()
    }

    // MARK: オプション・文字サイズ

    @objc private func optionChanged(_ sender: Any?) {
        persistOptions()
        clearStatus()
        updateInsertButtonsEnabled()
        refreshRegexHighlighting()   // 「正規表現」の ON/OFF で着色も切り替える
    }

    // MARK: @ メニュー（正規表現記法の挿入）

    /// 「正規表現」OFF＝リテラル検索中は記法に意味がないので @ ボタンを無効化する。
    private func updateInsertButtonsEnabled() {
        let usesRegex = regexCheckbox.state == .on
        searchInsertButton.isEnabled = usesRegex
        replaceInsertButton.isEnabled = usesRegex
    }

    @objc private func showSearchInsertMenu(_ sender: NSButton) {
        popUpInsertMenu(searchInsertMenu, below: sender)
    }

    @objc private func showReplaceInsertMenu(_ sender: NSButton) {
        popUpInsertMenu(replaceInsertMenu, below: sender)
    }

    /// ボタン下端のすぐ下にメニューを出す（履歴・ストックの MenuButton と同じ見え方。
    /// NSButton はフリップ座標なので y はボタン高さ＋4）。
    private func popUpInsertMenu(_ menu: NSMenu, below button: NSButton) {
        let y = button.isFlipped ? button.bounds.height + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
    }

    @objc private func insertRegexToken(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? RegexInsertMenu.TokenBox else { return }
        // 項目はカテゴリのサブメニューに属するので sender.menu はサブメニュー。
        // supermenu を辿ってトップの挿入メニューを特定し、対象欄を決める。
        var topMenu = sender.menu
        while let supermenu = topMenu?.supermenu { topMenu = supermenu }
        let textView: NSTextView = (topMenu === replaceInsertMenu)
            ? replaceTextView : searchTextView
        RegexInsertMenu.insert(box.token, into: textView)
        // 挿入後は対象欄へフォーカス（欄未フォーカスのままボタンを押しても続けて編集できる）
        window?.makeFirstResponder(textView)
    }

    private func persistOptions() {
        let defaults = UserDefaults.standard
        defaults.set(regexCheckbox.state == .on, forKey: DefaultsKey.usesRegex)
        defaults.set(ignoreCaseCheckbox.state == .on, forKey: DefaultsKey.ignoresCase)
        defaults.set(wrapCheckbox.state == .on, forKey: DefaultsKey.wrapsAround)
        defaults.set(inSelectionCheckbox.state == .on, forKey: DefaultsKey.inSelection)
    }

    /// 検索欄・置換欄の現在の内容を保存する（次回起動での復元用）。入力のたび・プログラムで
    /// 差し替えたとき（⌘E・履歴/ストック復元）に呼ぶ＝終了時点の内容が常に保存されている。
    private func persistFieldText() {
        let defaults = UserDefaults.standard
        defaults.set(searchTextView.string, forKey: DefaultsKey.searchString)
        defaults.set(replaceTextView.string, forKey: DefaultsKey.replaceString)
    }

    /// ⌘+ / ⌘-（パネルがキーウィンドウのとき MenuActions から振り向けられる）。
    /// 検索欄と置換欄の**両方同時**に効く（フィールド別にしない＝ユーザー指定 2026-07-03）。
    func adjustFieldFontSize(by delta: CGFloat) {
        fieldFontSize += delta
    }

    // MARK: 検索置換の本体

    /// 対象＝最前面の文書ウィンドウのエディタ。
    private var targetTextView: UkigamiNSTextView? {
        guard let document = UkigamiNSDocument.frontmostForPanels,
              let contentView = document.windowControllers.first?.window?.contentView else { return nil }
        return Self.findEditor(in: contentView)
    }

    private static func findEditor(in view: NSView) -> UkigamiNSTextView? {
        if let editor = view as? UkigamiNSTextView { return editor }
        for subview in view.subviews {
            if let editor = findEditor(in: subview) { return editor }
        }
        return nil
    }

    /// 現在のオプションで正規表現をコンパイルする。パターンエラーは赤字で表示して nil。
    private func buildRegex() -> PCRE2Regex? {
        var options: PCRE2Regex.Options = []
        if regexCheckbox.state == .on {
            // ^ $ を CR / LF / CRLF いずれの行末にも効かせる（確認パネルと同じ ANYCRLF 規約）
            options.insert(.newlineAnyCRLF)
        } else {
            options.insert(.literal)
        }
        if ignoreCaseCheckbox.state == .on { options.insert(.caseInsensitive) }
        do {
            return try PCRE2Regex(pattern: searchTextView.string, options: options)
        } catch let error as PCRE2Regex.RegexError {
            showPatternError(error)
            return nil
        } catch {
            showError(error.localizedDescription)
            return nil
        }
    }

    /// パターンエラーの表示。PCRE2 のエラー位置（UTF-16単位）が付いていれば、検索欄の
    /// 該当文字を選択し、メッセージにも位置（何文字目か）を出す（整形は RegexError の共通
    /// ヘルパー）。フォーカスはパネルが既にキーのときだけ移す＝編集ウィンドウがアクティブなら
    /// アクティブのまま（フォーカス方針を守る）。
    private func showPatternError(_ error: PCRE2Regex.RegexError) {
        let (message, selection) = error.displayMessageAndSelection(
            inPattern: searchTextView.string as NSString)
        showError(message)
        guard let selection else { return }
        searchTextView.setSelectedRange(selection)
        searchTextView.scrollRangeToVisible(selection)
        if window?.isKeyWindow == true {
            window?.makeFirstResponder(searchTextView)
        }
    }

    /// 検索の前提（対象エディタ・空でないパターン・コンパイル成功）をまとめて確認する。
    /// 成功したら検索履歴にも自動記録する（直前と同じ内容なら記録しない）。
    private func prepare() -> (textView: UkigamiNSTextView, regex: PCRE2Regex)? {
        clearStatus()
        guard let textView = targetTextView else { NSSound.beep(); return nil }
        guard !searchTextView.string.isEmpty else { NSSound.beep(); return nil }
        guard let regex = buildRegex() else { NSSound.beep(); return nil }
        FindHistoryStore.shared.record(search: searchTextView.string,
                                       replace: replaceTextView.string,
                                       usesRegex: regexCheckbox.state == .on,
                                       ignoresCase: ignoreCaseCheckbox.state == .on)
        return (textView, regex)
    }

    /// 全マッチを返す。検索条件が前回と同じでキャッシュが生きていれば再利用し、無ければ全文走査して覚える。
    /// `fromCache == true` は「マッチ集合が前回と同一＝既存ハイライトを貼り直す必要がない」ことも意味する。
    /// キャッシュの無効化: ①検索文字列/オプション/対象エディタの変化はここでのキー比較で外れる
    /// （文字列比較はパターン長ぶんで軽い）。②本文の編集は cacheInvalidationObserver が捨てる。
    /// パターンが複雑すぎて検索を最後まで終えられなかったときは、エラーを赤字で出して nil（ステップ340。
    /// 以前は途中までのマッチで続行していた）。キャッシュも作らない＝前回の結果を使い回さない。
    private func resolveMatches(for textView: UkigamiNSTextView, regex: PCRE2Regex,
                               scope: NSRange?) -> (matches: [PCRE2Regex.Match], fromCache: Bool)? {
        if let cachedMatches,
           cachedTextView === textView,
           cachedSearchString == searchTextView.string,
           cachedUsesRegex == (regexCheckbox.state == .on),
           cachedIgnoresCase == (ignoreCaseCheckbox.state == .on),
           cachedScope == scope {
            return (cachedMatches, true)
        }
        let all: [PCRE2Regex.Match]
        do {
            all = try computeMatches(regex, in: textView, scope: scope)
        } catch {
            cachedMatches = nil
            clearHighlights()
            NSSound.beep()
            showError(error.localizedDescription)
            return nil
        }
        cachedMatches = all
        cachedTextView = textView
        cachedSearchString = searchTextView.string
        cachedUsesRegex = regexCheckbox.state == .on
        cachedIgnoresCase = ignoreCaseCheckbox.state == .on
        cachedScope = scope
        installCacheInvalidationObserver(for: textView)
        return (all, false)
    }

    /// スコープ（部分文字列）を対象に検索し、結果を文書座標へ戻したマッチ列を返す。
    /// scope が nil のときは文書全体を対象にする（従来どおり）。**選択範囲を部分文字列として
    /// PCRE2 に渡す**ので、`\A`＝選択の先頭・`\z`＝選択の末尾・`^`/`$`＝選択内の行境界となる。
    private func computeMatches(_ regex: PCRE2Regex, in textView: NSTextView,
                               scope: NSRange?) throws -> [PCRE2Regex.Match] {
        guard let scope, scope.length > 0 else { return try regex.allMatches(in: textView.string) }
        let sub = (textView.string as NSString).substring(with: scope)
        return try regex.allMatches(in: sub).map { $0.offsetBy(scope.location) }
    }

    /// 「選択範囲のみ」が有効なときの検索スコープ（文書座標）。無効・スコープ無しは nil。
    /// 「次へ」で選択が現在マッチへ潰れてもスコープを保つため、固定スコープ（lockedSearchScope）を
    /// 使う。現在の選択が「直近に示したマッチの選択」ならユーザーが選び直していない＝固定を維持。
    /// それ以外の非空選択は新しいスコープとして捕らえ直す。選択が無ければスコープ無し（文書全体）。
    private func activeSearchScope(in textView: NSTextView) -> NSRange? {
        guard inSelectionCheckbox.state == .on else {
            lockedSearchScope = nil; lockedSearchScopeTextView = nil
            return nil
        }
        let fullLength = (textView.string as NSString).length
        if lockedSearchScopeTextView === textView, let locked = lockedSearchScope,
           let after = selectionAfterShowingMatch, textView.selectedRange() == after {
            return NSIntersectionRange(locked, NSRange(location: 0, length: fullLength))
        }
        let sel = textView.selectedRange()
        if sel.length > 0 {
            lockedSearchScope = sel
            lockedSearchScopeTextView = textView
            return sel
        }
        lockedSearchScope = nil; lockedSearchScopeTextView = nil
        return nil
    }

    /// 「次へ/前へ」の基準位置。通常は effectiveSelection。ただしスコープを捕らえた直後
    /// （選択＝スコープそのもの＝まだマッチへ移動していない）は、前方検索はスコープ先頭・
    /// 後方検索はスコープ末尾を起点にして、最初/最後のマッチから拾えるようにする
    /// （選択末尾から始めると選択内の1件目を飛ばしてしまうため）。
    private func searchReference(in textView: NSTextView, scope: NSRange?,
                                forward: Bool) -> NSRange {
        let sel = effectiveSelection(in: textView)
        if let scope, sel == scope {
            return NSRange(location: forward ? scope.location : scope.upperBound, length: 0)
        }
        return sel
    }

    /// キャッシュ対象エディタの本文編集で全マッチキャッシュを捨てる監視を張り直す。
    private func installCacheInvalidationObserver(for textView: NSTextView) {
        if let cacheInvalidationObserver {
            NotificationCenter.default.removeObserver(cacheInvalidationObserver)
        }
        cacheInvalidationObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidateMatchCache() }
        }
    }

    private func invalidateMatchCache() {
        cachedMatches = nil
        cachedTextView = nil
        cachedSearchString = nil
        cachedScope = nil
        lastShownMatch = nil
        lastShownMatchTextView = nil
        selectionAfterShowingMatch = nil
        // 本文が変わると固定スコープの文字位置がずれるので解除する（置換側は必要なら張り直す）。
        lockedSearchScope = nil
        lockedSearchScopeTextView = nil
        if let cacheInvalidationObserver {
            NotificationCenter.default.removeObserver(cacheInvalidationObserver)
            self.cacheInvalidationObserver = nil
        }
    }

    /// 「次へ/前へ・置換」の基準になる現在位置。直近で示したマッチから選択が動いていなければ
    /// そのマッチ範囲（選択スナップの影響を受けない）、動いていれば現在の選択。
    /// スナップが起きない通常マッチでは記録＝選択なので従来と同じ動きになる。
    private func effectiveSelection(in textView: NSTextView) -> NSRange {
        if lastShownMatchTextView === textView, let shown = lastShownMatch,
           let after = selectionAfterShowingMatch, textView.selectedRange() == after {
            return shown
        }
        return textView.selectedRange()
    }

    /// 現在マッチとして示した範囲を記録する（選択の設定とセットで呼ぶ）。
    private func recordShownMatch(_ range: NSRange, in textView: NSTextView) {
        lastShownMatch = range
        lastShownMatchTextView = textView
        selectionAfterShowingMatch = textView.selectedRange()
    }

    @objc func findNext(_ sender: Any?) {
        guard let (textView, regex) = prepare() else { return }
        let scope = activeSearchScope(in: textView)
        guard let (matches, fromCache) = resolveMatches(for: textView, regex: regex, scope: scope) else { return }
        let reference = searchReference(in: textView, scope: scope, forward: true)
        var index = matches.firstIndex { match in
            guard match.range.location >= reference.upperBound else { return false }
            // キャレット位置そのものの空マッチは飛ばす（「次へ」が進まなくなる）。
            if match.range.length == 0, reference.length == 0,
               match.range.location == reference.location { return false }
            return true
        }
        if index == nil, wrapCheckbox.state == .on, !matches.isEmpty { index = 0 }
        finishFind(matches, index: index, in: textView, reuseHighlights: fromCache)
    }

    @objc func findPrevious(_ sender: Any?) {
        guard let (textView, regex) = prepare() else { return }
        let scope = activeSearchScope(in: textView)
        guard let (matches, fromCache) = resolveMatches(for: textView, regex: regex, scope: scope) else { return }
        let reference = searchReference(in: textView, scope: scope, forward: false)
        var index = matches.lastIndex { match in
            guard match.range.upperBound <= reference.location else { return false }
            // キャレット位置そのものの空マッチは飛ばす（「前へ」が戻らなくなる）。findNext と対。
            // `^`/`$` は長さ0＝`upperBound == location` なので、基準（＝いま示しているマッチ）
            // 自身がそのまま「前のマッチ」に選ばれてその場に留まる（ユーザー報告 2026-08-14）。
            // 長さのあるマッチは基準が自分の先頭＝`upperBound > location` で自然に外れるため、
            // この不具合は空マッチでしか表面化しない。
            if match.range.length == 0, reference.length == 0,
               match.range.location == reference.location { return false }
            return true
        }
        if index == nil, wrapCheckbox.state == .on, !matches.isEmpty { index = matches.count - 1 }
        finishFind(matches, index: index, in: textView, reuseHighlights: fromCache)
    }

    /// 検索結果の共通後処理: 全マッチをハイライトし、当該マッチを選択、件数をステータスに出す。
    /// `reuseHighlights` はマッチ集合が前回と同一（キャッシュ再利用）であることを示す。既存の
    /// ハイライトが今も生きていれば、連続「次へ/前へ」で貼り直さず、選択の移動だけを行う。
    private func finishFind(_ matches: [PCRE2Regex.Match], index: Int?,
                           in textView: UkigamiNSTextView, reuseHighlights: Bool) {
        guard !matches.isEmpty else {
            clearHighlights()
            NSSound.beep()
            showStatus(String(localized: "Not found"))
            return
        }
        // マッチ集合が同じで、かつ現在のハイライトがこのエディタに生きているなら貼り直さない。
        // 生きていない場合（初回・パネル再表示後・別解除トリガの後）は貼り直す。範囲群の一致も
        // 確認する（確認パネルが別の範囲群を張っている場合があるため）。
        let highlightsAreLive = highlightedTextView === textView && dimmingOverlay != nil
            && appliedHighlightRanges == matches.map(\.range)
        if !(reuseHighlights && highlightsAreLive) {
            applyHighlights(matches.map(\.range), in: textView)
        }
        guard let index else {
            // マッチ自体はある（後方/前方に）が、折り返さない設定でこの先に無い。
            NSSound.beep()
            // 行き止まりでも、現在マッチが選択されたままなら毎回ポヨンして「現在地はここ」を
            // 見せる（ユーザー要望 2026-07-19。無反応だとボタンが効いていないように見える）。
            if lastShownMatchTextView === textView, let shown = lastShownMatch,
               textView.selectedRange() == selectionAfterShowingMatch,
               matches.contains(where: { $0.range == shown }) {
                if highlightedTextView === textView {
                    textView.selectionHighlightOverride = matchSelectionAttributes
                }
                textView.scrollRangeToVisible(shown)
                bounceCurrentMatch(shown, in: textView)
            }
            showStatus(String(localized: "No more matches"))
            return
        }
        let match = matches[index]
        textView.setSelectedRange(match.range)
        recordShownMatch(match.range, in: textView)
        // ハイライトが生きている間は現在マッチの選択も黄地＋黒文字で描く（ポヨンはその場の
        // ピクセルのスナップショットなので、これで演出も黄色になる。ユーザー決定 2026-07-19）。
        // 5000件超でハイライトを張っていないときは通常の選択色のまま（表示との整合）。
        if highlightedTextView === textView {
            textView.selectionHighlightOverride = matchSelectionAttributes
        }
        textView.scrollRangeToVisible(match.range)
        bounceCurrentMatch(match.range, in: textView)
        showStatus(String(localized: "Match \(index + 1) of \(matches.count)"))
    }

    // MARK: 現在マッチの「ポヨン」演出（NSTextFinder の跳ねの再現）

    /// クリックを一切受けない演出用チップ。
    private final class MatchPopChip: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// 現在マッチの矩形をスナップショットしたチップを重ね、一瞬ふくらませて戻す。
    /// 等倍に戻った直後に外すので、切り替わりは見えない（チップの中身＝その場のピクセル）。
    private func bounceCurrentMatch(_ range: NSRange, in textView: NSTextView) {
        matchPopViews.forEach { $0.removeFromSuperview() }
        matchPopViews.removeAll()
        guard range.length > 0,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let inset = textView.textContainerInset
        var rects: [NSRect] = []
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        layoutManager.enumerateEnclosingRects(
            forGlyphRange: glyphRange,
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
            in: textContainer
        ) { rect, _ in
            rects.append(rect.offsetBy(dx: inset.width, dy: inset.height).insetBy(dx: -2, dy: -1))
        }

        // スナップショットに薄暗がりの縁が写り込まないよう、撮影中だけオーバーレイを隠す。
        let overlayWasHidden = dimmingOverlay?.isHidden
        dimmingOverlay?.isHidden = true
        let duration = 0.22
        for rect in rects {
            guard rect.width > 0, rect.height > 0,
                  let rep = textView.bitmapImageRepForCachingDisplay(in: rect) else { continue }
            textView.cacheDisplay(in: rect, to: rep)
            guard let image = rep.cgImage else { continue }

            let chip = MatchPopChip(frame: rect)
            chip.wantsLayer = true
            textView.addSubview(chip)   // 薄暗がりオーバーレイより上
            matchPopViews.append(chip)
            if let layer = chip.layer {
                layer.contents = image
                layer.contentsGravity = .resize
                layer.cornerRadius = 3
                layer.masksToBounds = true
                // 中央基準で拡縮する（frame 設定後に anchorPoint を動かすので position を合わせ直す）。
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.position = CGPoint(x: rect.midX, y: rect.midY)
                let bounce = CAKeyframeAnimation(keyPath: "transform.scale")
                bounce.values = [1.0, 1.3, 1.0]
                bounce.keyTimes = [0, 0.45, 1]
                bounce.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                                          CAMediaTimingFunction(name: .easeInEaseOut)]
                bounce.duration = duration
                layer.add(bounce, forKey: "bounce")
            }
        }
        if let overlayWasHidden { dimmingOverlay?.isHidden = overlayWasHidden }

        // 演出が終わったらチップを外す。
        let chips = matchPopViews
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.03) { [weak self] in
            chips.forEach { $0.removeFromSuperview() }
            self?.matchPopViews.removeAll(where: { chip in chips.contains(where: { $0 === chip }) })
        }
    }

    // MARK: すべてハイライト（一時属性＝本文・Undo に無影響）

    /// 全マッチ範囲を一時属性でハイライトする。解除は本文の編集・エディタでの Esc・
    /// パネルを閉じる・次の検索での貼り直し。
    private func applyHighlights(_ ranges: [NSRange], in textView: NSTextView) {
        clearHighlights()
        guard let layoutManager = textView.layoutManager else { return }
        // 異常な件数（数万マッチ）では描画コストが跳ねるので安全弁を置く（件数表示は生きる）。
        guard ranges.count <= 5000 else { return }

        let attributes = matchSelectionAttributes
        for range in ranges where range.length > 0 {
            layoutManager.addTemporaryAttributes(attributes, forCharacterRange: range)
        }
        highlightedTextView = textView
        appliedHighlightRanges = ranges
        highlightsAreExternal = false

        // マッチ以外を薄暗くする（NSTextView 標準検索の演出の再現。ユーザー要望 2026-07-04）。
        // 覆いは可視領域だけを覆い、スクロール/リサイズに追従する（viewDidMoveToSuperview で監視）。
        // 本文全高に依存しないので Noncontiguous Layout のまま全文レイアウトを強制せずに済む。
        let overlay = FindDimmingOverlay()
        overlay.matchRanges = ranges
        textView.addSubview(overlay)
        dimmingOverlay = overlay

        // 本文が編集されたら解除（置換系の didChangeText でも発火＝古いハイライトが残らない）。
        // ただし外部パネル（チェックパネル）由来は解除しない＝そちらはライブ追従で位置を持っており、
        // 編集のたびに refreshExternalHighlights で貼り直される（2026-10-14 ユーザー要望）。
        let center = NotificationCenter.default
        highlightObservers.append(center.addObserver(
            forName: NSText.didChangeNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.highlightsAreExternal else { return }
                self.clearHighlights()
            }
        })
        // エディタで Esc が押されたら解除。
        highlightObservers.append(center.addObserver(
            forName: UkigamiNSTextView.escapeKeyNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearHighlights() }
        })
        // 選択が現在マッチから動いたら、選択色の黄色オーバーライドだけ解除する
        // （ユーザーが手で選び直した範囲まで黄色に見せない。ハイライト自体は残す）。
        highlightObservers.append(center.addObserver(
            forName: NSTextView.didChangeSelectionNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      let textView = self.highlightedTextView as? UkigamiNSTextView,
                      textView.selectionHighlightOverride != nil,
                      textView.selectedRange() != self.selectionAfterShowingMatch else { return }
                textView.selectionHighlightOverride = nil
            }
        })
    }

    /// 「すべてハイライト」と現在マッチの選択に使う共通配色（黄地＋黒文字。
    /// 黒文字は暗色テーマの明るい文字が黄色地で潰れないように）。
    private var matchSelectionAttributes: [NSAttributedString.Key: Any] {
        [.backgroundColor: NSColor.findHighlightColor,
         .foregroundColor: NSColor.black]
    }

    private func clearHighlights() {
        if let textView = highlightedTextView, let layoutManager = textView.layoutManager {
            let full = NSRange(location: 0, length: (textView.string as NSString).length)
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        }
        (highlightedTextView as? UkigamiNSTextView)?.selectionHighlightOverride = nil
        dimmingOverlay?.removeFromSuperview()
        dimmingOverlay = nil
        matchPopViews.forEach { $0.removeFromSuperview() }
        matchPopViews.removeAll()
        highlightedTextView = nil
        appliedHighlightRanges = []
        highlightsAreExternal = false
        highlightObservers.forEach { NotificationCenter.default.removeObserver($0) }
        highlightObservers.removeAll()
    }

    /// 固定した検索スコープを解除する（パネルを閉じる・隠すときに呼ぶ）。
    /// clearHighlights は毎回の検索でも呼ばれる（applyHighlights が貼り直し前に呼ぶ）ため、
    /// スコープ解除はそちらに入れず、明示的なこの経路だけで行う。
    private func clearSearchScope() {
        lockedSearchScope = nil
        lockedSearchScopeTextView = nil
    }

    // MARK: 外部パネルからのハイライト共用（確認パネル。「次へ」と同じ見せ方）

    /// マッチ群を「すべてハイライト」（黄地＋薄暗がり）し、current があれば選択・スクロール・
    /// ポヨン演出まで行う（「次へ」と同じ見せ方。検索パネル自身の状態表示には触れない）。
    /// 同じエディタに同じ範囲群の演出が生きていれば貼り直さず、選択の移動だけを行う
    /// （連続クリックでちらつかせない）。ranges は呼び出し側が本文範囲内に収めて渡す。
    func showMatchesFromExternal(_ ranges: [NSRange], current: NSRange?,
                                 in textView: UkigamiNSTextView) {
        let live = highlightedTextView === textView && dimmingOverlay != nil
        if !(live && appliedHighlightRanges == ranges) {
            applyHighlights(ranges, in: textView)
        }
        highlightsAreExternal = true
        if let current {
            textView.setSelectedRange(current)
            recordShownMatch(current, in: textView)
            // 「次へ」と同じく、ハイライトが生きていれば現在マッチの選択も黄地で描く。
            if highlightedTextView === textView {
                textView.selectionHighlightOverride = matchSelectionAttributes
            }
            textView.scrollRangeToVisible(current)
            bounceCurrentMatch(current, in: textView)
        }
    }

    /// 本文編集後、外部パネルが張ったハイライトを最新の範囲で貼り直す（選択・スクロール・
    /// ポヨンはしない＝タイピング中の暴発防止）。黄地は AppKit の一時属性の自動調整に頼らず
    /// 全面で張り直す（強調の隣に打った文字が黄地を引き継がないように）。薄暗がりの穴も更新。
    /// 外部ハイライトがこのエディタに生きていなければ何もしない（Esc 等で解除済み）。
    /// ranges が空になったら解除する。
    func refreshExternalHighlights(_ ranges: [NSRange], in textView: NSTextView) {
        guard highlightsAreExternal, highlightedTextView === textView,
              let overlay = dimmingOverlay, let layoutManager = textView.layoutManager else { return }
        let length = (textView.string as NSString).length
        let valid = ranges.filter { NSMaxRange($0) <= length }
        guard !valid.isEmpty, valid.count <= 5000 else {
            clearHighlights()
            return
        }
        let full = NSRange(location: 0, length: length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        let attributes = matchSelectionAttributes
        for range in valid where range.length > 0 {
            layoutManager.addTemporaryAttributes(attributes, forCharacterRange: range)
        }
        appliedHighlightRanges = valid
        overlay.matchRanges = valid
    }

    /// 外部パネルが張ったハイライトの解除。検索パネル自身が張ったものは消さない。
    func clearExternalHighlights() {
        guard highlightsAreExternal else { return }
        clearHighlights()
    }

    @objc func replaceCurrent(_ sender: Any?) {
        _ = replaceSelectionIfMatched()
    }

    @objc func replaceAndFindNext(_ sender: Any?) {
        // 選択がマッチしていなければ replaceSelectionIfMatched 内で「次へ」相当が走るので、
        // 置換が実際に行われたときだけ続けて次を検索する。
        if replaceSelectionIfMatched() != nil {
            findNext(sender)
        }
    }

    /// 現在の選択がパターンにちょうど一致していれば置換し、置換後の範囲を返す。
    /// 一致していなければ「次へ」と同じ動きで探すだけ（何も置換しない）。
    private func replaceSelectionIfMatched() -> NSRange? {
        guard let (textView, regex) = prepare() else { return nil }
        let selection = effectiveSelection(in: textView)
        let scope = activeSearchScope(in: textView)

        // マッチの再導出とテンプレート展開は、スコープがあれば選択範囲の部分文字列を対象に行う
        // （\A などのアンカーが選択範囲基準で正しく再現されるように）。base＝部分文字列→文書座標。
        let subjectText: String
        let base: Int
        if let scope, scope.length > 0 {
            subjectText = (textView.string as NSString).substring(with: scope)
            base = scope.location
        } else {
            subjectText = textView.string
            base = 0
        }

        // ⚠️ 長さ0のマッチ（`^`/`$`）は**意図的に置換対象にしない**（＝「すべて置換」でのみ扱える）。
        //    一度「示したマッチ上でだけ空マッチも置換可」を実装したが撤回した（2026-08-14・ステップ261）:
        //    空マッチは「示した」状態がキャレットだけで視認できず、二段構え（示す→置換）の1回目が
        //    必ず空振りになる。気づかないまま押し続けると置換件数がズレる＝ユーザーから見ればバグ
        //    （ユーザー決定「解決できないなら直さない方がよい」）。無条件に許す案も、`a*` のような
        //    パターンでクリックしただけの位置に挿入が起きるため不採用。緩めるならこの往復を先に読むこと。
        var found: PCRE2Regex.Match?
        if selection.length > 0, selection.location >= base {
            do {
                found = try regex.firstMatch(in: subjectText, from: selection.location - base)
            } catch {
                // パターンが複雑すぎて判定できない＝置換しない（ステップ340）
                NSSound.beep()
                showError(error.localizedDescription)
                return nil
            }
        }
        guard let sub = found, sub.offsetBy(base).range == selection else {
            findNext(nil)
            return nil
        }
        let match = sub.offsetBy(base)

        // 展開は部分文字列座標のマッチ（sub）を渡す＝$1 等の後方参照・大小変換も選択内で正しく効く。
        guard let replacement = expandedReplacement(
                for: sub, regex: regex,
                subjectUnits: Array(subjectText.utf16),
                templateUnits: Array(replaceTextView.string.utf16)) else {
            return nil
        }
        guard textView.shouldChangeText(in: match.range, replacementString: replacement) else {
            return nil
        }
        textView.textStorage?.replaceCharacters(in: match.range, with: replacement)
        textView.didChangeText()
        let newRange = NSRange(location: match.range.location,
                               length: (replacement as NSString).length)
        textView.setSelectedRange(newRange)
        // 置換後のキャレット/選択もクラスタ境界へスナップされ得るので、続く「次へ」の基準として
        // 置換後範囲を記録する（didChangeText の通知で古い記録は消えた後＝ここで張り直す）。
        recordShownMatch(newRange, in: textView)
        // スコープは didChangeText の無効化で消えるので、置換の増減ぶんだけ伸縮して張り直す
        // （「置換 → 次へ検索」を選択範囲内で続けられるように）。マッチはスコープ内なので先頭は不動。
        if let scope, scope.length > 0 {
            let delta = (replacement as NSString).length - match.range.length
            lockedSearchScope = NSRange(location: scope.location, length: scope.length + delta)
            lockedSearchScopeTextView = textView
        }
        textView.scrollRangeToVisible(newRange)
        return newRange
    }

    @objc func replaceAll(_ sender: Any?) {
        guard let (textView, regex) = prepare() else { return }
        let originalSelection = textView.selectedRange()
        // 「次へ」で選択が潰れた後の「すべて置換」でも、固定スコープ（元の選択範囲）を対象にする。
        let scope = activeSearchScope(in: textView)

        // スコープがあれば部分文字列を対象に検索・展開する（アンカーが選択範囲基準で効く）。
        // 得たマッチは文書座標へ戻して置換に使う。base＝部分文字列→文書座標のオフセット。
        let subjectText: String
        let base: Int
        if let scope, scope.length > 0 {
            subjectText = (textView.string as NSString).substring(with: scope)
            base = scope.location
        } else {
            subjectText = textView.string
            base = 0
        }
        // ⚠️ subject の UTF-16 配列化はここで1回だけ行い、検索にも展開にも使い回す。
        // マッチごとに String 版 API を呼ぶと O(subject長 × マッチ数) になる
        // （`textView.string` は遅延ブリッジ NSString で特に重く、325KB・15,924件で 138秒。ステップ185）。
        let subjectUnits = Array(subjectText.utf16)
        let templateUnits = Array(replaceTextView.string.utf16)
        let subMatches: [PCRE2Regex.Match]
        do {
            subMatches = try regex.allMatches(in: subjectUnits)
        } catch {
            // 最後まで検索できなかった＝1件も置換しない（ステップ340。以前は途中までの分だけ置換していた）
            NSSound.beep()
            showError(error.localizedDescription)
            return
        }
        guard !subMatches.isEmpty else {
            NSSound.beep()
            showStatus(String(localized: "Not found"))
            return
        }

        // 置換文字列は部分文字列（置換前）を文脈にして展開する。適用は後ろから（前方の位置を壊さない）。
        var replacements: [String] = []
        replacements.reserveCapacity(subMatches.count)
        for match in subMatches {
            guard let replacement = expandedReplacement(for: match, regex: regex,
                                                        subjectUnits: subjectUnits,
                                                        templateUnits: templateUnits) else {
                return   // テンプレートエラーは表示済み
            }
            replacements.append(replacement)
        }
        let matches = subMatches.map { $0.offsetBy(base) }   // 以降は文書座標

        let ranges = matches.map { NSValue(range: $0.range) }
        guard textView.shouldChangeText(inRanges: ranges, replacementStrings: replacements) else {
            return
        }

        // 置換前に「見えていた先頭行」をアンカーとして記録（末尾へ飛ばさない＝ユーザー要望 2026-07-04）。
        let anchor = textView.viewportAnchor()

        if let storage = textView.textStorage {
            storage.beginEditing()
            for (match, replacement) in zip(matches, replacements).reversed() {
                storage.replaceCharacters(in: match.range, with: replacement)
            }
            storage.endEditing()
        }
        textView.didChangeText()
        // この編集の Undo/Redo でも表示位置を維持する印（同じ Undo グループへ登録。ステップ109）
        textView.markUndoGroupAsViewportPreserving()

        // 置換による文字数の増減を踏まえて、置換前の位置を置換後の位置へ写す。
        // マッチ内部を指していた場合は、その置換結果の先頭へ寄せる。matches は位置昇順。
        let lengthDeltas = zip(matches, replacements)
            .map { (range: $0.range, delta: ($1 as NSString).length - $0.range.length) }
        func shifted(_ location: Int) -> Int {
            var shift = 0
            for (range, delta) in lengthDeltas {
                if range.upperBound <= location {
                    shift += delta
                } else if range.location < location {
                    return range.location + shift
                } else {
                    break
                }
            }
            return location + shift
        }

        // キャレット/選択は元の位置に追従させる（末尾の置換箇所へ動かさない）。
        // 「選択範囲のみ」は範囲を追従して再選択＝続けて同じ範囲にもう一度実行できる。
        if let scope {
            let newLocation = shifted(scope.location)
            textView.setSelectedRange(NSRange(location: newLocation,
                                              length: shifted(scope.upperBound) - newLocation))
        } else {
            textView.setSelectedRange(NSRange(location: shifted(originalSelection.location), length: 0))
        }

        // 見えていた内容が同じ画面位置に来るようスクロールを合わせ直す。
        // （アンカーの記録・復元は ViewportAnchor.swift に共通化＝整形パネル「実行」と共用）
        textView.restoreViewport(anchor, mappedBy: shifted)

        showStatus(String(localized: "Replaced \(matches.count) occurrence(s)"))
    }

    /// マッチ1件分の置換文字列。正規表現 OFF は置換欄を字義どおり、ON はテンプレート展開
    /// （$1・${name}・\U…\E。全文＋マッチ位置で展開＝後読みが文脈を参照できる）。
    /// `match` は `subjectUnits`（＝スコープ時は選択範囲の部分文字列）の座標であること。
    /// subject・テンプレートは **UTF-16 配列で受け取る**＝「すべて置換」がマッチごとに呼んでも
    /// 配列化を繰り返さない（ステップ185）。
    private func expandedReplacement(for match: PCRE2Regex.Match, regex: PCRE2Regex,
                                     subjectUnits: [UInt16], templateUnits: [UInt16]) -> String? {
        guard regexCheckbox.state == .on else { return replaceTextView.string }
        do {
            return try regex.replacementString(in: subjectUnits, templateUnits: templateUnits,
                                               matchAt: match.range.location)
        } catch let error as PCRE2Regex.RegexError {
            showError(String(localized: "Pattern error: \(error.message)"))
            return nil
        } catch {
            showError(error.localizedDescription)
            return nil
        }
    }

    // MARK: ステータス表示

    private func clearStatus() {
        statusLabel.stringValue = ""
    }

    private func showStatus(_ message: String) {
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = message
    }

    private func showError(_ message: String) {
        statusLabel.textColor = .systemRed
        statusLabel.stringValue = message
    }
}
