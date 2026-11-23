//
//  SettingsWindowController.swift
//  Ukigami
//
//  環境設定ウィンドウ（⌘,）。SettingsView を NSHostingController でホストし、
//  タブ切替は AppKit の NSToolbar（環境設定スタイル＝ツールバーアイコン方式）で駆動する。
//
//  - 旧 SwiftUI Settings scene は TabView を自動でツールバー化していたが、NSHostingController で
//    ホストすると素のタブ（セグメント）表示になってしまう。そこで本物の NSToolbar
//    （selectable アイテム＋ toolbarStyle = .preference）を付け、選択を SettingsTabState 経由で
//    SwiftUI 側へ伝える方式にした（ユーザー要望 2026-07-02）。
//  - サイズ: NSHostingController.sizingOptions = .preferredContentSize で、SwiftUI 側が決める
//    理想サイズ（タブ切替による高さ変化を含む）へウィンドウが追従する。高さの実測・即時反映
//    ロジックは SettingsView 内（従来どおり）。
//  - 位置: 非表示から表示するたびに、画面（メニューバー／Dock を除く可視領域）の左上へ寄せる。
//    ⚠️ **必ず makeKeyAndOrderFront の「前」に置く**。ウィンドウは contentRect の原点 (0,0)＝
//    画面座標では**左下隅**で生成されるので、出してから動かすと左下が一瞬見えてチラつく。
//    旧実装は SettingsView 内蔵の SettingsWindowPositioner（didBecomeKey 通知で移動）だったため
//    構造的に order-front より後にしか走れず、この症状が出ていた（2026-08-27 に本体へ移して解消）。
//  - ウィンドウタイトルは選択中のタブ名（システム環境設定と同じ流儀）。
//  - ウィンドウは 1 枚だけ作って使い回す（isReleasedWhenClosed = false）。
//

import AppKit
import SwiftUI
import Combine

/// ツールバー（AppKit）と SettingsView（SwiftUI）が共有するタブ選択状態。
@MainActor
final class SettingsTabState: ObservableObject {
    @Published var selection: Int = 0
}

@MainActor
final class SettingsWindowController: NSWindowController {

    private static var shared: SettingsWindowController?

    private let tabState = SettingsTabState()

    private struct Tab {
        let identifier: NSToolbarItem.Identifier
        let label: String
        let symbol: String
    }

    private let tabs: [Tab] = [
        // 旧「Files」タブは開く／保存の2タブへ分割（ユーザー指示 2026-08-25）。
        Tab(identifier: NSToolbarItem.Identifier("open"),
            label: String(localized: "Open"), symbol: "doc"),
        Tab(identifier: NSToolbarItem.Identifier("save"),
            label: String(localized: "Save"), symbol: "square.and.arrow.down"),
        Tab(identifier: NSToolbarItem.Identifier("appearance"),
            label: String(localized: "Appearance"), symbol: "paintpalette"),
        Tab(identifier: NSToolbarItem.Identifier("invisibles"),
            label: String(localized: "Invisible Characters"), symbol: "paragraphsign"),
        Tab(identifier: NSToolbarItem.Identifier("tools"),
            label: String(localized: "Tools"), symbol: "wrench.and.screwdriver"),
        Tab(identifier: NSToolbarItem.Identifier("shortcuts"),
            label: String(localized: "Shortcuts"), symbol: "keyboard"),
    ]

    /// 設定ウィンドウを表示する（無ければ作る）。
    /// - **表示前に**左上へ置いてから order-front する（順序が逆だとチラつく＝冒頭の注記）。
    static func show() {
        let controller = shared ?? SettingsWindowController()
        shared = controller
        controller.positionAtTopLeftIfNeeded()
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// **非表示のときだけ**、可視領域の左上へ寄せる（ステップ14 の「表示するときだけ左上」要件）。
    /// - 表示中なら何もしない＝開いている間に手で動かした位置を勝手に戻さない。
    ///   閉じる→再度 ⌘, では非表示を経由するので、次に出すとき改めて左上へ戻る。
    /// - 置く前に `layoutIfNeeded()` でレイアウトを走らせ、SwiftUI が決めた高さを確定させてから
    ///   y を計算する（高さが未確定のまま置くと上端がずれる）。表示後に高さが変わる場合も
    ///   `setContentSize` は**左上を固定**して伸縮するので、上端は動かず下へ伸びるだけ。
    /// - 画面は **`NSScreen.main`（キーウィンドウのある＝作業中のディスプレイ）を優先**する
    ///   （ユーザー判断 2026-08-27）。`window.screen` を優先すると、一度置かれた画面に貼り付いて
    ///   サブディスプレイで作業していてもメインディスプレイに出てしまうため。
    private func positionAtTopLeftIfNeeded() {
        guard let window, !window.isVisible else { return }
        window.layoutIfNeeded()
        guard let screen = NSScreen.main ?? window.screen ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: visible.minX, y: visible.maxY - window.frame.height))
    }

    private convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false   // 閉じてもインスタンスを保持（⌘, で再表示）
        self.init(window: window)

        // SwiftUI の理想サイズ（幅 460・タブ内容に応じた高さ）へウィンドウを追従させる。
        let hosting = NSHostingController(rootView: SettingsView(tabState: tabState))
        hosting.sizingOptions = .preferredContentSize
        window.contentViewController = hosting

        // 環境設定スタイルのツールバー（アイコンで選択）。
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .preference
        toolbar.selectedItemIdentifier = tabs[0].identifier
        window.title = tabs[0].label
    }

    @objc private func selectTab(_ sender: NSToolbarItem) {
        guard let index = tabs.firstIndex(where: { $0.identifier == sender.itemIdentifier }) else { return }
        tabState.selection = index
        window?.title = tabs[index].label
    }
}

extension SettingsWindowController: NSToolbarDelegate {

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = tabs.first(where: { $0.identifier == itemIdentifier }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.label
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.label)
        item.target = self
        item.action = #selector(selectTab(_:))
        return item
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        tabs.map(\.identifier)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        tabs.map(\.identifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        tabs.map(\.identifier)
    }
}
