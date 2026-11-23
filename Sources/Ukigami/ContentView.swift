//
//  ContentView.swift
//  Ukigami
//
//  Created by monokano on 2026/06/28.
//
//  文書ウィンドウの中身（エディタ＋ステータスバー）。NSDocument ベース移行（案A・2026-07-02）に伴い、
//  Binding<UkigamiDocument>（DocumentGroup）から @ObservedObject UkigamiNSDocument へ変更した。
//  テキストや設定の実体は document.model（値型）にあり、変更は @Published 経由でライブ反映される。
//

import SwiftUI
import Combine

struct ContentView: View {
    @ObservedObject var document: UkigamiNSDocument
    @AppStorage(ThemeLibrary.storageKey) private var libraryJSON = ThemeLibrary.seeded.jsonString

    /// ステータスバーの改行コード内訳ポップオーバーの表示状態。
    @State private var showsLineEndingPopover = false
    /// ステータスバーのエンコーディング詳細ポップオーバーの表示状態。
    @State private var showsEncodingPopover = false

    /// エディタの現在の選択範囲を保持する軽量モデル。文字数ポップオーバーの「選択範囲」セクションが使う。
    /// ⚠️ @State で持つ（@StateObject ではない）＝ ContentView はこのオブジェクトの変更を購読しない。
    ///   これによりキャレット移動（選択変更）のたびに ContentView 本体＝エディタの updateNSView
    ///   （本文全体の文字列比較を含む）が再評価される回帰を防ぐ。選択を実際に購読するのは、ポップオーバーを
    ///   開いている間だけ生きる CountPopoverContent（@ObservedObject）に限定する。
    @State private var selectionModel = SelectionCountModel()

    /// 選択中テーマ（テーマライブラリから導出）。
    private var theme: Theme { (ThemeLibrary(jsonString: libraryJSON) ?? .seeded).selected }

    /// ズーム（document.fontZoom＝このウィンドウだけの pt 加算・非永続）を反映した実効テーマ。
    /// 描画系は全てこれを使うので、フォント・行高・タブ幅・不可視文字・行番号ガターまで一緒に拡縮される。
    /// 拡大縮小の操作は「表示」メニュー（MainMenu の MenuActions）とステータスバーから行う。
    private var effectiveTheme: Theme {
        var t = theme
        t.fontSize = min(max(t.fontSize + document.fontZoom, 6), 96)
        return t
    }

    // ステータスバーの改行コード表示を設定変更に追従させるために監視する。
    @AppStorage(UkigamiSettings.Key.saveLineEnding)     private var saveLineEndingRaw = LineEnding.lf.rawValue
    @AppStorage(UkigamiSettings.Key.cp932ForceCRLF)     private var cp932ForceCRLF = true
    @AppStorage(UkigamiSettings.Key.macJapaneseForceCR) private var macJapaneseForceCR = true
    // 保存エンコーディング（resolvedSaveEncoding はこの設定を UserDefaults から直接読む）の表示を追従させる。
    @AppStorage(UkigamiSettings.Key.saveNonUnicodeAsUTF8) private var saveNonUnicodeAsUTF8 = true

    // 不可視文字・タブ線の表示トグル（表示メニュー・環境設定から切り替え）を監視する。
    @AppStorage(UkigamiSettings.Key.showsInvisibles)    private var showsInvisibles = false
    @AppStorage(UkigamiSettings.Key.showsTabGuides)     private var showsTabGuides = false
    @AppStorage(UkigamiSettings.Key.showsLineNumbers)   private var showsLineNumbers = true
    /// 現在行ハイライト（本文の背景帯。表示メニュー・既定 ON）。
    @AppStorage(UkigamiSettings.Key.showsCurrentLineHighlight) private var showsCurrentLineHighlight = true
    /// 本文の折り返し（表示メニュー・既定 ON）。OFF で折り返さず横スクロールになる。
    @AppStorage(UkigamiSettings.Key.wrapsLines)         private var wrapsLines = true
    /// Noncontiguous Layout（大きなファイル向けの遅延レイアウト。表示メニューで ⌥ 表示・既定 ON）。
    @AppStorage(UkigamiSettings.Key.allowsNonContiguousLayout) private var allowsNonContiguousLayout = true

    /// エディタ（NSTextView）とモデルを結ぶ Binding。
    private var textBinding: Binding<String> {
        Binding(
            get: { document.model.text },
            set: { document.model.text = $0 }
        )
    }

    /// このドキュメントを保存したときに実際に使われる改行コード。
    /// エンコーディングは「自動」解決後のもの（レガシー→UTF-8）を使う＝CP932→CRLF などの
    /// レガシー連動規則は、レガシーを意図的に作るとき（保存パネルで選んだとき）だけ働く。
    private var effectiveLineEnding: LineEnding { resolvedSaveLineEnding.ending }

