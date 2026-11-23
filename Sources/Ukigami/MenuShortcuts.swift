//
//  MenuShortcuts.swift
//  Ukigami
//
//  メニューバーのキーボードショートカットのユーザー設定（モデル層）。
//  MainMenuBuilder.install() の最後に register(...) でメニューツリーを走査し、
//  固定コマンド（動的メニュー・隠し項目を除く）を「コマンドID → NSMenuItem」で登録する。
//
//  - コマンドIDはアクションのセレクタ名から自動導出し、tag（タブ切替）と
//    representedObject の文字（入力サブメニュー）で細分する＝メニュー構築側で
//    1項目ずつIDを振る必要がない（追加漏れも起きない）。
//    ⚠️ セレクタを改名すると保存済みの上書きがそのIDだけ迷子になる（実害＝既定に戻る。
//    上書き自体は UserDefaults に残るので、旧IDを消したいときは「すべて既定に戻す」）。
//  - 上書きは UserDefaults（Key.menuShortcutOverrides・JSON）へ保存し、
//    登録直後と変更時に NSMenuItem.keyEquivalent へ即時反映する。
//  - アプリメニュー・ヘルプメニューは変更対象外だが、⌘Q 等を奪わないよう
//    競合判定（conflictTitle）には「予約済み」として含める。
//  - 設定UIは ShortcutsSettingsView（環境設定「ショートカット」タブ）。
//

import AppKit
import SwiftUI
import Combine

@MainActor
final class MenuShortcuts: ObservableObject {

    static let shared = MenuShortcuts()
    private init() {}

    // MARK: - 型

    /// 1つのショートカット＝キー等価文字＋修飾キー。key が空文字＝割り当てなし。
    struct Spec: Codable, Equatable {
        var key: String
        var mods: UInt

        /// 保存・比較に使う修飾キー（fn・numericPad・capsLock 等は落とす）。
        static let storedModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        static let none = Spec(key: "", modifiers: [])

        init(key: String, modifiers: NSEvent.ModifierFlags) {
            self.key = key
            self.mods = modifiers.intersection(Self.storedModifiers).rawValue
        }

