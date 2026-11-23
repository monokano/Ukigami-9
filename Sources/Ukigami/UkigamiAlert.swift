//
//  UkigamiAlert.swift
//  Ukigami
//
//  浮紙のアラート層（旧 LeftAlignedAlert を再設計。2026-07-05）。
//
//  経緯: NSAlert は informativeText が中央揃えで、分かち書きしない日本語と相性が悪い。
//  かつ macOS 11+ の NSAlert は内部ヒューリスティックで「従来型／縦積み型」を勝手に切り替え、
//  長い説明型のアラートでどちらの配置も崩れた（ユーザー指摘 2026-07-03）。
//  → NSAlert をやめ、レイアウトを全て手動フレームで決定的に組む自前モーダルにする。
//    OS の気まぐれに左右されない。
//
//  この再設計（Claude Design 承認 2026-07-05）で加えた点:
//  - アイコンは黄色い三角の借り物ではなく、角丸タイルに載せた SF Symbol。
//    （ステップ310＝2026-09-29 にタイル背景を廃止し、SF Symbol だけを大きめに表示）
//  - タイトル・本文・補足すべて左揃え。既定ボタンは AppKit 標準のアクセント色ボタン。
//  - エンコーディング選択は「候補の数だけボタンを並べる」のをやめ、リスト選択＋「開く／
//    キャンセル」の2ボタンに固定（候補が何個でも同じ体裁。chooseFromList）。
//
//  API:
//  - run(title:message:buttons:)        … 単純アラート（アプリモーダル）。押されたボタン番号（0始まり）を返す。
//  - beginSheet(on:title:message:buttons:completion:) … 単純アラートのシート版（2026-07-19）。
//    パネル発のアラートはこちらを使う。アプリモーダルの独立ウィンドウだと、アラートがキーに
//    なった瞬間 PanelLevelCoordinator が全フローティングパネルを降格させ「一斉に消えた」ように
//    見える（ユーザー指摘＝激しすぎる）。パネルに付けたシートなら「根の親がパネル」の判定で
//    浮いたまま＝塞がるのは親パネルだけ。文書ウィンドウ発（開き直し確認等）は従来どおり run。
//  - chooseFromList(...)                 … リスト選択。選ばれた候補の index、キャンセルなら nil。
//    （旧 chooseEncoding。ステップ197 でフォントのフェイス選択にも使うため改称）
//

import AppKit

enum UkigamiAlert {

    // 実測・視覚設計に合わせた固定寸法（Claude Design 2026-07-05）。
    private enum Metrics {
        static let width: CGFloat = 448       // ウィンドウ幅（固定）
        static let padTop: CGFloat = 24
        static let padBottom: CGFloat = 20
        static let padSide: CGFloat = 24
        static let iconTile: CGFloat = 40     // アイコンの列幅（旧・角丸タイル。背景はステップ310 で廃止）
        // アイコンの描画枠（ステップ311）。列幅40より大きく、右の iconTextGap と上へはみ出して描く
        // （列幅は据え置き＝テキスト列の位置は不変）。iconRaise＝枠を列の上端より上げる量。
        static let iconSize: CGFloat = 52
        static let iconRaise: CGFloat = 11
        static let infoIconSize: CGFloat = 46 // 案内の「i」だけ一回り小さく（中心は iconSize の枠と同じ。ステップ312）
        static let iconTextGap: CGFloat = 18  // タイルとテキスト列の間
        static let titleBodyGap: CGFloat = 8
        static let blockGap: CGFloat = 14     // 本文／ファイル名／リスト／補足の各ブロック間
        static let buttonsTopGap: CGFloat = 20
        static let buttonGap: CGFloat = 10
        // ボタンの「可視」最小幅（bezel の実寸）。rounded ボタンは alignmentRectInsets ぶん
        // frame より内側に描かれるので、frame 幅ではなく可視幅で指定する（実測 2026-07-05）。
        static let minButtonVisibleWidth: CGFloat = 78
        static let rowHeight: CGFloat = 34    // 選択リストの行高
    }

    // MARK: - 公開 API

