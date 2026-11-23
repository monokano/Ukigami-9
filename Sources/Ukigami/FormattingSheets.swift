//
//  FormattingSheets.swift
//  Ukigami
//
//  整形パネルのサブ UI（Swift版整形パネル仕様.md §6）。
//  - FormattingNameSheet     … セット名入力（新規／別名で保存／名称変更）
//  - FormattingStepEditor    … 検索置換の行エディタ（検証・名前生成・Perl 時は置換欄を隠す）
//  ※ FormattingManageSheet（セット管理シート）は 2026-07-11 に廃止＝セット一覧サイドバー
//    （FormattingSetsSidebar.swift・仕様 §12）へ置き換え。
//  ※ FormattingCharClassSheet（文字クラス設定シート）は 2026-07-15 に廃止＝文字クラスは
//    FormattingTables の定数固定でカスタマイズ不可にした。
//

import AppKit

// MARK: - セット名入力

@MainActor
enum FormattingNameSheet {

    /// 名前を入力させて completion に渡す（キャンセルなら nil）。
    /// `isNameTaken` を渡すと使用中の名前を弾く＝入力欄の下に「この名前は使われています」を
    /// 出して保存ボタンを無効にする（同名セットの存在を完全に防止＝Xojo 版踏襲・2026-07-12）。
    static func begin(on window: NSWindow, title: String, initialName: String,
                      placeholder: String = String(localized: "Set name"),
                      isNameTaken: ((String) -> Bool)? = nil,
                      completion: @escaping (String?) -> Void) {
        let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 128),
                            styleMask: [.titled], backing: .buffered, defer: false)
        guard let content = sheet.contentView else { return }

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.boldSystemFont(ofSize: 13)
        let field = NSTextField(string: initialName)
        field.placeholderString = placeholder
        // 使用中の名前の警告（普段は透明のまま行だけ確保＝出没でレイアウトを動かさない）
        let errorLabel = NSTextField(labelWithString: String(localized: "This name is already in use."))
        errorLabel.font = NSFont.systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true
        let cancelButton = NSButton(title: String(localized: "Cancel"), target: nil, action: nil)
        cancelButton.keyEquivalent = "\u{1b}"
        let saveButton = NSButton(title: String(localized: "Save"), target: nil, action: nil)
        saveButton.keyEquivalent = "\r"

        for view in [label, field, errorLabel, cancelButton, saveButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            errorLabel.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 4),
            errorLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            errorLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor,
                                                 constant: -16),
            saveButton.topAnchor.constraint(equalTo: errorLabel.bottomAnchor, constant: 10),
            saveButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            saveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
        ])

        let validator = NameValidator(field: field, errorLabel: errorLabel,
                                      saveButton: saveButton, isNameTaken: isNameTaken)
        validator.update()   // 初期名（別名で保存＝元の名前のまま等）も判定して初期状態を決める

        let handler = SheetHandler(sheet: sheet, parent: window)
        cancelButton.target = handler
        cancelButton.action = #selector(SheetHandler.cancel(_:))
        saveButton.target = handler
        saveButton.action = #selector(SheetHandler.confirm(_:))
        handler.onFinish = { [validator] confirmed in
            // 念のため確定時にも検証（無効ボタンは押せないが、二重の防波堤）
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let valid = !name.isEmpty && !(isNameTaken?(name) ?? false)
            completion(confirmed && valid ? name : nil)
            _ = validator   // シート表示中の寿命保持
        }
        window.beginSheet(sheet) { _ in }
        sheet.makeFirstResponder(field)
    }

    /// 入力のたびに「使用中の名前か」を判定して、警告表示と保存ボタンの有効/無効を切り替える。
    private final class NameValidator: NSObject, NSTextFieldDelegate {
        private let field: NSTextField
        private let errorLabel: NSTextField
        private let saveButton: NSButton
        private let isNameTaken: ((String) -> Bool)?

        init(field: NSTextField, errorLabel: NSTextField, saveButton: NSButton,
             isNameTaken: ((String) -> Bool)?) {
            self.field = field
            self.errorLabel = errorLabel
            self.saveButton = saveButton
            self.isNameTaken = isNameTaken
            super.init()
            field.delegate = self
        }

        func controlTextDidChange(_ obj: Notification) { update() }

        func update() {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let taken = isNameTaken?(name) ?? false
            errorLabel.isHidden = !taken
            saveButton.isEnabled = !taken && !name.isEmpty
        }
    }
}

/// シートの終了処理（confirmed を completion へ渡す共通の小物）。
@MainActor
private final class SheetHandler: NSObject {
    private let sheet: NSPanel
    private let parent: NSWindow
    var onFinish: ((Bool) -> Void)?
    private static var retained: [SheetHandler] = []   // シート表示中は自分を生かしておく

