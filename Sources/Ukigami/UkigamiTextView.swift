//
//  UkigamiTextView.swift
//  Ukigami
//
//  NSTextView を SwiftUI に持ち込んだエディタ本体。
//  プレーンテキスト専用とし、テーマ（フォント・色・行間・タブ幅）を適用する。
//  SwiftUI 標準の TextEditor では文字色・背景・カーソル色・選択色・行間などを
//  制御できないため、自前で NSTextView を包む。
//
//  行高さの固定について:
//  macOS 13+ の NSTextView は既定で TextKit 2 を使い、NSParagraphStyle の
//  min/maxLineHeight を尊重しない（フォントの自然な行高さが出てしまう）。
//  そこで TextKit 1 を使い、NSLayoutManager デリゲートで行フラグメント高さを
//  直接固定する。これは行番号ガター（全行等間隔が前提）の土台にもなる。
//

import SwiftUI
import AppKit

struct UkigamiTextView: NSViewRepresentable {
    @Binding var text: String
    var theme: Theme
    /// 本文を読み直した印（`UkigamiDocument.loadID`）。変わったら本文を必ず差し替える（ステップ339）。
    var textLoadID: UUID? = nil
    /// 不可視文字（タブ・スペース・改行など）を可視化するか。
    var showsInvisibles: Bool = false
    /// タブ線（タブ位置の縦罫線グリッド）を表示するか。
    var showsTabGuides: Bool = false
    /// 行番号ガター（縦ルーラー）を表示するか。
    var showsLineNumbers: Bool = true
    /// 現在行ハイライト（本文側の背景帯）を表示するか。
    var showsCurrentLineHighlight: Bool = true
    /// 本文を折り返すか。true＝ウィンドウ幅で折り返す（従来）。false＝折り返さず横スクロール。
    var wrapsLines: Bool = true
    /// Noncontiguous Layout（可視範囲だけの遅延レイアウト）を使うか。既定 false（＝全文レイアウト）。
    var allowsNonContiguousLayout: Bool = false
    /// 「選択でコピー」＝選択が確定したらクリップボードへコピーする（ウィンドウごと・既定 OFF）。
    var copyOnSelect: Bool = false
    /// この文書が「フローティング」中か。true なら非アクティブでも行番号を淡くしない（ステップ302）。
    var isFloating: Bool = false
    /// エディタが使う UndoManager の供給元。NSDocument の undoManager を返すことで、
    /// タイピングや Undo/Redo が文書の dirty 状態（isDocumentEdited）へ正確に反映される。
    /// nil のときは NSTextView 内蔵の UndoManager（従来動作）。
    var undoManagerProvider: (() -> UndoManager?)? = nil
    /// 選択範囲（キャレット位置を含む）が変わったときに呼ばれる。ステータスバーの文字数ポップオーバーが
    /// 選択範囲のカウントを出すために使う。範囲は textView.string（＝本文）に対する UTF-16 オフセット。
    var onSelectionChange: ((NSRange) -> Void)? = nil

    /// 行高さの基準係数（文字サイズに対する倍率）。フォントの自然な行高さ（特に日本語フォントは
    /// leading が大きく 1.5 倍前後にもなる）に左右されないよう、行高さは文字サイズ基準で固定する。
    /// 1.2 は欧文の上下（アセンダ/ディセンダ）も収まり、和欧どちらでも破綻しにくい値。
    private static let lineHeightFactor: CGFloat = 1.2

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 のスタックを明示的に組み立てる（NSLayoutManager を自前で持つと TextKit 1 になり、
        // 行高さ固定デリゲートと現在行ハイライト用の NSTextView サブクラスを確実に使える）。
        let textStorage = NSTextStorage()
        let layoutManager = UkigamiLayoutManager()
        layoutManager.showsInvisibles = showsInvisibles
        // Noncontiguous Layout（既定 OFF。表示メニューで切替）。ON で大きな文書は可視範囲付近だけ
        // 遅延レイアウトになり、開く・スクロール・リサイズが軽くなる。全文レイアウトを強制していた箇所
        // （テーマ適用・現在行ハイライト・すべて置換・グレー覆い）は個別に可視範囲基準へ直してある。
        layoutManager.allowsNonContiguousLayout = allowsNonContiguousLayout
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer()
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let textView = UkigamiNSTextView(frame: .zero, textContainer: textContainer)
        textView.showsTabGuides = showsTabGuides
        textView.currentLineHighlightEnabled = showsCurrentLineHighlight
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = textView

        textView.delegate = context.coordinator
        layoutManager.delegate = context.coordinator
        context.coordinator.undoManagerProvider = undoManagerProvider
        context.coordinator.onSelectionChange = onSelectionChange

        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // フォント/カラーパネル連携を無効化。これをしないと、選択変更やフォーカス取得のたびに
        // テキストビューが自分の色を共有 NSColorPanel へ流し込み、設定の色ウェルが誤って拾ってしまう。
        // （プレーンテキスト用途なのでシステムのフォント/カラーパネル連携は不要。）
        textView.usesFontPanel = false

