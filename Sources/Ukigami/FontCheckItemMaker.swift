//
//  FontCheckItemMaker.swift
//  Ukigami
//
//  ツール ▸「フォントにない文字のチェック項目を作成…」（⌥を押しながらツールメニューを
//  開いたときだけ現れる隠し項目。ステップ197・2026-07-31）の流れ。
//
//    フォントを選ぶ（NSOpenPanel）
//      → フェイスが複数なら選ばせる（.ttc 等。UkigamiAlert.chooseFromList）
//      → cmap から否定文字クラスを作る（FontCoverage）
//      → 保存パネルで .checup9 として書き出す（CheckupStore.exportData(for:)）
//
//  作った項目は**ファイルとして保存するだけ**（ユーザー確定 2026-07-31）＝使うときは
//  チェックパネルの一覧へドロップして取り込む（ステップ254 で編集ウィンドウ廃止・入口はパネルへ）。
//
//  ⚠️ 隠し項目にしている理由: 使うのはチェック項目を仕込むときだけで、日常操作ではない。
//

import AppKit
import UniformTypeIdentifiers

@MainActor
enum FontCheckItemMaker {

    /// メニューから呼ばれる入口。フォント選択から保存まで通しで行う。
    static func run() {
        guard let url = chooseFontFile() else { return }
        do {
            let faces = try FontCoverage.faces(at: url)
            guard let face = chooseFace(from: faces, fileName: url.lastPathComponent) else { return }
            let coverage = try FontCoverage.coverage(of: face)
            let item = CheckupItem(name: itemName(for: face.name),
                                   regex: FontCoverage.negatedClass(for: coverage),
                                   isDefault: false, isEnabled: false)
            save(item)
        } catch {
            report(title: String(localized: "Could not read the font"), error: error)
        }
    }

    // MARK: - 各段

    /// フォントファイルを選ぶ。`public.font` は .otf/.ttf/.ttc/.otc/.dfont を含む。
    private static func chooseFontFile() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.font]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a font. The check item will find characters that the font does not have.")
        panel.prompt = String(localized: "Choose")
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// フェイスが1つならそれを返す。複数（.ttc 等）ならリストで選ばせる。
    /// **黙って先頭を使わない**＝ヒラギノのように同じファイルに Pro と ProN が同居していて、
    /// 収録字数が違う（＝まさに検査したい差）ことがあるため（ユーザー確定 2026-07-31）。
    private static func chooseFace(from faces: [FontCoverage.Face],
                                   fileName: String) -> FontCoverage.Face? {
        guard faces.count > 1 else { return faces.first }
        let choice = UkigamiAlert.chooseFromList(
            title: String(localized: "Choose a font"),
            message: String(localized: "This file contains more than one font. Choose the one to check against."),
            fileName: fileName,
            options: faces.map(\.name),
            footnotes: [],
            confirmTitle: String(localized: "Choose"),
            cancelTitle: String(localized: "Cancel"),
            style: .info)   // 異常ではなく「どれにするか」の問い合わせ＝警告アイコンにしない
        guard let choice, faces.indices.contains(choice) else { return nil }
        return faces[choice]
    }

    /// チェック項目の名前（＝保存パネルの既定ファイル名にも使う）。
    private static func itemName(for fontName: String) -> String {
        String(localized: "Characters not in \(fontName)",
               comment: "Name of a generated check item. %@ is a font name.")
    }

    /// 保存パネルで .checup9 として書き出す。
    private static func save(_ item: CheckupItem) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = exportContentTypes
        panel.nameFieldStringValue = item.name + "." + UkigamiFileType.checkupItemExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try CheckupStore.exportData(for: item).write(to: url, options: .atomic)
        } catch {
            report(title: String(localized: "Export failed"), error: error)
        }
    }

    /// 書き出しで許すファイル型（`.checup9`＋`.json`）。
    private static var exportContentTypes: [UTType] {
        var types: [UTType] = []
        if let declared = UTType(UkigamiFileType.checkupItem) {
            types.append(declared)
        } else if let dynamic = UTType(filenameExtension: UkigamiFileType.checkupItemExtension) {
            types.append(dynamic)
        }
        types.append(.json)
        return types
    }

    /// 失敗はアプリモーダルのアラートで知らせる（この流れはパネル発ではなくメニュー発）。
    private static func report(title: String, error: Error) {
        _ = UkigamiAlert.run(title: title,
                             message: error.localizedDescription,
                             buttons: [String(localized: "OK")])
    }
}
