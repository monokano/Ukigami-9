//
//  PrintAccessoryController.swift
//  Ukigami
//
//  印刷パネル内のアクセサリ（仕様: Swift版プリント仕様.md §3.3・§8-2・§8-6）。
//  上段＝本文の文字サイズ・行間（「エディタの文字サイズと行間を使う」既定 ON。OFF で印刷用の値を
//  数値欄＋ステッパーで指定。ユーザー要望 2026-10-13）。
//  下段＝トグル3種＝ヘッダを印刷（既定 ON）／フッタを印刷（既定 ON）／不可視文字を印刷（既定 OFF）。
//  不可視文字は印刷専用トグル（画面表示に追従しない）でここでしか ON にできない。
//  ヘッダ/フッタの ON/OFF はユーザー要望で追加（2026-07-12。これで MVP を「とりあえず完成」に）。
//
//  - 値は PrintOptions（UserDefaults）に永続化＝次回の印刷パネルでも保持。
//  - @objc dynamic ＋ keyPathsForValuesAffectingPreview で、切替が印刷プレビューに即反映される。
//  - ⚠️ NSPrintPanel はアクセサリビューの寸法を Auto Layout（fittingSize）から取らず frame を
//    そのまま使う。制約だけで組むと高さ 0 に潰れてクリックできない（ユーザー実機指摘 2026-07-12）
//    ＝明示フレーム＋autoresizing で組む。
//

import AppKit

final class PrintAccessoryController: NSViewController, NSPrintPanelAccessorizing, NSTextFieldDelegate {

    /// 本文の文字サイズ・行間をエディタに合わせるか（既定 ON）。
    @objc dynamic private var matchesEditor: Bool {
        didSet {
            PrintOptions.matchesEditorTypography = matchesEditor
            if !matchesEditor {
                // 初めて OFF にしたときは、そのときのエディタの値から始める（以後は保存値）。
                if PrintOptions.fontSize == nil { PrintOptions.fontSize = printFontSize }
                if PrintOptions.lineSpacing == nil { PrintOptions.lineSpacing = printLineSpacing }
            }
            pushTypography()
        }
    }

    /// 印刷用の文字サイズ（pt）。matchesEditor が OFF のときに使う。
    @objc dynamic private var printFontSize: Int {
        didSet {
            PrintOptions.fontSize = printFontSize
            pushTypography()
        }
    }

    /// 印刷用の行間（pt。文字サイズ×1.2 に足す量＝テーマの行間と同じ意味）。
    @objc dynamic private var printLineSpacing: Int {
        didSet {
            PrintOptions.lineSpacing = printLineSpacing
            pushTypography()
        }
    }

    /// ヘッダ（左=ファイル名・右=日付）を印刷するか。
    @objc dynamic private var printsHeader: Bool {
        didSet {
            PrintOptions.printsHeader = printsHeader
            printView?.printsHeader = printsHeader
        }
    }

    /// フッタ（中央=ページ番号 / 総ページ数）を印刷するか。
    @objc dynamic private var printsFooter: Bool {
        didSet {
            PrintOptions.printsFooter = printsFooter
            printView?.printsFooter = printsFooter
        }
    }

    /// 不可視文字を印刷するか（印刷専用トグル・既定 OFF）。
    @objc dynamic private var printInvisibles: Bool {
        didSet {
            PrintOptions.printInvisibles = printInvisibles
            printView?.printInvisibles = printInvisibles
        }
    }

    /// 印刷対象のビュー（トグルを即反映する先）。印刷操作の存続期間だけ生きる。
    private weak var printView: UkigamiPrintView?

    /// エディタの文字サイズ（テーマ＋このウインドウのズーム）・行間。「エディタに合わせる」時の値。
    private let editorFontSize: Int
    private let editorLineSpacing: Int

    // 文字サイズ・行間の行（チェック状態で有効/無効・表示値を切り替える）。
    private var numberLabels: [NSTextField] = []
    private var unitLabels: [NSTextField] = []
    private var fontSizeField: NSTextField?
    private var lineSpacingField: NSTextField?
    private var fontSizeStepper: NSStepper?
    private var lineSpacingStepper: NSStepper?

