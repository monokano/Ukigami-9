//
//  CodepointPanelController.swift
//  Ukigami
//
//  コードポイントパネル（ツール > コードポイントパネル ⌘U・トグル）。
//  編集ウィンドウで選択している文字のコードポイントをチップ横並びで表示し、
//  クリックで各種書式（0061 / U+0061 / \x{0061}）のコピーができる。
//
//  動作モデル（ユーザー決定 2026-07-11）:
//  - 選択に自動追従しない。取得は「パネルを開いた時点」と「更新」ボタンのみ
//    （パネルを開く＝取得したい、の意図。確認パネルの「表示のみ・処理はユーザー開始」と同じ流儀）。
//  - 選択がなければコードポイントは表示しない（プレースホルダのみ）。
//  - 表示は先頭15スカラーまで（それ以上は注記を出して打ち切り＝待ちを作らない。当初10だったが
//    肌色つきZWJ絵文字〔👩🏽‍❤️‍💋‍👨🏻=10スカラー〕が上限に達するため15へ。ユーザー決定 2026-07-11）。
//  - 1チップ＝1 Unicodeスカラー。結合文字・異体字セレクタ・サロゲートペアが1個ずつ
//    独立して見えることが要点（絵文字+VS の検査等）。不可視文字はエディタと同じ
//    代替グリフ（U-Invisibles-R＋ユーザー上書き）で描く＝空白チップにしない。
//  - パネルは共通仕様（UkigamiPanelStyle）＝クリックしてもエディタの選択とフォーカスを奪わない。
//  - 下段＝逆方向の「コードポイント→文字」変換（Xojo 版の機能・ユーザー要望 2026-07-11）。
//    入力は3書式を自動判別（3042 / U+3042 / \x{3042}）・空白/カンマ/連結で複数可＝
//    上段の「すべてコピー」の出力をそのまま貼れる。変換は入力と同時（文書に触れない
//    自己完結の処理なので「更新はユーザー操作」の原則とは別）。受け取りはコピー＋文書へ挿入。
//

import AppKit

// MARK: - コピー書式

/// コードポイントのコピー書式。セグメントの並び順＝rawValue。選択は UserDefaults に記憶。
enum CodepointCopyFormat: Int, CaseIterable {
    case plainHex = 0   // 0061
    case uPlus = 1      // U+0061
    case pcre = 2       // \x{0061}

    /// セグメントに出す表記（ローカライズ不要の記法そのもの）。プレースホルダは NNNN でなく
    /// **XXXX**＝16進は A〜F を含むため＋アプリ内の既存表記（不可視文字設定タブの U+XXXX）と
    /// 統一（ユーザー決定 2026-07-11）。
    var sampleLabel: String {
        switch self {
        case .plainHex: return "XXXX"
        case .uPlus: return "U+XXXX"
        case .pcre: return "\\x{XXXX}"
        }
    }

    func string(for scalar: Unicode.Scalar) -> String {
        let hex = String(format: "%04X", scalar.value)
        switch self {
        case .plainHex: return hex
        case .uPlus: return "U+" + hex
        case .pcre: return "\\x{" + hex + "}"
        }
    }

    /// 複数スカラーの結合。\x{…} は連結（そのまま PCRE2 の検索欄に貼れる形）、他は空白区切り。
    func joined(_ scalars: [Unicode.Scalar]) -> String {
        let parts = scalars.map { string(for: $0) }
        return parts.joined(separator: self == .pcre ? "" : " ")
    }
}

// MARK: - チップ（1スカラー＝1チップ）

/// グリフ＋コードポイントの縦2段チップ。クリックでコピー（ホバーで薄く点灯・コピーで一瞬点滅）。
final class CodepointChipView: NSView {

    static let chipSize = NSSize(width: 56, height: 52)

    let scalar: Unicode.Scalar
    var onClick: ((CodepointChipView) -> Void)?

    private let glyphLabel = NSTextField(labelWithString: "")
    private let codeLabel = NSTextField(labelWithString: "")
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isFlashing = false { didSet { needsDisplay = true } }
    /// ホバー開始の通知（Unicode 名の1行表示に使う。クリック＝コピーとは独立）。
    var onHover: ((CodepointChipView) -> Void)?

