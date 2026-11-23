//
//  ShortcutsSettingsView.swift
//  Ukigami
//
//  環境設定「ショートカット」タブ。メニューは上部のポップアップで切り替え、
//  選んだメニューの固定コマンドを「コマンド名＋ショートカット欄」で一覧する。
//
//  - 行間: grouped Form の行は縦インセット・最小行高では詰まらない（QUIRKS 2026-08-10）ため、
//    全行を1つの listRow に VStack(spacing: 0)＋Divider でまとめ、行ピッチを自前制御する。
//  - 記録: ショートカット欄をクリックすると待受け状態（青枠）になり、次のキー入力を
//    NSEvent ローカルモニタで捕捉して割り当てる。Esc＝キャンセル、⌫（修飾なし）＝割り当てを外す。
//    修飾キー（⌘⌃⌥）なしの割り当ては Fキー以外受け付けない（素のタイプと衝突するため）。
//  - 競合: 同じキーが他コマンド（アプリ・ヘルプメニュー含む）と重複したら行の下に赤字で示す。
//    割り当て自体は妨げない（先に表示された項目が優先される＝ユーザーがどちらかを変える）。
//

import SwiftUI
import AppKit
import Combine

struct ShortcutsSettingsView: View {
    @ObservedObject private var shortcuts = MenuShortcuts.shared
    @State private var selectedGroupID = 0

    /// 行間を詰めるための listRow インセット（grouped Form の既定より狭い）。
    private let rowInsets = EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12)

    private var selectedGroup: MenuShortcuts.Group? {
        shortcuts.groups.first { $0.id == selectedGroupID } ?? shortcuts.groups.first
    }

    var body: some View {
        Form {
            Section {
                Picker("Menu", selection: $selectedGroupID) {
                    ForEach(shortcuts.groups) { group in
                        Text(group.title).tag(group.id)
                    }
                }
                .listRowInsets(rowInsets)
            }
            Section {
                if let group = selectedGroup {
                    VStack(spacing: 0) {
                        ForEach(Array(group.commands.enumerated()), id: \.element.id) { index, command in
                            if index > 0 { Divider() }
                            CommandRowView(command: command)
                        }
                    }
                    .listRowInsets(rowInsets)
                }
            }
            Section {
                HStack {
                    Text("Click a shortcut field, then press the new keys.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore All Defaults") {
                        shortcuts.resetAllToDefaults()
                    }
                    .disabled(!shortcuts.hasOverrides)
                }
                .listRowInsets(rowInsets)
            }
        }
        .formStyle(.grouped)
    }
}

/// 一覧の1行＝コマンド名（左）＋ショートカット欄（右）。競合があれば下に赤字で示す。
private struct CommandRowView: View {
    @ObservedObject private var shortcuts = MenuShortcuts.shared
    let command: MenuShortcuts.Command

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(command.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                ShortcutRecorderField(command: command)
            }
            if let conflict = shortcuts.conflictTitle(for: command) {
                Text("Conflicts with “\(conflict)”")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 3)
    }
}

/// ショートカット欄。クリックで記録待ち（青枠）になり、次のキー入力を割り当てる。
/// ホバー中は左に ⊗（割り当てを外す）を出す。
private struct ShortcutRecorderField: View {
    @ObservedObject private var shortcuts = MenuShortcuts.shared
    @ObservedObject private var recorder = ShortcutRecorder.shared
    let command: MenuShortcuts.Command
    @State private var isHovering = false

    private var isRecording: Bool { recorder.activeID == command.id }
    private var spec: MenuShortcuts.Spec { shortcuts.effectiveSpec(for: command) }

    var body: some View {
        HStack(spacing: 4) {
            if isHovering && !isRecording && !spec.isNone {
                Button {
                    shortcuts.setOverride(.none, for: command)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            field
        }
        .onHover { isHovering = $0 }
        .onDisappear {
            if isRecording { recorder.stop() }   // メニュー切替・ウィンドウを閉じたら記録も終える
        }
    }

    @ViewBuilder private var field: some View {
        if isRecording {
            Text("Press keys…")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(Color.accentColor, lineWidth: 2)
                )
                .onTapGesture { recorder.stop() }   // もう一度クリック＝キャンセル
        } else {
            Group {
                if spec.isNone {
                    Text("None").foregroundStyle(.tertiary)
                } else {
                    Text(MenuShortcuts.displayString(for: spec))
                }
            }
            .font(.body)
            .frame(minWidth: 46)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(Color(nsColor: .separatorColor))
            )
            .contentShape(Rectangle())
            .onTapGesture { recorder.start(command) }
        }
    }
}

/// 記録待ちの実体（アプリ全体で同時に1欄だけ）。キー入力はローカルモニタで捕捉し、
/// nil を返して飲み込む＝記録中のキーでメニュー動作やビープを起こさない。
@MainActor
private final class ShortcutRecorder: ObservableObject {

    static let shared = ShortcutRecorder()
    private init() {}

    @Published private(set) var activeID: String?
    private var command: MenuShortcuts.Command?
    private var monitor: Any?

    func start(_ command: MenuShortcuts.Command) {
        stop()
        self.command = command
        activeID = command.id
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            self.handle(event)
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        command = nil
        activeID = nil
    }

    private func handle(_ event: NSEvent) {
        guard let command else { return }
        // Esc＝キャンセル（Esc の割り当ては受け付けない＝キャンセル操作と両立できないため）。
        if event.keyCode == 53 { stop(); return }

        guard let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first else {
            NSSound.beep(); return
        }
        let flags = event.modifierFlags.intersection(MenuShortcuts.Spec.storedModifiers)

        // ⌫（修飾なし）＝割り当てを外す。
        if flags.isEmpty, scalar.value == 0x7F || scalar.value == 0x08 {
            MenuShortcuts.shared.setOverride(.none, for: command)
            stop()
            return
        }

        // 修飾キー（⌘⌃⌥）なしは Fキーだけ受け付ける（素のタイプと衝突するため）。
        let isFunctionKey = (0xF704...0xF716).contains(scalar.value)
        guard isFunctionKey
                || flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        else {
            NSSound.beep(); return
        }

        let key = String(scalar).lowercased()
        MenuShortcuts.shared.setOverride(.init(key: key, modifiers: flags), for: command)
        stop()
    }
}
