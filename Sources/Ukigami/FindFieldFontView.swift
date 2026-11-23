//
//  FindFieldFontView.swift
//  Ukigami
//
//  検索パネル（検索置換欄）のフォント設定。**パネル右下の「…」ボタン**からポップオーバーで開く
//  （2026-08-18 に ≡▾ メニュー「フォント…」から移設。見出しも「検索パネルのフォント」→
//  「検索／置換欄のフォント」＝設定対象が欄であることを明示）。
//  テーマ非依存のアプリ全体設定なので、設定ウィンドウの「外観」（＝テーマ設定）には置かない
//  （置くとテーマの一部だと誤解されるため、パネル自身に置く。ユーザー決定 2026-07-10）。
//  ファミリーに加えてスタイル（書体）も選べる。サイズはパネルの ⌘+ / ⌘-（従来どおり）。
//

import SwiftUI
import AppKit

struct FindFieldFontView: View {
    /// フォントファミリー。空文字＝システムフォント（既定は registerDefaults が同梱フォントを登録）。
    @AppStorage(UkigamiSettings.Key.findFieldFontFamily) private var fontFamily = ""
    /// スタイル（書体）の PostScript 名。空文字＝ファミリーの既定書体（Regular 優先）。
    @AppStorage(UkigamiSettings.Key.findFieldFontFace) private var fontFace = ""

    /// フォント検索窓の入力と確定済みクエリ（Return で確定。空なら全ファミリー表示）。
    @State private var searchText = ""
    @State private var searchQuery = ""

    private let families = FontCatalog.families()

    // 高さはコンテンツ 144pt（実測）＋枠/矢印≒160pt。**2026-08-18 にアンカーが右下の「…」へ移った**
    // ＝出る向きは従来と同じ「下向き」（`.maxY`。NSButton は flipped なので maxY＝下。QUIRKS.md 参照）
    // だが、アンカーが下端に来たぶん**ポップオーバーはパネルの外（下）に出て検索・置換欄を隠さない**。
    // 以前の「≡▾ の下に出す＝欄を覆う／画面下方だと上へ反転する」事情はもう無い。
    // かつての「離れた上に飛ぶ」大ズレは高さではなく表示前のサイズ未確定が原因で、showFontPopover の
    // sizingOptions = .preferredContentSize で解消済み。サイズはユーザー好みの初期値
    // （padding 16・spacing 12）のまま。
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find & Replace Field Font")
                .font(.headline)
            FontSearchRow(text: $searchText, query: $searchQuery)
            Picker("Font", selection: familyBinding) {
                Section {
                    Text("System Font").tag("")
                    if showsSelectedFamilyAtTop {
                        // 選択中のフォントが検索結果に無いときも選択状態を見失わないよう別掲。
                        Text(selectedFamilyLocalized).tag(fontFamily)
                    }
                }
                Section {
                    ForEach(displayedFamilies) { family in
                        Text(family.localized).tag(family.name)
                    }
                }
            }
            Picker("Style", selection: faceBinding) {
                if fontFamily.isEmpty {
                    // システムフォントはスタイル選択なし（無効化。空タグでブランク表示を避ける）。
                    Text(verbatim: "—").tag("")
                } else {
                    ForEach(FontCatalog.faces(of: fontFamily)) { face in
                        Text(face.localizedStyle).tag(face.postScriptName)
                    }
                }
            }
            .disabled(fontFamily.isEmpty)
        }
        .padding(16)
        .frame(width: 320)
    }

    /// ポップアップに出すファミリー一覧（検索クエリで絞り込み）。
    private var displayedFamilies: [FontFamily] {
        FontCatalog.filtered(families, query: searchQuery)
    }

    /// 選択中ファミリーが検索結果に含まれないか（＝先頭に別掲する）。システムフォントは常に先頭。
    private var showsSelectedFamilyAtTop: Bool {
        !fontFamily.isEmpty && !displayedFamilies.contains { $0.name == fontFamily }
    }

    /// 選択中ファミリーのローカライズ表示名（別掲用）。
    private var selectedFamilyLocalized: String {
        families.first { $0.name == fontFamily }?.localized ?? fontFamily
    }

    /// ファミリー選択。別のファミリーに変えたらスタイルは既定書体（空文字）へ戻す。
    private var familyBinding: Binding<String> {
        Binding(
            get: { fontFamily },
            set: { newFamily in
                if newFamily != fontFamily { fontFace = "" }
                fontFamily = newFamily
            }
        )
    }

    /// スタイル選択。保存値が空文字（＝既定書体）のときは実際の既定書体を選択表示する。
    private var faceBinding: Binding<String> {
        Binding(
            get: { fontFace.isEmpty ? FontCatalog.defaultFace(of: fontFamily) : fontFace },
            set: { fontFace = $0 }
        )
    }
}