        // DTP 用途では「賢い」自動変換は邪魔なので無効化する。
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false   // スマートコピー／ペースト

        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.string = text
        // ⚠️ `.string` への代入は**挿入点を本文の末尾に残す**。最初のレイアウトが済んだ時点で
        //    AppKit がその挿入点を可視化するため、ファイルを開くと文書が末尾までスクロールされた
        //    状態で現れる（ユーザー報告 2026-08-14。CLI 実測: 296行のファイルで origin.y=4266・
        //    文書高 4764・可視 498＝ちょうど下端）。
        //    シートの正規表現欄・検索欄で先に踏んだのと同じ罠（作業ログ ステップ175②③）。
        //    ※ Noncontiguous Layout の高さ推定が大きく外れて末尾がレイアウト未了だと AppKit が
        //      挿入点まで飛べない＝**大きい文書ほど症状が出ない**ので、再現しないことを根拠にしない。
        //    ※ これだけでは**上インセット 6pt ぶん下がった位置**で止まる。完全な先頭にするには
        //      `UkigamiNSTextView.setFrameSize` の押さえが要る（そちらの注記を参照）。
        textView.setSelectedRange(NSRange(location: 0, length: 0))

        // 行番号ガター（縦ルーラー）を取り付ける。
        // 取り付け順序が重要: 先に hasVerticalRuler を立ててから verticalRulerView を
        // 差し替え、最後に rulersVisible にする。順序を誤るとルーラーが正しくタイル配置
        // されず、エディタ全面を覆って本文が見えなくなる。
        scrollView.hasVerticalRuler = true
        let ruler = LineNumberRulerView(scrollView: scrollView)
        scrollView.verticalRulerView = ruler
        // ルーラーは常に「表示」状態にしておき、行番号 OFF はガター幅を 0 にして隠す
        // （rulersVisible の実行時トグルは documentView の再タイルが不安定なため。ruler.isGutterHidden 参照）。
        scrollView.rulersVisible = true
        ruler.isGutterHidden = !showsLineNumbers
        ruler.isFloatingWindow = isFloating
        context.coordinator.ruler = ruler

