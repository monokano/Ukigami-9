//
//  FontCatalog.swift
//  Ukigami
//
//  フォント選択 UI で共用する、インストール済みフォントの列挙ヘルパと検索窓。
//  設定「外観」タブ（テーマのフォント）と、検索パネルのフォントポップオーバー
//  （FindFieldFontView）の両方から使う。
//

import SwiftUI
import AppKit

/// 表示用にローカライズ名を持つフォントファミリー。
struct FontFamily: Identifiable, Hashable {
    let name: String        // 正準名（タグ・解決用）
    let localized: String   // 表示名
    var id: String { name }
}

/// ファミリー内の1書体。
struct FontFace: Identifiable, Hashable {
    let postScriptName: String
    let style: String          // 正準書体名（"Regular" 等、マッチング用）
    let localizedStyle: String // 表示用
    var id: String { postScriptName }
}

enum FontCatalog {

    /// インストール済みの全ファミリー（ローカライズ名で並べ替え）。
    static func families() -> [FontFamily] {
        let fm = NSFontManager.shared
        return fm.availableFontFamilies
            .map { FontFamily(name: $0, localized: fm.localizedName(forFamily: $0, face: nil)) }
            .sorted { $0.localized.localizedStandardCompare($1.localized) == .orderedAscending }
    }

    /// 検索クエリでファミリー一覧を絞り込む（空なら全件。ファミリー名／ローカライズ名の部分一致・大小無視）。
    static func filtered(_ families: [FontFamily], query: String) -> [FontFamily] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return families }
        return families.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.localized.localizedCaseInsensitiveContains(q)
        }
    }

    /// 指定ファミリーの書体一覧。
    static func faces(of family: String) -> [FontFace] {
        let fm = NSFontManager.shared
        return (fm.availableMembers(ofFontFamily: family) ?? []).compactMap { member in
            guard member.count >= 2,
                  let ps = member[0] as? String,
                  let style = member[1] as? String else { return nil }
            return FontFace(
                postScriptName: ps,
                style: style,
                localizedStyle: fm.localizedName(forFamily: family, face: style)
            )
        }
    }

    /// ファミリー切替時に選ぶ既定書体（Regular 優先、無ければ先頭）。
    static func defaultFace(of family: String) -> String {
        let list = faces(of: family)
        return (list.first { $0.style.caseInsensitiveCompare("Regular") == .orderedSame }
                ?? list.first { $0.style.range(of: "Regular", options: .caseInsensitive) != nil }
                ?? list.first)?.postScriptName
            ?? family
    }
}

/// 小さめのフォント検索窓（虫眼鏡＋テキスト＋クリア）。
/// Return（`onSubmit`）で確定して `query` に反映＝インクリメンタルにしない。
struct FontSearchRow: View {
    @Binding var text: String
    @Binding var query: String

    var body: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                // クリックでプレースホルダが消え、Tab でフォーカスが外れる（FocusBlurTextField）。
                FocusBlurTextField(text: $text,
                                   placeholder: String(localized: "Search fonts"),
                                   bordered: false,
                                   onSubmit: { query = text })
                if !text.isEmpty {
                    Button {
                        text = ""
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help("Clear")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
            .frame(maxWidth: 220)
            Spacer(minLength: 0)
        }
    }
}
