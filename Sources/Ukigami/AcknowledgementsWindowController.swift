//
//  AcknowledgementsWindowController.swift
//  Ukigami
//
//  謝辞ウィンドウ（ヘルプメニュー「謝辞…」）。同梱フォントのクレジットと
//  SIL OFL 1.1 のライセンス全文（バンドル内 SourceHanCodeJP-LICENSE.txt）を
//  読み取り専用で表示する。
//   - 当初は About パネルの Credits 領域（Credits.rtf）に出したが、体裁を
//     制御できず見た目が今ひとつだったため自前ウィンドウへ分離（ユーザー要望 2026-07-08）。
//   - 体裁は左揃え（中央揃えはユーザー却下）。ライセンス原文は法的文書のため英語のまま。
//   - ウィンドウは1枚だけ作って使い回す（isReleasedWhenClosed = false）。
//

import AppKit

@MainActor
final class AcknowledgementsWindowController: NSWindowController {

    private static var shared: AcknowledgementsWindowController?

    /// 謝辞ウィンドウを表示する（無ければ作る）。
    static func show() {
        let controller = shared ?? AcknowledgementsWindowController()
        shared = controller
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = String(localized: "Acknowledgements")
        self.init(window: window)

        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.textContainerInset = NSSize(width: 16, height: 16)
            textView.textStorage?.setAttributedString(Self.content())
        }
        window.contentView = scroll
        window.center()
    }

    // MARK: - 表示内容

    /// 謝辞本文（左揃え）。フォント名＋著作権表示のあと、ライセンス全文を続ける。
    private static func content() -> NSAttributedString {
        let result = NSMutableAttributedString()

        let headAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
        ]
        let licenseAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        result.append(NSAttributedString(string: "Source Han Code JP\n", attributes: headAttrs))
        result.append(NSAttributedString(
            string: "Copyright 2015 Adobe Systems Incorporated.\n"
                  + "Licensed under the SIL Open Font License, Version 1.1.\n",
            attributes: bodyAttrs
        ))

        if let url = Bundle.main.url(forResource: "SourceHanCodeJP-LICENSE", withExtension: "txt"),
           let license = try? String(contentsOf: url, encoding: .utf8) {
            result.append(NSAttributedString(string: "\n", attributes: bodyAttrs))
            result.append(NSAttributedString(
                string: license.trimmingCharacters(in: .whitespacesAndNewlines),
                attributes: licenseAttrs
            ))
        }
        return result
    }
}