    init(printView: UkigamiPrintView, editorFontSize: Int, editorLineSpacing: Int) {
        self.editorFontSize = editorFontSize
        self.editorLineSpacing = editorLineSpacing
        self.matchesEditor = PrintOptions.matchesEditorTypography
        self.printFontSize = PrintOptions.fontSize ?? editorFontSize
        self.printLineSpacing = PrintOptions.lineSpacing ?? editorLineSpacing
        self.printsHeader = PrintOptions.printsHeader
        self.printsFooter = PrintOptions.printsFooter
        self.printInvisibles = PrintOptions.printInvisibles
        self.printView = printView
        super.init(nibName: nil, bundle: nil)
        // 印刷パネルのオプション切替ポップアップに出る名前＝アプリ名。
        title = (Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? "Ukigami"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - 文字サイズ・行間

    /// いま刷る文字サイズ・行間（エディタに合わせる／印刷用の値）。
    private var effectiveFontSize: Int { matchesEditor ? editorFontSize : printFontSize }
    private var effectiveLineSpacing: Int { matchesEditor ? editorLineSpacing : printLineSpacing }

    /// 印刷ビューへ反映（プレビューは keyPathsForValuesAffectingPreview で再描画される）。
    private func pushTypography() {
        printView?.setTypography(fontSize: effectiveFontSize, lineSpacing: effectiveLineSpacing)
    }

    /// 数値行の表示値と有効/無効を、チェック状態に合わせて更新する。
    /// チェック ON のときはエディタの値（＝いま刷られる値）を淡色で見せる。
    private func refreshNumberRows() {
        let editable = !matchesEditor
        fontSizeField?.integerValue = effectiveFontSize
        lineSpacingField?.integerValue = effectiveLineSpacing
        fontSizeStepper?.integerValue = effectiveFontSize
        lineSpacingStepper?.integerValue = effectiveLineSpacing
        for control in [fontSizeField, lineSpacingField, fontSizeStepper, lineSpacingStepper] as [NSControl?] {
            control?.isEnabled = editable
        }
        for label in numberLabels { label.isEnabled = editable }
        for unit in unitLabels { unit.textColor = editable ? .labelColor : .disabledControlTextColor }
    }

    // MARK: - ビュー

    override func loadView() {
        let hPadding: CGFloat = 20
        let vPadding: CGFloat = 16
        let rowGap: CGFloat = 8
        let rowHeight: CGFloat = 22
        let indent: CGFloat = 20          // 数値行はチェックボックスの文字位置に揃えて字下げ
        let sectionGap: CGFloat = 12      // 区切り線の上下
        let fieldWidth: CGFloat = 44

        func checkbox(_ title: String, _ on: Bool, tag: Int) -> NSButton {
            let cb = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggle(_:)))
            cb.state = on ? .on : .off
            cb.tag = tag
            cb.sizeToFit()
            return cb
        }

        // 上段: 「エディタの文字サイズと行間を使う」＋数値行2つ（ラベル右揃え・共通幅／欄／pt／ステッパー）。
        let matchBox = checkbox(String(localized: "Use editor font size and line spacing"), matchesEditor, tag: 3)
        numberLabels = [String(localized: "Font size:"), String(localized: "Line spacing:")].map {
            let label = NSTextField(labelWithString: $0)
            label.alignment = .right
            label.sizeToFit()
            return label
        }
        let labelWidth = numberLabels.map(\.frame.width).max() ?? 60
        let ranges = [PrintOptions.fontSizeRange, PrintOptions.lineSpacingRange]
        var numberRows: [[NSView]] = []
        for (index, range) in ranges.enumerated() {
            let field = NSTextField(string: "")
            field.alignment = .right
            field.frame.size = NSSize(width: fieldWidth, height: rowHeight)
            field.tag = index
            field.delegate = self
            field.target = self
            field.action = #selector(numberFieldCommitted(_:))
            field.cell?.sendsActionOnEndEditing = true
            let unit = NSTextField(labelWithString: String(localized: "pt", comment: "Print panel: unit after the font size / line spacing fields"))
            unit.sizeToFit()
            let stepper = NSStepper()
            stepper.minValue = Double(range.lowerBound)
            stepper.maxValue = Double(range.upperBound)
            stepper.increment = 1
            stepper.valueWraps = false
            stepper.tag = index
            stepper.target = self
            stepper.action = #selector(stepperChanged(_:))
            stepper.sizeToFit()
            if index == 0 { fontSizeField = field; fontSizeStepper = stepper }
            else { lineSpacingField = field; lineSpacingStepper = stepper }
            unitLabels.append(unit)
            numberRows.append([numberLabels[index], field, unit, stepper])
        }

        // 下段: ヘッダ / フッタ / 不可視文字（tag で対応プロパティを判別）。
        let toggles = [
            checkbox(String(localized: "Print header (file name, date)"), printsHeader, tag: 0),
            checkbox(String(localized: "Print footer (page number)"), printsFooter, tag: 1),
            checkbox(String(localized: "Print invisible characters"), printInvisibles, tag: 2),
        ]
        let separator = NSBox()
        separator.boxType = .separator

        let numberRowWidth = indent + labelWidth + 6 + fieldWidth + 4
            + numberRows[0][2].frame.width + 4 + numberRows[0][3].frame.width
        let contentWidth = max(([matchBox] + toggles).map(\.frame.width).max() ?? 200, numberRowWidth)
        let totalHeight = vPadding * 2 + rowHeight * 6 + rowGap * 4 + sectionGap * 2 + 1

        let container = NSView(frame: NSRect(x: 0, y: 0,
                                             width: contentWidth + hPadding * 2,
                                             height: totalHeight))
        // 上詰めで縦に積む（座標は下原点なので上の行ほど y が大きい）。
        var top = totalHeight - vPadding
        func place(_ view: NSView, x: CGFloat) {
            view.setFrameOrigin(NSPoint(x: x, y: top - rowHeight + (rowHeight - view.frame.height) / 2))
            // 左は固定・縦位置は中央基準で保つ（パネルがアクセサリ域を広げても崩れない）。
            view.autoresizingMask = [.maxXMargin, .minYMargin, .maxYMargin]
            container.addSubview(view)
        }
        place(matchBox, x: hPadding)
        top -= rowHeight + rowGap
        for row in numberRows {
            var x = hPadding + indent
            row[0].frame.size.width = labelWidth
            place(row[0], x: x); x += labelWidth + 6
            place(row[1], x: x); x += fieldWidth + 4
            place(row[2], x: x); x += row[2].frame.width + 4
            place(row[3], x: x)
            top -= rowHeight + rowGap
        }
        top += rowGap - sectionGap
        separator.frame = NSRect(x: hPadding, y: top - 1, width: contentWidth, height: 1)
        separator.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        container.addSubview(separator)
        top -= 1 + sectionGap
        for (index, cb) in toggles.enumerated() {
            place(cb, x: hPadding)
            top -= rowHeight + (index < toggles.count - 1 ? rowGap : 0)
        }
        view = container
        refreshNumberRows()
    }

