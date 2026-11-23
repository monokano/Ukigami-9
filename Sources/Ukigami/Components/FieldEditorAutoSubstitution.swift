//
//  FieldEditorAutoSubstitution.swift
//  Ukigami
//
//  1行の入力欄（NSTextField・NSSearchField・SwiftUI の TextField）で、システムの
//  「テキスト置換」と「スペルの自動修正」を切る（ステップ404）。
//  「文法もチェック」「スマートコピー／ペースト」も切る（ステップ404 追記1）。
//
//  なぜ要るか: 1行の入力欄はウインドウ共通のフィールドエディタ（NSTextView）で編集される。
//  引用符・ダッシュの置換は最初から切れているが、テキスト置換（システム設定 ▸ キーボード ▸
//  テキストの置換に登録した略語の展開）とスペルの自動修正は入ったまま（macOS 27.2 で実測）＝
//  名前欄・コードポイント欄・絞り込み欄などで打った文字が勝手に変わりうる。
//  本文エディタと複数行の入力欄は各 NSTextView で個別に切ってある。
//
//  どう切るか: テキスト置換には切るための設定キーが無い（NSAutomaticTextReplacementEnabled 等を
//  引数ドメインで false にしても効かない。実測＝QUIRKS）。そこで、どの入力欄も編集を始めるときに
//  出す `NSControl.textDidBeginEditingNotification` をアプリ全体で受け、渡されたフィールドエディタの
//  プロパティを切る。最初の1文字を打った時点で切れる＝置換は語の区切りで働くので間に合う。
//  入力欄ごとの delegate 設定は要らない（新しい入力欄にも自動で効く）。
//
//  ⚠️ ただし「編集の開始」は最初の変更の時点＝**入力欄に入って最初の操作がペースト**だと、
//    スマートペーストのスペース補正はその前に決まってしまい間に合わない（「abc」に単語単位で
//    コピーした「def」を貼ると「abc def」。実測）。そこで**入力欄に入った瞬間**にも切る＝
//    クリック・Tab でフィールドエディタに選択が置かれるときの `NSTextView.didChangeSelectionNotification`
//    を受ける（フィールドエディタだけ。本文などの NSTextView は対象外）。ステップ404 追記2。
//

import AppKit

@MainActor
enum FieldEditorAutoSubstitution {

    private static var observers: [NSObjectProtocol] = []

    /// アプリ起動時に一度だけ呼ぶ（AppDelegate.applicationWillFinishLaunching）。
    static func install() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // 入力欄に入った瞬間（最初の操作がペーストでも間に合う）
        observers.append(center.addObserver(
            forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil
        ) { notification in
            guard let editor = notification.object as? NSTextView else { return }
            MainActor.assumeIsolated {
                guard editor.isFieldEditor else { return }
                configure(editor)
            }
        })
        // 編集の開始（念のための二重の手当て）
        observers.append(center.addObserver(
            forName: NSControl.textDidBeginEditingNotification, object: nil, queue: nil
        ) { notification in
            guard let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView else { return }
            MainActor.assumeIsolated { configure(editor) }
        })
    }

    private static func configure(_ editor: NSTextView) {
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        // 文法チェック・スマートコピー／ペーストも既定で ON（実測）＝本文・複数行の欄と揃えて切る
        //（スマートペーストは貼るときに前後の欧文スペースを足し引きする。ステップ404 追記1）。
        editor.isGrammarCheckingEnabled = false
        editor.smartInsertDeleteEnabled = false
    }
}