    /// 保存時の改行コードと、そう決まった理由（どの設定が効いたか）。
    private var resolvedSaveLineEnding: (ending: LineEnding, reason: UkigamiSettings.LineEndingReason) {
        UkigamiSettings.resolveLineEndingWithReason(
            encoding: document.model.resolvedSaveEncoding,
            base: LineEnding(rawValue: saveLineEndingRaw) ?? .lf,
            cp932ForceCRLF: cp932ForceCRLF,
            macJapaneseForceCR: macJapaneseForceCR
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            UkigamiTextView(text: textBinding, theme: effectiveTheme,
                            textLoadID: document.model.loadID,
                            showsInvisibles: showsInvisibles, showsTabGuides: showsTabGuides,
                            showsLineNumbers: showsLineNumbers,
                            showsCurrentLineHighlight: showsCurrentLineHighlight,
                            wrapsLines: wrapsLines,
                            allowsNonContiguousLayout: allowsNonContiguousLayout,
                            copyOnSelect: document.copyOnSelect,
                            isFloating: document.isFloating,
                            // Undo を文書の UndoManager へ接続する。これで dirty 状態（閉じるボタンの
                            // ドット・「保存しますか？」判定）がタイピングと Undo に正確に追従する。
                            undoManagerProvider: { [weak document] in document?.undoManager },
                            // 選択範囲を軽量モデルへ書き込む（ContentView は購読しないので再描画は起きない）。
                            onSelectionChange: { selectionModel.range = $0 })

            Divider()
            statusBar
        }
        // 初回オープンのエンコーディング系アラートは UkigamiNSDocument.showWindows が
        // ウィンドウ表示より前に処理する（窓が先に出る違和感を避ける。判定不能・曖昧シフトJISとも）。
        // ここで拾うのは Revert（最後に保存した状態に戻す）で read が走ってフラグが立ち直る場合だけ
        // ＝そのときは窓が既に在るのでウィンドウ上に出す。async は SwiftUI 更新中の runModal 再入回避。
        .onChange(of: document.model.needsEncodingSelection) { _ in
            DispatchQueue.main.async {
                if document.model.needsEncodingSelection,
                   !document.promptEncodingSelection() { document.close() }
            }
        }
        .onChange(of: document.model.needsShiftJISDisambiguation) { _ in
            DispatchQueue.main.async {
                if document.model.needsShiftJISDisambiguation,
                   !document.promptShiftJISDisambiguation() { document.close() }
            }
        }
        // 文書ウィンドウのサイズ・位置を記憶／復元する（(B)起動時の復元・(C)⌘Nのサイズ継承・
        // ファイルを開くときの空ウィンドウ再利用）。
        .background(WindowFrameManager(isFileBacked: document.model.originalData != nil))
    }

    // MARK: - ステータスバー