    // MARK: - 操作

    @objc private func toggle(_ sender: NSButton) {
        let on = (sender.state == .on)   // 各 didSet 経由で永続化＋印刷ビューへ反映
        switch sender.tag {
        case 0: printsHeader = on
        case 1: printsFooter = on
        case 2: printInvisibles = on
        default:
            matchesEditor = on
            refreshNumberRows()
        }
    }

    @objc private func stepperChanged(_ sender: NSStepper) {
        setNumber(sender.integerValue, tag: sender.tag)
        refreshNumberRows()
    }

    /// 数値欄の確定（Return・フォーカス移動）。範囲外・数値以外は範囲内へ丸めて表示し直す。
    @objc private func numberFieldCommitted(_ sender: NSTextField) {
        setNumber(sender.integerValue, tag: sender.tag)
        refreshNumberRows()
    }

    /// 入力中もプレビューへ反映する（確定せずにプリントを押しても入力値で刷られるように）。
    /// 欄の文字は書き換えない（「12」を打つ途中の「1」を 6 に丸めて書き戻さないため）。
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let value = Int(field.stringValue.trimmingCharacters(in: .whitespaces)) else { return }
        setNumber(value, tag: field.tag)
    }

    private func setNumber(_ value: Int, tag: Int) {
        guard !matchesEditor else { return }
        if tag == 0 {
            let clamped = min(max(value, PrintOptions.fontSizeRange.lowerBound), PrintOptions.fontSizeRange.upperBound)
            if clamped != printFontSize { printFontSize = clamped }
        } else {
            let clamped = min(max(value, PrintOptions.lineSpacingRange.lowerBound), PrintOptions.lineSpacingRange.upperBound)
            if clamped != printLineSpacing { printLineSpacing = clamped }
        }
    }

    // MARK: - NSPrintPanelAccessorizing

    /// 印刷パネルの「詳細を表示」していない状態でも設定内容が読める要約行。
    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        func mark(_ on: Bool) -> String { on ? String(localized: "On") : String(localized: "Off") }
        func points(_ editorValue: Int, _ printValue: Int) -> String {
            matchesEditor ? String(localized: "Same as editor (\(editorValue) pt)")
                          : String(localized: "\(printValue) pt")
        }
        return [
            [.itemName: String(localized: "Font size"), .itemDescription: points(editorFontSize, printFontSize)],
            [.itemName: String(localized: "Line spacing"), .itemDescription: points(editorLineSpacing, printLineSpacing)],
            [.itemName: String(localized: "Print header (file name, date)"), .itemDescription: mark(printsHeader)],
            [.itemName: String(localized: "Print footer (page number)"), .itemDescription: mark(printsFooter)],
            [.itemName: String(localized: "Print invisible characters"), .itemDescription: mark(printInvisibles)],
        ]
    }

    /// これらの keyPath の変化で印刷プレビューを再描画させる。
    func keyPathsForValuesAffectingPreview() -> Set<String> {
        ["matchesEditor", "printFontSize", "printLineSpacing",
         "printsHeader", "printsFooter", "printInvisibles"]
    }
}