    init(sheet: NSPanel, parent: NSWindow) {
        self.sheet = sheet
        self.parent = parent
        super.init()
        Self.retained.append(self)
    }

    @objc func cancel(_ sender: Any?) { finish(false) }
    @objc func confirm(_ sender: Any?) { finish(true) }

    func finish(_ confirmed: Bool) {
        parent.endSheet(sheet)
        sheet.orderOut(nil)
        onFinish?(confirmed)
        Self.retained.removeAll { $0 === self }
    }
}

// MARK: - 検索置換の行エディタ（Xojo 版 FormatSheet 相当）

@MainActor
final class FormattingStepEditor: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {

    private static var retained: [FormattingStepEditor] = []

    /// シートのサイズ記憶（コンテンツサイズ。2026-07-17）。
    private enum SizeKey {
        static let width  = "stepEditorSheetWidth"
        static let height = "stepEditorSheetHeight"
    }
    private static let defaultContentSize = NSSize(width: 460, height: 460)
    private static let minContentSize = NSSize(width: 460, height: 420)

    private let sheet: NSPanel
    private let parent: NSWindow
    private let original: FormatStep?
    private let completion: (FormatStep?) -> Void

    private let findLabel = NSTextField(labelWithString: String(localized: "Find:"))
    private var findTextView: NSTextView!
    private var findScroll: NSScrollView!
    private let replaceLabel = NSTextField(labelWithString: String(localized: "Replace:"))
    private var replaceTextView: NSTextView!
    private var replaceScroll: NSScrollView!
    private let regexCheckbox = NSButton(checkboxWithTitle: String(localized: "Regular Expression"),
                                         target: nil, action: nil)
    private let pcreRadio = NSButton(radioButtonWithTitle: "PCRE2", target: nil, action: nil)
    private let perlRadio = NSButton(radioButtonWithTitle: "Perl", target: nil, action: nil)
    private let ignoreCaseCheckbox = NSButton(checkboxWithTitle: String(localized: "Ignore Case"),
                                              target: nil, action: nil)
    /// @ ボタン（正規表現記法の挿入。検索置換パネルと同じ RegexInsertMenu を流用＝2026-08-04）。
    /// 各欄のラベル行の右端に置く。**PCRE2 のときだけ有効、それ以外はグレーアウト**＝検索パネルと
    /// 同じ（ステップ393。それまでは隠していた）。置換欄の @ は Perl で置換欄ごと隠れる。
    private var findInsertButton: HoverIconButton!
    private var replaceInsertButton: HoverIconButton!
    private var findInsertMenu: NSMenu!
    private var replaceInsertMenu: NSMenu!
    private let verifyButton = NSButton(title: String(localized: "Verify"), target: nil, action: nil)
    /// 検証結果（パターンエラー等）を「検証」ボタンの右に出すラベル（検索パネルのステータス表示と同役）。
    private let verifyStatusLabel = NSTextField(labelWithString: "")
    private let nameField = NSTextField(string: "")
    private let generateButton = NSButton(title: String(localized: "Generate"),
                                          target: nil, action: nil)
    private var noteTextView: NSTextView!
    private var noteScroll: NSScrollView!
    private let saveButton = NSButton(title: String(localized: "Save"), target: nil, action: nil)

    /// 検索欄・置換欄の行高さ固定（検索パネルと同じ＝文字サイズ×1.2 をフォントに依らず強制）。
    private var fieldLineHeight: CGFloat = 0
    private var fieldBaselineOffset: CGFloat = 0
    /// 直近に適用したフォント設定（変更検出用。サイズは専用キー＝検索パネルと連動しない
    /// ため、ここで見るのはファミリー／スタイルのみ）。
    private var appliedFontFamily: String?
    private var appliedFontFace: String?
    /// 適用済みの「正規表現をカラーリングする」設定（UserDefaults.didChange の間引き用）。
    private var appliedRegexColoring: Bool?
    /// 適用済みの「不可視文字をグレーにする」設定（同・間引き用）。
    private var appliedFieldInvisiblesGray: Bool?
    /// フォント設定（検索パネル側の ≡▾「フォント…」でのファミリー/スタイル変更）のライブ反映用。
    private var defaultsObserver: NSObjectProtocol?

    /// シートがキーウィンドウの行エディタ（表示メニューの 大きく/小さく の振り分け判定用）。
    static var keyInstance: FormattingStepEditor? {
        retained.first { $0.sheet.isKeyWindow }
    }

    /// 行エディタを開く。`step` が nil なら新規（確定内容を completion で受け取り呼び出し側が追加）。
    static func begin(on window: NSWindow, step: FormatStep?,
                      completion: @escaping (FormatStep?) -> Void) {
        let editor = FormattingStepEditor(parent: window, step: step, completion: completion)
        retained.append(editor)
        editor.present()
    }