    // 見た目の約束（ステップ303・案C＝ユーザー確定 2026-09-29）:
    // - 文字はすべて .caption（10pt）。値（文字数・pt・エンコーディング・改行）＝primary、
    //   区切り「/」＝secondary（小さい文字に tertiary は禁止）。
    //   変換を予告している項目（「旧 → 新」）は項目ごとアクセント色（ステップ316。以前は → だけ secondary）。
    // - 押せる項目は StatusBarButtonStyle で共通の hover/押下の角丸地。
    // - ⚠️ Menu に .borderlessButton は使わない＝NSPopUpButton になり .font も色も無視して 13pt・黒で描かれ、
    //   バーの高さまで 21→24pt に変わる（QUIRKS 参照）。.button＋StatusBarButtonStyle で作る。
    // 表示の約束（ステップ304・案A＋B＋C＝ユーザー確定 2026-09-29）:
    // - A: 説明ラベル（旧「ファイル内の状態:」「ファイルに保存予定:」）は出さない。未保存の変更があり
    //   次の保存で値が変わるときだけ「旧 → 新」で予告する（showsConversion）。
    // - B: 確度の注記（旧「（推定）」等）は出さない。当初は ⌄＝開き直せる（＝判定に疑いが残る）の合図に
    //   していたが、ステップ308 で ⌄ 自体を廃止（全項目が押せて hover の地が出る＝⌄ は押せる印として不要）。
    //   根拠はエンコーディングのポップオーバーで言う（ツールチップは分かりにくい＝ユーザー要望）。
    // - C: 文字サイズ（pt）はズーム中だけ出す（テーマどおりのときは言うことがない）。
    private var statusBar: some View {
        HStack(spacing: 4) {
            CountStatusItem(document: document, selectionModel: selectionModel)

            if isZoomed {
                fontSizeMenu
            }

            Spacer()

            if document.model.detectionFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help("Could not determine the encoding")
            }

            // 「UTF-8 / LF」、変換を予告するときは「CP932 (Windows) → UTF-8 / CRLF → LF」。
            // 項目間の余白は各項目の hover 用パディング（左右4pt）が担う。
            HStack(spacing: 0) {
                encodingButton
                Text(verbatim: "/")
                    .foregroundStyle(.secondary)
                lineEndingButton
            }
            // 幅が足りないときは左側（文字数など）から切り詰め、
            // エンコーディング／改行の状態表示を最後まで残す。
            .layoutPriority(1)
        }
        .font(.caption)
        // 幅が足りないとき各 Text が折り返して複数行になり、フッターの高さが崩れる。
        // 1行固定＋末尾切り詰めで、狭くしても高さを変えない。
        .lineLimit(1)
        // 項目の hover 用パディング（左右4・上下1）込みで、文字の位置が従来（左右10・上下4）と同じになる値。
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
    }

    /// 「ファイル内の状態／ファイルに保存予定」のどちらを表示しているか。
    /// クリーン（未保存の変更なし）かつ保存先がある＝ディスク上のファイルの事実を表示。
    /// それ以外（dirty・無題の新規）＝次に保存したときの状態を表示。
    /// isDirty は isDocumentEdited のミラー（@Published）なので、閉じるボタンの未保存ドットと連動する。
    /// **本文が空の間は常に「保存予定」**（ユーザー決定 2026-07-03）: 0バイトのファイルには
    /// エンコーディングの事実が存在しない（空のバイト列はどのエンコーディングとしても等しく妥当）ので、
    /// 言える意味のあることは「次に書いたらこうなる」という予定だけ。改行の「—」と同じ「事実なし」の扱い。
    private var showsFileState: Bool {
        hasFileFacts && !document.isDirty
    }

    /// ディスク上のファイルの事実（エンコーディング・改行）を言えるか＝保存先があり本文が空でない。
    /// 名前のない新規書類と空の本文には事実がないので、次の保存で使う値だけを出す。
    private var hasFileFacts: Bool {
        document.fileURL != nil && !document.model.text.isEmpty
    }

    /// 未保存の変更があり、ファイルの事実と次の保存の値を並べて比べられる状態か。
    /// この状態で値が違うときだけ、ステータスバーに「旧 → 新」を出す（ステップ304・案A）。
    private var showsConversion: Bool {
        hasFileFacts && document.isDirty
    }

    /// エンコーディング・改行の項目のラベル。「値」、変換を予告するときは「旧 → 新」。
    /// 変換を予告している項目は、旧・→・新をまとめてアクセント色にする（ステップ316・案A＝ユーザー選択 2026-10-01。
    /// ズーム中の pt と同じ色＝「この窓はいま、ふつうと違う状態」。保存すれば → が消えて元の色に戻る）。
    /// 以前（ステップ303〜315）は → だけ secondary・値は primary で、10pt の淡い → は見落としやすかった。
    private func statusValueLabel(from: String, to: String?) -> some View {
        HStack(spacing: 3) {
            Text(verbatim: from)
            if let to {
                Text(verbatim: "→")
                Text(verbatim: to)
            }
        }
        .foregroundStyle(to != nil ? Color.accentColor : Color.primary)
    }

    /// 次の保存で書かれる改行コードの表示名。設定とエンコーディングで決まる改行コード。
    /// 「置換しない」のときだけバッファの現在の内訳がそのまま保存されるので、その内訳から求める。
    /// 本文に改行が1つもなければ、どの設定でも改行のないファイルになる＝「—」（ステップ315。
    /// 以前は設定の改行コードを返し、新規書類などで「現在のドキュメント：改行なし／保存予定：LF」と食い違っていた）。
    private var saveLineEndingText: String {
        let ending = effectiveLineEnding
        return ending == .keep || !bufferHasLineBreaks
            ? LineEndingCounts(of: document.model.text).displayName
            : ending.displayName
    }

    /// 本文に改行（LF・CR）が1つでもあるか。最初の改行で打ち切るので、ふつうの文書ではほぼ即答。
    private var bufferHasLineBreaks: Bool {
        document.model.text.utf8.contains { $0 == 0x0A || $0 == 0x0D }
    }

    /// 改行コード表示の値。(from, to) で、to が nil でなければ「from → to」と予告する。
    /// - ファイル状態: 開いた時／保存した時に記録したディスク上の内訳（混在なら「混在」、改行なしは「—」）。
    /// - 変換の予告: ディスク上の内訳と保存の値が違うとき。元のファイルに改行がない（「—」）ときは
    ///   変換ではないので予告しない（「— → LF」とは出さない）。
    ///   逆に、改行のあるファイルから改行をすべて消したときは「CRLF → —」と予告する
    ///   （保存するとファイルから改行が消えることを知らせる＝ユーザー確定 2026-10-01・ステップ315）。
    /// - それ以外（新規・空・変換なし）: 保存の値だけ。
    private var lineEndingValues: (from: String, to: String?) {
        let save = saveLineEndingText
        guard let counts = document.model.fileLineEndingCounts else { return (save, nil) }
        if showsFileState { return (counts.displayName, nil) }
        if showsConversion, counts.total > 0, counts.displayName != save {
            return (counts.displayName, save)
        }
        return (save, nil)
    }

    /// 改行コード表示。クリックで内訳のポップオーバーを出す
    /// （ツールチップは表示までの遅延があり「さっと確認」に不向き、というユーザー要望 2026-07-03）。
    private var lineEndingButton: some View {
        Button {
            showsLineEndingPopover.toggle()
        } label: {
            let values = lineEndingValues
            statusValueLabel(from: values.from, to: values.to)
        }
        .buttonStyle(StatusBarButtonStyle())
        .help("Show line ending details")
        .popover(isPresented: $showsLineEndingPopover, arrowEdge: .top) {
            lineEndingPopoverContent
        }
    }

    /// 改行のポップオーバー（ステップ306＝エンコーディングのポップオーバー（ステップ305）と同じ構成に揃えた。
    /// ステップ313 で中段「現在のドキュメント」を足して3段になった＝エンコーディングには本文側の値がないので改行だけ）。
    /// 上段＝現在のファイル（値＋件数を1行。混在のときだけ内訳表）、中段＝現在のドキュメント（本文バッファの内訳・同じ形）、
    /// 下段＝保存予定（値・理由）。段の間は区切り線。
    /// - 中段は常に出す（ファイルと同じ値でも・新規や空でも。「置換しない」で下段と重なっても出す＝ユーザー確定 2026-09-29）。
    ///   ファイルと食い違うのは「開くときに LF へ置換」や、別の改行のテキストを貼って混在させたとき。
    /// - 変換なし: 上段＋中段。変換あり（ステータスバーに「→」）: 上段＋中段＋下段。
    /// - 新規・空・元のファイルに改行がなく編集で足した: 中段＋下段（ステータスバーが保存の値を出している）。
    /// - 本文に改行がなければ下段は「改行なし」（設定の改行コードは出さない。ステップ315）。
    private var lineEndingPopoverContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            let fileCounts = lineEndingPopoverFileCounts
            if let counts = fileCounts {
                Text("Line endings in current file")
                    .fontWeight(.medium)
                lineEndingCountsLine(counts)
                Divider()
                    .padding(.vertical, 4)
            }
            Text("Line endings in current document")
                .fontWeight(.medium)
            lineEndingCountsLine(LineEndingCounts(of: document.model.text))
            if let to = lineEndingValues.to {
                Divider()
                    .padding(.vertical, 4)
                saveLineEndingSection(to, showsReason: true)
            } else if fileCounts == nil {
                Divider()
                    .padding(.vertical, 4)
                saveLineEndingSection(saveLineEndingText, showsReason: false)
            }
        }
        // .caption（10pt）は小さすぎる＝+1pt の明示サイズへ（ユーザー要望 2026-07-22。
        // 文字数・エンコーディングのポップオーバーと共通）。
        .font(.system(size: 11))
        .padding(14)
        .fixedSize()
    }

    /// 上段（現在のファイル）に出すディスク上の内訳。nil＝上段を出さない。
    /// ファイルの事実があり、クリーンか、元のファイルに改行がある（＝ステータスバーがファイルの値か「→」を出している）とき。
    private var lineEndingPopoverFileCounts: LineEndingCounts? {
        guard hasFileFacts, let counts = document.model.fileLineEndingCounts else { return nil }
        return (showsFileState || counts.total > 0) ? counts : nil
    }

    /// 上段・中段の値の行。改行が1つもなければ「改行なし」、あれば lineEndingValueLine。
    @ViewBuilder
    private func lineEndingCountsLine(_ counts: LineEndingCounts) -> some View {
        if counts.total == 0 {
            Text("No line breaks")
        } else {
            lineEndingValueLine(counts)
        }
    }

    /// 「CRLF　1,234」（件数は数字だけ＝ユーザー指定 2026-09-29）。混在のときは「混在」＋内訳表。
    @ViewBuilder
    private func lineEndingValueLine(_ counts: LineEndingCounts) -> some View {
        if isMixed(counts) {
            Text(verbatim: counts.displayName)
            lineEndingBreakdownTable(counts)
        } else {
            HStack(spacing: 8) {
                Text(verbatim: counts.displayName)
                Text(counts.total.formatted())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 下段「保存予定のファイルの改行」＋値＋（任意で）理由。
    /// 「置換しない」で本文の改行が混在しているときは、保存される内訳も表で添える。
    /// 本文に改行がないときは「改行なし」とだけ出す（効く設定がないので理由も出さない。ステップ315）。
    @ViewBuilder
    private func saveLineEndingSection(_ value: String, showsReason: Bool) -> some View {
        let (ending, reason) = resolvedSaveLineEnding
        Text("Line endings to be saved")
            .fontWeight(.medium)
        if !bufferHasLineBreaks {
            Text("No line breaks")
        } else {
            Text(verbatim: value)
            if ending == .keep {
                let buffer = LineEndingCounts(of: document.model.text)
                if isMixed(buffer) { lineEndingBreakdownTable(buffer) }
            }
            if showsReason {
                Text(reasonCaption(for: reason, ending: ending))
                    .foregroundStyle(.secondary)   // 小さい文字に tertiary は禁止（ユーザー確定 2026-07-22）
            }
        }
    }

    /// 2種類以上の改行が使われているか（displayName の「混在」と同じ条件）。
    private func isMixed(_ counts: LineEndingCounts) -> Bool {
        [counts.lf, counts.crlf, counts.cr].filter { $0 > 0 }.count > 1
    }

    /// 「なぜこの改行コードになるのか」を、効いた設定の名前で答える（「理由：「設定名」値／オン」の形。
    /// エンコーディングの理由と同じ書き方＝ユーザー確定 2026-09-29）。
    /// 設定画面の文言をそのまま引用する（用語がぶれると、どこを触ればよいか分からなくなる）。
    /// 「設定によります」のような曖昧な言い方は禁止＝変わりうるのか、そう設定されているのかが
    /// 読み取れない（ユーザー指摘 2026-08-07）。
    private func reasonCaption(for reason: UkigamiSettings.LineEndingReason,
                               ending: LineEnding) -> LocalizedStringKey {
        switch reason {
        case .base:        return "Reason: “Convert all line endings” is \(ending.displayName)"
        case .cp932:       return "Reason: “Use CRLF for CP932” is on"
        case .macJapanese: return "Reason: “Use CR for MacJapanese” is on"
        }
    }

    /// LF/CRLF/CR の内訳表（右揃え等幅の件数・少し字下げ）。混在のときだけ出す。
    private func lineEndingBreakdownTable(_ counts: LineEndingCounts) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 2) {
            lineEndingBreakdownRow("LF", counts.lf)
            lineEndingBreakdownRow("CRLF", counts.crlf)
            lineEndingBreakdownRow("CR", counts.cr)
        }
        .padding(.leading, 8)
    }

    /// 改行コード1種の内訳行（名前＋件数）。件数 0 の種類は淡色にして、使われている種類を目立たせる。
    /// 改行コード名（LF/CRLF/CR）は固有名なので非ローカライズ（LineEndingCounts.breakdown と同じ扱い）。
    @ViewBuilder
    private func lineEndingBreakdownRow(_ name: String, _ value: Int) -> some View {
        let present = value > 0
        // 0 件の種類は淡色にして使用中の種類を際立たせる（名前は常に secondary＝tertiary は
        // 薄すぎるのでやめた。使用中/0 件の差は数値 primary/secondary で示す。ユーザー要望 2026-07-22）。
        let nameStyle: HierarchicalShapeStyle = .secondary
        let valueStyle: HierarchicalShapeStyle = present ? .primary : .secondary
        GridRow {
            Text(verbatim: name)
                .foregroundStyle(nameStyle)
                .gridColumnAlignment(.leading)
            Text(value.formatted())
                .monospacedDigit()
                .foregroundStyle(valueStyle)
        }
    }

    /// 「開き直す」メニューを出せるか。判定ミスの救済専用なので、
    /// 元バイト列があり、かつエンコーディングに疑いが残る（推定/指定）場合だけ有効（ユーザー決定 2026-07-03）。
    /// BOM で確定・浮紙が保存済みなら判定の余地がなく、保存後は originalData が古いバイト列のままなので
    /// 開き直し自体が不整合の元にもなる。
    private var canReopenWithEncoding: Bool {
        // 空（0バイト）のファイルには再解釈する対象がないので無効（ユーザー指摘 2026-07-03）。
        guard let data = document.model.originalData, !data.isEmpty else { return false }
        switch document.model.encodingProvenance {
        case .detected, .xattr, .userSelected: return true   // 拡張属性は古くなりうる＝疑いが残る
        case .bom, .savedByApp:                return false
        }
    }

    /// エンコーディング表示の値。(from, to) で、to が nil でなければ「from → to」と予告する。
    /// - ファイルの事実がある: ディスク上のファイルのエンコーディング。未保存の変更があり、保存の値
    ///   （「自動」解決後＝レガシー→UTF-8）と違うときだけ to に保存の値を入れる
    ///   ＝CP932のファイルを編集すると「CP932 (Windows) → UTF-8」になり、変換が保存前に予告される。
    /// - 新規・空: 次の保存で使う値だけ。
    private var encodingValues: (from: TextEncoding, to: TextEncoding?) {
        let file = document.model.encoding
        let save = document.model.resolvedSaveEncoding
        guard hasFileFacts else { return (save, nil) }
        if showsConversion, save != file { return (file, save) }
        return (file, nil)
    }

    /// ステータスバーのエンコーディング表示。クリックで詳細（根拠・変換の理由・開き直し）のポップオーバー。
    /// ⌄ は付けない（ステップ308 で廃止。判定に疑いが残るかどうかはポップオーバーの根拠で言う）。
    /// 「変換」は廃止し、変換の唯一の経路は別名保存パネル（UkigamiNSDocument.prepareSavePanel）。
    private var encodingButton: some View {
        Button {
            showsEncodingPopover.toggle()
        } label: {
            let values = encodingValues
            statusValueLabel(from: values.from.displayName, to: values.to?.displayName)
        }
        .buttonStyle(StatusBarButtonStyle())
        .help("Show encoding details")
        .popover(isPresented: $showsEncodingPopover, arrowEdge: .top) {
            encodingPopoverContent
        }
    }

    /// エンコーディングのポップオーバー（ステップ305・ユーザー案 2026-09-29）。
    /// 上段＝現在のファイル（値＋根拠を1行・開き直し）、区切り、下段＝保存予定（値・理由）。
    /// - 変換なし: 上段だけ。変換あり（ステータスバーに「→」）: 上段＋下段。新規・空: 下段だけ。
    /// ⚠️ 改行のポップオーバーは「保存予定が上」の旧構成のまま＝後で揃える（HANDOFF 残課題）。
    private var encodingPopoverContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            let values = encodingValues
            if hasFileFacts {
                Text("Encoding in current file")
                    .fontWeight(.medium)
                HStack(spacing: 8) {
                    Text(verbatim: values.from.displayName)
                    if let provenance = encodingProvenanceLabel {
                        Text(provenance)
                            .foregroundStyle(.secondary)
                    }
                }
                reopenMenu
            }
            if let to = values.to {
                Divider()
                    .padding(.vertical, 4)
                saveEncodingSection(to, showsReason: true)
            } else if !hasFileFacts {
                // 空になった既存ファイルでは、保存の値がファイルのエンコーディングと違えば理由を添える。
                saveEncodingSection(values.from, showsReason: values.from != document.model.encoding)
            }
        }
        // 改行・文字数のポップオーバーと共通の 11pt。
        .font(.system(size: 11))
        .padding(14)
        .fixedSize()
    }

    /// 下段「保存予定のファイルのエンコーディング」＋値＋（任意で）理由。
    @ViewBuilder
    private func saveEncodingSection(_ encoding: TextEncoding, showsReason: Bool) -> some View {
        Text("Encoding to be saved")
            .fontWeight(.medium)
        Text(verbatim: encoding.displayName)
        if showsReason {
            Text(encodingConversionReason)
                .foregroundStyle(.secondary)   // 小さい文字に tertiary は禁止（ユーザー確定 2026-07-22）
        }
    }

    /// なぜ保存でエンコーディングが変わるのか。resolvedSaveEncoding の規則: 設定 ON なら非Unicodeは
    /// すべて UTF-8。OFF でも保存パネルに並ばないエンコーディング（EUC-JP・JIS）は UTF-8。
    private var encodingConversionReason: LocalizedStringKey {
        if document.model.encoding == .utf16LE || document.model.encoding == .utf16BE {
            return "Reason: Ukigami saves UTF-16 only with a BOM"
        }
        return saveNonUnicodeAsUTF8
            ? "Reason: “Save non-Unicode as UTF-8” is on"
            : "Reason: Ukigami does not support \(document.model.encoding.displayName)"
    }

    /// ファイルのエンコーディングがどう決まったか（値の横に淡く添える短い語）。
    /// 浮紙が保存したものは言うことがない（確実）ので出さない（ユーザー判断 2026-09-29）。
    private var encodingProvenanceLabel: LocalizedStringKey? {
        switch document.model.encodingProvenance {
        case .detected:     return "Auto-detected"
        case .xattr:        return "Extended attribute"
        case .userSelected: return "User-determined"
        case .bom:          return "Determined by BOM"
        case .savedByApp:   return nil
        }
    }

    /// ポップオーバー内の「このエンコーディングで開き直す」メニュー（開き直せるときだけ）。
    /// 本文の 11pt に揃えるため .small（通常サイズは 13pt で浮く）。選んだらポップオーバーを閉じてから
    /// 開き直す（確認アラートがポップオーバーの上に出ないように）。
    @ViewBuilder
    private var reopenMenu: some View {
        if canReopenWithEncoding {
            Menu("Reopen with encoding") {
                ForEach(Array(TextEncoding.reopenGroups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Divider() }
                    ForEach(group) { enc in
                        Button(enc.displayName) {
                            showsEncodingPopover = false
                            DispatchQueue.main.async { reopen(with: enc) }
                        }
                    }
                }
            }
            .controlSize(.small)
            .fixedSize()
            .padding(.top, 2)
        }
    }

    /// 「この文字コードで開き直す」。
    /// - デコードできないエンコーディングは実行しない（ステータスバーの表示＝ファイルの事実、を守る）。
    /// - 未保存の変更か Undo/Redo 履歴が残っているときだけ、破棄の確認を出す
    ///   （開いた直後の文字化け修正＝一番多い正当な使い方では何も出さない）。
    private func reopen(with enc: TextEncoding) {
        guard let data = document.model.originalData else { return }
        guard enc.decode(data) != nil else {
            _ = UkigamiAlert.run(
                title: String(localized: "Cannot reopen with this encoding"),
                message: String(localized: "The file could not be interpreted as \(enc.displayName)."),
                buttons: [String(localized: "OK")]
            )
            return
        }
        let hasSomethingToLose = document.isDocumentEdited
            || (document.undoManager?.canUndo ?? false)
            || (document.undoManager?.canRedo ?? false)
        if hasSomethingToLose {
            let choice = UkigamiAlert.run(
                title: String(localized: "Reopen with \(enc.displayName)?"),
                message: String(localized: "Unsaved changes and undo history will be discarded."),
                buttons: [
                    String(localized: "Reopen"),
                    String(localized: "Cancel"),
                ]
            )
            guard choice == 0 else { return }
        }
        document.reinterpret(as: enc)
    }

    /// 実効サイズがテーマの基準サイズと違う（＝このウィンドウだけ拡大縮小している）か。
    private var isZoomed: Bool { effectiveTheme.fontSize != theme.fontSize }

    /// ステータスバーの文字サイズ表示。ズーム中だけ現れ（ステップ304・案C）、実効サイズ（pt）をアクセント色で出す
    /// （＝「文字サイズを変えている」と認識させる）。テーマとの関係はメニュー内だけに置く：基準サイズの
    /// 明示と「テーマのサイズに戻す」。拡大縮小操作・⌘0 自体は「表示」メニュー（MainMenu）が正本。
    private var fontSizeMenu: some View {
        Menu {
            Section("Theme base size: \(Int(theme.fontSize.rounded())) pt") {
                Button("Reset to theme size") { document.fontZoom = 0 }
                    .disabled(document.fontZoom == 0)
            }
        } label: {
            Text("\(Int(effectiveTheme.fontSize.rounded())) pt")
                .foregroundStyle(isZoomed ? Color.accentColor : Color.primary)
        }
        // ⚠️ borderlessButton はラベル色をシステムが上書きし、accentColor が乗らない。
        //   .button メニューにすると、ボタンスタイル（StatusBarButtonStyle）経由で label の
        //   foregroundStyle がそのまま効く。
        .menuStyle(.button)
        .buttonStyle(StatusBarButtonStyle())
        .fixedSize()
    }
}

