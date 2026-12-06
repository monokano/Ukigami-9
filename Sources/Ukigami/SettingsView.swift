//
//  SettingsView.swift
//  Ukigami
//
//  環境設定ウィンドウ（⌘,）の中身。「開く」「保存」「外観」…の切り替えはウィンドウの
//  NSToolbar（SettingsWindowController・ツールバーアイコン方式）が SettingsTabState 経由で行う。
//  選択タブの内容に合わせてウィンドウ高さを自動調整する（SwiftUI 主導・従来ロジック）。
//  ※ 旧実装は SwiftUI TabView だったが、NSHostingController でホストすると Settings scene の
//    ツールバー自動変換が効かず素のタブ表示になるため、AppKit ツールバー方式へ変更（2026-07-02）。
//

import SwiftUI
import AppKit

/// 各タブ（tag）の内容全高を集めるキー。選択タブの高さを引いてウィンドウ高にする。
private struct SettingsTabHeightsKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { max($0, $1) }
    }
}

struct SettingsView: View {
    /// タブ選択（ウィンドウのツールバー＝SettingsWindowController が書き換える）。
    @ObservedObject var tabState: SettingsTabState
    /// タブ別に測定した内容全高（GeometryReader 由来。タブを跨いで蓄積する）。
    @State private var tabHeights: [Int: CGFloat] = [:]
    /// 選択タブに適用中の内容高。未確定の間は nil（＝高さ制約なし）。
    @State private var contentHeight: CGFloat? = nil

    private var selection: Int { tabState.selection }

    var body: some View {
        Group {
            switch selection {
            case 1:  scrollingTab(SaveSettingsView(), tag: 1)
            case 2:  scrollingTab(AppearanceSettingsView(), tag: 2)
            case 3:  scrollingTab(InvisiblesSettingsView(), tag: 3)
            case 4:  scrollingTab(ToolsSettingsView(), tag: 4)
            case 5:  scrollingTab(ShortcutsSettingsView(), tag: 5)
            default: scrollingTab(OpenSettingsView(), tag: 0)
            }
        }
        .frame(width: 460)
        // 選択タブの内容高を受け取り、ウィンドウ高へ反映する。
        // - タブ別に蓄積（非表示タブが測定値を出さなくなっても直前値を保持＝切替が滑らか）。
        .onPreferenceChange(SettingsTabHeightsKey.self) { newHeights in
            for (tag, height) in newHeights where height > 0 { tabHeights[tag] = height }
            updateHeight()
        }
        .onChange(of: tabState.selection) { _ in updateHeight() }
        // ※ ウィンドウ位置（表示時に左上へ寄せる）は SettingsWindowController.show() が担当する。
        //   ここで通知駆動の NSViewRepresentable がやっていた頃は order-front より後にしか
        //   動かせず、生成位置＝画面左下が一瞬見えていた（2026-08-27 に撤去）。
    }

    /// 選択タブの測定高から、適用する内容高を決めて反映する（変化時のみ・**即時反映＝アニメ無し**）。
    /// - 未測定なら現状維持（nil に落とさない＝切替時に一瞬縮まない）。
    /// - 画面可視領域を超える分はクランプ（その場合は ScrollView がスクロールする）。
    /// - ⚠️ アニメーションさせると、伸縮の途中で「内容＞枠」になる瞬間が出て**スクロールバーがチラつく**。
    ///   枠（`.frame(height:)`）を測定高へ即座に合わせることで、その過渡状態を作らない。
    private func updateHeight() {
        guard let measured = tabHeights[selection], measured > 0 else { return }
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 900
        // タイトルバー＋タブバー分の余裕（クランプ境界。通常は内容の方が小さく不発）。
        let maxContent = max(visibleHeight - 120, 200)
        let clamped = min(measured.rounded(.up), maxContent)
        guard clamped != contentHeight else { return }
        contentHeight = clamped
    }

    /// タブの中身を「外側 ScrollView ＋ 内容を内容全高でレイアウト（fixedSize）」で包む。
    /// - 内容全高を背面 GeometryReader で測り、tag 別に `SettingsTabHeightsKey` へ流す。
    ///   （測定は SwiftUI 側で行う。グループ化 Form は List ベースで AppKit の documentView
    ///    からは内容全高が取れず過小になるため。）
    /// - **選択タブだけ** ScrollView を測定高に固定する。ウィンドウは NSHostingController の
    ///   sizingOptions=.preferredContentSize が理想サイズへ合わせるので、これだけで高さが追従する。
    ///   タイトルバー・ツールバーはウィンドウクロムなので、クロム高を自前計算する必要がない。
    /// - 収まらない場合（クランプ時）だけ ScrollView がスクロールする。
    private func scrollingTab<Content: View>(_ content: Content, tag: Int) -> some View {
        ScrollView(.vertical) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(
                        key: SettingsTabHeightsKey.self,
                        value: [tag: proxy.size.height])
                })
        }
        .frame(height: tag == selection ? contentHeight : nil)
    }
}