    /// エディタの不可視文字表示と同じ代替グリフ解決（substitutions＋ユーザー上書き＋未対応�）。
    /// 可視文字は素通し（結合マークは ◌ を前置して単独でも見えるようにする）。
    private static func glyphText(for scalar: Unicode.Scalar) -> (text: String, isSubstitute: Bool) {
        let overrides = Invisibles.loadGlyphOverrides()
        if let sub = overrides[scalar.value] ?? Invisibles.substitutions[scalar.value],
           let subScalar = Unicode.Scalar(sub) {
            return (String(Character(subScalar)), true)
        }
        if Invisibles.isUnsupportedInvisible(scalar.value) {
            return ("\u{FFFD}", true)
        }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark:
            return ("\u{25CC}" + String(Character(scalar)), false)   // ◌ + 結合文字
        default:
            return (String(Character(scalar)), false)
        }
    }

    init(scalar: Unicode.Scalar) {
        self.scalar = scalar
        super.init(frame: NSRect(origin: .zero, size: Self.chipSize))
        wantsLayer = true
        layer?.cornerRadius = 6

        let (text, isSubstitute) = Self.glyphText(for: scalar)
        glyphLabel.stringValue = text
        glyphLabel.alignment = .center
        glyphLabel.lineBreakMode = .byClipping
        if isSubstitute {
            // エディタと同じ専用フォント（読めなければシステム）＋控えめな色＝「代替表示」であることを示す。
            // ただしゼロ幅マーカー ¦（U+00A6）等は専用フォントでは advance=0 でラベルに描けない
            // （オフスクリーン実測 2026-07-11）→ 描画幅がゼロならシステムフォントへ落とす。
            let invisiblesFont = (InvisiblesFont.shared.ctFont(size: 18) as NSFont?)
                ?? NSFont.systemFont(ofSize: 18)
            let measured = NSAttributedString(string: text,
                                              attributes: [.font: invisiblesFont]).size()
            glyphLabel.font = measured.width < 1 ? NSFont.systemFont(ofSize: 18) : invisiblesFont
            glyphLabel.textColor = .secondaryLabelColor
        } else {
            glyphLabel.font = NSFont.systemFont(ofSize: 18)
            glyphLabel.textColor = .labelColor
        }

        codeLabel.stringValue = String(format: "%04X", scalar.value)
        codeLabel.alignment = .center
        codeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        codeLabel.textColor = .secondaryLabelColor

        for label in [glyphLabel, codeLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        NSLayoutConstraint.activate([
            glyphLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            glyphLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            glyphLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -4),
            codeLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            codeLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("U+" + String(format: "%04X", scalar.value))
        toolTip = "U+" + String(format: "%04X", scalar.value)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHover?(self)
    }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onClick?(self) }

    /// コピーの視覚フィードバック＝一瞬（0.12秒）アクセント色に点灯（「選択でコピー」の点滅と同じ言語）。
    func flash() {
        isFlashing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.isFlashing = false
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: 6, yRadius: 6)
        if isFlashing {
            NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
            path.fill()
        } else if isHovered {
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            path.fill()
        }
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

// MARK: - チップのフロー配置

/// チップを左上から右へ並べ、収まらなければ折り返す（上限10個・均一サイズなので単純計算で足りる）。
final class ChipFlowView: NSView {
    var spacing: CGFloat = 6
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let chip = CodepointChipView.chipSize
        var x: CGFloat = 0
        var y: CGFloat = 0
        for view in subviews {
            if x > 0, x + chip.width > bounds.width {
                x = 0
                y += chip.height + spacing
            }
            view.frame = NSRect(x: x, y: y, width: chip.width, height: chip.height)
            x += chip.width + spacing
        }
    }
}

// MARK: - パネル本体

@MainActor
final class CodepointPanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {

    static let shared = CodepointPanelController()

    /// 表示するスカラー数の上限（肌色つきZWJ絵文字=10スカラーに余裕を持たせた15。
    /// ユーザー決定 2026-07-11）。最小幅=5個/行なので3行に収まる数にすること。
    static let displayLimit = 15

    private enum DefaultsKey {
        static let copyFormat = "codepointCopyFormat"
    }

    // MARK: UI 部品