        // スクロールに追従してガターを再描画する。
        scrollView.contentView.postsBoundsChangedNotifications = true
        context.coordinator.boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak ruler] _ in
            ruler?.needsDisplay = true
        }

        // 「選択でコピー」: マウス選択の確定（ボタンを離した瞬間）を Coordinator へ届ける。
        // キーボード選択（Shift+矢印など）は textViewDidChangeSelection のデバウンスが担う。
        context.coordinator.copyOnSelectEnabled = copyOnSelect
        textView.onMouseSelectionEnd = { [weak textView, weak coordinator = context.coordinator] in
            guard let textView, let coordinator else { return }
            coordinator.mouseSelectionDidEnd(textView)
        }

        apply(theme, to: textView, coordinator: context.coordinator)
        context.coordinator.appliedTheme = theme
        context.coordinator.appliedTextLoadID = textLoadID
        context.coordinator.appliedShowsInvisibles = showsInvisibles
        context.coordinator.appliedShowsTabGuides = showsTabGuides
        context.coordinator.appliedShowsCurrentLineHighlight = showsCurrentLineHighlight
        context.coordinator.appliedShowsLineNumbers = showsLineNumbers
        context.coordinator.appliedNonContiguousLayout = allowsNonContiguousLayout
        // 折り返し設定を初期反映する（既定 ON なら上の wrap 構成のまま。OFF のときだけ no-wrap へ組み替える）。
        context.coordinator.appliedWrapsLines = wrapsLines
        if !wrapsLines { Self.applyLineWrapping(false, textView: textView, scrollView: scrollView) }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.undoManagerProvider = undoManagerProvider
        context.coordinator.onSelectionChange = onSelectionChange

        // ⚠️ IME の変換中（マークドテキストあり）は文字列に触らない。未確定文字は
        //    textView.string には入るが binding にはまだ反映されないため、この間に SwiftUI の
        //    再描画（isDirty の @Published 等が引き金）が走ると下の不一致判定が真になり、
        //    古い binding の値で上書き＝変換中テキストが破壊される（「あ」と打った瞬間に消える・
        //    欧字は直接入力なので無事、というバグの真因。2026-07-03）。
        if textView.hasMarkedText() { return }

        // 外部要因（再解釈など）でテキストが差し替わった場合のみ反映する。
        // ⚠️ `!=` は正準等価＝合成の有無だけ違う本文は「同じ」と判定される。読み直し（Revert・開き直す）は
        //    `textLoadID` の変化で確実に拾う（ステップ339）。比較を文字どおり（NSString.isEqual）に替えないのは、
        //    この比較が入力のたびに走り、2.2MB で 15.8 → 27.6 ms と重くなるため（実測）。
        let reloaded = textLoadID != context.coordinator.appliedTextLoadID
        if reloaded || textView.string != text {
            context.coordinator.appliedTextLoadID = textLoadID
            textView.string = text
            // 挿入点を先頭へ（makeNSView と同じ理由＝`.string` 代入は挿入点を末尾に残す）。
            // ここを通るのは「開き直す」（再解釈）と「最後に保存した状態に戻す」（Revert）＝
            // どちらも文書を読み直した直後なので、開いたときと同じく先頭から見せる。
            // scroll(.zero) は旧スクロール位置を持ち越さないため（選択リセットだけでは画面は動かない）。
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.scroll(NSPoint.zero)
            apply(theme, to: textView, coordinator: context.coordinator)   // 差し替え後は属性を付け直す
            context.coordinator.appliedTheme = theme
            return
        }

        // テーマが変わったときだけ適用（毎キーストロークでは走らせない）。
        if context.coordinator.appliedTheme != theme {
            apply(theme, to: textView, coordinator: context.coordinator)
            context.coordinator.appliedTheme = theme
        }

        // 不可視文字の表示トグルが変わったら反映して全面再描画する。
        if context.coordinator.appliedShowsInvisibles != showsInvisibles {
            (textView.layoutManager as? UkigamiLayoutManager)?.showsInvisibles = showsInvisibles
            textView.needsDisplay = true
            context.coordinator.appliedShowsInvisibles = showsInvisibles
        }

        // タブ線の表示トグルが変わったら反映する（背景なので didSet で再描画される）。
        if context.coordinator.appliedShowsTabGuides != showsTabGuides {
            (textView as? UkigamiNSTextView)?.showsTabGuides = showsTabGuides
            context.coordinator.appliedShowsTabGuides = showsTabGuides
        }

        // 現在行ハイライトの表示トグルが変わったら反映する（背景なので didSet で再描画される）。
        if context.coordinator.appliedShowsCurrentLineHighlight != showsCurrentLineHighlight {
            (textView as? UkigamiNSTextView)?.currentLineHighlightEnabled = showsCurrentLineHighlight
            context.coordinator.appliedShowsCurrentLineHighlight = showsCurrentLineHighlight
        }

        // 「選択でコピー」のトグルが変わったら反映する。ON にした瞬間、既に選択があれば
        // その場でコピーする（ユーザー要望 2026-07-03。Option 反転は適用しない＝明示的な ON 操作なので）。
        if context.coordinator.copyOnSelectEnabled != copyOnSelect {
            context.coordinator.copyOnSelectEnabled = copyOnSelect
            if copyOnSelect {
                context.coordinator.performAutoCopy(textView, respectOptionInversion: false)
            }
        }

        // フローティングの切替を行番号ガターへ（変化したときだけ didSet で再描画される）。
        context.coordinator.ruler?.isFloatingWindow = isFloating

        // Noncontiguous Layout のトグルが変わったら反映する。
        // 特に ON→OFF（contiguous 化）は全文レイアウトを伴うので一瞬待つことがある（仕様）。
        // 可視範囲だけ即時に組み直し、ルーラーとともに再描画して切替を即反映させる。
        if context.coordinator.appliedNonContiguousLayout != allowsNonContiguousLayout {
            textView.layoutManager?.allowsNonContiguousLayout = allowsNonContiguousLayout
            context.coordinator.appliedNonContiguousLayout = allowsNonContiguousLayout
            if let layoutManager = textView.layoutManager, let container = textView.textContainer {
                layoutManager.ensureLayout(forBoundingRect: textView.visibleRect, in: container)
            }
            textView.needsDisplay = true
            context.coordinator.ruler?.needsDisplay = true
        }

        // 行番号ガター（縦ルーラー）の表示トグルが変わったら反映する。
        // ガター幅を 0 にして隠す（rulersVisible は触らない。上記 makeNSView のコメント参照）。
        if context.coordinator.appliedShowsLineNumbers != showsLineNumbers {
            context.coordinator.ruler?.isGutterHidden = !showsLineNumbers
            context.coordinator.appliedShowsLineNumbers = showsLineNumbers
            // ⚠️ ルーラーを消して内容領域が広がる方向のとき、NSScrollView は documentView の幅を
            //    自動では広げ直さず、本文右側に余白が残る（rulersVisible/ruleThickness いずれを変えても同じ）。
            //    → テキストビュー幅を内容幅へ明示的に合わせ直して再レイアウトする。次ランループでも
            //    もう一度合わせ、レイアウト確定の timing 差を吸収する。
            Self.reflowTextWidth(in: scrollView)
            DispatchQueue.main.async { [weak scrollView] in
                guard let scrollView else { return }
                Self.reflowTextWidth(in: scrollView)
            }
        }

        // 折り返しのトグルが変わったら、テキストビュー／コンテナ／スクロールビューを一括で組み替える。
        if context.coordinator.appliedWrapsLines != wrapsLines {
            context.coordinator.appliedWrapsLines = wrapsLines
            Self.applyLineWrapping(wrapsLines, textView: textView, scrollView: scrollView)
            context.coordinator.ruler?.needsDisplay = true
        }
    }

    /// テキストビュー幅・テキストコンテナ幅を、ルーラー表示を反映した内容幅へ合わせ直して折り返しを
    /// 再計算させる。ルーラー表示の切替後に本文の右側へ余白が残る／食い込むのを防ぐ。
    private static func reflowTextWidth(in scrollView: NSScrollView) {
        guard let textView = scrollView.documentView as? NSTextView,
              let container = textView.textContainer,
              let layoutManager = textView.layoutManager else { return }
        // ⚠️ 折り返しOFF（横スクロール）時はここを通してはいけない。この関数はコンテナ幅を内容幅へ
        //    固定して「折り返しを起こす」処理なので、no-wrap で呼ぶと折り返しが復活してしまう。
        //    no-wrap ではルーラー幅が変わっても折り返しに影響しないので、再タイル＋再描画だけで足りる。
        guard !textView.isHorizontallyResizable else {
            scrollView.tile()
            textView.needsDisplay = true
            return
        }
        // ルーラーが占める実幅（requiredThickness＝ruleThickness＋予約幅）を内容幅から引く。
        // ⚠️ scrollView.contentSize はスクローラ/境界は引くが **ルーラー幅は引かない** ため、ここで自前で引く
        //    （contentSize をそのまま使うと ON 時にビューが広すぎて右へ食い込む）。contentView.bounds は
        //    tile 済みか否かで不安定なので基準にしない。
        let rulerThickness = scrollView.rulersVisible ? (scrollView.verticalRulerView?.requiredThickness ?? 0) : 0
        let targetWidth = scrollView.contentSize.width - rulerThickness
        guard targetWidth > 0 else { return }

        let inset = textView.textContainerInset.width
        let containerWidth = max(0, targetWidth - inset * 2)
        // ⚠️ ON 時にテキストコンテナが旧・全幅のまま残り、テキストビューが縮まず右へ食い込む。
        //    幅追従を一時的に切ってコンテナ幅を強制設定し、ビュー幅を合わせてから追従を戻す。
        //    その後 textContainerChangedGeometry で再レイアウトさせる。
        container.widthTracksTextView = false
        container.size = NSSize(width: containerWidth, height: container.size.height)
        textView.setFrameSize(NSSize(width: targetWidth, height: textView.frame.height))
        container.widthTracksTextView = true
        layoutManager.textContainerChangedGeometry(container)
        scrollView.tile()
        textView.needsDisplay = true
    }

    /// no-wrap 時のテキストコンテナ幅。折り返しを実質無効化するための「十分大きな有限値」。
    /// ⚠️ greatestFiniteMagnitude は座標計算で破綻する報告があるため使わない（有限の大きな値にする）。
    private static let noWrapContainerWidth: CGFloat = 10_000_000

    /// 折り返しの ON/OFF を、テキストビュー・テキストコンテナ・スクロールビューへ一括で反映する。
    /// wrap 構成と no-wrap 構成は「幅追従・水平リサイズ・水平スクローラ・コンテナ幅」を対で切り替える必要があり、
    /// 一つでも食い違うと「マッチへスクロールしても見えない」等になるので、必ずここに集約する。
    private static func applyLineWrapping(_ wraps: Bool, textView: NSTextView, scrollView: NSScrollView) {
        guard let container = textView.textContainer,
              let layoutManager = textView.layoutManager else { return }
        if wraps {
            // 折り返す（従来）: ビュー幅にコンテナ幅を追従させ、横スクローラは出さない。
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            container.widthTracksTextView = true
            // 幅を内容幅（ルーラー反映）へ戻す。reflowTextWidth が container/ビュー幅を合わせ直し再レイアウトする
            //（この時点で isHorizontallyResizable=false なので reflow の本体が動く）。
            reflowTextWidth(in: scrollView)
        } else {
            // 折り返さない: 幅追従を切ってコンテナ幅を巨大な固定値にし、ビューは内容幅へ自己リサイズ。
            scrollView.hasHorizontalScroller = true
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = []   // 幅も高さも clip 追従させない（自己リサイズに任せる）
            container.widthTracksTextView = false
            container.size = NSSize(width: noWrapContainerWidth, height: container.size.height)
            layoutManager.textContainerChangedGeometry(container)
        }
        // 可視範囲だけ組み直す（Noncontiguous Layout のまま。全文レイアウトは誘発しない）。
        layoutManager.ensureLayout(forBoundingRect: textView.visibleRect, in: container)
        scrollView.tile()
        textView.needsDisplay = true
    }

    /// テーマをテキストビュー全体へ適用する。
    private func apply(_ theme: Theme, to textView: NSTextView, coordinator: Coordinator) {
        let font = theme.nsFont
        textView.font = font
        textView.backgroundColor = theme.backgroundColor.nsColor
        textView.insertionPointColor = theme.cursorColor.nsColor
        // エディタ（スクロールビュー）のアピアランスをテーマの明暗へ固定する。子のテキストビューは
        // これを継承するので、非アクティブ時の選択色・スクロールバーなど AppKit 任せの描画も、OS の
        // 外観ではなくテーマの明暗で解決される（詳細は Theme.preferredAppearance）。背景・文字・
        // ガターはテーマ色で塗るので副作用はなく、真実の置き場所を1箇所に集約できる。
        textView.enclosingScrollView?.appearance = theme.preferredAppearance
        // 選択色を差し替える前に、コピーの点滅（補色化→復元）が進行中なら打ち切る。
        // 放置すると復元タイマーが旧テーマの選択色へ書き戻してしまう。
        coordinator.cancelSelectionFlash()
        // 「システム」はテーマの明暗で解決した固定色（動的カラーを直接入れると、OS の外観切替で
        // ダークモード用の濃い選択色に変わり、白背景テーマの黒い本文が埋もれる）。
        textView.selectedTextAttributes = [
            .backgroundColor: theme.effectiveSelectionColor.nsColor
        ]

        // 行高さを文字サイズ基準の固定値にし、layoutManager デリゲートで全行に強制する。
        let lineHeight = (CGFloat(theme.fontSize) * Self.lineHeightFactor + CGFloat(theme.lineSpacing)).rounded()
        let ascent = font.ascender
        let descent = -font.descender   // descender は負値
        coordinator.lineHeight = lineHeight
        // 行内で文字を上下中央に置くベースライン位置（行フラグメント上端からの距離）。
        coordinator.baselineOffset = ((lineHeight - (ascent + descent)) / 2 + ascent).rounded()

        let style = NSMutableParagraphStyle()
        // タブ停止間隔 = タブ幅の単位 × tabWidth 個。単位は Space（欧文スペース実グリフ幅）／
        // 1/2em／1em から選べる（Xojo版踏襲）。日本語は1em四方なので em 単位だとタブ線が CJK と揃う。
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        let tabUnit = theme.effectiveTabWidthUnit.unitWidth(fontSize: CGFloat(theme.fontSize),
                                                            spaceWidth: spaceWidth)
        style.defaultTabInterval = max(1, tabUnit * CGFloat(theme.tabWidth))
        style.tabStops = []
        textView.defaultParagraphStyle = style

        // リガチャ・カーニングは無効化する。
        // 特にカーニング(kern)は、日本語では palt 適用が前提なのに NSTextView が palt 未適用でも
        // 効かせてしまうため、明示的に 0（無効）にする。
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: theme.textColor.nsColor,
            .paragraphStyle: style,
            .ligature: 0,
            .kern: 0,
        ]

        if let storage = textView.textStorage {
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.font, value: font, range: full)
            storage.addAttribute(.foregroundColor, value: theme.textColor.nsColor, range: full)
            storage.addAttribute(.paragraphStyle, value: style, range: full)
            storage.addAttribute(.ligature, value: 0, range: full)
            storage.addAttribute(.kern, value: 0, range: full)
            storage.endEditing()
        }

        // 行高さ（デリゲートの値）変更を反映させるため、レイアウトを無効化する。
        // Noncontiguous Layout 有効時は全文を即時に組み直すと重い（開いた直後・大きな文書で顕著）ので、
        // 可視範囲だけ確定させ、残りはスクロールに応じて遅延レイアウトさせる。
        if let layoutManager = textView.layoutManager, let container = textView.textContainer {
            let length = textView.textStorage?.length ?? 0
            layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length),
                                           actualCharacterRange: nil)
            layoutManager.ensureLayout(forBoundingRect: textView.visibleRect, in: container)
            textView.needsDisplay = true
        }

        // 現在行ハイライト（本文側の帯）の色。カスタム指定があればそれ、無ければ自動導出。
        // 帯の上下の罫線は、その帯の色から導出する（カスタム色でも追従）。
        (textView as? UkigamiNSTextView)?.currentLineBandColor = theme.effectiveCurrentLineHighlightColor.nsColor
        (textView as? UkigamiNSTextView)?.currentLineRuleColor =
            Self.currentLineRule(over: theme.effectiveCurrentLineHighlightColor, for: theme)

        // 不可視文字（代替グリフ）の色・サイズをテーマから反映。
        if let layoutManager = textView.layoutManager as? UkigamiLayoutManager {
            layoutManager.invisiblesColor = theme.effectiveInvisiblesColor.nsColor
            layoutManager.invisiblesFontSize = CGFloat(theme.fontSize)
        }

        // タブ線の色・間隔をテーマから反映（間隔は本文のタブ停止幅と同じ）。
        if let textView = textView as? UkigamiNSTextView {
            textView.tabGuideColor = theme.effectiveTabGuideColor.nsColor
            textView.tabGuideInterval = style.defaultTabInterval
        }

        // 行番号ガターの色・フォントをテーマから導出して更新する。
        if let ruler = coordinator.ruler {
            ruler.font = Self.gutterFont(for: font)
            ruler.gutterColor = Self.gutterBackground(for: theme)
            ruler.textColor = Self.gutterTextColor(for: theme)
            ruler.currentLineBandColor = Self.currentLineGutterBand(for: theme).nsColor
            ruler.currentLineTextColor = Self.currentLineNumberColor(for: theme)
            ruler.inactiveTextColor = Self.inactiveGutterTextColor(for: theme)
            ruler.inactiveCurrentLineTextColor = Self.inactiveCurrentLineNumberColor(for: theme)
            ruler.currentLineRuleColor = Self.currentLineRule(over: Self.currentLineGutterBand(for: theme),
                                                              for: theme)
            ruler.invalidateThickness()
            ruler.needsDisplay = true
        }
    }

    /// 2 色を sRGB で混ぜる（base に accent を amount だけ寄せた不透明色）。
    private static func blend(_ accent: CodableColor, into base: CodableColor, amount: Double) -> NSColor {
        func mix(_ a: Double, _ b: Double) -> Double { b + (a - b) * amount }
        return NSColor(srgbRed: mix(accent.red, base.red),
                       green: mix(accent.green, base.green),
                       blue: mix(accent.blue, base.blue), alpha: 1)
    }

    /// ガター側の現在行帯（本文側よりわずかに濃い。ガターは自動色のまま）。
    private static func currentLineGutterBand(for theme: Theme) -> CodableColor {
        CodableColor.blend(theme.textColor, into: theme.backgroundColor, amount: 0.15)
    }

    /// 現在行の帯の上下の罫線＝帯の色を本文色へ 10% 寄せた色（ステップ298。本文・ガターとも各自の帯から）。
    /// カスタムの帯色が半透明でも見た目どおりの色から導出するよう、先に本文背景へ合成して不透明にする。
    private static func currentLineRule(over band: CodableColor, for theme: Theme) -> NSColor {
        let opaqueBand = CodableColor.blend(band, into: theme.backgroundColor, amount: band.opacity)
        return blend(theme.textColor, into: opaqueBand, amount: 0.10)
    }

    /// 現在行のガター番号色（通常番号より濃く、本文色寄り）。
    private static func currentLineNumberColor(for theme: Theme) -> NSColor {
        blend(theme.textColor, into: theme.backgroundColor, amount: 0.85)
    }

    /// 非アクティブ時のガター番号色＝通常番号（本文色 55%）を一段淡く 38% に（ステップ302・モックの案B）。
    /// 12pt の番号に secondary 相当より淡い色を使うのは、非アクティブを示す意味のあるグレーアウトとして例外。
    private static func inactiveGutterTextColor(for theme: Theme) -> NSColor {
        blend(theme.textColor, into: theme.backgroundColor, amount: 0.38)
    }

    /// 非アクティブ時の現在行の番号色＝現在行（85%）を一段淡く 55%（＝アクティブ時の通常番号と同じ濃さ）に。
    private static func inactiveCurrentLineNumberColor(for theme: Theme) -> NSColor {
        blend(theme.textColor, into: theme.backgroundColor, amount: 0.55)
    }

    /// ガターの番号フォント（システム等幅 SF Mono に固定・本文よりやや小さめ）。
    /// 本文フォントの種類に依らず、番号は常に同じ等幅書体で表示する。
    private static func gutterFont(for font: NSFont) -> NSFont {
        let size = max(9, (font.pointSize - 1).rounded())
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// ガター背景＝本文背景を明暗どちらかにわずかに寄せた色。
    private static func gutterBackground(for theme: Theme) -> NSColor {
        let bg = theme.backgroundColor
        let luminance = 0.299 * bg.red + 0.587 * bg.green + 0.114 * bg.blue
        // 明るい背景は少し暗く、暗い背景は少し明るく。
        let delta = luminance > 0.5 ? -0.06 : 0.08
        func adjust(_ v: Double) -> Double { min(1, max(0, v + delta)) }
        return NSColor(srgbRed: adjust(bg.red), green: adjust(bg.green),
                       blue: adjust(bg.blue), alpha: bg.opacity)
    }

    /// ガター文字色＝本文色を背景方向へ寄せた薄い版。
    private static func gutterTextColor(for theme: Theme) -> NSColor {
        let fg = theme.textColor, bg = theme.backgroundColor
        let t = 0.45   // 背景へ寄せる割合（大きいほど薄い）。
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return NSColor(srgbRed: mix(fg.red, bg.red), green: mix(fg.green, bg.green),
                       blue: mix(fg.blue, bg.blue), alpha: 1)
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
        let text: Binding<String>
        var appliedTheme: Theme?
        /// 直近に本文へ反映した `textLoadID`（読み直しの検出用）。
        var appliedTextLoadID: UUID?
        /// 直近に適用した不可視文字トグル（変化検出用）。
        var appliedShowsInvisibles = false
        /// 直近に適用したタブ線トグル（変化検出用）。
        var appliedShowsTabGuides = false
        /// 直近に適用した現在行ハイライトトグル（変化検出用）。既定 true。
        var appliedShowsCurrentLineHighlight = true
        /// 直近に適用した行番号トグル（変化検出用）。
        var appliedShowsLineNumbers = true
        /// 直近に適用した Noncontiguous Layout トグル（変化検出用）。既定 false。
        var appliedNonContiguousLayout = false
        /// 直近に適用した折り返しトグル（変化検出用）。既定 true（折り返す）。
        var appliedWrapsLines = true

        /// 固定する行高さ（0 のときはデフォルト動作）。
        var lineHeight: CGFloat = 0
        /// 行フラグメント上端からベースラインまでの距離。
        var baselineOffset: CGFloat = 0

        /// 行番号ガター。
        weak var ruler: LineNumberRulerView?
        /// スクロール追従の通知オブザーバ。
        var boundsObserver: NSObjectProtocol?

        /// エディタが使う UndoManager の供給元（UkigamiTextView.undoManagerProvider 参照）。
        var undoManagerProvider: (() -> UndoManager?)?

        /// 選択範囲の変化を上流へ届けるコールバック（UkigamiTextView.onSelectionChange 参照）。
        var onSelectionChange: ((NSRange) -> Void)?

        // MARK: 「選択でコピー」

        /// 「選択でコピー」が ON か（UkigamiTextView.copyOnSelect の写し）。
        var copyOnSelectEnabled = false
        /// キーボード選択（Shift+矢印など）用のデバウンス。入力が止まってから1回だけコピーする。
        private var pendingAutoCopy: DispatchWorkItem?
        /// 点滅（補色化）からの復元タイマーと、復元先＝通常時の選択属性。
        private var flashRestore: DispatchWorkItem?
        private var normalSelectedTextAttributes: [NSAttributedString.Key: Any]?

        init(text: Binding<String>) { self.text = text }

        /// NSTextView に文書の UndoManager を使わせる（nil なら従来どおり内蔵のもの）。
        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManagerProvider?()
        }

        deinit {
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
            // 行数の増減でガター幅が変わりうるので再計算して再描画する。
            ruler?.invalidateThickness()
            ruler?.needsDisplay = true
        }

        // キャレット移動で現在行ハイライト（本文の帯・ガターの番号強調）を追従させる。
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            textView.needsDisplay = true
            ruler?.needsDisplay = true
            // マウスダウンの押した瞬間（離す前の選択トラッキング中）にも反映されるよう、同期的に
            // 描画を確定させる。needsDisplay だけだと super.mouseDown が戻る（＝離す）まで反映されない。
            textView.displayIfNeeded()
            ruler?.displayIfNeeded()

            // ステータスバーの文字数ポップオーバー用に選択範囲を届ける。IME 変換中（マークドテキストあり）は
            // 本文 binding がまだ未確定文字を含まないため範囲がずれる＝この間は届けない（確定時に再度発火する）。
            if !textView.hasMarkedText() { onSelectionChange?(textView.selectedRange()) }

            scheduleAutoCopy(textView)
        }

        // MARK: 「選択でコピー」の実装

        /// キーボード選択（Shift+矢印・⌘A など）向け: 選択が変わるたびに予約し直し、
        /// 入力が止まって 0.3 秒たったら1回だけコピーする。
        /// マウス選択中（ボタンが押されている間）はここでは予約しない＝確定はマウスアップ
        /// （mouseSelectionDidEnd）が担う。ドラッグ途中の一時停止でコピーが走るのを防ぐ。
        private func scheduleAutoCopy(_ textView: NSTextView) {
            pendingAutoCopy?.cancel()
            guard copyOnSelectEnabled || NSEvent.modifierFlags.contains(.option) else { return }
            guard !textView.hasMarkedText() else { return }   // IME 変換中は触らない
            guard textView.selectedRange().length > 0 else { return }
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            let item = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                self.performAutoCopy(textView)
            }
            pendingAutoCopy = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
        }

        /// マウスでの選択操作が確定した（ボタンを離した）。ここが「選択が落ち着いた時点」＝即コピー。
        func mouseSelectionDidEnd(_ textView: NSTextView) {
            pendingAutoCopy?.cancel()
            performAutoCopy(textView)
        }

        /// 選択が空でなければクリップボードへコピーし、選択ハイライトを一瞬補色にして知らせる。
        /// - Option 反転（respectOptionInversion）: Option を押していたら ON/OFF を一時的に
        ///   逆にする（ON 中→この選択はコピーしない／OFF 中→この選択だけコピーする）。
        /// - 選択が確定するたびに毎回コピー・点滅する。かつては直近と同内容かつ
        ///   クリップボード無変化なら省く「重複スキップ」を挟んでいたが、「他アプリでコピペ作業したあと
        ///   同じ箇所を選び直しても再コピーされない」問題があり撤去した（ユーザー決定 2026-07-05）。
        ///   本メソッドの発火は選択確定ごとに1回（マウスアップ／キーボードの0.3秒デバウンス／ON時の1回）
        ///   なので、スキップが無くても二重コピーは起きない。
        func performAutoCopy(_ textView: NSTextView, respectOptionInversion: Bool = true) {
            let optionHeld = NSEvent.modifierFlags.contains(.option)
            let effective = respectOptionInversion ? (copyOnSelectEnabled != optionHeld)
                                                   : copyOnSelectEnabled
            guard effective else { return }
            guard !textView.hasMarkedText() else { return }
            let ranges = textView.selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
            guard !ranges.isEmpty else { return }

            // コピー本体は NSTextView 標準の copy(_:) に任せる（⌘C と完全に同じ内容になる）。
            textView.copy(nil)
            flashSelection(textView, ranges: ranges)
        }

        // MARK: 点滅（コピーされたことの視覚フィードバック）

        /// 点滅を長め（`longFlashDuration`）にする選択の長さ＝**見た目の文字数**の上限。
        /// 短い選択は補色になる面積が小さく、0.12 秒では見逃しやすいため（ユーザー要望 2026-09-11）。
        private static let shortSelectionCharacterLimit = 10
        /// 通常（11文字以上）の点滅時間。Xojo 版から続く既定値。
        private static let flashDuration = 0.12
        /// 10文字以下のときの点滅時間。
        private static let longFlashDuration = 0.22
        /// 書記素クラスタを実際に数える上限（UTF-16 長）。これを超える選択は数えずに「長い」とみなす
        /// ＝**書記素数は必ず UTF-16 長以下**なので判定は正しいまま、巨大な選択で文字列を
        /// 切り出すコストだけを避けられる。
        private static let graphemeCountingUTF16Limit = 512

        /// 選択が「見た目で10文字以下」か。絵文字・結合文字列・異体字セレクタ付きの字は1文字と数え、
        /// 複数選択（⌘クリックでの複数範囲）は合計する。
        private func isShortSelection(_ textView: NSTextView, ranges: [NSRange]) -> Bool {
            let utf16Total = ranges.reduce(0) { $0 + $1.length }
            // UTF-16 長が上限以下なら、書記素数は必ずそれ以下＝数えるまでもなく「短い」。
            if utf16Total <= Self.shortSelectionCharacterLimit { return true }
            guard utf16Total <= Self.graphemeCountingUTF16Limit else { return false }
            let text = textView.string as NSString
            var count = 0
            for range in ranges {
                guard NSMaxRange(range) <= text.length else { return false }   // 念のための範囲外防御
                count += text.substring(with: range).count                     // Character＝書記素クラスタ
                if count > Self.shortSelectionCharacterLimit { return false }
            }
            return true
        }

        /// 選択ハイライトを一瞬（10文字以下なら 0.22 秒・11文字以上は 0.12 秒）補色にして戻す
        /// ＝「コピーされた」の視覚フィードバック（Xojo版の点滅の再現。視線移動なしで分かる）。
        private func flashSelection(_ textView: NSTextView, ranges: [NSRange]) {
            // 連続コピーで点滅が重なった場合、復元前の再捕獲で補色を「通常色」と誤記憶しないよう、
            // 通常時の属性は未保存のときだけ捕獲する。
            if normalSelectedTextAttributes == nil {
                normalSelectedTextAttributes = textView.selectedTextAttributes
            }
            flashRestore?.cancel()

            let base = (normalSelectedTextAttributes?[.backgroundColor] as? NSColor)
                ?? NSColor.selectedTextBackgroundColor
            let srgb = base.usingColorSpace(.sRGB) ?? base
            // 補色の計算は Xojo 版 ColorToComplementary と同一: RGB の最大値と最小値の和から
            // 各成分を引く（色相環の補色。単純な 1−c の反転と違い、明度の関係が保たれる）。
            // ※ 無彩色（R=G=B）は同じ色が返る＝点滅しない、という性質も Xojo 版と同じ。
            let (r, g, b) = (srgb.redComponent, srgb.greenComponent, srgb.blueComponent)
            let v = min(r, g, b) + max(r, g, b)
            let complement = NSColor(srgbRed: v - r, green: v - g, blue: v - b,
                                     alpha: srgb.alphaComponent)
            var attrs = normalSelectedTextAttributes ?? textView.selectedTextAttributes
            attrs[.backgroundColor] = complement
            textView.selectedTextAttributes = attrs
            textView.needsDisplay = true
            textView.displayIfNeeded()   // マウスアップ直後でも確実に一瞬見えるよう同期描画

            let restore = DispatchWorkItem { [weak self, weak textView] in
                guard let self else { return }
                if let textView, let normal = self.normalSelectedTextAttributes {
                    textView.selectedTextAttributes = normal
                    textView.needsDisplay = true
                }
                self.normalSelectedTextAttributes = nil
                self.flashRestore = nil
            }
            flashRestore = restore
            let duration = isShortSelection(textView, ranges: ranges) ? Self.longFlashDuration
                                                                     : Self.flashDuration
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: restore)
        }

        /// 点滅の進行中なら即座に通常の選択色へ戻して打ち切る（テーマ適用の直前に呼ばれる）。
        func cancelSelectionFlash() {
            flashRestore?.cancel()
            flashRestore = nil
            normalSelectedTextAttributes = nil
        }

        // 各行の高さを固定値に強制する（フォント非依存の行送り）。
        func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
            lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
            baselineOffset: UnsafeMutablePointer<CGFloat>,
            in textContainer: NSTextContainer,
            forGlyphRange glyphRange: NSRange
        ) -> Bool {
            guard lineHeight > 0 else { return false }
            lineFragmentRect.pointee.size.height = lineHeight
            lineFragmentUsedRect.pointee.size.height = lineHeight
            baselineOffset.pointee = self.baselineOffset
            return true
        }
    }
}
