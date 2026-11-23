//
//  ClipboardWhitespaceWarning.swift
//  Ukigami
//
//  編集ウインドウでコピー／カットしたテキストの先頭・末尾に空白文字（改行を含む）があるとき警告する。
//  主目的は「行全体を選んでコピーして末尾に改行が入った」ことに気づかせること＝**末尾の改行1個でも警告する**
//  （ユーザー決定 2026-11-04）。
//
//  仕様:
//  - ON/OFF は「ツール」メニューの「クリップボードのテキストがトリム可能なら警告」（⇧⌘D・既定 OFF）。
//    頻繁に切り替えると分かったため設定から移した（ステップ372）。切り替えた時点のクリップボードは判定しない
//    ＝次のコピー／カットから（ユーザー決定 2026-11-05）。
//  - 対象は UkigamiNSTextView の copy／cut（⌘C・⌘X・右クリック・「選択でコピー」はすべてここを通る）。
//    コードポイントパネルは空白文字をわざとコピーすることがあるため、各パネルの入力欄とともに対象外。
//  - テキストが空白文字だけのときは警告しない（ステップ372）。わざと空白をコピーしたと考えられるため。
//  - 自動では消えない。「閉じる」（Esc でも可）、「削除」（Return でも可）、⌘D、ウインドウを閉じる、問題のないコピー、メニューで OFF にしたときに閉じる。
//  - 警告は1つだけ。別のウインドウで警告が出たらそちらへ移る。
//  - タイトルバーの直下から、ウインドウの左右中央に出るポップオーバー（ユーザー決定 2026-11-04）。
//    アンカーはタイトルバー内のビューではなく contentLayoutRect の上端＝タブバーや全画面でも本文のすぐ上を指す。
//

import AppKit

// MARK: - 判定（トリムと共通の空白文字の定義）

enum ClipboardWhitespace {
    /// 空白1個ぶん＝浮紙の空白文字定数 `FormattingTables.defaultWhitespaces`（PCRE2 の文字クラス）に
    /// **改行・行分離子も足したもの**（定数はこれらを含まないため、ここで補う）：
    /// LF(000A)・CR(000D)・VT(000B)・FF(000C)・NEL(0085)・LINE SEPARATOR(2028)・
    /// PARAGRAPH SEPARATOR(2029)。定数と合わせて Unicode の White_Space を網羅する。
    private static let whitespaceUnit: String = {
        let lineBreaks = "[\\r\\n\\x{000B}\\x{000C}\\x{0085}\\x{2028}\\x{2029}]"
        return "(?:\(FormattingTables.defaultWhitespaces)|\(lineBreaks))"
    }()

    /// 先頭側（\A の直後）・末尾側（\z の直前）に連なる空白にマッチするパターン（トリム用）。
    static var trimPattern: String { "\\A\(whitespaceUnit)+|\(whitespaceUnit)+\\z" }

    private static let singleWhitespace = try? PCRE2Regex(pattern: "\\A\(whitespaceUnit)\\z")

    /// 詳細に出すコードポイントの上限（先頭・末尾それぞれ）。超えた分は「…」で省略する。
    static let displayLimit = 4

    struct Finding: Equatable {
        /// 先頭・末尾に連なる空白（テキスト内の順）。それぞれ最大 displayLimit+1 個まで＝超過の判定用。
        var leading: [UnicodeScalar]
        var trailing: [UnicodeScalar]
    }

    /// 先頭・末尾に空白が無い、またはテキストが空白だけなら nil。
    /// 先頭・末尾から数えるだけで、空白だけかの判定も最初の非空白で止まるので、通常のテキストなら巨大でも負荷は増えない。
    static func inspect(_ text: String) -> Finding? {
        func run<S: Sequence>(_ scalars: S) -> [UnicodeScalar] where S.Element == UnicodeScalar {
            var found: [UnicodeScalar] = []
            for scalar in scalars {
                guard isWhitespace(scalar) else { break }
                found.append(scalar)
                if found.count > displayLimit { break }
            }
            return found
        }
        let leading = run(text.unicodeScalars)
        let trailing = run(text.unicodeScalars.reversed())
        if leading.isEmpty && trailing.isEmpty { return nil }
        // 先頭が空白でなければ「空白だけ」ではありえないので、全体を調べるのは先頭が空白のときだけ。
        if !leading.isEmpty && text.unicodeScalars.allSatisfy({ isWhitespace($0) }) { return nil }
        return Finding(leading: leading, trailing: trailing.reversed())
    }