/// ファイルを開くときの設定（改行コード正規化・合成・タブで開く）。
/// - 旧「ファイル」タブを開く／保存の2タブへ分割した際の前半（ユーザー指示 2026-08-25）。
///   タブ名が「開く」なので、旧「ファイルを開くとき」「ウインドウ」の見出しは持たない
///   ＝**先頭は見出しなしの1グループに3項目**。
/// - 「文書を常にタブで開く」は ⌘N の無題文書も対象（旧「ウインドウ」セクション・ステップ250）。
///   説明キャプションは分割時に削除した。
/// - 2つめのグループ＝**見出し「チェックパネル」**（ステップ279 追記2・ユーザー指示 2026-08-27）。
///   「特定文字をチェックする」（確認パネル仕様 §7.2＝オープン時警告）＋チェックリストの指定
///   ＋説明キャプション。リスト指定は **空文字＝選択中のチェックリスト**（整形項目と同じ流儀）。
struct OpenSettingsView: View {
    @AppStorage(UkigamiSettings.Key.normalizeToLFOnOpen) private var normalizeToLFOnOpen = true
    @AppStorage(UkigamiSettings.Key.composeOnOpen)       private var composeOnOpen = true
    @AppStorage(UkigamiSettings.Key.openDocumentsInTabs) private var openDocumentsInTabs = true
    @AppStorage(UkigamiSettings.Key.checkupOnOpen)       private var checkupOnOpen = false
    @AppStorage(UkigamiSettings.Key.checkupOnOpenListID)   private var checkupListID = ""
    @AppStorage(UkigamiSettings.Key.checkupOnOpenListName) private var checkupListName = ""
    // 「表示」グループ＝表示メニュー5項目の**新規ウインドウの初期値**（ステップ409・2026-12-04）。
    // メニューでの切り替えはウインドウごとで、ここは書き換えない（ユーザー決定）。
    @AppStorage(UkigamiSettings.Key.showsInvisibles)    private var showsInvisibles = false
    @AppStorage(UkigamiSettings.Key.showsTabGuides)     private var showsTabGuides = false
    @AppStorage(UkigamiSettings.Key.showsLineNumbers)   private var showsLineNumbers = true
    @AppStorage(UkigamiSettings.Key.showsCurrentLineHighlight) private var showsCurrentLineHighlight = true
    @AppStorage(UkigamiSettings.Key.wrapsLines)         private var wrapsLines = true

    /// ポップアップの選択肢のうち**実在するチェックリスト**（＋指定が削除済みならその1つ）。
    /// 先頭の「選択中のチェックリスト」（id 空文字）は**別の `Section`** で固定表示する
    /// ＝区切り線を1本挟むため（ステップ279 追記3・ユーザー指示 2026-08-27）。
    /// `CheckupStore` は ObservableObject ではないので、変更通知で作り直す。
    @State private var checklists: [ChecklistChoice] = []

    /// ポップアップの1項目。`id` は UUID の文字列（空文字＝選択中のチェックリスト）。
    private struct ChecklistChoice: Identifiable, Hashable {
        let id: String
        /// 保存する実体名（削除済み表示のときも「素の名前」を保つ）
        let name: String
        /// ポップアップに出す文字列
        let title: String
    }