        var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: mods) }
        var isNone: Bool { key.isEmpty }
    }

    /// 設定可能な1コマンド。item は NSApp.mainMenu が保持している項目への参照。
    struct Command: Identifiable {
        let id: String
        /// ローカライズ済み表示名。サブメニュー内は「検索 ▸ 次を検索」のようにパスで表す。
        let title: String
        let defaultSpec: Spec
        let item: NSMenuItem
    }

    /// トップレベルメニュー1つぶんのコマンド群（設定UIのポップアップ単位）。
    struct Group: Identifiable {
        let id: Int
        let title: String
        let commands: [Command]
    }

    // MARK: - 状態

    @Published private(set) var groups: [Group] = []
    /// コマンドID → ユーザー上書き。既定と同じ値は持たない（setOverride が間引く）。
    @Published private(set) var overrides: [String: Spec] = [:]
    private var commandsByID: [String: Command] = [:]
    /// 変更対象外だが競合判定に含めるショートカット（アプリ・ヘルプメニュー）。
    private var reservedSpecs: [(title: String, spec: Spec)] = []

    var hasOverrides: Bool { !overrides.isEmpty }

    // MARK: - 登録（MainMenuBuilder.install() から一度だけ）

    /// メニューバー項目を走査してコマンドを登録し、保存済みの上書きを適用する。
    /// - Parameters:
    ///   - customizable: 設定対象のバー項目（ファイル〜ウインドウ）。
    ///   - reserved: 変更対象外だが競合判定に含めるバー項目（アプリ・ヘルプ）。
    ///   - excludedMenus: 中身が動的に組み変わるサブメニュー（最近使った項目・テーマ等）＝対象外。
    func register(customizable: [NSMenuItem], reserved: [NSMenuItem], excludedMenus: [NSMenu]) {
        var newGroups: [Group] = []
        var byID: [String: Command] = [:]
        for (index, barItem) in customizable.enumerated() {
            guard let menu = barItem.submenu else { continue }
            var commands: [Command] = []
            collectCommands(in: menu, path: [], excludedMenus: excludedMenus,
                            into: &commands, seen: &byID)
            newGroups.append(Group(id: index, title: barItem.title, commands: commands))
        }
        groups = newGroups
        commandsByID = byID

        reservedSpecs = []
        for barItem in reserved {
            guard let menu = barItem.submenu else { continue }
            collectReserved(in: menu, excludedMenus: excludedMenus)
        }

        overrides = Self.loadOverrides()
        for (id, spec) in overrides {
            guard let command = commandsByID[id] else { continue }   // 不明なIDは無視（保存は残す）
            Self.apply(spec, to: command.item)
        }
    }

    /// menu 以下の固定コマンドを収集する。隠し項目（⌥限定の開発用）・区切り線・
    /// 動的サブメニューは対象外。サブメニューはパスを積んで再帰する。
    private func collectCommands(
        in menu: NSMenu, path: [String], excludedMenus: [NSMenu],
        into commands: inout [Command], seen byID: inout [String: Command]
    ) {
        for item in menu.items {
            if item.isSeparatorItem || item.isHidden { continue }
            if let submenu = item.submenu {
                guard !excludedMenus.contains(where: { $0 === submenu }) else { continue }
                collectCommands(in: submenu, path: path + [item.title],
                                excludedMenus: excludedMenus, into: &commands, seen: &byID)
                continue
            }
            guard let id = Self.commandID(for: item), byID[id] == nil else { continue }
            let command = Command(
                id: id,
                title: (path + [item.title]).joined(separator: " ▸ "),
                defaultSpec: Spec(key: item.keyEquivalent,
                                  modifiers: item.keyEquivalentModifierMask),
                item: item)
            commands.append(command)
            byID[id] = command
        }
    }

    /// menu 以下のショートカット持ち項目を「予約済み」として収集する（競合判定用）。
    private func collectReserved(in menu: NSMenu, excludedMenus: [NSMenu]) {
        for item in menu.items {
            if let submenu = item.submenu {
                guard !excludedMenus.contains(where: { $0 === submenu }) else { continue }
                collectReserved(in: submenu, excludedMenus: excludedMenus)
                continue
            }
            guard !item.keyEquivalent.isEmpty else { continue }
            reservedSpecs.append((item.title,
                                  Spec(key: item.keyEquivalent,
                                       modifiers: item.keyEquivalentModifierMask)))
        }
    }

    /// コマンドID＝セレクタ名（＋tag・representedObject の文字で細分）。
    private static func commandID(for item: NSMenuItem) -> String? {
        guard let action = item.action else { return nil }
        var id = NSStringFromSelector(action)
        if item.tag != 0 { id += ".tag\(item.tag)" }
        if let text = item.representedObject as? String, !text.isEmpty {
            id += "." + text.unicodeScalars
                .map { String(format: "%04X", $0.value) }
                .joined(separator: "-")
        }
        return id
    }

    // MARK: - 参照・変更

    /// いま効いているショートカット（上書きがあれば上書き、なければ既定）。
    func effectiveSpec(for command: Command) -> Spec {
        overrides[command.id] ?? command.defaultSpec
    }

    /// ショートカットを割り当てる（Spec.none＝割り当てを外す）。既定と同じ値なら上書きを消す。
    /// メニューへは即時反映する。
    func setOverride(_ spec: Spec, for command: Command) {
        if spec == command.defaultSpec {
            overrides.removeValue(forKey: command.id)
        } else {
            overrides[command.id] = spec
        }
        Self.apply(effectiveSpec(for: command), to: command.item)
        Self.saveOverrides(overrides)
    }

    /// すべての上書きを消して既定へ戻す（不明IDの残骸も含めて全消去）。
    func resetAllToDefaults() {
        overrides = [:]
        for command in commandsByID.values {
            Self.apply(command.defaultSpec, to: command.item)
        }
        Self.saveOverrides(overrides)
    }

    /// command の現在の割り当てと同じキーを持つ他コマンドの表示名（無ければ nil）。
    /// 予約済み（アプリ・ヘルプメニュー）との重複も報告する。
    func conflictTitle(for command: Command) -> String? {
        let spec = effectiveSpec(for: command)
        guard !spec.isNone else { return nil }
        for group in groups {
            for other in group.commands where other.id != command.id {
                if effectiveSpec(for: other) == spec { return other.title }
            }
        }
        return reservedSpecs.first { $0.spec == spec }?.title
    }

    // MARK: - メニューへの反映・永続化

    private static func apply(_ spec: Spec, to item: NSMenuItem) {
        item.keyEquivalent = spec.key
        item.keyEquivalentModifierMask = spec.isNone ? [] : spec.modifierFlags
    }

    private static func loadOverrides() -> [String: Spec] {
        guard let data = UserDefaults.standard
                .data(forKey: UkigamiSettings.Key.menuShortcutOverrides),
              let decoded = try? JSONDecoder().decode([String: Spec].self, from: data)
        else { return [:] }
        return decoded
    }

    private static func saveOverrides(_ overrides: [String: Spec]) {
        let defaults = UserDefaults.standard
        if overrides.isEmpty {
            defaults.removeObject(forKey: UkigamiSettings.Key.menuShortcutOverrides)
        } else if let data = try? JSONEncoder().encode(overrides) {
            defaults.set(data, forKey: UkigamiSettings.Key.menuShortcutOverrides)
        }
    }

    // MARK: - 表示

    /// 設定UI用の表示文字列（例: "⇧⌘S"）。修飾キーの並びは macOS 慣例の ⌃⌥⇧⌘。
    static func displayString(for spec: Spec) -> String {
        guard !spec.isNone else { return "" }
        var result = ""
        let flags = spec.modifierFlags
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + keyLabel(for: spec.key)
    }

    /// キー等価文字の表示名。機能キーは記号（↩⇥⌫、F1〜F19 等）へ置き換える。
    private static func keyLabel(for key: String) -> String {
        guard let scalar = key.unicodeScalars.first else { return "" }
        switch scalar.value {
        case 0x0D: return "↩"
        case 0x03: return "⌤"
        case 0x09: return "⇥"
        case 0x1B: return "⎋"
        case 0x08, 0x7F: return "⌫"
        case 0x20: return String(localized: "Space")
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF716: return "F\(scalar.value - 0xF704 + 1)"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        default: return key.uppercased()
        }
    }
}