    /// アイコンの種別。警告（既定＝黄色の三角）と、警告ではない案内（青の info）。
    /// 案内にまで警告アイコンが出るのは紛らわしいというユーザー指摘（2026-07-12）で分離。
    enum Style {
        case warning
        case info
    }

    /// 左揃えの本文を持つ単純アラートを表示し、押されたボタン番号（0始まり）を返す。
    /// - `buttons[0]` が既定ボタン（Return・右端・アクセント色）。以降、右から順に並ぶ。
    /// - 3ボタン以上のときは末尾ボタン（キャンセル相当）だけ左端へ分離する。
    /// - Esc は末尾のボタン（呼び出し側の約束: 末尾は常にキャンセル/閉じる/OK 相当）。
    @MainActor
    static func run(title: String, message: String, buttons: [String],
                    style: Style = .warning) -> Int {
        let target = ButtonTarget()
        let panel = makePanel(title: title, message: message, fileName: nil,
                              listView: nil, footnotes: [], buttons: buttons, target: target,
                              style: style)
        wireModal(panel, target: target)
        let response = present(panel)
        withExtendedLifetime(target) {}
        return response
    }

    /// 単純アラートのシート版。`parent`（浮紙パネル等）にシートとして付け、押されたボタン番号
    /// （0始まり。Esc は末尾ボタン扱い）を completion で返す。
    /// アプリモーダルにしない理由は冒頭コメント参照（全パネルが一斉に消えるのを避ける）。
    /// 幅はアラート既定の448ptを上限に、親ウィンドウへ収まるよう縮める
    /// （確認パネル320pt・整形パネル330pt等、パネルはアラートより狭いことがある）。
    @MainActor
    static func beginSheet(on parent: NSWindow, title: String, message: String,
                           buttons: [String], style: Style = .warning,
                           completion: @escaping (Int) -> Void) {
        let width = min(Metrics.width, max(280, parent.frame.width - 24))
        let target = ButtonTarget()
        let panel = makePanel(title: title, message: message, fileName: nil,
                              listView: nil, footnotes: [], buttons: buttons, target: target,
                              style: style, width: width)
        panel.isMovableByWindowBackground = false   // シートは親に付く＝単独で動かさない
        let finish: (Int) -> Void = { [weak parent, weak panel] code in
            guard let parent, let panel else { return }
            parent.endSheet(panel, returnCode: NSApplication.ModalResponse(rawValue: code))
        }
        target.handler = finish
        if let alertPanel = panel as? AlertPanel {
            alertPanel.finish = finish
            alertPanel.retainedTarget = target   // NSButton.target は弱参照＝表示中はパネルが保持
        }
        parent.beginSheet(panel) { response in
            completion(response.rawValue)
        }
    }