    var body: some View {
        Form {
            Section {
                Toggle("Convert all line endings to LF", isOn: $normalizeToLFOnOpen)
                Toggle("Compose combining characters when possible", isOn: $composeOnOpen)
                Toggle("Always open documents in tabs", isOn: $openDocumentsInTabs)
            }
            // オープン時の特定文字チェック（確認パネル仕様 §7.2）。見出し「チェックパネル」で
            // 独立したグループにする（ユーザー指示 2026-08-27）＝見出しキーは環境設定
            // 「ツール ▸ チェックパネル」と**同じ `Checkup Panel`**（用語を割らない）。
            Section("Checkup Panel") {
                Toggle("Check for specific characters", isOn: $checkupOnOpen)
                // ⚠️ Picker の中の `Section` は**区切り線として描画される**（外観タブの
                //    テーマ選択と同じ手＝AppearanceSettingsView のコメント参照）。
                //    「選択中のチェックリスト」と実在リストの間に1本入れる。
                Picker("Checklist", selection: checklistSelection) {
                    Section {
                        Text("Selected Checklist").tag("")
                    }
                    if !checklists.isEmpty {
                        Section {
                            ForEach(checklists) { choice in
                                Text(choice.title).tag(choice.id)
                            }
                        }
                    }
                }
                .disabled(!checkupOnOpen)
                Text("Checks the whole document when a file is opened, and shows the checkup panel if any specific character is found.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // 表示メニュー5項目の初期値（ステップ409）。見出し・項目名は表示メニューと同じキー＝用語を割らない。
            Section("View") {
                Toggle("Invisible Characters", isOn: $showsInvisibles)
                Toggle("Tab Guides", isOn: $showsTabGuides)
                Toggle("Line Numbers", isOn: $showsLineNumbers)
                Toggle("Line Highlight", isOn: $showsCurrentLineHighlight)
                Toggle("Wrap Lines", isOn: $wrapsLines)
                Text("Settings used when a window opens. You can change them for each window from the View menu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { reloadChecklists() }
        .onReceive(NotificationCenter.default.publisher(for: CheckupStore.didChangeNotification)) { _ in
            reloadChecklists()
        }
    }

    /// ポップアップの選択（ID）。選ぶたびに**名前も一緒に保存する**
    /// ＝ID が解決できない環境でも名前で照合できる（`CheckupStore.resolveList(id:name:)`）。
    private var checklistSelection: Binding<String> {
        Binding(
            get: { checkupListID },
            set: { newID in
                checkupListID = newID
                checkupListName = checklists.first { $0.id == newID }?.name ?? ""
            }
        )
    }

    /// 選択肢を組み立て直す（全リスト。フォルダ内も平坦に並べる＝整形パネルのライブラリ
    /// 「特定文字をチェックする」カテゴリと同じ並び）。先頭の「選択中のチェックリスト」は
    /// ポップアップ側の固定 `Section` なのでここには入れない。
    /// 保存済みの ID が一覧に無ければ「〈名前〉（削除済み）」を足す＝選択が黙って消えない。
    @MainActor private func reloadChecklists() {
        var result: [ChecklistChoice] = CheckupStore.shared.sets.map {
            .init(id: $0.id.uuidString, name: $0.name, title: $0.name)
        }
        if !checkupListID.isEmpty, !result.contains(where: { $0.id == checkupListID }) {
            result.append(.init(id: checkupListID, name: checkupListName,
                                title: String(localized: "\(checkupListName) (deleted)")))
        }
        checklists = result
    }
}

/// ファイルを保存するときの設定（改行コード・エンコーディング・非Unicode警告）。
/// - 旧「ファイル」タブの後半（ユーザー指示 2026-08-25）。タブ名が「保存」なので、外枠の見出し
///   （旧「ファイルを保存するとき」）は持たない。
/// - 旧「改行コード」「エンコーディング」の DisclosureGroup（ステップ251）は、外枠が無くなって
///   畳む必要がなくなったため**通常のグループ見出し（Section）へ**（開閉の記憶も廃止）。
/// - CP932/MacJapanese の2トグルはエンコーディング連動だが、決めているのは改行コードなので
///   改行側に置く（ユーザー確定 2026-08-12）。
struct SaveSettingsView: View {
    @AppStorage(UkigamiSettings.Key.saveLineEnding)      private var saveLineEndingRaw = LineEnding.lf.rawValue
    @AppStorage(UkigamiSettings.Key.saveNonUnicodeAsUTF8) private var saveNonUnicodeAsUTF8 = true
    @AppStorage(UkigamiSettings.Key.cp932ForceCRLF)      private var cp932ForceCRLF = true
    @AppStorage(UkigamiSettings.Key.macJapaneseForceCR)  private var macJapaneseForceCR = true
    @AppStorage(UkigamiSettings.Key.warnOnNonUnicodeSave) private var warnOnNonUnicodeSave = true
    @AppStorage(UkigamiSettings.Key.writeEncodingXattr)  private var writeEncodingXattr = true

    var body: some View {
        Form {
            Section("Line Endings") {
                Picker("Convert all line endings", selection: $saveLineEndingRaw) {
                    ForEach(LineEnding.allCases) { ending in
                        Text(ending.displayName).tag(ending.rawValue)
                    }
                }
                Toggle("Use CRLF for CP932", isOn: $cp932ForceCRLF)
                Toggle("Use CR for MacJapanese", isOn: $macJapaneseForceCR)
            }
            Section("Encoding") {
                // 既定 ON＝保存は常に Unicode（レガシーは UTF-8 に解決）。OFF にすると
                // 開いたファイルのエンコーディングのまま上書きする（EUC-JP / ISO-2022-JP を除く）。
                // ⚠️ ステップ284（2026-08-28）で**トグルの意味を反転**＝旧「ファイルと同じ
                //    エンコーディングで保存する」（既定 OFF）の逆。既定の挙動は変わらない。
                // 次の警告トグルと対で意味を持つので必ず隣接させる（ユーザー決定 2026-08-07）。
                Toggle("Save non-Unicode as UTF-8", isOn: $saveNonUnicodeAsUTF8)
                // 維持されるのは保存パネルに並ぶ非Unicode＝CP932 / MacJapanese / ASCII だけ。
                // EUC-JP / ISO-2022-JP は OFF でも UTF-8（`TextEncoding.isOfferedForSaving`）＝
                // **説明文はそれに触れない**（1文に絞る。ユーザー確定 2026-08-28）。
                // 保存失敗（表現できない文字）にも触れない＝失敗時のアラートと互換性チェックが
                // 案内する担当（ユーザー確定 2026-08-25）。
                Text("When off, files opened as CP932, MacJapanese, or ASCII are saved in the same encoding.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Warn when saving in a non-Unicode encoding", isOn: $warnOnNonUnicodeSave)
                // 拡張属性 com.apple.TextEncoding（TextEdit と同じ流儀）。
                // OFF のときは保存時に既存の属性を削除する（古い属性の嘘を残さない）。
                Toggle("Add encoding extended attribute", isOn: $writeEncodingXattr)
            }
        }
        .formStyle(.grouped)
    }
}

/// ワークフロー支援（ツールメニュー系）の設定。
struct ToolsSettingsView: View {
    @AppStorage(UkigamiSettings.Key.checkupAutoDetect) private var checkupAutoDetect = false
    @AppStorage(UkigamiSettings.Key.checkupCompositeOnUpdate) private var checkupComposite = true
    @AppStorage(UkigamiSettings.Key.checkupAutoExpandMaxMatches) private var checkupAutoExpandMax = 5
    @AppStorage(UkigamiSettings.Key.regexSyntaxColoring) private var regexSyntaxColoring = true
    @AppStorage(UkigamiSettings.Key.fieldInvisiblesAlwaysGray) private var fieldInvisiblesAlwaysGray = false

    var body: some View {
        Form {
            Section("Checkup Panel") {
                // 既定 OFF＝パネルは表示のみ・検出は「チェック」ボタン（待ちストレス回避の原則。
                // Swift版確認パネル仕様.md §9 決定 7/8）。ON にして待ちが気になったら OFF に戻す運用。
                Toggle("Detect automatically when the panel opens", isOn: $checkupAutoDetect)
                // チェック直前の下ごしらえ（既定 ON・ステップ255）。チェックパネル上段の
                // チェックボックスからここへ移設（内部キーは旧名のまま）。
                // ⚠️ ステップ275（2026-08-25）で**解決系2つ（CJK部首補助／康煕部首・縦組用約物）と
                //    3つに掛かっていた説明文を削除**＝設定も処理も廃止（ユーザー指示）。
                //    残るのは合成だけ＝文言も「できるだけ合成する」に改めた（安全側の NFC で、
                //    互換漢字などは合成しないため）。
                Toggle("Compose combining character sequences when possible while checking",
                       isOn: $checkupComposite)
                // チェック後に自動展開する件数（ステップ325）。左に見出し・右に値（モック案B）。
                // 0 は数字ではなく「展開しない」と表示する（ユーザー指示）。
                Stepper(value: $checkupAutoExpandMax, in: 0...30, step: 1) {
                    HStack {
                        Text("Expand detected items")
                        Spacer()
                        Group {
                            if checkupAutoExpandMax == 0 {
                                Text("Don't expand")
                            } else {
                                Text("Up to \(checkupAutoExpandMax) matches")
                            }
                        }
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                }
            }
            // ⚠️ ステップ290（2026-09-11）で「App Switching」セクション（⌘C／⌘X の2度押しで
            //    直前のアプリへ切り替え）を**機能ごと削除**＝実際の仕事で使った結果、
            //    コピペ作業でミスを誘発することが判明したため（ユーザー指示）。再提案しない。
            // ステップ372（2026-11-05）で「Clipboard」セクションを削除＝唯一の項目だった空白文字の警告は
            // 頻繁に切り替えると分かったため、「ツール」メニューへ移した（ユーザー指示）。
            Section("Find, Formatting & Checkup Panels") {
                // 検索パネルの検索/置換欄・整形項目の行エディタ・確認項目の編集シートの
                // 正規表現欄が対象（＝RegexSyntaxHighlighter を使う全5欄）。
                Toggle("Color regular expressions", isOn: $regexSyntaxColoring)
                // 着色中は常にグレー固定なので、この設定は「カラーリングしていないとき」の
                // 不可視文字色（薄い赤／グレー）だけを切り替える。
                Toggle("Use gray for invisible characters", isOn: $fieldInvisiblesAlwaysGray)
                Text("Makes invisible characters gray when regular expressions aren't colored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
