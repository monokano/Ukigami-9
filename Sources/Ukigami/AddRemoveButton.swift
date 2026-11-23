//
//  AddRemoveButton.swift
//  Ukigami
//
//  共有コンポーネント（component-AddRemoveButton）由来。
//  取り込み時の変更: accessibilityDescription を String(localized:) 化（日本語直書き禁止の規約）。
//  2026-07-11: NSSegmentedControl(.smallSquare) から枠なしフラット表示（＋｜−）へ変更。
//  枠・背景を描かず、薄い縦区切り線（NSBox .separator）だけを挟む。API は不変。
//  同日追記: ＋−それぞれに MenuButton と同じ hover/push ハイライトを追加
//  （makeFlatButton を HoverIconButton 化＝サイドバーの「…」にも同時に効く）。
//

import AppKit

/// リスト行の追加・削除ボタン。
/// + は常に有効。− は canRemove = true のときだけ有効になる。
///
/// 使用例:
///   let btn = AddRemoveButton()
///   btn.onAdd    = { /* 行を追加 */ }
///   btn.onRemove = { /* 選択行を削除 */ }
///   // 行を選択したとき:
///   btn.canRemove = true
class AddRemoveButton: NSView {

    // MARK: - コールバック

    /// + ボタンを押したとき
    var onAdd: (() -> Void)?

    /// − ボタンを押したとき
    var onRemove: (() -> Void)?

    // MARK: - 状態

    /// − ボタンの有効／無効。リストで行が選択されているときに true にする
    var canRemove: Bool = false {
        didSet { minusButton.isEnabled = canRemove }
    }

    // MARK: - Private

    private let plusButton = AddRemoveButton.makeFlatButton(
        symbol: "plus",
        accessibilityDescription: String(localized: "Add"),
        pointSize: 14)

    private let minusButton = AddRemoveButton.makeFlatButton(
        symbol: "minus",
        accessibilityDescription: String(localized: "Remove"),
        pointSize: 14)

    private let separator: NSBox = {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }()

    /// AddRemoveButton と同じ見た目のフラットな画像ボタン（枠なし・背景透過・SF Symbols 16pt/regular・labelColor）。
    /// 下部バーで＋−と並ぶボタン（サイドバーの「…」等）の見た目を揃えるために公開。
    /// hover/push ハイライトは HoverIconButton が描く（MenuButton と同じ演出）。
    /// ⚠️ 返り値は 2026-08-21 に `NSButton` → **`HoverIconButton`** へ具体化した
    /// （`isActive`＝ポップオーバーを開いている間の持続ハイライトを呼び出し側から触れるように）。
    /// 既存の `NSButton` として扱っている箇所はそのまま通る。
    /// `weight` は既定 regular。中段のライブラリ⊞だけ `.light`（隣のサイドバーボタンと線幅を揃える。ステップ352）。
    static func makeFlatButton(symbol: String, accessibilityDescription: String,
                               pointSize: CGFloat = 16,
                               weight: NSFont.Weight = .regular) -> HoverIconButton {
        // 既定 16pt ≒ 旧 NSSegmentedControl が拡大描画していた記号サイズ（オフスクリーン実測で較正）。
        // ＋−は 14pt に縮小（2026-07-20）。「…」等の他ボタンは既定のまま。
        let button = HoverIconButton(symbolName: symbol,
                                     accessibilityDescription: accessibilityDescription,
                                     pointSize: pointSize, weight: weight)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    // MARK: - 初期化

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        plusButton.target = self
        plusButton.action = #selector(addClicked(_:))
        minusButton.target = self
        minusButton.action = #selector(removeClicked(_:))
        minusButton.isEnabled = false  // − はデフォルト無効

        addSubview(plusButton)
        addSubview(separator)
        addSubview(minusButton)
        NSLayoutConstraint.activate([
            plusButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            plusButton.topAnchor.constraint(equalTo: topAnchor),
            plusButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            plusButton.widthAnchor.constraint(equalToConstant: 20),

            separator.leadingAnchor.constraint(equalTo: plusButton.trailingAnchor),
            separator.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            separator.widthAnchor.constraint(equalToConstant: 1),

            minusButton.leadingAnchor.constraint(equalTo: separator.trailingAnchor),
            minusButton.topAnchor.constraint(equalTo: topAnchor),
            minusButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            minusButton.widthAnchor.constraint(equalToConstant: 20),
            minusButton.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        // 固定サイズの部品。intrinsicContentSize だけだと AutoLayout 文脈で内部ボタンの
        // 低い hugging に引かれて高さが潰れることがある（−が極小になる）ため明示する。
        // 999 なのは、使用側がわずかに違うサイズを強制しても衝突エラーにしないため。
        let width = widthAnchor.constraint(equalToConstant: 41)
        let height = heightAnchor.constraint(equalToConstant: 22)
        width.priority = NSLayoutConstraint.Priority(999)
        height.priority = NSLayoutConstraint.Priority(999)
        NSLayoutConstraint.activate([width, height])
    }

    // MARK: - レイアウト

    override var intrinsicContentSize: NSSize {
        NSSize(width: 41, height: 22)  // 20 + 1 + 20（旧 NSSegmentedControl 版とほぼ同寸）
    }

    // MARK: - アクション

    @objc private func addClicked(_ sender: NSButton) {
        onAdd?()
    }

    @objc private func removeClicked(_ sender: NSButton) {
        onRemove?()
    }
}
