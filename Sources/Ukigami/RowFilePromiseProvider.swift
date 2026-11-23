//
//  RowFilePromiseProvider.swift
//  Ukigami
//
//  リスト行を Finder（デスクトップ）へドラッグしてファイル化するための
//  NSFilePromiseProvider。整形パネル・確認パネルで共有する。
//
//  1 回のドラッグに「ファイルの約束（Finder へ落とすとファイル生成）」と
//  「リスト内並べ替え等の独自ペーストボード型」を相乗りさせ、落とす先で分岐させる
//  （リスト内 → 並べ替え／Finder → ファイル書き出し）。これで既存の並べ替え・
//  ストックパネル連携を壊さずにデスクトップ書き出しを足せる。
//

import AppKit

/// ファイル本体（`fileData`）と表示ファイル名（`suggestedName`）を持ち、
/// 追加のペーストボード型を相乗りさせられる NSFilePromiseProvider。
/// AppKit がドラッグ／ドロップ確定時に別スレッドからも触るため nonisolated。
nonisolated final class RowFilePromiseProvider: NSFilePromiseProvider {

    /// Finder へ落としたときに書き出すファイルの中身。
    var fileData = Data()
    /// 生成されるファイル名（拡張子込み。例 "MyItem.checup9"）。
    var suggestedName = "item"

    private var extraTypes: [NSPasteboard.PasteboardType] = []
    private var extraStrings: [NSPasteboard.PasteboardType: String] = [:]
    private var extraData: [NSPasteboard.PasteboardType: Data] = [:]

    /// 相乗りさせる文字列ペイロード（例: 並べ替え用の行番号・UUID）。
    func addString(_ string: String, forType type: NSPasteboard.PasteboardType) {
        extraTypes.append(type)
        extraStrings[type] = string
    }

    /// 相乗りさせるデータペイロード（例: ストックパネル連携の FormatStep JSON）。
    func addData(_ data: Data, forType type: NSPasteboard.PasteboardType) {
        extraTypes.append(type)
        extraData[type] = data
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + extraTypes
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if let string = extraStrings[type] { return string }
        if let data = extraData[type] { return data }
        return super.pasteboardPropertyList(forType: type)
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType,
                                 pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        // 相乗り型は即値で載せる（プロミスにしない）。ファイル約束型のみ super に委ねる。
        if extraStrings[type] != nil || extraData[type] != nil { return [] }
        return super.writingOptions(forType: type, pasteboard: pasteboard)
    }
}

/// 全パネル共有のファイル書き出しデリゲート（状態は provider が持つので単純）。
/// 実際の書き出しはドロップ確定後にバックグラウンドキューで呼ばれるため nonisolated。
nonisolated final class RowFilePromiseDelegate: NSObject, NSFilePromiseProviderDelegate {

    static let shared = RowFilePromiseDelegate()

    private let writeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.monokano.ukigami.filepromise"
        queue.qualityOfService = .userInitiated
        return queue
    }()

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                             fileNameForType fileType: String) -> String {
        let raw = (filePromiseProvider as? RowFilePromiseProvider)?.suggestedName ?? "item"
        return Self.sanitizedFileName(raw)
    }

    /// ファイル名に使えない文字を安全化する（表示名に "/"・":" を含む項目があるため）。
    static func sanitizedFileName(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "item" : cleaned
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                             writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        do {
            let data = (filePromiseProvider as? RowFilePromiseProvider)?.fileData ?? Data()
            try data.write(to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        writeQueue
    }
}

/// 書き出し UTI（Info.plist の UTExportedTypeDeclarations と一致させる）。
nonisolated enum UkigamiFileType {
    /// 確認項目 1 件（JSON）。
    static let checkupItem = "com.monokano.ukigami.checup9"
    static let checkupItemExtension = "checup9"
    /// 整形項目（検索置換ステップ）1 件（JSON）。
    static let formatItem = "com.monokano.ukigami.fmtitem9"
    static let formatItemExtension = "fmtitem9"
}