    private let updateButton = NSButton(title: String(localized: "Update"),
                                        target: nil, action: nil)
    private let windowNameLabel = NSTextField(labelWithString: "")
    private let chipFlow = ChipFlowView()
    private let placeholderLabel = NSTextField(labelWithString: String(localized: "No Selection"))
    private let truncationLabel = NSTextField(
        labelWithString: String(localized: "Showing only the first \(displayLimit) codepoints"))
    /// ホバー中のチップの Unicode 名（案B＝専用1行・直前の内容が残る。ユーザー決定 2026-07-11）。
    private let nameLabel = NSTextField(labelWithString: "")
    private let formatControl = NSSegmentedControl(
        labels: CodepointCopyFormat.allCases.map(\.sampleLabel),
        trackingMode: .selectOne, target: nil, action: nil)
    private let copyAllButton = NSButton(title: String(localized: "Copy All"),
                                         target: nil, action: nil)

    // MARK: UI 部品（下段＝コードポイント→文字）

    private let sectionSeparator = NSBox()
    private let convertField = NSTextField(string: "")
    private let resultLabel = NSTextField(labelWithString: "")
    private let copyResultButton = NSButton(title: String(localized: "Copy"),
                                            target: nil, action: nil)
    private let insertButton = NSButton(title: String(localized: "Insert"),
                                        target: nil, action: nil)

    // MARK: 状態

    /// 表示中のスカラー（先頭 displayLimit 個まで）。
    private var scalars: [Unicode.Scalar] = []
    /// 下段の変換結果（入力のライブ解析。コピー・挿入の実体）。
    private var convertedScalars: [Unicode.Scalar] = []
    private var windowCloseObserver: NSObjectProtocol?