// MARK: - ステータスバーの共通部品

/// ステータスバーの押せる項目（文字数・文字サイズ・エンコーディング・改行）共通のボタンスタイル。
/// パネルの MenuButton／HoverIconButton と同じ演出＝角丸3・labelColor 9%（hover）／18%（押下）。
/// Menu も .menuStyle(.button) にするとこのスタイルでラベルが描かれる。
struct StatusBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StatusBarButtonBody(configuration: configuration)
    }
}

private struct StatusBarButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.18 : (isHovered ? 0.09 : 0)))
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

// MARK: - 文字数・行数カウントのポップオーバー

/// エディタの選択範囲を保持するだけの軽量モデル。ContentView は @State で（＝購読せずに）持ち、
/// 実際に購読するのはポップオーバーを開いている間だけ生きる CountPopoverContent に限定する。
/// これでキャレット移動のたびにエディタまで再描画される回帰を避ける（ContentView 側のコメント参照）。
final class SelectionCountModel: ObservableObject {
    @Published var range = NSRange(location: 0, length: 0)
}

/// ステータスバー左端のラベル。クリックで行数・文字数の詳細ポップオーバーを出す。
/// ラベル自体はコードポイントの数（＝`text.unicodeScalars.count`＝ポップオーバーの「コードポイント」と同じ）。
/// ステップ322 まで書記素の数（`text.count`）だったが、ユーザー指定でコードポイントへ。詳細は開いたときだけ計算する。
/// 選択モデルはここでは購読しない（ラベルは選択に依存しない）ので、ポップオーバーを閉じている間は
/// 選択変更でこのビューが再描画されることもない。
struct CountStatusItem: View {
    @ObservedObject var document: UkigamiNSDocument
    let selectionModel: SelectionCountModel
    @State private var showsPopover = false

