//
//  main.swift
//  Ukigami
//
//  エントリポイント（純 AppKit ライフサイクル）。
//  SwiftUI の DocumentGroup は自動保存モデル（autosavesInPlace）を強制し、
//  「⌘S 等の明示操作以外で勝手に保存しない」という本アプリの大原則に反するため、
//  NSDocument ベースへ全面移行した（2026-07-02・案A）。
//
//  ⚠️ @main / @NSApplicationMain は使わず main.swift で明示的に起動する。
//    delegate はこのファイルのグローバル定数が保持する（NSApplication.delegate は弱参照）。
//

import AppKit

// システム設定「スペースバーを2回押してピリオドを入力」（NSAutomaticPeriodSubstitutionEnabled）を
// 浮紙の中だけ無効にする（ステップ390）。オンだと「]」の後でも働き「]. 」になる
// （OS の版によらない。テキストエディットでも同じ）。NSTextView にはこれを切るプロパティが無い
// （引用符・ダッシュ等と違い非公開）ので、アプリの設定で全体の値を上書きする。
// 引数ドメイン（揮発＝保存されない）に入れる＝ほかのアプリ・システム設定は変わらず、
// この処理を外せば何も残らない。起動引数で渡された既存の値は保つ（置き換えではなく追加）。
do {
    let defaults = UserDefaults.standard
    var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    arguments["NSAutomaticPeriodSubstitutionEnabled"] = false
    defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
}

let appDelegate = AppDelegate()
// NSApplicationDelegate 準拠は MainActor 隔離のため、メインスレッド上であることを明示して接続する
// （main.swift のトップレベルは実際にメインスレッドで走る）。
MainActor.assumeIsolated {
    NSApplication.shared.delegate = appDelegate
}
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