    /// 候補をリストで選ばせる。選ばれた候補の index、キャンセルなら nil。
    /// - `options` は候補の表示名。先頭を初期選択にする。
    /// - `footnotes` は本文の下に小さく添える補足（各要素が1行。整形済みで渡す）。
    ///
    /// エンコーディング選択のために作ったが中身は汎用（ステップ197 でフォントのフェイス選択にも
    /// 使うため `chooseEncoding` から改称）。
    /// - `style`: 既定は警告（エンコーディング選択＝開けなかった等の異常時に出るため）。
    ///   異常ではない「どれにするか」の問い合わせは `.info` を渡す
    ///   （案内にまで警告アイコンを出さない＝2026-07-12 ユーザー指摘。ステップ197 で引数化）。
    @MainActor
    static func chooseFromList(
        title: String,
        message: String,
        fileName: String?,
        options: [String],
        footnotes: [String],
        confirmTitle: String,
        cancelTitle: String,
        style: Style = .warning
    ) -> Int? {
        let target = ButtonTarget()
        let list = EncodingListView(titles: options)
        // 既定ボタン（confirm＝index 0）と同じ確定を、行のダブルクリックでも行う。
        list.onConfirm = { NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: 0)) }
        let panel = makePanel(title: title, message: message, fileName: fileName,
                              listView: list, footnotes: footnotes,
                              buttons: [confirmTitle, cancelTitle], target: target,
                              initialFirstResponder: list, style: style)
        wireModal(panel, target: target)
        let response = present(panel)
        withExtendedLifetime(target) {}
        // 0 = 確定（開く）／それ以外（1 もしくは Esc）= キャンセル。
        return response == 0 ? list.selectedIndex : nil
    }

    // MARK: - モーダル実行

    /// ボタンと Esc の「決着」をアプリモーダルの終了（stopModal）に配線する。
    /// シート版は beginSheet 側で endSheet に配線する（決着経路が違うだけで部品は共通）。
    @MainActor
    private static func wireModal(_ panel: NSPanel, target: ButtonTarget) {
        let finish: (Int) -> Void = {
            NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: $0))
        }
        target.handler = finish
        (panel as? AlertPanel)?.finish = finish
    }

    @MainActor
    private static func present(_ panel: NSPanel) -> Int {
        panel.center()
        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return response.rawValue
    }

    // MARK: - パネル組み立て（全て手動フレーム＝決定的）

    @MainActor
    static func makePanel(
        title: String,
        message: String,
        fileName: String?,
        listView: EncodingListView?,
        footnotes: [String],
        buttons: [String],
        target: ButtonTarget,
        initialFirstResponder: NSView? = nil,
        style: Style = .warning,
        width requestedWidth: CGFloat? = nil   // nil＝既定幅448（デフォルト引数で Metrics を
                                               // 参照すると actor 分離の警告になるため nil 既定）
    ) -> NSPanel {
        let width = requestedWidth ?? Metrics.width
        let titleFont = NSFont.boldSystemFont(ofSize: 14)
        let bodyFont = NSFont.systemFont(ofSize: 13)
        let fileFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let footFont = NSFont.systemFont(ofSize: 11)

        // テキスト列（タイトル・本文・ファイル名・リスト・補足）の幅。
        let textX = Metrics.padSide + Metrics.iconTile + Metrics.iconTextGap
        let textWidth = width - textX - Metrics.padSide   // 既定幅448なら 342

        // --- テキスト列の各要素を作って高さを測る ---
        let titleLabel = makeLabel(title, font: titleFont, color: .labelColor,
                                   width: textWidth, selectable: false)
        let bodyLabel: NSTextField? = message.isEmpty ? nil
            : makeLabel(message, font: bodyFont, color: .labelColor,
                        width: textWidth, selectable: true)
        let fileLabel: NSTextField? = fileName.map {
            makeLabel($0, font: fileFont, color: .secondaryLabelColor,
                      width: textWidth, selectable: false)
        }
        // 補足は本文と同じ labelColor（薄いと読みにくいとのユーザー指摘 2026-07-05。
        // フォントサイズの差だけで補足だと分かる）。
        let footLabel: NSTextField? = footnotes.isEmpty ? nil
            : makeLabel(footnotes.joined(separator: "\n"),
                        font: footFont, color: .labelColor,
                        width: textWidth, selectable: false)
        if let listView { listView.setFrameSize(NSSize(width: textWidth, height: listView.height)) }

        // テキスト列の合計高さ（存在するブロックの間だけ隙間を入れる）。
        var textColumnHeight = titleLabel.frame.height
        if let bodyLabel { textColumnHeight += Metrics.titleBodyGap + bodyLabel.frame.height }
        if let fileLabel { textColumnHeight += Metrics.blockGap + fileLabel.frame.height }
        if let listView { textColumnHeight += Metrics.blockGap + listView.frame.height }
        if let footLabel { textColumnHeight += Metrics.blockGap + footLabel.frame.height }

        // --- ボタンを作って高さを測る ---
        var buttonViews: [NSButton] = []
        for (index, name) in buttons.enumerated() {
            let button = NSButton(title: name, target: target,
                                  action: #selector(ButtonTarget.click(_:)))
            button.bezelStyle = .rounded
            button.tag = index
            if index == 0 { button.keyEquivalent = "\r" }   // 既定＝アクセント色
            var size = button.fittingSize
            // frame 幅の下限＝可視最小幅＋左右 insets（可視幅で効かせる）。
            let hInsets = button.alignmentRectInsets.left + button.alignmentRectInsets.right
            size.width = max(size.width, Metrics.minButtonVisibleWidth + hInsets)
            button.setFrameSize(size)
            buttonViews.append(button)
        }
        // rounded ボタンの余白（左右7・上5・下7pt）。全ボタン共通なので先頭から読む。
        let bInsets = buttonViews.first?.alignmentRectInsets ?? NSEdgeInsets()
        // 高さ・間隔・余白は「可視」寸法で扱う（frame は insets ぶん大きい）。
        let buttonVisibleHeight = (buttonViews.map(\.frame.height).max() ?? 0)
            - bInsets.top - bInsets.bottom

        // --- 全体の高さを確定 ---
        let headerHeight = max(Metrics.iconTile, textColumnHeight)
        let contentHeight = Metrics.padTop + headerHeight + Metrics.buttonsTopGap
            + buttonVisibleHeight + Metrics.padBottom

        let panel = AlertPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: contentHeight),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.escapeIndex = buttons.count - 1
        guard let content = panel.contentView else { return panel }

        // --- アイコンタイル（左上） ---
        let tile = makeIconTile(style: style)
        tile.frame = NSRect(x: Metrics.padSide,
                            y: contentHeight - Metrics.padTop - Metrics.iconTile,
                            width: Metrics.iconTile, height: Metrics.iconTile)
        content.addSubview(tile)

        // --- テキスト列（上から順に配置） ---
        var y = contentHeight - Metrics.padTop
        y -= titleLabel.frame.height
        titleLabel.setFrameOrigin(NSPoint(x: textX, y: y))
        content.addSubview(titleLabel)
        if let bodyLabel {
            y -= Metrics.titleBodyGap + bodyLabel.frame.height
            bodyLabel.setFrameOrigin(NSPoint(x: textX, y: y))
            content.addSubview(bodyLabel)
        }
        if let fileLabel {
            y -= Metrics.blockGap + fileLabel.frame.height
            fileLabel.setFrameOrigin(NSPoint(x: textX, y: y))
            content.addSubview(fileLabel)
        }
        if let listView {
            y -= Metrics.blockGap + listView.frame.height
            listView.setFrameOrigin(NSPoint(x: textX, y: y))
            content.addSubview(listView)
        }
        if let footLabel {
            y -= Metrics.blockGap + footLabel.frame.height
            footLabel.setFrameOrigin(NSPoint(x: textX, y: y))
            content.addSubview(footLabel)
        }

        // --- ボタン行（右下。右端が buttons[0]＝既定） ---
        // rounded ボタンは bezel が frame より insets ぶん内側に描かれるので、余白・間隔・幅が
        // 見た目どおりになるよう「可視エッジ」基準で配置する（frame.minX = 可視エッジ ∓ insets）。
        // 3ボタン以上のときは末尾ボタンだけ左端へ分離＝macOS 標準の3ボタン配置。
        let buttonY = Metrics.padBottom - bInsets.bottom
        let splitsLast = buttonViews.count >= 3
        let rightGroup = splitsLast ? Array(buttonViews.dropLast()) : buttonViews
        var visibleRight = width - Metrics.padSide   // 右端ボタンの可視右エッジ
        for button in rightGroup {
            let minX = visibleRight + bInsets.right - button.frame.width
            button.setFrameOrigin(NSPoint(x: minX, y: buttonY))
            content.addSubview(button)
            // 次のボタンの可視右エッジ＝このボタンの可視左エッジ − buttonGap。
            visibleRight = (minX + bInsets.left) - Metrics.buttonGap
        }
        if splitsLast, let last = buttonViews.last {
            last.setFrameOrigin(NSPoint(x: Metrics.padSide - bInsets.left, y: buttonY))
            content.addSubview(last)
        }

        if let initialFirstResponder {
            panel.initialFirstResponder = initialFirstResponder
        }
        return panel
    }

    // MARK: - 部品

    /// アイコン（ステップ310 で角丸タイルの背景を廃止）。警告＝塗りつぶしの黄色の三角に黒の「!」
    /// （ステップ365 でオレンジから変更。「!」や「i」を透かすとダークで暗くなるので色を固定する）。
    /// 案内＝青の info.circle.fill に白の「i」（警告ではないことがひと目で分かるように 2026-07-12）。
    @MainActor
    private static func makeIconTile(style: Style) -> NSView {
        let palette: [NSColor]
        let symbolName: String
        let size: CGFloat
        switch style {
        case .warning:
            palette = [.black, .systemYellow]
            symbolName = "exclamationmark.triangle.fill"
            size = Metrics.iconSize
        case .info:
            palette = [.white, .systemBlue]
            symbolName = "info.circle.fill"
            // ステップ312: 円は同じ枠だと三角より面積が大きく重たく見える（52pt で直径45pt・三角は
            // 幅42.5×高さ37.5pt）ため、「i」だけ縮めて直径39pt（＝三角の幅とほぼ同じ）に。
            // 42・38pt 案と比べてユーザーが選択。
            size = Metrics.infoIconSize
        }
        // 角丸の薄色背景は廃止し、アイコンだけにした（ユーザー要望 2026-09-29）。
        // 背景が無くなったぶん、アイコンを列幅40いっぱいに拡大（旧30pt＝三角の実寸 24×21px →
        // 34×28px。36pt 案と比べて 40pt を選択）。列幅は据え置き＝テキスト列の位置は不変。
        let tile = NSView(frame: NSRect(x: 0, y: 0, width: Metrics.iconTile, height: Metrics.iconTile))

        let config = NSImage.SymbolConfiguration(pointSize: 28, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: palette))
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let iconView = NSImageView(image: image ?? NSImage())
        iconView.imageScaling = .scaleProportionallyUpOrDown
        // ステップ311: さらに拡大（52pt＝三角の実寸 約43×37px）し、上へ約6pt（三角の上端が
        // タイトル文字の上端より約3pt上）。44・48pt／上げ幅3・9pt 案と比べてユーザーが選択。
        // 枠は列（tile）の外へはみ出すので、クリップしない。
        // 枠が iconSize より小さいとき（「i」）は、中心を iconSize の枠の中心に合わせる。
        tile.clipsToBounds = false
        let inset = (Metrics.iconSize - size) / 2
        iconView.frame = NSRect(x: inset,
                                y: Metrics.iconTile - Metrics.iconSize + Metrics.iconRaise + inset,
                                width: size, height: size)
        tile.addSubview(iconView)
        return tile
    }

    /// 折り返し対応・左揃えのラベルを、指定幅で作る（高さは内容に合わせる）。
    @MainActor
    private static func makeLabel(_ text: String, font: NSFont, color: NSColor,
                                  width: CGFloat, selectable: Bool) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isEditable = false
        label.isSelectable = selectable
        label.alignment = .left
        label.font = font
        label.textColor = color
        label.preferredMaxLayoutWidth = width
        label.setFrameSize(NSSize(width: width, height: label.fittingSize.height))
        return label
    }

    /// ボタンのクリック（tag＝ボタン番号）を決着クロージャへ渡す
    /// （モーダル＝stopModal／シート＝endSheet。wireModal・beginSheet が配線する）。
    /// NSButton.target は弱参照のため、呼び出し側が寿命を保持すること。
    @MainActor
    final class ButtonTarget: NSObject {
        var handler: ((Int) -> Void)?
        @objc func click(_ sender: NSButton) {
            handler?(sender.tag)
        }
    }

    /// Esc（cancelOperation）を「最後のボタン」として扱うパネル。
    /// 決着経路（stopModal／endSheet）は finish に配線される。
    private final class AlertPanel: NSPanel {
        var escapeIndex = -1
        var finish: ((Int) -> Void)?
        /// シート表示中の ButtonTarget の寿命保持（モーダルは run() の withExtendedLifetime が担う）
        var retainedTarget: AnyObject?
        override func cancelOperation(_ sender: Any?) {
            guard escapeIndex >= 0 else { return }
            finish?(escapeIndex)
        }
    }
}

