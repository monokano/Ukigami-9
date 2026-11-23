//
//  UkigamiPanelStyle.swift
//  Ukigami
//
//  浮紙のパネルウィンドウ（検索・整形・ストック・確認）の共通仕様（ユーザー決定 2026-07-10）:
//  - フルスクリーン無効（collectionBehavior = .fullScreenNone）
//  - 最大化（ズーム）無効＝緑ボタンをグレーアウト（zoomButton.isEnabled = false）
//  - Dock 収納可能（.miniaturizable）
//  - 細いタイトルバー（.utilityWindow）
//  加えて、従来から3パネルで共通だった挙動もここに集約する:
//  - 常に文書ウィンドウの上に浮く（isFloatingPanel。ユーザー要望 2026-07-03）
//  - 他アプリへ切り替えたときは隠れ、戻ると再表示（hidesOnDeactivate。フローティングの標準的な組み合わせ）
//  - ボタン操作ではキーウィンドウを奪わない＝文書ウィンドウがアクティブなら操作してもアクティブのまま
//    （becomesKeyOnlyIfNeeded。フィールド等をクリックしたときだけキーになる）
//
//  新しいパネルを作るときは UkigamiPanel（下記）を styleMask に ukigamiPanelStyleMask で
//  生成し、init 直後に applyUkigamiPanelBehavior() を呼ぶこと。
//

import AppKit

/// 浮紙パネルの共通基底クラス。Esc（cancelOperation）を3段階にする:
/// - 0段目: パネル固有の「開いている重なり」（整形／チェックのライブラリ引き出し）が
///   開いていれば、それだけ閉じる（2026-08-21 に追加。引き出しは
///   `behavior = .applicationDefined` ＝自分では閉じないため）。
/// - 1段目: 本文のハイライト演出（検索パネル・確認パネル由来とも）が生きていれば
///   解除だけしてパネルは閉じない＝編集ウィンドウがアクティブでなくても Esc で
///   ハイライトを消せる（ユーザー要望 2026-07-14）。
/// - 2段目: ハイライトが無ければ従来どおり閉じる。
class UkigamiPanel: NSPanel {

    /// Esc の0段目。開いている重なりを閉じたら true を返す（コントローラが設定する＝
    /// パネルごとにサブクラスを作らずに済ませる）。
    var onEscapeCloseOverlay: (() -> Bool)?

    override func cancelOperation(_ sender: Any?) {
        if onEscapeCloseOverlay?() == true { return }
        if FindPanelController.clearHighlightsForPanelEscape() { return }
        closeFromEscape()
    }

    /// Esc の2段目（閉じる）。既定は閉じるボタンと同じ経路（performClose ＝
    /// windowShouldClose を経由）。閉じ方が異なるパネルはこれをオーバーライドする
    /// （検索パネル＝hidePanel）。
    func closeFromEscape() {
        performClose(nil)
    }
}

extension NSPanel {

    /// 共通 styleMask（細いタイトルバー・閉じる・Dock収納・リサイズ）。
    /// .utilityWindow は init 時の styleMask で指定する必要があるため、
    /// applyUkigamiPanelBehavior() とは別にこちらを init へ渡す。
    static var ukigamiPanelStyleMask: NSWindow.StyleMask {
        [.titled, .closable, .miniaturizable, .resizable, .utilityWindow]
    }

    /// 共通挙動（フルスクリーン無効・最大化無効・フローティング・非アクティブで隠す・キーを奪わない）
    /// を適用する。init 直後（super.init(window:) の前後どちらでも可）に呼ぶ。
    func applyUkigamiPanelBehavior() {
        collectionBehavior = .fullScreenNone
        // 最大化（ズーム）も無効＝緑ボタンをグレーアウト（ユーザー要望 2026-07-10）。
        // .resizable を外すとリサイズ自体ができなくなるため、ボタンの無効化で行う。
        standardWindowButton(.zoomButton)?.isEnabled = false
        isFloatingPanel = true
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = true
        // ダイアログ（開く/保存/About/取り込み等）がキーの間はフローティングを
        // 一時解除して下に回す（PanelLevelCoordinator が調停。2026-07-14）。
        PanelLevelCoordinator.shared.register(self)
    }
}

extension NSWindow {

    /// フレーム記憶名（autosave）を設定し、**保存済みフレームが無い初回だけ**画面中央に置く。
    ///
    /// パネルは contentRect の原点 (0,0) で生成する。画面座標の原点は**左下**なので、
    /// 何も指定しないと初回はディスプレイの左下隅（Dock の上）に出てしまう。文書ウィンドウや
    /// アラートは center() 済みで、パネル群とチェック編集ウィンドウがこの指定から漏れていた
    /// （2026-08-08 修正）。パネル専用ではないので、autosave を持つ通常ウィンドウにも使う。
    /// ⚠️ 設定ウィンドウだけは「表示のたびに画面左上へ寄せる」がユーザー要望（ステップ14）＝
    /// これは適用しない（`SettingsWindowController.show()` が order-front の前に置く）。
    ///
    /// 「対象ウィンドウ基準」にしないのは、文書ウィンドウを画面の右に置く人と左に置く人とで
    /// 望ましい向き（左上／右上）が逆になり、出現位置を一意に決められないため
    /// （ユーザー判断 2026-08-08）。中央なら文書の位置に依存しない。
    func applyUkigamiFrameAutosave(_ name: String) {
        let hasSavedFrame = UserDefaults.standard.object(forKey: "NSWindow Frame \(name)") != nil
        setFrameAutosaveName(name)   // 保存済みフレームがあれば、この代入の時点で復元される
        if !hasSavedFrame { center() }
    }
}