    private static func isWhitespace(_ scalar: UnicodeScalar) -> Bool {
        let match = try? singleWhitespace?.firstMatch(in: String(scalar))
        return match != nil
    }

    /// 「U+0020 U+000A」形式。上限を超えたら末尾に「…」。
    static func displayString(_ scalars: [UnicodeScalar]) -> String {
        var parts = scalars.prefix(displayLimit).map { String(format: "U+%04X", $0.value) }
        if scalars.count > displayLimit { parts.append("…") }
        return parts.joined(separator: " ")
    }
}

// MARK: - 警告ポップオーバー

/// 浮紙が背面にあるときも1クリックで押せるボタン（警告は他アプリの作業中も出たまま）。
private final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ClipboardWhitespaceWarning: NSObject {
    static let shared = ClipboardWhitespaceWarning()

    private enum Metrics {
        static let width: CGFloat = 400
        static let padding: CGFloat = 14
        static let buttonWidth: CGFloat = 80
    }

    private var popover: NSPopover?
    private weak var parent: NSWindow?
    /// 警告を出した時点のクリップボード。トリムの前に照合する（自動で消えないため、
    /// 他アプリで別のものをコピーした後に押されることがある＝無関係な内容を書き換えない）。
    private var warnedChangeCount = 0

    /// コピー／カットの直後に呼ぶ。`previousChangeCount` から変わっていなければ何もコピーされていない。
    func textWasCopied(in window: NSWindow?, previousChangeCount: Int) {
        guard UkigamiSettings.warnClipboardWhitespace else { return }
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != previousChangeCount else { return }
        guard let window, let text = pasteboard.string(forType: .string),
              let finding = ClipboardWhitespace.inspect(text) else {
            close()
            return
        }
        warnedChangeCount = pasteboard.changeCount
        show(finding, on: window)
    }

    func close() {
        NotificationCenter.default.removeObserver(self)
        popover?.close()
        popover = nil
        parent = nil
    }

    private func show(_ finding: ClipboardWhitespace.Finding, on window: NSWindow) {
        let controller = NSViewController()
        controller.view = makeContent(finding)
        // 同じウインドウで出ているなら中身だけ差し替える（選択でコピーで続けて出ても点滅させない）。
        if let popover, parent === window, popover.isShown {
            popover.contentViewController = controller
            return
        }
        close()
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = controller
        self.popover = popover
        parent = window

        let center = NotificationCenter.default
        let selector = #selector(syncWithParent)
        center.addObserver(self, selector: selector, name: NSWindow.didResizeNotification, object: window)
        center.addObserver(self, selector: selector, name: NSWindow.didMiniaturizeNotification, object: window)
        center.addObserver(self, selector: selector, name: NSWindow.didDeminiaturizeNotification, object: window)
        // タブの切り替え（どのウインドウがメインになるかで分かる）に追従。
        center.addObserver(self, selector: selector, name: NSWindow.didBecomeMainNotification, object: nil)
        center.addObserver(self, selector: #selector(keyWindowChanged), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(parentWillClose), name: NSWindow.willCloseNotification, object: window)
        center.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: nil)
        syncWithParent()
    }

    /// 親の状態に合わせて位置と表示を揃える。隠れたタブやしまわれたウインドウの上には出さない。
    @objc private func syncWithParent() {
        guard let popover, let parent, let anchor = parent.contentView else { return }
        let isSelectedTab = parent.tabGroup.map { $0.selectedWindow === parent } ?? true
        guard parent.isVisible, !parent.isMiniaturized, isSelectedTab else {
            popover.close()
            return
        }
        // 本文領域の上端・左右中央を指す（座標系は contentView が flipped かどうかで変わる）。
        let layout = anchor.convert(parent.contentLayoutRect, from: nil)
        let rect = NSRect(x: layout.midX - 0.5, y: anchor.isFlipped ? layout.minY : layout.maxY - 1,
                          width: 1, height: 1)
        if popover.isShown {
            popover.positioningRect = rect
        } else {
            popover.show(relativeTo: rect, of: anchor, preferredEdge: anchor.isFlipped ? .maxY : .minY)
        }
    }

    /// ポップオーバーの余白をクリックするとキーを取られ、本文へ入力できなくなるので親へ返す。
    @objc private func keyWindowChanged(_ notification: Notification) {
        guard let parent, let window = notification.object as? NSWindow,
              window === popover?.contentViewController?.view.window else { return }
        DispatchQueue.main.async { parent.makeKey() }
    }

    @objc private func parentWillClose() {
        close()
    }

    @objc private func defaultsChanged() {
        if !UkigamiSettings.warnClipboardWhitespace { close() }
    }

    @objc private func closePressed() {
        close()
    }

    /// 警告が出ているウインドウの本文で Return が押されたら「削除」として扱い、true を返す。
    /// キーを取らないポップオーバーなので、Return は本文側（UkigamiNSTextView.keyDown）から受ける。
    func handleReturnKey(in window: NSWindow?) -> Bool {
        guard let popover, popover.isShown, parent === window else { return false }
        deletePressed()
        return true
    }

    /// 警告が出ているウインドウの本文で Esc が押されたら「閉じる」として扱い、true を返す。
    func handleEscapeKey(in window: NSWindow?) -> Bool {
        guard let popover, popover.isShown, parent === window else { return false }
        close()
        return true
    }

    @objc private func deletePressed() {
        if NSPasteboard.general.changeCount == warnedChangeCount {
            MenuActions.shared.trimClipboardText(nil)
        }
        close()
    }

    // MARK: 組み立て

    private func makeContent(_ finding: ClipboardWhitespace.Finding) -> NSView {
        // 警告アイコンはアラートと同じ配色（黄色に黒の「!」。ステップ365）。
        let config = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black, .systemYellow]))
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                                              accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage())
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let heading = NSTextField(wrappingLabelWithString: Self.headingText(finding))
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        heading.preferredMaxLayoutWidth = Metrics.width - Metrics.padding * 2 - 44

        var detailLines: [String] = []
        if !finding.leading.isEmpty {
            let codepoints = ClipboardWhitespace.displayString(finding.leading)
            detailLines.append(String(localized: "Start: \(codepoints)"))
        }
        if !finding.trailing.isEmpty {
            let codepoints = ClipboardWhitespace.displayString(finding.trailing)
            detailLines.append(String(localized: "End: \(codepoints)"))
        }
        let details = NSStackView(views: detailLines.map { line in
            let label = NSTextField(labelWithString: line)
            label.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            label.textColor = .secondaryLabelColor
            return label
        })
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 2

        // アイコンは見出しと詳細の2段にまたがる（アラートと同じ、左にアイコン列の構成）。
        let texts = NSStackView(views: [heading, details])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 6
        let top = NSStackView(views: [icon, texts])
        top.alignment = .top
        top.spacing = 10

        let closeButton = makeButton(String(localized: "Close"), action: #selector(closePressed))
        let deleteButton = makeButton(String(localized: "Delete"), action: #selector(deletePressed))
        // keyEquivalent は使わない＝キーにならないウインドウでは Return が届かず、青くもならないため。
        deleteButton.bezelColor = .controlAccentColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [spacer, closeButton, deleteButton])
        buttons.spacing = 8

        let stack = NSStackView(views: [top, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: Metrics.padding, left: Metrics.padding,
                                        bottom: Metrics.padding, right: Metrics.padding)
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: Metrics.width),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -Metrics.padding * 2),
        ])
        return stack
    }

    /// 幅は Auto Layout の alignment rect 基準＝ベゼルの見た目の幅が 80pt になる（frame 基準ではない）。
    /// キーボードフォーカスを受けないようにする＝表示してもカーソルは本文に残る。
    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let button = FirstMouseButton(title: title, target: self, action: action)
        button.refusesFirstResponder = true
        button.widthAnchor.constraint(equalToConstant: Metrics.buttonWidth).isActive = true
        return button
    }

    private static func headingText(_ finding: ClipboardWhitespace.Finding) -> String {
        switch (!finding.leading.isEmpty, !finding.trailing.isEmpty) {
        case (true, true):  return String(localized: "Copied text starts and ends with whitespace.")
        case (true, false): return String(localized: "Copied text starts with whitespace.")
        default:            return String(localized: "Copied text ends with whitespace.")
        }
    }
}
