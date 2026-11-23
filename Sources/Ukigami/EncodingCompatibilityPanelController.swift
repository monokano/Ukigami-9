//
//  EncodingCompatibilityPanelController.swift
//  Ukigami
//
//  エンコーディング互換性チェックパネル（ツール ▸ エンコーディング互換性・トグル）。
//  ステップ242・2026-08-07。
//
//  何のためのものか: 設定「非UnicodeをUTF-8で保存する」を OFF にすると、
//  CP932 / MacJapanese / ASCII のファイルはそのまま上書きされる（ステップ241）。
//  **そのエンコーディングで表現できない文字・往復で化ける文字が本文に紛れ込んでいないか**を
//  保存前に確かめるためのパネル。保存が失敗したとき「どの文字が原因か」に答える役でもある。
//
//  動作モデル（ユーザー決定 2026-08-07）:
//  - 対象＝**最前面のドキュメントウインドウ**（チェックパネル・コードポイントパネルと同じ規約）。
//  - **開いた時点で対象のエンコーディングを見て、上記3種のどれかならポップアップで選ぶ**。
//    そうでなければ（＝UTF-8 等、大多数）**CP932**（ポップアップの先頭）。
//  - チェックは「互換性チェック」ボタンのみ＝自動では走らない（チェックパネルと同じ流儀）。
//  - ハイライトは検索パネルが単一所有する機構を借りる（マッチ以外を薄暗く＋マッチは黄地）。
//  - **本文が編集されたらハイライトも結果も消える**＝再チェックを促す表示は出さない
//    （検索パネルと同じ単純さ。ハイライト自体の解除は `applyHighlights` が張る
//    `NSText.didChangeNotification` 監視が行うので、こちらは結果の破棄だけを合わせる）。
//
//  チェックパネルにはこの検査を入れない（用途が違う＝ユーザー決定 2026-08-07）。
//

import AppKit

@MainActor
final class EncodingCompatibilityPanelController: NSWindowController, NSWindowDelegate {

    static let shared = EncodingCompatibilityPanelController()

    // MARK: - UI

    private let encodingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let checkButton = NSButton()
    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let resultLabel = NSTextField(labelWithString: "")

    // MARK: - 状態

    /// 直近のチェック結果（非互換箇所）。本文が編集されたら捨てる。
    private var ranges: [NSRange] = []
    /// `ranges` の何番目を指しているか。
    private var currentIndex = 0
    /// 結果が属するエディタ（弱参照＝閉じた文書のアドレス再利用による誤ヒットを防ぐ）。
    private weak var resultTextView: UkigamiNSTextView?
    private var observers: [NSObjectProtocol] = []

    // MARK: - 生成

