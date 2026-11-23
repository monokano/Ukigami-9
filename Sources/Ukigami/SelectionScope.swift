//
//  SelectionScope.swift
//  Ukigami
//
//  整形パネルとチェックパネルが**共有する**「選択範囲だけを対象にする」スイッチ（ステップ274）。
//  両パネルの上段にある「☐ 選択範囲」チェックボックスは、この 1 つの状態を映すだけ
//  ＝一方を ON/OFF すればもう一方も追随する（ユーザー指示 2026-08-25）。
//
//  ⚠️ **内部キーは整形パネル時代の `formattingUseSelection` を据え置く**
//  ＝キーを変えるとユーザーの ON/OFF が失われるため（ステップ255 の
//  `checkupCompositeOnUpdate` と同じ判断）。名前が整形寄りなのは承知のうえ。
//
//  ⚠️ **検索パネルの「選択範囲のみ」（`findInSelectionOnly`）は別物**＝連動しない
//  （置換の対象を絞る設定で、実行の単位も文言も違う。ユーザー指示の対象は整形とチェックの2つ）。
//

import Foundation

nonisolated enum SelectionScope {

    /// 状態が変わったときに飛ぶ。両パネルが購読してチェックボックスを合わせる
    /// ＝**両方開いていてもその場で連動する**（片方が隠れていても、次に表示したとき
    /// 正しい状態で出る＝購読はパネルの生成時から。パネルは破棄しない共有インスタンス）。
    static let didChangeNotification = Notification.Name("UkigamiSelectionScopeDidChange")

    /// UserDefaults のキー（据え置きの理由はファイル冒頭）。
    static let defaultsKey = "formattingUseSelection"

    /// 選択範囲だけを対象にするか。既定 OFF（登録なし＝`bool(forKey:)` の false）。
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set {
            // 同じ値なら通知を出さない＝購読側での往復（連動→再通知）を断つ
            guard newValue != isOn else { return }
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }
}