    var body: some View {
        Button {
            showsPopover.toggle()
        } label: {
            // 桁区切り付き（ポップオーバーの数字と同じ .formatted()＝ステップ303）
            // コードポイントの数（ステップ323。ポップオーバーの列順＝コードポイントが左、と合わせた）
            Text("\(document.model.text.unicodeScalars.count.formatted()) characters")
        }
        .buttonStyle(StatusBarButtonStyle())
        .font(.caption)
        .help("Show character and line counts")
        .popover(isPresented: $showsPopover, arrowEdge: .top) {
            CountPopoverContent(document: document, selectionModel: selectionModel) { line in
                // 先にポップオーバーを閉じ、閉じ終わってから移動する＝フォーカスを本文へ戻せる
                showsPopover = false
                DispatchQueue.main.async { GoToLine.jump(to: line, in: document) }
            }
        }
        // 「行へ移動」（⌘J・MenuActions.goToLine）＝この文書宛ての通知でポップオーバーを開く
        .onReceive(NotificationCenter.default.publisher(for: .ukigamiShowGoToLine)) { note in
            guard (note.object as AnyObject?) === document else { return }
            showsPopover = true
        }
    }
}

extension Notification.Name {
    /// 「行へ移動」（⌘J）で文字数ポップオーバーを開かせる。object＝対象の UkigamiNSDocument。
    static let ukigamiShowGoToLine = Notification.Name("UkigamiShowGoToLine")
}

