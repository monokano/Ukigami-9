//
//  ColorWell.swift
//  Ukigami
//
//  AppKit の NSColorWell を SwiftUI に持ち込んだ色選択コントロール。
//
//  なぜ SwiftUI 標準の ColorPicker を使わないか:
//  ColorPicker は、カラーパネルを開いたまま別ウィンドウをアクティブにすると、束ねた
//  バインディングの色が黒（0,0,0）にリセットされる不具合がある（実機で再現確認）。
//  NSColorWell を target/action で包めば、実際にユーザーが色を変えたときだけ反映され、
//  ウィンドウの非アクティブ化や再描画で誤った値を書き込まない。
//  ※プログラムから well.color を設定しても action は発火しないため、書き戻しループは起きない。
//
//  カラーパネルの閉じ方（ユーザー要望 2026-06-29）:
//  - ウェルをクリックして OFF（非アクティブ）にしたら共有カラーパネルを閉じる。
//  - 設定ウィンドウを閉じたときも閉じる。
//  別のウェルへ切り替えた場合（A→B）はパネルを開いたままにしたいので、非アクティブ化のたびに
//  即閉じるのではなく、アクティブなウェルの登録簿を持ち、次ランループで「アクティブなウェルが
//  1つも無い」ときだけ閉じる（UkigamiColorWell）。
//

import SwiftUI
import AppKit

struct ColorWell: NSViewRepresentable {
    @Binding var color: Color
    /// SwiftUI の `.disabled(_:)` を NSColorWell に反映するため環境から受け取る。
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> NSColorWell {
        let well = UkigamiColorWell()
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        well.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        context.coordinator.parent = self
        // プログラムからの設定は action を発火しないので、ループにならない。
        let ns = NSColor(color)
        if well.color != ns { well.color = ns }
        // 自動色のときは無効化（淡色＋操作不可）にして、自動色をそのまま表示する。
        if well.isEnabled != isEnabled { well.isEnabled = isEnabled }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: ColorWell
        init(_ parent: ColorWell) { self.parent = parent }

        @objc func colorChanged(_ sender: NSColorWell) {
            parent.color = Color(nsColor: sender.color)
        }
    }
}

/// 非アクティブ化・所属ウィンドウのクローズで共有カラーパネルを閉じる NSColorWell。
final class UkigamiColorWell: NSColorWell {

    /// 生成された全ウェル（弱参照）。判定時に各ウェルの `isActive` を直接読むための一覧。
    private static let allWells = NSHashTable<UkigamiColorWell>.weakObjects()

    /// 所属ウィンドウの willClose 監視。
    private var windowCloseObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        UkigamiColorWell.allWells.add(self)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        UkigamiColorWell.allWells.add(self)
    }

    override func deactivate() {
        super.deactivate()
        // 自分が OFF になった後、アクティブなウェルが1つも無ければカラーパネルを閉じる。
        // 別ウェルへ切り替えた場合（A→B）は、次ランループ時点で B が isActive なので閉じない。
        // isActive を判定時に直接読むので、内部的な非アクティブ化の経路に依存しない。
        DispatchQueue.main.async {
            if Self.noWellActive { NSColorPanel.shared.orderOut(nil) }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
        guard let window else { return }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.handleWindowClose()
        }
    }

    /// 設定ウィンドウが閉じるとき: 自分を非アクティブにし、カラーパネルを閉じる。
    private func handleWindowClose() {
        if isActive { deactivate() }
        NSColorPanel.shared.orderOut(nil)
    }

    /// アクティブなウェルが1つも無いか。
    private static var noWellActive: Bool {
        allWells.allObjects.allSatisfy { !$0.isActive }
    }

    deinit {
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
    }
}