// MARK: - 選択リスト

/// エンコーディング候補の縦リスト。単一選択＋キーボード（↑↓）＋ダブルクリック確定。
/// 描画・当たり判定は手動＝決定的（NSTableView の内部レイアウトに依存しない）。
@MainActor
final class EncodingListView: NSView {

    private(set) var selectedIndex = 0
    /// 行のダブルクリック／Return による確定。呼び出し側が stopModal 等を差す。
    var onConfirm: (() -> Void)?

    /// リスト全体の高さ（行数×行高）。パネル側が幅を後付けする前でも参照できる。
    let height: CGFloat

    private let rowHeight: CGFloat = 34
    private var rows: [Row] = []
    private var separators: [NSView] = []

    init(titles: [String]) {
        self.height = CGFloat(titles.count) * rowHeight
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: height))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.masksToBounds = true

        for (index, titleText) in titles.enumerated() {
            let row = Row(index: index, title: titleText, height: rowHeight)
            row.onSelect = { [weak self] in self?.select($0) }
            row.onConfirm = { [weak self] in self?.onConfirm?() }
            if index > 0 {
                let sep = NSView(frame: .zero)
                sep.wantsLayer = true
                sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
                addSubview(sep)
                separators.append(sep)
            }
            addSubview(row)
            rows.append(row)
        }
        rows.first?.isSelected = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 幅が確定してから（パネル側が setFrameSize する）行とセパレータを並べる。
    override func layout() {
        super.layout()
        let w = bounds.width
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: bounds.height - CGFloat(index + 1) * rowHeight,
                               width: w, height: rowHeight)
        }
        // セパレータは行 i(1始まり) の上端に 1px（行 0 と 1 の境から）。
        for (i, sep) in separators.enumerated() {
            sep.frame = NSRect(x: 0, y: bounds.height - CGFloat(i + 1) * rowHeight,
                               width: w, height: 1)
        }
    }

    func select(_ index: Int) {
        guard rows.indices.contains(index), index != selectedIndex else {
            if rows.indices.contains(index) { selectedIndex = index }
            return
        }
        rows[selectedIndex].isSelected = false
        selectedIndex = index
        rows[index].isSelected = true
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125: select(min(selectedIndex + 1, rows.count - 1))  // ↓
        case 126: select(max(selectedIndex - 1, 0))               // ↑
        case 36, 76: onConfirm?()                                 // Return / Enter
        default: super.keyDown(with: event)
        }
    }

    // MARK: 行

    fileprivate final class Row: NSView {
        var onSelect: ((Int) -> Void)?
        var onConfirm: (() -> Void)?
        var isSelected = false { didSet { updateAppearance() } }

        private let index: Int
        private let check = NSImageView()
        private let label = NSTextField(labelWithString: "")

        init(index: Int, title: String, height: CGFloat) {
            self.index = index
            super.init(frame: NSRect(x: 0, y: 0, width: 100, height: height))
            wantsLayer = true

            // 印の画像と色は updateAppearance が選択状態に応じて設定する（ラジオボタン ◉／○）。
            check.imageScaling = .scaleNone
            check.frame = NSRect(x: 12, y: (height - 16) / 2, width: 16, height: 16)
            addSubview(check)

            label.stringValue = title
            label.font = NSFont.systemFont(ofSize: 13)
            label.frame = NSRect(x: 36, y: (height - 17) / 2, width: 200, height: 17)
            addSubview(label)

            updateAppearance()
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            label.frame = NSRect(x: 36, y: (bounds.height - 17) / 2,
                                 width: bounds.width - 36 - 12, height: 17)
        }

        /// 全行にラジオボタンの印（選択中＝◉ アクセント色／それ以外＝○ 淡色）を付け、文字は全行 labelColor。
        /// ⚠️ 以前は選択中だけチェック・それ以外の文字を secondaryLabelColor にしていたが、
        ///   選ばれていない行がグレーアウト（選べない）に見えた（ユーザー指摘 2026-09-29・ステップ309）。
        private func updateAppearance() {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            check.image = NSImage(systemSymbolName: isSelected ? "largecircle.fill.circle" : "circle",
                                  accessibilityDescription: nil)?.withSymbolConfiguration(config)
            check.contentTintColor = isSelected ? .controlAccentColor : .secondaryLabelColor
            label.textColor = .labelColor
            label.font = NSFont.systemFont(ofSize: 13, weight: isSelected ? .medium : .regular)
            layer?.backgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
                : NSColor.clear.cgColor
        }

        override func mouseDown(with event: NSEvent) {
            onSelect?(index)
            if event.clickCount >= 2 { onConfirm?() }
        }
    }
}