/// 「行へ移動」（ステップ321）の実体。文書ウィンドウの本文エディタで、指定行の行頭にキャレットを置き、
/// その行を画面の中央付近へスクロールして、フォーカスを本文へ戻す。
/// 行の数え方は行番号ガターと同じ（LineSplitter.startOfLine）。範囲外は丸める。
@MainActor
enum GoToLine {
    static func jump(to line: Int, in document: UkigamiNSDocument) {
        guard let window = document.windowControllers.first?.window,
              let textView = WindowFrameManager.Coordinator.firstTextView(in: window.contentView) else {
            NSSound.beep(); return
        }
        let location = LineSplitter.startOfLine(line, in: textView.string as NSString)
        let caret = NSRange(location: location, length: 0)
        textView.setSelectedRange(caret)
        centerVertically(location, in: textView)
        // 中央寄せの計算が外れても（Noncontiguous Layout の推定高さ等）、少なくとも見える位置へ
        textView.scrollRangeToVisible(caret)
        window.makeFirstResponder(textView)
    }

    /// location を含む行の行片が、見えている領域の縦中央に来るようスクロールする。横は左端へ戻す
    /// （折り返し OFF で長い行の右側を見ていても、移動先は行頭なので）。
    private static func centerVertically(_ location: Int, in textView: NSTextView) {
        guard let layoutManager = textView.layoutManager,
              let clipView = textView.enclosingScrollView?.contentView,
              let documentView = clipView.documentView else { return }
        let length = (textView.string as NSString).length
        var lineRect: NSRect
        if location < length {
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: location, length: 1))
            let glyph = layoutManager.glyphIndexForCharacter(at: location)
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            // 末尾（改行で終わる文書の空の最終行・空の文書）
            if length > 0 {
                layoutManager.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1))
            }
            lineRect = layoutManager.extraLineFragmentRect
            if lineRect.isEmpty, length > 0 {
                let glyph = layoutManager.glyphIndexForCharacter(at: length - 1)
                lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            }
        }
        lineRect.origin.y += textView.textContainerOrigin.y
        let rect = textView.convert(lineRect, to: documentView)
        let visibleHeight = clipView.bounds.height
        let maxY = max(0, documentView.frame.height - visibleHeight)
        let y = min(max(rect.midY - visibleHeight / 2, 0), maxY)
        clipView.scroll(to: NSPoint(x: 0, y: y))
        textView.enclosingScrollView?.reflectScrolledClipView(clipView)
    }
}

