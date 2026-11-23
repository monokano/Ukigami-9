//
//  FocusBlurTextField.swift
//  Ukigami
//
//  AppKit の NSTextField を SwiftUI に持ち込んだ単一行テキストフィールド。
//
//  なぜ SwiftUI 標準の TextField を使わないか:
//  - Tab / Shift-Tab で「フォーカスを外す」挙動が欲しいが、SwiftUI で Tab を捕捉する
//    `.onKeyPress` は macOS 14+。本アプリの deployment target は 13.5 なので使えない。
//    NSTextField なら delegate の `control(_:textView:doCommandBy:)` で `insertTab:` を捕まえ、
//    `makeFirstResponder(nil)` でどこにもフォーカスがない状態にできる。
//  - プレースホルダを「クリック（フォーカス取得）で消す」動きも、編集開始/終了で
//    placeholderString を付け替えて実現する（標準 TextField は入力開始まで消えない）。
//
//  挙動:
//  - Tab / Shift-Tab … フォーカスを外す（第一応答者を解除）。
//  - Return … `onSubmit` を呼ぶ（文字は保持。フォーカスは外さない）。
//  - プレースホルダ … フォーカス取得中は非表示（クリックで消える）。入力は左寄せ。
//  - `.disabled(_:)` は環境の isEnabled から反映する。
//

import SwiftUI
import AppKit

struct FocusBlurTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    /// 枠・背景を描くか（true = 標準の角丸ベゼル／false = 枠なし。呼び出し側で pill 等を敷く用）。
    var bordered: Bool = true
    /// フォント。既定はコントロールサイズに合わせたシステムフォント。
    var font: NSFont? = nil
    /// Return（改行）で呼ばれる。
    var onSubmit: () -> Void = {}

    /// SwiftUI の `.disabled(_:)` を NSTextField に反映するため環境から受け取る。
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.stringValue = text
        field.placeholderString = placeholder
        field.alignment = .natural          // 左端から（LTR は左寄せ）
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.wraps = false
        field.cell?.isScrollable = true

        field.isBezeled = bordered
        field.isBordered = bordered
        field.bezelStyle = .roundedBezel
        field.drawsBackground = bordered
        field.backgroundColor = bordered ? .textBackgroundColor : .clear
        field.focusRingType = bordered ? .default : .none
        field.controlSize = bordered ? .regular : .small
        field.font = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize(for: field.controlSize))

        // 横方向は広がってほしい（行内で余白を埋める）。
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        // 編集中（フォーカスあり）はプレースホルダを消す。
        field.placeholderString = context.coordinator.isEditing ? "" : placeholder
        if field.isEnabled != isEnabled { field.isEnabled = isEnabled }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FocusBlurTextField
        /// 編集中（フォーカスあり）か。プレースホルダの表示切替に使う。
        var isEditing = false

        init(_ parent: FocusBlurTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            isEditing = true
            // クリック（フォーカス取得）でプレースホルダを消す。
            (obj.object as? NSTextField)?.placeholderString = ""
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            isEditing = false
            (obj.object as? NSTextField)?.placeholderString = parent.placeholder
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true    // ビープ抑止。フォーカスは保持。
            case #selector(NSResponder.insertTab(_:)),
                 #selector(NSResponder.insertBacktab(_:)):
                // 次のフィールドへ送らず、どこにもフォーカスがない状態にする。
                control.window?.makeFirstResponder(nil)
                return true
            default:
                return false
            }
        }
    }
}