    /// 現在のコピー書式（UserDefaults に記憶。未設定の既定は U+0061）。
    private var copyFormat: CodepointCopyFormat {
        get {
            guard UserDefaults.standard.object(forKey: DefaultsKey.copyFormat) != nil else {
                return .uPlus
            }
            let raw = UserDefaults.standard.integer(forKey: DefaultsKey.copyFormat)
            return CodepointCopyFormat(rawValue: raw) ?? .uPlus
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.copyFormat) }
    }

    // MARK: - 初期化

    private init() {
        // パネル共通仕様（細いタイトルバー・Dock収納可・フルスクリーン/最大化無効・フローティング等）
        // 高さ353＝仮の初期値（macOS 15 までの実測。実際の高さは buildUI 後に中身から算出＝ステップ388）。
        let panel = UkigamiPanel(contentRect: NSRect(x: 0, y: 0, width: 344, height: 353),
                                 styleMask: NSPanel.ukigamiPanelStyleMask,
                                 backing: .buffered, defer: false)
        panel.title = String(localized: "Codepoints")
        panel.applyUkigamiPanelBehavior()
        super.init(window: panel)
        panel.delegate = self
        buildUI(in: panel)
        // 最小幅＝チップ5個が1行に収まる幅（上限15個で最大3行＝チップ領域の固定高さと対応）。
        // 高さは固定＝リサイズは幅のみ（min と max の高さを同値に。ユーザー指定 2026-07-11）。
        // 高さの値は中身から算出する（ステップ388）。以前は 353 固定＝macOS 15 までの実測で、
        // macOS 26 以降はボタン・セグメント・入力欄が高くなり、入力欄が下端からはみ出した
        // （27.2 実測＝必要 366・下余白 −1）。macOS 15 相当の寸法では 354＝従来とほぼ同じ。
        let height = ceil(panel.contentView?.fittingSize.height ?? 353)
        panel.contentMinSize = NSSize(width: 344, height: height)
        panel.contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: height)
        panel.setContentSize(NSSize(width: 344, height: height))
        // 位置とサイズの記憶＋初回のみ画面中央（左下隅に出るのを防ぐ。2026-08-08）
        shouldCascadeWindows = false
        window?.applyUkigamiFrameAutosave("UkigamiCodepointPanel")
        // 保存済みフレーム（古い高さのことがある）が復元されたら、上端を保って高さだけ合わせる
        let content = panel.contentRect(forFrameRect: panel.frame)
        if content.height != height {
            panel.setFrame(panel.frameRect(forContentRect: NSRect(
                x: content.minX, y: content.maxY - height,
                width: max(content.width, 344), height: height)), display: false)
        }

        // 取得元ウィンドウが閉じられたら表示を初期化（古い内容を残さない）
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let closing = note.object as? NSWindow,
                      closing === self.sourceWindow else { return }
                self.clearDisplay()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let windowCloseObserver { NotificationCenter.default.removeObserver(windowCloseObserver) }
    }

    /// 取得元のドキュメントウィンドウ（表示内容がどの窓の選択かを名乗るため＋閉窓検知）。
    private weak var sourceWindow: NSWindow?

    // MARK: - UI 構築

    private func buildUI(in panel: NSPanel) {
        guard let container = panel.contentView else { return }

        updateButton.bezelStyle = .rounded
        updateButton.keyEquivalent = "\r"   // 青い既定ボタン（ユーザー指定 2026-07-21）
        updateButton.target = self
        updateButton.action = #selector(updatePressed(_:))

        windowNameLabel.font = NSFont.systemFont(ofSize: 12)
        windowNameLabel.lineBreakMode = .byTruncatingMiddle
        windowNameLabel.alignment = .right
        windowNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        placeholderLabel.font = NSFont.systemFont(ofSize: 12)
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.alignment = .center

        truncationLabel.font = NSFont.systemFont(ofSize: 11)
        truncationLabel.textColor = .secondaryLabelColor
        truncationLabel.isHidden = true

        nameLabel.font = NSFont.systemFont(ofSize: 11)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.lineBreakMode = .byTruncatingTail

        formatControl.selectedSegment = copyFormat.rawValue
        formatControl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        formatControl.target = self
        formatControl.action = #selector(formatChanged(_:))
        formatControl.toolTip = String(localized: "Copy Format")

        copyAllButton.bezelStyle = .rounded
        copyAllButton.target = self
        copyAllButton.action = #selector(copyAllPressed(_:))

        // 下段＝コードポイント→文字
        sectionSeparator.boxType = .separator

        convertField.placeholderString = "U+XXXX…"
        convertField.toolTip = String(localized: "Enter codepoints (XXXX, U+XXXX, or \\x{XXXX})")
        convertField.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        convertField.focusRingType = .none
        convertField.delegate = self
        // Enter＝コピーの action は撤去（ユーザー指定 2026-07-21。不要と判断）。
        // action が無い場合の Enter は編集を終えて既定ボタン（更新）へ流れる。

        resultLabel.lineBreakMode = .byTruncatingTail
        resultLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyResultButton.bezelStyle = .rounded
        copyResultButton.target = self
        copyResultButton.action = #selector(copyResultPressed(_:))

        insertButton.bezelStyle = .rounded
        insertButton.target = self
        insertButton.action = #selector(insertPressed(_:))

        let views: [NSView] = [updateButton, windowNameLabel, chipFlow, placeholderLabel,
                               truncationLabel, nameLabel, formatControl, copyAllButton,
                               sectionSeparator, convertField, resultLabel,
                               copyResultButton, insertButton]
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        NSLayoutConstraint.activate([
            updateButton.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            updateButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            // 通常のボタン幅（2倍幅は長すぎ＝ユーザー指定 2026-07-21）
            updateButton.widthAnchor.constraint(equalToConstant: 80),

            windowNameLabel.centerYAnchor.constraint(equalTo: updateButton.centerYAnchor),
            windowNameLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: updateButton.trailingAnchor, constant: 8),
            windowNameLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                                      constant: -12),

            // 操作列＝更新ボタンの下（書式セグメント＋すべてコピー。ユーザー指定 2026-07-11）。
            formatControl.topAnchor.constraint(equalTo: updateButton.bottomAnchor, constant: 8),
            formatControl.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),

            copyAllButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            copyAllButton.centerYAnchor.constraint(equalTo: formatControl.centerYAnchor),
            copyAllButton.leadingAnchor.constraint(
                greaterThanOrEqualTo: formatControl.trailingAnchor, constant: 8),

            // チップ領域＝3行分の固定高さ（最小幅で5個/行×3行＝上限15個が収まる）。
            chipFlow.topAnchor.constraint(equalTo: formatControl.bottomAnchor, constant: 10),
            chipFlow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            chipFlow.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            chipFlow.heightAnchor.constraint(
                equalToConstant: CodepointChipView.chipSize.height * 3 + chipFlow.spacing * 2),

            placeholderLabel.centerXAnchor.constraint(equalTo: chipFlow.centerXAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: chipFlow.centerYAnchor),

            // Unicode 名の行＝チップ直下（ホバーで更新・直前の内容が残る）。注記はその下。
            nameLabel.topAnchor.constraint(equalTo: chipFlow.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: chipFlow.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: chipFlow.trailingAnchor),

            truncationLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            truncationLabel.leadingAnchor.constraint(equalTo: chipFlow.leadingAnchor),

            // 下段＝コードポイント→文字（区切り線＋結果行＋全幅の入力欄。
            // 結果・ボタンを上／入力欄を幅いっぱいに＝ユーザー指定 2026-07-11）。
            sectionSeparator.topAnchor.constraint(equalTo: truncationLabel.bottomAnchor,
                                                  constant: 10),
            sectionSeparator.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                                      constant: 12),
            sectionSeparator.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                                       constant: -12),

            copyResultButton.topAnchor.constraint(equalTo: sectionSeparator.bottomAnchor,
                                                  constant: 8),
            copyResultButton.leadingAnchor.constraint(
                greaterThanOrEqualTo: resultLabel.trailingAnchor, constant: 8),

            insertButton.centerYAnchor.constraint(equalTo: copyResultButton.centerYAnchor),
            insertButton.leadingAnchor.constraint(equalTo: copyResultButton.trailingAnchor,
                                                  constant: 2),
            insertButton.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                                   constant: -12),

            resultLabel.centerYAnchor.constraint(equalTo: copyResultButton.centerYAnchor),
            resultLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),

            convertField.topAnchor.constraint(equalTo: copyResultButton.bottomAnchor, constant: 8),
            convertField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            convertField.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                                   constant: -12),
            // 下余白12。パネルの高さはこの縦の並びから算出する（init。ステップ388）
            convertField.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
        ])

        clearDisplay()
    }

    // MARK: - 表示（開く＝取得。以後の自動追従はしない）

    func show() {
        fetchSelection()
        window?.makeKeyAndOrderFront(nil)
    }

    func toggleVisibility() {
        if window?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    var isPanelVisible: Bool { window?.isVisible == true }

    private func hide() {
        window?.orderOut(nil)
        clearDisplay()   // 次に開くとき取得し直すので、古い内容は持ち越さない
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    // MARK: - 取得

    /// 最前面ドキュメントウインドウの選択文字列からコードポイントを取得して表示する
    /// （確認パネルの「更新」と同じ対象解決）。選択がなければプレースホルダのみ。
    private func fetchSelection() {
        guard let document = UkigamiNSDocument.frontmostForPanels,
              let docWindow = document.windowControllers.first?.window,
              let contentView = docWindow.contentView,
              let textView = Self.findEditor(in: contentView) else {
            clearDisplay()
            return
        }

        let nsText = textView.string as NSString
        let selection = textView.selectedRange()
        guard selection.length > 0, NSMaxRange(selection) <= nsText.length else {
            clearDisplay()
            sourceWindow = docWindow
            windowNameLabel.stringValue = docWindow.title
            windowNameLabel.textColor = .labelColor
            return
        }

        sourceWindow = docWindow
        windowNameLabel.stringValue = docWindow.title
        windowNameLabel.textColor = .labelColor

        // 先頭 displayLimit 個だけ集める（11個目の有無だけ見て打ち切り＝巨大選択でも一瞬）。
        var collected: [Unicode.Scalar] = []
        var truncated = false
        for scalar in nsText.substring(with: selection).unicodeScalars {
            if collected.count == Self.displayLimit {
                truncated = true
                break
            }
            collected.append(scalar)
        }

        scalars = collected
        truncationLabel.isHidden = !truncated
        placeholderLabel.isHidden = !scalars.isEmpty
        copyAllButton.isEnabled = !scalars.isEmpty
        rebuildChips()
    }

    private func clearDisplay() {
        sourceWindow = nil
        scalars = []
        windowNameLabel.stringValue = String(localized: "Document Window Title")
        windowNameLabel.textColor = .secondaryLabelColor
        truncationLabel.isHidden = true
        placeholderLabel.isHidden = false
        copyAllButton.isEnabled = false
        rebuildChips()
        // 下段の変換も初期化（閉じる＝初期化。確認パネルと同じ流儀）
        convertField.stringValue = ""
        convertedScalars = []
        resultLabel.attributedStringValue = NSAttributedString(string: "")
        resultLabel.toolTip = nil
        copyResultButton.isEnabled = false
        insertButton.isEnabled = false
    }

    private func rebuildChips() {
        chipFlow.subviews.forEach { $0.removeFromSuperview() }
        for scalar in scalars {
            let chip = CodepointChipView(scalar: scalar)
            chip.onClick = { [weak self] chip in self?.copyChip(chip) }
            chip.onHover = { [weak self] chip in self?.showName(for: chip.scalar) }
            chipFlow.addSubview(chip)
        }
        chipFlow.needsLayout = true
        nameLabel.stringValue = ""   // 表示中の内容が変わったら古い名前を残さない
    }

    // MARK: - Unicode 名の表示（ホバー・案B＝専用1行）

    /// Unicode 標準に名前が無い制御文字の公式エイリアス（DTP で出会うものに限定）。
    /// `Unicode.Scalar.Properties.name` は Cc で nil・`nameAlias` も correction 種しか
    /// 返さない（ICU の Any-Name も <control-XXXX> のみ＝いずれも実測 2026-07-11）。
    private static let controlNameAliases: [UInt32: String] = [
        0x0000: "NULL",
        0x0009: "CHARACTER TABULATION",
        0x000A: "LINE FEED",
        0x000B: "LINE TABULATION",
        0x000C: "FORM FEED",
        0x000D: "CARRIAGE RETURN",
        0x001B: "ESCAPE",
        0x007F: "DELETE",
        0x0085: "NEXT LINE",
    ]

    /// ホバー中のチップの「U+XXXX 名前」を1行表示する（名前が取れなければ hex のみ）。
    /// マウスが離れても消さない＝直前の内容を読み返せる（Character Viewer 流）。
    private func showName(for scalar: Unicode.Scalar) {
        let hex = "U+" + String(format: "%04X", scalar.value)
        let name = scalar.properties.name ?? Self.controlNameAliases[scalar.value]
        nameLabel.stringValue = name.map { "\(hex)  \($0)" } ?? hex
    }

    // MARK: - アクション

    @objc private func updatePressed(_ sender: Any?) {
        fetchSelection()
    }

    @objc private func formatChanged(_ sender: NSSegmentedControl) {
        copyFormat = CodepointCopyFormat(rawValue: sender.selectedSegment) ?? .uPlus
    }

    /// チップクリック＝その1スカラーを現在の書式でコピー（点滅で知らせる）。
    private func copyChip(_ chip: CodepointChipView) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(copyFormat.string(for: chip.scalar), forType: .string)
        chip.flash()
    }

    /// 「すべてコピー」＝表示中の全スカラーを書式なりに結合してコピー
    /// （\x{…} は連結＝そのまま PCRE2 の検索欄に貼れる。他は空白区切り）。
    @objc private func copyAllPressed(_ sender: Any?) {
        guard !scalars.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(copyFormat.joined(scalars), forType: .string)
        for case let chip as CodepointChipView in chipFlow.subviews {
            chip.flash()
        }
    }

    // MARK: - コードポイント→文字（下段）

    /// 入力文字列をコードポイント列として解析する。3書式（3042 / U+3042 / \x{3042}）を
    /// 自動判別し、空白・カンマ・連結（\x{…}\x{…}）区切りの複数入力を受ける。
    /// 戻り値: 解析成功＝スカラー配列（空入力は空配列）／不正な字句・値＝nil。
    static func parseCodepoints(_ input: String) -> [Unicode.Scalar]? {
        let separators: Set<Character> = [" ", "\t", ",", "\u{3000}", "、", "，", "\n", "\r"]
        var result: [Unicode.Scalar] = []
        let chars = Array(input)
        var i = 0
        func isHexDigit(_ c: Character) -> Bool { c.isASCII && c.isHexDigit }
        func readHexRun() -> String {
            var hex = ""
            while i < chars.count, isHexDigit(chars[i]) {
                hex.append(chars[i])
                i += 1
            }
            return hex
        }
        while i < chars.count {
            if separators.contains(chars[i]) {
                i += 1
                continue
            }
            let hex: String
            if chars[i] == "\\" {
                // \x{XXXX}
                guard i + 2 < chars.count, chars[i + 1] == "x" || chars[i + 1] == "X",
                      chars[i + 2] == "{" else { return nil }
                i += 3
                hex = readHexRun()
                guard i < chars.count, chars[i] == "}" else { return nil }
                i += 1
            } else if chars[i] == "U" || chars[i] == "u",
                      i + 1 < chars.count, chars[i + 1] == "+" {
                // U+XXXX
                i += 2
                hex = readHexRun()
            } else if isHexDigit(chars[i]) {
                // XXXX
                hex = readHexRun()
            } else {
                return nil
            }
            guard (1...6).contains(hex.count), let value = UInt32(hex, radix: 16),
                  let scalar = Unicode.Scalar(value) else { return nil }   // サロゲート・範囲外は nil
            result.append(scalar)
        }
        return result
    }

    /// 変換結果の表示用属性文字列。可視文字は素のまま連結（結合文字は自然に合成される）・
    /// 不可視文字はチップと同じ代替グリフ（ゼロ幅はシステムフォントへフォールバック）を控えめ色で。
    private func makeResultDisplay(_ scalars: [Unicode.Scalar]) -> NSAttributedString {
        let baseFont = NSFont.systemFont(ofSize: 15)
        let invisiblesFont = (InvisiblesFont.shared.ctFont(size: 15) as NSFont?) ?? baseFont
        let overrides = Invisibles.loadGlyphOverrides()
        let display = NSMutableAttributedString()
        for scalar in scalars {
            let substitute: Unicode.Scalar? = {
                if let sub = overrides[scalar.value] ?? Invisibles.substitutions[scalar.value] {
                    return Unicode.Scalar(sub)
                }
                if Invisibles.isUnsupportedInvisible(scalar.value) {
                    return Unicode.Scalar(Invisibles.fallbackSubstitute)
                }
                return nil
            }()
            if let substitute {
                let text = String(Character(substitute))
                let measured = NSAttributedString(string: text,
                                                  attributes: [.font: invisiblesFont]).size()
                display.append(NSAttributedString(string: text, attributes: [
                    .font: measured.width < 1 ? baseFont : invisiblesFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]))
            } else {
                display.append(NSAttributedString(string: String(Character(scalar)), attributes: [
                    .font: baseFont,
                    .foregroundColor: NSColor.labelColor,
                ]))
            }
        }
        return display
    }

    /// 入力の変化ごとに解析して結果をライブ更新する（IME 変換中は触らない）。
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === convertField else { return }
        if let editor = convertField.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return
        }
        updateConversion()
    }

    private func updateConversion() {
        guard let parsed = Self.parseCodepoints(convertField.stringValue) else {
            convertedScalars = []
            resultLabel.attributedStringValue = NSAttributedString(
                string: String(localized: "Invalid codepoint"),
                attributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: NSColor.systemRed])
            resultLabel.toolTip = nil
            copyResultButton.isEnabled = false
            insertButton.isEnabled = false
            return
        }
        convertedScalars = parsed
        resultLabel.attributedStringValue = makeResultDisplay(parsed)
        let text = String(String.UnicodeScalarView(parsed))
        resultLabel.toolTip = text.isEmpty ? nil : text
        copyResultButton.isEnabled = !parsed.isEmpty
        insertButton.isEnabled = !parsed.isEmpty
    }

    /// 変換結果をコピー（入力欄の Enter もここ＝非破壊の既定動作）。
    @objc private func copyResultPressed(_ sender: Any?) {
        guard !convertedScalars.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(String(String.UnicodeScalarView(convertedScalars)), forType: .string)
        flashResult()
    }

    /// 変換結果を対象ウィンドウのカレット位置へ挿入（選択があれば置換＝標準の挿入動作）。
    @objc private func insertPressed(_ sender: Any?) {
        guard !convertedScalars.isEmpty else { return }
        guard let document = UkigamiNSDocument.frontmostForPanels,
              let docWindow = document.windowControllers.first?.window,
              let contentView = docWindow.contentView,
              let textView = Self.findEditor(in: contentView) else {
            NSSound.beep()
            return
        }
        let insertion = String(String.UnicodeScalarView(convertedScalars))
        let selection = textView.selectedRange()
        guard textView.shouldChangeText(in: selection, replacementString: insertion) else { return }
        textView.textStorage?.replaceCharacters(in: selection, with: insertion)
        textView.didChangeText()
        textView.breakUndoCoalescing()
        let caret = selection.location + (insertion as NSString).length
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    /// コピーの視覚フィードバック＝結果表示を一瞬（0.12秒）アクセント色に点灯（チップと同じ言語）。
    private func flashResult() {
        resultLabel.wantsLayer = true
        resultLabel.layer?.cornerRadius = 3
        resultLabel.layer?.backgroundColor =
            NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.resultLabel.layer?.backgroundColor = nil
        }
    }

    // MARK: - 対象エディタの解決（確認パネルと同じ走査）

    private static func findEditor(in view: NSView) -> UkigamiNSTextView? {
        if let editor = view as? UkigamiNSTextView { return editor }
        for subview in view.subviews {
            if let editor = findEditor(in: subview) { return editor }
        }
        return nil
    }
}