/// ポップオーバー本体。文書全体と（選択があれば）選択範囲を、同じ列で揃えた1つの Grid に並べる。
/// 文字数は「コードポイント / 書記素」の2列。両セクションを1つの Grid に入れることで列幅が一致する。
/// このビューはポップオーバーを開いている間だけツリーに存在するので、選択モデルの購読もその間だけに限られる。
struct CountPopoverContent: View {
    @ObservedObject var document: UkigamiNSDocument
    @ObservedObject var selectionModel: SelectionCountModel
    /// 「行へ移動」の実行（入力された行番号を渡す。閉じる・移動は呼び出し側の CountStatusItem）。
    var onGoToLine: (Int) -> Void

    /// 行番号欄の入力。
    @State private var lineInput = ""
    /// 行番号欄のフォーカス。開いたら常に入れる（⌘J でもクリックでも＝すぐ数字を打てる）。
    @FocusState private var lineFieldFocused: Bool

    /// 文書全体のカウント（表示時のみ計算）。
    private var documentCounts: TextCounts { TextCounts(of: document.model.text) }

    /// 選択範囲のテキスト（選択なし＝length 0 のときは nil）。
    /// range は本文に対する UTF-16 オフセットなので NSString で切り出す。テキストと選択の反映タイミング差で
    /// 範囲がはみ出しても安全なよう本文長にクランプする。
    private var selectedText: String? {
        let range = selectionModel.range
        guard range.length > 0 else { return nil }
        let ns = document.model.text as NSString
        let location = min(max(0, range.location), ns.length)
        let length = min(range.length, ns.length - location)
        guard length > 0 else { return nil }
        return ns.substring(with: NSRange(location: location, length: length))
    }