    private init(parent: NSWindow, step: FormatStep?, completion: @escaping (FormatStep?) -> Void) {
        self.parent = parent
        self.original = step
        self.completion = completion
        // 前回のシートサイズを復元（未保存なら既定。最小サイズ未満は最小へ丸める）。
        let defaults = UserDefaults.standard
        let savedWidth = CGFloat(defaults.double(forKey: SizeKey.width))
        let savedHeight = CGFloat(defaults.double(forKey: SizeKey.height))
        let size = NSSize(
            width: savedWidth > 0 ? max(savedWidth, Self.minContentSize.width)
                                  : Self.defaultContentSize.width,
            height: savedHeight > 0 ? max(savedHeight, Self.minContentSize.height)
                                    : Self.defaultContentSize.height)
        sheet = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.contentMinSize = Self.minContentSize
        super.init()
        buildUI()
        loadStep()
        applyFieldFont()

        // 検索パネル側でのフォント設定変更（≡▾「フォント…」・⌘+/⌘-）をライブ反映する。
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fieldFontMayHaveChanged() }
        }
    }

    private func present() {
        parent.beginSheet(sheet) { _ in }
        sheet.makeFirstResponder(findTextView)
        // 長い内容でも先頭から表示する（レイアウト確定後に先頭へスクロール）。
        findTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        replaceTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        noteTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    /// 検索欄・置換欄＝検索パネルと同じ構成（UkigamiLayoutManager で不可視文字を常時可視化）。
    private static func makePatternField() -> (NSScrollView, NSTextView) {
        let storage = NSTextStorage()
        let layoutManager = UkigamiLayoutManager()
        layoutManager.showsInvisibles = true
        layoutManager.invisiblesColor = .ukigamiFieldInvisiblesRed   // 検索パネルと同じ薄い赤（正規表現オフ時）
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer()
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        let textView = NSTextView(frame: .zero, textContainer: container)
        configureTextArea(textView)
        return (Self.wrapInScroll(textView), textView)
    }

    /// メモ欄＝不可視文字表示なしの素の複数行テキスト（空のときはプレースホルダーを表示）。
    private static func makeNoteField() -> (NSScrollView, NSTextView) {
        let textView = PlaceholderTextView()
        textView.placeholderString = String(localized: "Note")
        configureTextArea(textView)
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.typingAttributes = [.font: NSFont.systemFont(ofSize: 13),
                                     .foregroundColor: NSColor.textColor]
        return (Self.wrapInScroll(textView), textView)
    }

    private static func configureTextArea(_ textView: NSTextView) {
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFontPanel = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        // maxSize 既定値は生成時 frame（.zero）由来＝ビューが内容の高さまで伸びられず
        // 末尾までスクロールできなくなる（チェック項目編集シートと同じ手当て。2026-07-22）。
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        // 本文・検索パネルと揃える（ステップ400）
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
    }

    private static func wrapInScroll(_ textView: NSTextView) -> NSScrollView {
        let scroll = InputFieldScrollView()   // 枠と地色（ステップ386）
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = textView
        return scroll
    }

    private func buildUI() {
        guard let content = sheet.contentView else { return }
        (findScroll, findTextView) = Self.makePatternField()
        (replaceScroll, replaceTextView) = Self.makePatternField()
        (noteScroll, noteTextView) = Self.makeNoteField()
        // delegate＝検証結果のクリア（検索欄）と Tab キーでのフォーカス巡回（3欄とも）。
        findTextView.delegate = self
        replaceTextView.delegate = self
        noteTextView.delegate = self
        findTextView.layoutManager?.delegate = self     // 行高さ固定（検索パネルと同じ）
        replaceTextView.layoutManager?.delegate = self

        regexCheckbox.target = self
        regexCheckbox.action = #selector(optionsChanged(_:))
        pcreRadio.target = self
        pcreRadio.action = #selector(optionsChanged(_:))
        perlRadio.target = self
        perlRadio.action = #selector(optionsChanged(_:))
        verifyButton.target = self
        verifyButton.action = #selector(verifyPattern(_:))
        generateButton.target = self
        generateButton.action = #selector(generateName(_:))
        nameField.placeholderString = String(localized: "Name (required)")
        nameField.delegate = self

        // @ ボタン＝検索置換パネルと同じ見た目（symbol "at"・11pt・light）と同じメニュー。
        let findInsert = HoverIconButton(
            symbolName: "at",
            accessibilityDescription: String(localized: "Insert Pattern"),
            pointSize: 11, weight: .light)
        findInsert.toolTip = String(localized: "Insert Pattern")
        findInsert.target = self
        findInsert.action = #selector(showFindInsertMenu(_:))
        findInsertButton = findInsert
        let replaceInsert = HoverIconButton(
            symbolName: "at",
            accessibilityDescription: String(localized: "Insert Pattern"),
            pointSize: 11, weight: .light)
        replaceInsert.toolTip = String(localized: "Insert Pattern")
        replaceInsert.target = self
        replaceInsert.action = #selector(showReplaceInsertMenu(_:))
        replaceInsertButton = replaceInsert
        findInsertMenu = RegexInsertMenu.makeMenu(kind: .search, target: self,
                                                  action: #selector(insertRegexToken(_:)))
        replaceInsertMenu = RegexInsertMenu.makeMenu(kind: .replace, target: self,
                                                     action: #selector(insertRegexToken(_:)))

        verifyStatusLabel.font = .systemFont(ofSize: 11)
        verifyStatusLabel.textColor = .secondaryLabelColor
        verifyStatusLabel.lineBreakMode = .byTruncatingTail
        // 長いエラーメッセージでシートが広がらないよう、ラベル側が縮んで省略する。
        verifyStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let nameLabel = NSTextField(labelWithString: String(localized: "Name:"))
        let noteLabel = NSTextField(labelWithString: String(localized: "Note:"))
        let cancelButton = NSButton(title: String(localized: "Cancel"), target: self,
                                    action: #selector(cancel(_:)))
        cancelButton.keyEquivalent = "\u{1b}"
        saveButton.target = self
        saveButton.action = #selector(save(_:))
        saveButton.keyEquivalent = "\r"

        let views: [NSView] = [findLabel, findScroll, findInsert, verifyButton, verifyStatusLabel,
                               replaceLabel, replaceScroll, replaceInsert,
                               regexCheckbox, pcreRadio, perlRadio, ignoreCaseCheckbox,
                               nameLabel, nameField, generateButton, noteLabel, noteScroll,
                               cancelButton, saveButton]
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }

        // 検索欄と置換欄は同じ高さで伸縮（Perl 時は置換欄を隠して検索欄を広げる＝制約を差し替え）
        equalHeightsConstraint = findScroll.heightAnchor.constraint(
            equalTo: replaceScroll.heightAnchor)
        replaceCollapseConstraint = replaceScroll.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            findLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            findLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            // @ ボタンは各欄のラベル行の右端（欄の右端に揃える）。ラベル（16pt）より箱が
            // 大きい（20pt）ため上下に 2pt ずつはみ出すが、記号自体は箱の中で小さく描かれる
            // （11pt）ので詰まって見えない＝ラベルと centerY 合わせでよい（実測 2026-08-04）。
            findInsert.centerYAnchor.constraint(equalTo: findLabel.centerYAnchor),
            findInsert.trailingAnchor.constraint(equalTo: findScroll.trailingAnchor),
            findScroll.topAnchor.constraint(equalTo: findLabel.bottomAnchor, constant: 4),
            findScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            findScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            findScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 60),

            replaceLabel.topAnchor.constraint(equalTo: findScroll.bottomAnchor, constant: 10),
            replaceLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            replaceInsert.centerYAnchor.constraint(equalTo: replaceLabel.centerYAnchor),
            replaceInsert.trailingAnchor.constraint(equalTo: replaceScroll.trailingAnchor),
            replaceScroll.topAnchor.constraint(equalTo: replaceLabel.bottomAnchor, constant: 4),
            replaceScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            replaceScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            equalHeightsConstraint,

            regexCheckbox.topAnchor.constraint(equalTo: replaceScroll.bottomAnchor, constant: 12),
            regexCheckbox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            pcreRadio.centerYAnchor.constraint(equalTo: regexCheckbox.centerYAnchor),
            pcreRadio.leadingAnchor.constraint(equalTo: regexCheckbox.trailingAnchor, constant: 12),
            perlRadio.centerYAnchor.constraint(equalTo: regexCheckbox.centerYAnchor),
            perlRadio.leadingAnchor.constraint(equalTo: pcreRadio.trailingAnchor, constant: 8),
            ignoreCaseCheckbox.centerYAnchor.constraint(equalTo: regexCheckbox.centerYAnchor),
            ignoreCaseCheckbox.leadingAnchor.constraint(greaterThanOrEqualTo: perlRadio.trailingAnchor,
                                                        constant: 16),
            ignoreCaseCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor,
                                                         constant: -16),

            verifyButton.topAnchor.constraint(equalTo: regexCheckbox.bottomAnchor, constant: 10),
            verifyButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            verifyStatusLabel.centerYAnchor.constraint(equalTo: verifyButton.centerYAnchor),
            verifyStatusLabel.leadingAnchor.constraint(equalTo: verifyButton.trailingAnchor,
                                                       constant: 8),
            verifyStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor,
                                                        constant: -16),

            nameLabel.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            nameLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            nameField.topAnchor.constraint(equalTo: verifyButton.bottomAnchor, constant: 14),
            nameField.leadingAnchor.constraint(equalTo: noteScroll.leadingAnchor),
            generateButton.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            generateButton.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: 8),
            generateButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            noteLabel.topAnchor.constraint(equalTo: noteScroll.topAnchor, constant: 2),
            noteLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            noteScroll.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 8),
            noteScroll.leadingAnchor.constraint(greaterThanOrEqualTo: noteLabel.trailingAnchor,
                                                constant: 8),
            noteScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            noteScroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -110),
            noteScroll.heightAnchor.constraint(equalToConstant: 80),

            saveButton.topAnchor.constraint(equalTo: noteScroll.bottomAnchor, constant: 14),
            saveButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            saveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
        ])
    }

    private var equalHeightsConstraint: NSLayoutConstraint!
    private var replaceCollapseConstraint: NSLayoutConstraint!

    private func loadStep() {
        if let original {
            if case .findReplace(let engine) = original.kind {
                regexCheckbox.state = engine == .plain ? .off : .on
                pcreRadio.state = engine == .perl ? .off : .on
                perlRadio.state = engine == .perl ? .on : .off
            }
            findTextView.string = original.find
            replaceTextView.string = original.replace
            ignoreCaseCheckbox.state = original.ignoresCase ? .on : .off
            nameField.stringValue = original.name
            noteTextView.string = original.note
            // .string 代入後は選択が末尾に残り、表示時に末尾へスクロールされてしまう＝先頭へ戻す
            //（チェック項目編集シートと同じ手当て）。
            findTextView.setSelectedRange(NSRange(location: 0, length: 0))
            replaceTextView.setSelectedRange(NSRange(location: 0, length: 0))
            noteTextView.setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            regexCheckbox.state = .off
            pcreRadio.state = .on
        }
        applyOptionStates()
        // 欄への代入はデリゲート通知を伴わないので明示的に判定する（新規は両欄とも空＝無効）。
        updateSaveEnabled()
    }

    // MARK: 検索欄・置換欄のフォント（ファミリー/スタイルは検索パネルと共有＝FindFieldFont。
    // 文字サイズだけシート専用キーで独立＝検索パネルと連動しない。ユーザー要望 2026-07-11）

    /// 表示メニューの 大きく/小さく（シートがキーのとき MenuActions から振り向けられる）。
    /// 検索欄と置換欄の両方同時に効く（検索パネルと同じ扱い。サイズの保存先は別）。
    func adjustFieldFontSize(by delta: CGFloat) {
        FindFieldFont.stepEditorSize += delta
        applyFieldFont()
    }

    /// フォント設定（ファミリー／スタイル）が変わったときだけ再適用する
    /// （UserDefaults.didChange の間引き。検索パネルと同じ）。
    private func fieldFontMayHaveChanged() {
        let defaults = UserDefaults.standard
        let family = defaults.string(forKey: FindFieldFont.Key.family) ?? ""
        let face = defaults.string(forKey: FindFieldFont.Key.face) ?? ""
        if family != appliedFontFamily || face != appliedFontFace {
            applyFieldFont()   // 末尾で refreshRegexHighlighting() も掛かる
            return
        }
        // 設定「正規表現をカラーリングする」「不可視文字をグレーにする」の変更もライブ反映する
        // （シートを開いたまま切替可）。
        if UkigamiSettings.regexSyntaxColoring != appliedRegexColoring
            || UkigamiSettings.fieldInvisiblesAlwaysGray != appliedFieldInvisiblesGray {
            refreshRegexHighlighting()
        }
    }

    /// フォントを検索欄・置換欄へ反映する。不可視文字グリフのサイズと
    /// 行高さ固定（文字サイズ×1.2）も連動して更新する（検索パネルと同じ方式）。
    private func applyFieldFont() {
        let size = FindFieldFont.stepEditorSize
        let font = FindFieldFont.resolvedFont(ofSize: size)
        appliedFontFamily = UserDefaults.standard.string(forKey: FindFieldFont.Key.family) ?? ""
        appliedFontFace = UserDefaults.standard.string(forKey: FindFieldFont.Key.face) ?? ""

        fieldLineHeight = (size * 1.2).rounded()
        let ascent = font.ascender
        let descent = -font.descender   // descender は負値
        fieldBaselineOffset = ((fieldLineHeight - (ascent + descent)) / 2 + ascent).rounded()

        for textView in [findTextView, replaceTextView] {
            guard let textView else { continue }
            textView.font = font
            textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
            if let storage = textView.textStorage {
                let full = NSRange(location: 0, length: storage.length)
                storage.addAttribute(.font, value: font, range: full)
                storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: full)
            }
            (textView.layoutManager as? UkigamiLayoutManager)?.invisiblesFontSize = size
            // 行高さの変更を全行へ反映させる。
            if let layoutManager = textView.layoutManager, let container = textView.textContainer {
                let length = textView.textStorage?.length ?? 0
                layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length),
                                               actualCharacterRange: nil)
                layoutManager.ensureLayout(for: container)
            }
            textView.needsDisplay = true
        }
        refreshRegexHighlighting()   // .string 直接代入（loadStep）の後は必ずここを通る
    }

    /// 検索欄・置換欄をエンジンに合わせた文法でシンタックスカラーリングする
    /// （PCRE2＝パターン/拡張置換・Perl＝ワンライナー簡易着色・plain＝無色）。
    /// temporary attributes なので内容・undo には影響しない。
    private func refreshRegexHighlighting() {
        // 設定「正規表現をカラーリングする」が OFF なら .none＝着色を除去し
        // 不可視文字色も通常（赤）へ戻す（apply(.none) がその両方を行う）。
        let coloringEnabled = UkigamiSettings.regexSyntaxColoring
        appliedRegexColoring = coloringEnabled
        appliedFieldInvisiblesGray = UkigamiSettings.fieldInvisiblesAlwaysGray
        let engine = selectedEngine
        let findMode: RegexSyntaxHighlighter.Mode
        switch engine {
        case .plain: findMode = .none
        case .pcre: findMode = coloringEnabled ? .pcrePattern : .none
        case .perl: findMode = coloringEnabled ? .perlScript : .none
        }
        if let findTextView {
            RegexSyntaxHighlighter.apply(to: findTextView, mode: findMode)
        }
        if let replaceTextView {
            let replaceMode: RegexSyntaxHighlighter.Mode =
                (engine == .pcre && coloringEnabled) ? .pcreReplacement : .none
            RegexSyntaxHighlighter.apply(to: replaceTextView, mode: replaceMode)
        }
    }

    /// 各行の高さを固定値に強制する（検索パネル・エディタと同じ仕組み）。
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard fieldLineHeight > 0 else { return false }
        lineFragmentRect.pointee.size.height = fieldLineHeight
        lineFragmentUsedRect.pointee.size.height = fieldLineHeight
        baselineOffset.pointee = fieldBaselineOffset
        return true
    }

    /// 検索欄が編集されたら古い検証結果を消す（検索パネルの clearStatus と同役）。
    func textDidChange(_ notification: Notification) {
        let textView = notification.object as? NSTextView
        if textView === findTextView {
            clearVerifyStatus()
        }
        if textView === findTextView || textView === replaceTextView {
            refreshRegexHighlighting()
        }
        if textView === findTextView {
            updateSaveEnabled()   // 検索欄が空になったら保存を止める（ステップ222）
            updateVerifyEnabled()
        }
    }

    // MARK: Tab キーでのフォーカス巡回（タブ文字は入力しない＝ユーザー要望 2026-07-11）

    /// Tab で巡回する順序＝検索欄→置換欄→名前欄→メモ欄→検索欄…（⇧Tab は逆順）。
    /// Perl 時は隠れている置換欄を飛ばす。
    private var tabCycle: [NSView] {
        var views: [NSView] = [findTextView]
        if !replaceScroll.isHidden { views.append(replaceTextView) }
        views.append(nameField)
        views.append(noteTextView)
        return views
    }

    private func moveFocus(from view: NSView, forward: Bool) {
        let cycle = tabCycle
        guard let index = cycle.firstIndex(where: { $0 === view }) else { return }
        let next = cycle[(index + (forward ? 1 : cycle.count - 1)) % cycle.count]
        if sheet.makeFirstResponder(next) {
            // フィールドへ Tab で入ったときの標準挙動に合わせて全選択
            //（NSTextField は makeFirstResponder が自動で全選択する）。
            (next as? NSTextView)?.selectAll(nil)
            // 移動元の選択は解除してキャレットだけ残す（NSTextView はフォーカスが外れても
            // 選択の灰色表示が残るため。ユーザー要望 2026-07-11）。
            if let previous = view as? NSTextView {
                previous.setSelectedRange(
                    NSRange(location: previous.selectedRange().upperBound, length: 0))
            }
        }
    }

    /// 検索欄・置換欄・メモ欄（NSTextView）の Tab/⇧Tab。
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSStandardKeyBindingResponding.insertTab(_:)):
            moveFocus(from: textView, forward: true)
            return true
        case #selector(NSStandardKeyBindingResponding.insertBacktab(_:)):
            moveFocus(from: textView, forward: false)
            return true
        default:
            return false
        }
    }

    /// 名前欄（NSTextField）の Tab/⇧Tab（キービューループ任せだとボタン類へ流れて巡回にならない）。
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        guard control === nameField else { return false }
        switch commandSelector {
        case #selector(NSStandardKeyBindingResponding.insertTab(_:)):
            moveFocus(from: nameField, forward: true)
            return true
        case #selector(NSStandardKeyBindingResponding.insertBacktab(_:)):
            moveFocus(from: nameField, forward: false)
            return true
        default:
            return false
        }
    }

    private var selectedEngine: FindEngine {
        guard regexCheckbox.state == .on else { return .plain }
        return perlRadio.state == .on ? .perl : .pcre
    }

    @objc private func optionsChanged(_ sender: Any?) {
        clearVerifyStatus()   // エンジンが変われば前の検証結果は当てにならない
        applyOptionStates()
    }

    private func applyOptionStates() {
        let usesRegex = regexCheckbox.state == .on
        pcreRadio.isEnabled = usesRegex
        perlRadio.isEnabled = usesRegex
        if pcreRadio.state == .off && perlRadio.state == .off { pcreRadio.state = .on }
        updateVerifyEnabled()

        // Perl は 1 行スクリプトを検索欄に書く方式＝置換欄を隠して検索欄を広げる
        let isPerl = selectedEngine == .perl
        // Perl のとき欄に書くのは perl -pe のスクリプト（s/// に限らない）＝ラベルを「スクリプト:」に
        // （ステップ394・ユーザー選択。ヘルプの「Perlのスクリプト」とも一致）。
        findLabel.stringValue = isPerl ? String(localized: "Script:") : String(localized: "Find:")
        replaceLabel.isHidden = isPerl
        replaceScroll.isHidden = isPerl
        equalHeightsConstraint.isActive = !isPerl
        replaceCollapseConstraint.isActive = isPerl
        ignoreCaseCheckbox.isEnabled = !isPerl

        // @ ボタン＝**PCRE2 のときだけ有効、それ以外はグレーアウト**（記法が PCRE2 前提のため）。
        // 検索パネルに揃えた（ステップ393。それまでは 2026-08-04 の決定で「PCRE2 以外は隠す」）。
        // 置換欄の @ だけは、Perl で置換欄ごと隠れるときに欄と一緒に隠す。
        let isPCRE = selectedEngine == .pcre
        findInsertButton.isEnabled = isPCRE
        replaceInsertButton.isEnabled = isPCRE
        replaceInsertButton.isHidden = isPerl

        refreshRegexHighlighting()   // エンジン切替（PCRE2/Perl/plain）で着色も切り替える
    }

    /// 保存できる状態か（ステップ222・ユーザー要望 2026-08-04＝チェック項目シートと同じ流儀）。
    /// **検索欄が空／名前が空（空白だけを含む）なら無効。** 検索欄は trim しない＝
    /// 半角スペースそのものを検索する項目は正当なため（チェック項目の正規表現欄と同じ理由）。
    /// 置換欄・メモ欄は空でよい（置換で消す・注記なし、はどちらも正当）。
    /// 「検証」ボタン＝**正規表現 ON かつ検索欄が空でないときだけ有効**（ステップ328）。
    /// 空のパターンは PCRE2 でも Perl でも構文上は通る＝空欄で「有効です」と返して誤解を招くため。
    /// 空の判定は保存ボタンと同じく長さ0のみ（trim しない）。
    private func updateVerifyEnabled() {
        verifyButton.isEnabled = regexCheckbox.state == .on && !findTextView.string.isEmpty
    }

    private func updateSaveEnabled() {
        let hasFind = !findTextView.string.isEmpty
        let hasName = !nameField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        saveButton.isEnabled = hasFind && hasName
    }

    /// 名前欄の入力（NSTextField）。検索欄は `textDidChange`（NSTextView）で拾う。
    func controlTextDidChange(_ obj: Notification) {
        updateSaveEnabled()
    }

    // MARK: @ メニュー（正規表現記法の挿入。検索置換パネルと同じ RegexInsertMenu）

    @objc private func showFindInsertMenu(_ sender: NSButton) {
        popUpInsertMenu(findInsertMenu, below: sender)
    }

    @objc private func showReplaceInsertMenu(_ sender: NSButton) {
        popUpInsertMenu(replaceInsertMenu, below: sender)
    }

    /// ボタン下端のすぐ下にメニューを出す（検索置換パネルの @ と同じ見え方。
    /// NSButton はフリップ座標なので y はボタン高さ＋4）。
    private func popUpInsertMenu(_ menu: NSMenu, below button: NSButton) {
        let y = button.isFlipped ? button.bounds.height + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
    }

    @objc private func insertRegexToken(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? RegexInsertMenu.TokenBox else { return }
        // 項目はカテゴリのサブメニューに属するので sender.menu はサブメニュー。
        // supermenu を辿ってトップの挿入メニューを特定し、対象欄を決める（検索パネルと同じ）。
        var topMenu = sender.menu
        while let supermenu = topMenu?.supermenu { topMenu = supermenu }
        let textView: NSTextView = (topMenu === replaceInsertMenu) ? replaceTextView : findTextView
        RegexInsertMenu.insert(box.token, into: textView)
        // 挿入後は対象欄へフォーカス（欄未フォーカスのままボタンを押しても続けて編集できる）
        sheet.makeFirstResponder(textView)
    }

    /// 名前を find/replace から自動生成（Xojo 版と同じ「find ➡ replace」。Perl は find のみ）。
    @objc private func generateName(_ sender: Any?) {
        let find = findTextView.string
        if selectedEngine == .perl {
            nameField.stringValue = find
        } else {
            nameField.stringValue = find + " ➡ " + replaceTextView.string
        }
        updateSaveEnabled()   // 代入では controlTextDidChange が飛ばない（ステップ222）
    }

    // MARK: 検証（結果は「検証」ボタン右のラベルへ＝検索パネルのステータス表示と同じ流儀）

    private func clearVerifyStatus() {
        verifyStatusLabel.stringValue = ""
        verifyStatusLabel.toolTip = nil
    }

    private func showVerifyStatus(_ message: String) {
        verifyStatusLabel.textColor = .secondaryLabelColor
        verifyStatusLabel.stringValue = message
        verifyStatusLabel.toolTip = nil
    }

    /// エラーは赤字で1行に整形して表示（全文はツールチップで読める）。
    private func showVerifyError(_ message: String) {
        let flat = message
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        verifyStatusLabel.textColor = .systemRed
        verifyStatusLabel.stringValue = flat
        verifyStatusLabel.toolTip = message == flat ? nil : message
    }

    /// パターンエラーの表示（検索パネルの showPatternError と同じ流儀。整形は RegexError の
    /// 共通ヘルパー）。エラー位置が付いていれば、検索欄の該当文字を選択して示す。
    private func showVerifyPatternError(_ error: PCRE2Regex.RegexError) {
        let (message, selection) = error.displayMessageAndSelection(
            inPattern: findTextView.string as NSString)
        showVerifyError(message)
        guard let selection else { return }
        findTextView.setSelectedRange(selection)
        findTextView.scrollRangeToVisible(selection)
        sheet.makeFirstResponder(findTextView)
    }

    @objc private func verifyPattern(_ sender: Any?) {
        clearVerifyStatus()
        switch selectedEngine {
        case .plain:
            break
        case .pcre:
            do {
                // 実行（FormattingEngine）と同じオプションでコンパイルする（ステップ331）
                var options = FormattingEngine.regexOptions
                if ignoreCaseCheckbox.state == .on { options.insert(.caseInsensitive) }
                _ = try PCRE2Regex(pattern: findTextView.string, options: options)
                showVerifyStatus(String(localized: "The pattern is valid."))
            } catch let error as PCRE2Regex.RegexError {
                showVerifyPatternError(error)
            } catch {
                showVerifyError(error.localizedDescription)
            }
        case .perl:
            verifyPerlScript()
        }
    }

    /// perl -c -e でスクリプトの構文チェック（-pe 実行前提のワンライナー検査）。
    private func verifyPerlScript() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-Mutf8", "-c", "-e", findTextView.string]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()
        do {
            try process.run()
        } catch {
            showVerifyError(error.localizedDescription)
            return
        }
        let errorData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let message = String(data: errorData, encoding: .utf8) ?? ""
        if process.terminationStatus == 0 {
            showVerifyStatus(String(localized: "The script is valid."))
        } else {
            showVerifyError(message)
        }
    }

    @objc private func cancel(_ sender: Any?) {
        finish(nil)
    }

    @objc private func save(_ sender: Any?) {
        let find = findTextView.string
        let name = nameField.stringValue
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // ステップ222 以降は**保存ボタン自体が無効**なのでここは到達しない（Return も無効な
        // ボタンには届かない）。防御として残すが、旧実装のビープは廃止＝
        // 「押せるのに鳴るだけで理由が分からない」を無くすのが今回の趣旨のため。
        guard !find.isEmpty, !name.isEmpty else { return }
        var step = original ?? FormatStep(kind: .findReplace(.plain))
        step.kind = .findReplace(selectedEngine)
        step.name = name
        step.find = find
        step.replace = selectedEngine == .perl ? "" : replaceTextView.string
        step.ignoresCase = selectedEngine != .perl && ignoreCaseCheckbox.state == .on
        step.note = noteTextView.string
        finish(step)
    }

    private func finish(_ step: FormatStep?) {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        // シートサイズを記憶（保存/キャンセル共通。次回の contentRect に使う）。
        if let contentSize = sheet.contentView?.frame.size {
            UserDefaults.standard.set(Double(contentSize.width), forKey: SizeKey.width)
            UserDefaults.standard.set(Double(contentSize.height), forKey: SizeKey.height)
        }
        parent.endSheet(sheet)
        sheet.orderOut(nil)
        completion(step)
        Self.retained.removeAll { $0 === self }
    }
}

extension FormattingStepEditor: NSTextFieldDelegate {}