    private init() {
        // ⚠️ **リサイズ不可**（ユーザー決定 2026-08-07）＝共通の `ukigamiPanelStyleMask` から
        // `.resizable` だけを外す。中身は固定の3行で、広げても情報が増えないため。
        // 他パネル（検索・整形・チェック）は中身が伸びるのでリサイズ可のまま。
        let panel = UkigamiPanel(contentRect: NSRect(x: 0, y: 0, width: 310, height: 104),
                                 styleMask: NSPanel.ukigamiPanelStyleMask.subtracting(.resizable),
                                 backing: .buffered, defer: false)
        panel.applyUkigamiPanelBehavior()
        panel.title = String(localized: "Encoding Compatibility")
        super.init(window: panel)
        panel.delegate = self
        shouldCascadeWindows = false
        buildUI()
        // ⚠️ 位置とサイズの記憶は **buildUI の後**に設定する。名前を代入した時点で保存済みフレームが
        // 復元されるので、この順なら「保存があればそれを尊重・無ければ中身ぴったり」になる
        // （逆順だと毎回 setContentSize が復元を打ち消し、リサイズを覚えなくなる）。
        // 名前に 2 が付いているのは、レイアウト改訂前（2026-08-07 の初版）に保存された
        // 幅 420 のフレームを引き継がないため。
        // 保存が無い初回は画面中央へ（何もしないと左下隅に出る。2026-08-08）。
        window?.applyUkigamiFrameAutosave("EncodingCompatibilityPanel2")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        // deinit は nonisolated＝MainActor の状態には触れず、監視の解除だけ行う。
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func buildUI() {
        guard let container = window?.contentView else { return }

        let encodingLabel = NSTextField(labelWithString: String(localized: "Encoding:"))
        encodingLabel.textColor = .secondaryLabelColor

        for encoding in EncodingCompatibility.checkableEncodings {
            encodingPopUp.addItem(withTitle: encoding.displayName)
        }
        encodingPopUp.selectItem(at: 0)
        // エンコーディングを変えたら前の結果は無効＝消す（別のエンコーディングの結果が
        // 残っていると「次へ」が嘘の場所へ飛ぶ）。
        encodingPopUp.target = self
        encodingPopUp.action = #selector(encodingChanged(_:))

        configure(checkButton, title: String(localized: "Check Compatibility"),
                  action: #selector(check(_:)))
        checkButton.keyEquivalent = "\r"
        configure(previousButton, title: String(localized: "Previous"),
                  action: #selector(goToPrevious(_:)))
        configure(nextButton, title: String(localized: "Next"), action: #selector(goToNext(_:)))

        resultLabel.textColor = .secondaryLabelColor
        resultLabel.lineBreakMode = .byTruncatingTail

        // 上段＝エンコーディングの選択だけ。**ボタンはすべて下段にまとめる**（ユーザー指示 2026-08-07）。
        let topRow = NSStackView(views: [encodingLabel, encodingPopUp])
        topRow.orientation = .horizontal
        topRow.spacing = 8
        encodingLabel.setContentHuggingPriority(.required, for: .horizontal)
        // ポップアップは文言なりだと窮屈なので余裕を持たせる（ユーザー指示 2026-08-07）。
        encodingPopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true

        // 下段＝「互換性チェック」「次へ」「前へ」の順（ユーザー指示 2026-08-07）。
        // 幅と伸び方は検索パネルのボタン列と同一＝最低幅 76pt・固定幅（パネルをリサイズしても伸びない）。
        let bottomRow = NSStackView(views: [checkButton, nextButton, previousButton])
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 8
        for button in [checkButton, nextButton, previousButton] {
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
            button.setContentHuggingPriority(.required, for: .horizontal)
        }

        for view in [topRow, resultLabel, bottomRow] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        // マージン（ユーザー決定 2026-08-07）: 左右は検索パネルと同じ 16pt、上下は 14pt。
        // **右マージンは `>=` で効かせる**＝これで
        // `fittingSize` に右の余白が含まれ、下の `setContentSize` が中身ぴったりの幅を出す
        // （固定幅を書くと、文言が伸びる他言語や将来の項目追加で右が詰まる／余る）。
        let leading: CGFloat = 16, trailing: CGFloat = 16
        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            topRow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leading),
            container.trailingAnchor.constraint(greaterThanOrEqualTo: topRow.trailingAnchor,
                                                constant: trailing),

            resultLabel.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 10),
            resultLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leading),
            container.trailingAnchor.constraint(greaterThanOrEqualTo: resultLabel.trailingAnchor,
                                                constant: trailing),

            bottomRow.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 10),
            bottomRow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leading),
            container.trailingAnchor.constraint(greaterThanOrEqualTo: bottomRow.trailingAnchor,
                                                constant: trailing),
            container.bottomAnchor.constraint(equalTo: bottomRow.bottomAnchor, constant: 14),
        ])

        // 中身ぴったりの大きさを初期サイズにする（右に無意味な余白を残さない）。
        container.layoutSubtreeIfNeeded()
        window?.setContentSize(container.fittingSize)

        clearResults()
    }

    private func configure(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    // MARK: - 表示

    func toggleVisibility() {
        if window?.isVisible == true { hide() } else { show() }
    }

    var isPanelVisible: Bool { window?.isVisible == true }

    /// 開く＝対象のエンコーディングをポップアップに反映する（結果は持ち越さない）。
    func show() {
        clearResults()
        selectEncodingOfFrontmostDocument()
        window?.makeKeyAndOrderFront(nil)
    }

    /// エンコーディングを指定して開き、そのままチェックまで走らせる。
    /// 保存失敗アラートの「互換性チェック」ボタンから呼ぶ＝失敗した当のエンコーディングを
    /// 選び直す手間なく、原因の文字がすぐハイライトされる（ステップ243）。
    func showAndCheck(encoding: TextEncoding) {
        clearResults()
        let index = EncodingCompatibility.checkableEncodings.firstIndex(of: encoding) ?? 0
        encodingPopUp.selectItem(at: index)
        window?.makeKeyAndOrderFront(nil)
        check(nil)
    }

    private func hide() {
        clearResults()
        window?.orderOut(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    /// 最前面ドキュメントのエンコーディングが検査対象3種のどれかなら選ぶ。
    /// そうでなければ先頭（CP932）＝「UTF-8 の文書を CP932 で確かめたい」が典型的な用途のため。
    private func selectEncodingOfFrontmostDocument() {
        let encoding = Self.frontmostDocument()?.model.encoding
        let index = encoding.flatMap { EncodingCompatibility.checkableEncodings.firstIndex(of: $0) } ?? 0
        encodingPopUp.selectItem(at: index)
    }

    private var selectedEncoding: TextEncoding {
        let index = encodingPopUp.indexOfSelectedItem
        guard EncodingCompatibility.checkableEncodings.indices.contains(index) else { return .cp932 }
        return EncodingCompatibility.checkableEncodings[index]
    }

    // MARK: - チェック

    @objc private func encodingChanged(_ sender: Any?) {
        clearResults()
    }

    @objc func check(_ sender: Any?) {
        clearResults()
        guard let textView = Self.frontmostEditor() else {
            resultLabel.stringValue = String(localized: "No document window")
            return
        }
        let found = EncodingCompatibility.table(for: selectedEncoding)
            .incompatibleRanges(in: textView.string)
        guard !found.isEmpty else {
            resultLabel.stringValue = String(localized: "No incompatible characters")
            return
        }
        ranges = found
        resultTextView = textView
        currentIndex = 0
        // 結果が本文と食い違ったまま残らないように、編集されたら捨てる
        // （ハイライト自体は検索パネル側の監視が消す）。
        observers.append(NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearResults() }
        })
        // 対象ウインドウが閉じられたら結果もハイライトも初期化（チェックパネルと同じ規約）。
        if let docWindow = textView.window {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: docWindow, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.clearResults() }
            })
        }
        showCurrent()
    }

    // MARK: - 移動

    @objc private func goToNext(_ sender: Any?) {
        guard !ranges.isEmpty else { return }
        currentIndex = (currentIndex + 1) % ranges.count
        showCurrent()
    }

    @objc private func goToPrevious(_ sender: Any?) {
        guard !ranges.isEmpty else { return }
        currentIndex = (currentIndex + ranges.count - 1) % ranges.count
        showCurrent()
    }

    /// 現在位置を本文に見せる（全ハイライト＋現在位置の強調・選択・スクロール）。
    private func showCurrent() {
        guard let textView = resultTextView, ranges.indices.contains(currentIndex) else { return }
        // 文書が縮んで範囲が外れている場合に備える（編集で結果は捨てているので通常は起きない）。
        let length = (textView.string as NSString).length
        guard ranges.allSatisfy({ NSMaxRange($0) <= length }) else {
            clearResults()
            return
        }
        FindPanelController.shared.showMatchesFromExternal(ranges,
                                                           current: ranges[currentIndex],
                                                           in: textView)
        resultLabel.stringValue = String(localized: "\(currentIndex + 1) of \(ranges.count) incompatible")
        previousButton.isEnabled = true
        nextButton.isEnabled = true
    }

    /// 結果・ハイライト・監視をすべて破棄して初期状態へ。
    private func clearResults() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        ranges = []
        currentIndex = 0
        resultTextView = nil
        FindPanelController.shared.clearExternalHighlights()
        resultLabel.stringValue = String(localized: "Not checked yet")
        previousButton.isEnabled = false
        nextButton.isEnabled = false
    }

    // MARK: - 対象の解決（チェックパネル・コードポイントパネルと同じ規約）

    private static func frontmostDocument() -> UkigamiNSDocument? {
        UkigamiNSDocument.frontmostForPanels
    }

    private static func frontmostEditor() -> UkigamiNSTextView? {
        guard let document = frontmostDocument(),
              let contentView = document.windowControllers.first?.window?.contentView
        else { return nil }
        return findEditor(in: contentView)
    }

    private static func findEditor(in view: NSView) -> UkigamiNSTextView? {
        if let editor = view as? UkigamiNSTextView { return editor }
        for subview in view.subviews {
            if let editor = findEditor(in: subview) { return editor }
        }
        return nil
    }
}
