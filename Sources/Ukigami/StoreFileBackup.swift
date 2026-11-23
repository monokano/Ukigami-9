//
//  StoreFileBackup.swift
//  Ukigami
//
//  読めなかった保存ファイルを、既定での初期化に上書きされる前に退避する（ステップ333）。
//  整形セット（FormattingSets.json）・ストック（Stock.json）・チェックリスト（Checkup.json）で共通。
//
//  「黙って消さない」原則（CheckupStore 冒頭）を3つのストアに揃えるためのもの。ステップ333 までは
//  整形セットとストックが**読めないファイルを何も残さず既定で上書き**していた＝ステップが1つでも
//  読めなければ（種別の改名・削除をしたビルド、古いビルドの起動、ファイルの破損）全部が消えていた。
//
//  既定に戻したことはアラートで知らせる（ステップ334）＝退避しても気づけなければ、ある日セットが
//  既定に戻っている理由が分からない。表示はストアの読み込みが終わってから（次のランループ）。
//

import AppKit

nonisolated enum StoreFileBackup {

    /// 既定に戻したデータの種類（アラートの1文目を選ぶ）。
    enum DataKind {
        case formattingSets
        case stock
        case checklists

        var resetSentence: String {
            switch self {
            case .formattingSets:
                return String(localized: "The formatting sets file could not be read, so the formatting sets were reset to the defaults.")
            case .stock:
                return String(localized: "The Stock file could not be read, so the Stock was reset to the defaults.")
            case .checklists:
                return String(localized: "The checklists file could not be read, so the checklists were reset to the defaults.")
            }
        }
    }

    /// 読めなかった `url` を退避し、既定に戻したことのアラートを予約する。ファイルが無ければ（＝初回）何もしない。
    /// 呼び出し側はこのあと既定を展開して保存する。
    @MainActor
    static func backUpAndNotify(_ kind: DataKind, fileAt url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        notifyReset(kind, keptAs: backUpUnreadableFile(at: url))
    }

    /// 既定に戻したことのアラートを予約する（退避は呼び出し側で済ませたとき。`backup` が nil＝残せなかった）。
    /// 複数あれば順に出す。
    @MainActor
    static func notifyReset(_ kind: DataKind, keptAs backup: URL?) {
        pendingNotices.append((kind, backup))
        guard !isPresentingNotices else { return }
        isPresentingNotices = true
        // ストアの初期化（シングルトン生成の途中）でモーダルを出さない＝次のランループへ送る
        DispatchQueue.main.async { presentNextNotice() }
    }

    @MainActor private static var pendingNotices: [(kind: DataKind, backup: URL?)] = []
    @MainActor private static var isPresentingNotices = false

    @MainActor
    private static func presentNextNotice() {
        guard !pendingNotices.isEmpty else {
            isPresentingNotices = false
            return
        }
        let (kind, backup) = pendingNotices.removeFirst()
        let keptSentence = backup.map {
            String(localized: "The file that could not be read was kept as “\($0.lastPathComponent)”.")
        } ?? String(localized: "The file that could not be read could not be kept.")
        let title = String(localized: "Saved data could not be read")
        let message = kind.resetSentence + "\n" + keptSentence
        // 先頭が既定ボタン。退避できたときは退避先を見せる側を既定にする（保存失敗の［互換性チェック］と同じ考え）。
        var buttons = [String(localized: "OK")]
        if backup != nil { buttons.insert(String(localized: "Show in Finder"), at: 0) }
        let finish: (Int) -> Void = { index in
            if let backup, index == 0 {
                NSWorkspace.shared.activateFileViewerSelecting([backup])
            }
            presentNextNotice()
        }
        // 手前のウインドウ（パネル含む）があればシートで出す＝アプリモーダルにして全パネルを沈めない。
        // シート表示中のウインドウには重ねられないので、そのときと窓が無いとき（起動直後）はアプリモーダル。
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.isVisible, window.attachedSheet == nil {
            UkigamiAlert.beginSheet(on: window, title: title, message: message,
                                    buttons: buttons, completion: finish)
        } else {
            finish(UkigamiAlert.run(title: title, message: message, buttons: buttons))
        }
    }

    /// `url` のファイルを同じフォルダへ `<名前>.unreadable_yyyyMMdd_HHmmss.<拡張子>` で複製する。
    /// 名前は毎回違う＝何度失敗しても前の退避を潰さない（同じ秒に重なったら `_2`, `_3` … を足す）。
    /// ファイルが無ければ何もしない（＝初回起動）。結果は NSLog に残す（UI には出さない）。
    /// - Returns: 退避先。ファイルが無い・複製に失敗したときは nil。
    @discardableResult
    static func backUpUnreadableFile(at url: URL, now: Date = Date()) -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
            + ".unreadable_" + formatter.string(from: now)
        let pathExtension = url.pathExtension
        func candidate(_ name: String) -> URL {
            let file = folder.appendingPathComponent(name)
            return pathExtension.isEmpty ? file : file.appendingPathExtension(pathExtension)
        }

        var destination = candidate(base)
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = candidate("\(base)_\(suffix)")
            suffix += 1
        }
        do {
            try fileManager.copyItem(at: url, to: destination)
            NSLog("StoreFileBackup: backed up unreadable \(url.lastPathComponent) to \(destination.lastPathComponent)")
            return destination
        } catch {
            NSLog("StoreFileBackup: failed to back up \(url.lastPathComponent): \(error)")
            return nil
        }
    }
}