    /// 選択範囲のカウント（選択なしのときは nil＝Selection セクションを畳む）。
    private var selectedCounts: TextCounts? { selectedText.map { TextCounts(of: $0) } }

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 4) {
            countSection(title: "Document", counts: documentCounts, showsLines: true, isSelection: false)
            if let selected = selectedCounts {
                GridRow {
                    Divider().gridCellColumns(3).gridCellUnsizedAxes(.horizontal)
                }
                countSection(title: "Selection", counts: selected, showsLines: false, isSelection: true)
            }
        }
        // .caption（10pt）は小さすぎる＝+1pt の明示サイズへ（ユーザー要望 2026-07-22。
        // 改行コードポップオーバーと共通）。
        .font(.system(size: 11))
        .padding(14)
        .fixedSize()
        // ポップオーバーの窓が key になってから入れる（同期だと効かないことがある）
        .onAppear { DispatchQueue.main.async { lineFieldFocused = true } }
    }

    /// 行番号欄の確定（Return・［移動］）。全角数字も受け付ける（日本語入力のまま打っても通る）。
    /// 数字として読めなければビープだけ（移動しない）。範囲外の丸めは移動側（startOfLine）。
    private func submitLine() {
        let halfwidth = lineInput.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? lineInput
        guard let line = Int(halfwidth.trimmingCharacters(in: .whitespaces)) else {
            NSSound.beep(); return
        }
        onGoToLine(line)
    }

    /// カウント1セクション分の行（見出し＋行数＋「コードポイント/書記素」の見出し＋文字数2行）。
    /// `showsLines` が false（選択範囲）のときは行数を出さない＝文字数の対だけ。
    @ViewBuilder
    private func countSection(title: LocalizedStringKey, counts: TextCounts,
                              showsLines: Bool, isSelection: Bool) -> some View {
        GridRow {
            Text(title)
                .fontWeight(.medium)
                .foregroundStyle(isSelection ? Color.accentColor : Color.primary)
                .gridCellColumns(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if showsLines {
            // 「行数　901」＝名前のすぐ横に値（ステップ307・ユーザー選択）。以前は数値が2列ぶん
            // 右揃えで右端に離れていた。数値の列に置くとその列の数に見えるので、列には入れない。
            // 右端に「行へ移動」の行番号欄＋［移動］（ステップ321・ユーザー選択＝v1）。
            GridRow {
                HStack(spacing: 8) {
                    Text("Lines")
                        .foregroundStyle(.secondary)
                    Text(counts.lines.formatted())
                        .monospacedDigit()
                    Spacer(minLength: 16)
                    TextField("Line Number", text: $lineInput)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .multilineTextAlignment(.trailing)
                        // 英語のプレースホルダ「Line Number」が収まる幅（実測 85pt。64・80 では切れた）
                        .frame(width: 88)
                        .focused($lineFieldFocused)
                        .onSubmit(submitLine)
                        .help("Enter a line number and press Return to go to that line")
                    Button("Go", action: submitLine)
                        .controlSize(.small)
                }
                .gridCellColumns(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        GridRow {
            Text(verbatim: "")
                .gridColumnAlignment(.leading)
            // 小さい文字に tertiary は薄すぎて禁止＝secondary（ユーザー確定 2026-07-22）
            // 列の順＝コードポイントが左・書記素が右（ステップ322・ユーザー指定。以前は書記素が左）
            Text("Code points").foregroundStyle(.secondary)
            Text("Graphemes").foregroundStyle(.secondary)
        }
        GridRow {
            Text("Characters").foregroundStyle(.secondary)
            Text(counts.codePoints.formatted()).monospacedDigit()
            Text(counts.graphemes.formatted()).monospacedDigit()
        }
        GridRow {
            Text("Excluding line breaks").foregroundStyle(.secondary)
            Text(counts.codePointsNoBreaks.formatted()).monospacedDigit()
            Text(counts.graphemesNoBreaks.formatted()).monospacedDigit()
        }
    }
}

#Preview {
    ContentView(document: UkigamiNSDocument())
}
