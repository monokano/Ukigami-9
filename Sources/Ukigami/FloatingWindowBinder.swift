//
//  FloatingWindowBinder.swift
//  Ukigami
//
//  編集ウィンドウの「フローティング」（常に最前面）を1ウィンドウぶん受け持つ。
//  状態の唯一の源は文書（UkigamiNSDocument.isFloating）で、それを購読して次を同期する:
//   - ① タイトルバー右端のボタン列。右＝画鋲（フローティング。ON＝pin.fill＋アクセント色）、
//        その左＝クリップボード（「選択でコピー」＝document.copyOnSelect。ON＝clipboard.fill＋アクセント色）。
//        どちらもクリックでトグル・状態表示。1つのアクセサリにまとめ、コンテナ内の frame で左右順を固定する。
//   - ③ フローティング中を示すアクセント線（タイトルバー〔NSTitlebarView〕の下端に細く重ねる。OFF時は隠す）。
//        当初 .bottom タイトルバーアクセサリで帯にしたが、その高さは 28pt に固定され細い帯にできない
//        （実測 2026-07-15）。window.backgroundColor 着色はステータスバー帯（透明・背景依存）までにじむ。
//        よってタイトルバーに細い線ビュー（accentLineHeight）を直接重ねる（本文は下にずれず・下部へにじまない）。
//   - ウィンドウのフローティング挙動（他アプリより上へ＝.floating レベル、全画面補助）。
//
//  レベル（.floating / .normal）の上げ下げそのものは PanelLevelCoordinator に委ねる:
//  検索・整形パネルと同じ調停に載せることで、開く/保存/About/アラート等の通常ダイアログが
//  キーの間は自動的に一時降格し、フローティング窓がダイアログを覆い隠さないようにする
//  （PanelLevelCoordinator は 2026-07-14 導入・パネル専用だったのを 2026-07-15 に窓一般へ拡張）。
//  ここが行うのは「ONで登録・OFFで解除して .normal に戻す」と挙動/見た目の適用だけ。
//
//  文書は複数のウィンドウを持ち得るので、UkigamiNSDocument が窓ごとに1つ生成して保持する。
//

import AppKit
import Combine

@MainActor
final class FloatingWindowBinder: NSObject {

    private weak var window: NSWindow?
    private weak var document: UkigamiNSDocument?
    private var cancellable: AnyCancellable?
    private var copyOnSelectCancellable: AnyCancellable?

    /// ① クリップボードボタン（画鋲の左）。「選択でコピー」の状態表示兼トグル。ON＝clipboard.fill＋アクセント色。
    private let clipboardButton = NSButton()
    /// ① 画鋲ボタン（右端アクセサリの中身）。状態に応じて画像・色・ツールチップを差し替える。
    private let pinButton = NSButton()
    /// ③ アクセント線（タイトルバー下端に重ねる）。フローティング中だけ表示する。
    private let accentLine = AccentLineView()

    /// フローティングにする前の collectionBehavior。OFF で元に戻すため退避する。
    private var savedCollectionBehavior: NSWindow.CollectionBehavior?

    init(window: NSWindow, document: UkigamiNSDocument) {
        self.window = window
        self.document = document
        super.init()
        installAccessories(on: window)
        // @Published は購読直後に現在値を流すので、初期状態（既定OFF）もこの経路で適用される。
        cancellable = document.$isFloating
            .removeDuplicates()
            .sink { [weak self] isFloating in self?.apply(floating: isFloating) }
        copyOnSelectCancellable = document.$copyOnSelect
            .removeDuplicates()
            .sink { [weak self] on in self?.updateClipboardButton(copyOnSelect: on) }
    }

    // MARK: - タイトルバーアクセサリの設置

    private func installAccessories(on window: NSWindow) {
        // ① ボタン列（右端）。右＝画鋲、その左＝クリップボード。.right アクセサリを複数並べると左右順が
        // 環境依存になりやすいので、1つのコンテナに2ボタンを入れ frame で順序を固定する。
        configureTitlebarButton(clipboardButton, action: #selector(clipboardPressed),
                                accessibilityLabel: String(localized: "Copy on Select"))
        configureTitlebarButton(pinButton, action: #selector(pinPressed),
                                accessibilityLabel: String(localized: "Floating"))

        // 2つの SF Symbol は形が違い、枠（24×22）の中央合わせだと縦がそろわない（ピクセル実測＋描画比較 2026-07-15）:
        //  ・clipboard は画像が縦に大きく（clipboard 14×19 対 pin 15×17pt）、中央だと光学中心が 0.75pt 低い → y を 0.75pt 上げる。
        //  ・pin は斜めで頭が重く針が細いため視覚重心が枠中央より上に寄る → y を 0.75pt 下げて clipboard と見た目をそろえる
        //    （これ以上下げると針先が出過ぎる＝下げ幅の上限も描画で確認）。
        // ⚠️ 位置は「コンテナの縦中央 ± 0.75pt」で毎回置き直す（TitlebarButtonContainer）。以前は高さ28前提の
        //    固定 y＋上下フレキシブル余白だったため、macOS 26 以降のタイトルバー（32pt）では余白の比例配分で
        //    ずらし幅が 1.5→3pt に広がり、目視でもずれた（ステップ396）。
        // 幅 61＝ボタン2つ（3＋24＋2＋24）＋画鋲の右余白 8。macOS 26 以降はウインドウの角丸が大きく、
        // 右余白 3 では画鋲が角に窮屈に見えた＝+5 で 8 に（ユーザー選択＝実ウインドウ撮影の比較から案B。ステップ398）。
        let container = TitlebarButtonContainer(frame: NSRect(x: 0, y: 0, width: 61, height: 28))
        container.place(clipboardButton, x: 3, centerOffset: 0.75)   // 左＝選択でコピー
        container.place(pinButton, x: 29, centerOffset: -0.75)       // 右＝フローティング

        let controller = NSTitlebarAccessoryViewController()
        controller.view = container
        controller.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(controller)

        // ③ アクセント線（タイトルバー〔NSTitlebarView〕の下端に重ねる）。幅追随（.width）・下端固定（.maxYMargin）。
        // OFF時は隠す。標準ウィンドウボタンの親＝タイトルバービューへ載せる（.bottom アクセサリは 28pt 固定で細くできない）。
        if let titlebar = window.standardWindowButton(.closeButton)?.superview {
            accentLine.frame = NSRect(x: 0, y: 0, width: titlebar.bounds.width, height: accentLineHeight)
            accentLine.autoresizingMask = [.width, .maxYMargin]
            accentLine.isHidden = true
            titlebar.addSubview(accentLine)
        }
    }

    /// タイトルバー用のボーダーレス・画像のみボタンの共通設定。
    private func configureTitlebarButton(_ button: NSButton, action: Selector, accessibilityLabel: String) {
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.setAccessibilityLabel(accessibilityLabel)
    }

    @objc private func pinPressed() {
        document?.isFloating.toggle()
    }

    @objc private func clipboardPressed() {
        document?.copyOnSelect.toggle()
    }

    // MARK: - 状態の適用

    private func apply(floating isFloating: Bool) {
        updatePinButton(isFloating: isFloating)
        accentLine.isHidden = !isFloating

        guard let window else { return }
        if isFloating {
            if savedCollectionBehavior == nil { savedCollectionBehavior = window.collectionBehavior }
            // 自アプリの全画面補助として振る舞えるように（他アプリの通常ウィンドウより上は .floating レベルで達成）。
            window.collectionBehavior.insert(.fullScreenAuxiliary)
            // レベルは調停に委ねる（登録直後に現在のキーウィンドウを見て .floating へ上げる）。
            PanelLevelCoordinator.shared.register(window)
        } else {
            PanelLevelCoordinator.shared.unregister(window)
            window.level = .normal
            if let saved = savedCollectionBehavior {
                window.collectionBehavior = saved
                savedCollectionBehavior = nil
            }
        }
    }

    private func updatePinButton(isFloating: Bool) {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        pinButton.image = NSImage(systemSymbolName: isFloating ? "pin.fill" : "pin",
                                  accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        pinButton.contentTintColor = isFloating ? .controlAccentColor : .secondaryLabelColor
        pinButton.toolTip = isFloating
            ? String(localized: "Floating on: this window stays above other apps. Click to turn off.")
            : String(localized: "Floating off. Click to keep this window above other apps.")
    }

    private func updateClipboardButton(copyOnSelect on: Bool) {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        clipboardButton.image = NSImage(systemSymbolName: on ? "clipboard.fill" : "clipboard",
                                        accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        clipboardButton.contentTintColor = on ? .controlAccentColor : .secondaryLabelColor
        clipboardButton.toolTip = on
            ? String(localized: "Copy on Select is on: selected text is copied to the clipboard. Click to turn off. Hold Option while selecting to skip copying once.")
            : String(localized: "Copy on Select is off. Click to turn on. Hold Option while selecting to copy once.")
    }
}

/// ③ アクセント線の高さ（pt）。タイトルバー下端に細く出す。
private let accentLineHeight: CGFloat = 1

/// フローティング中を示すアクセント色の線。タイトルバー（NSTitlebarView）の下端に重ねる。
private final class AccentLineView: NSView {
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        bounds.fill()
    }
}

/// ① ボタン列の入れ物。各ボタンを「縦中央＋光学補正」で置き、高さが変わるたびに置き直す。
/// タイトルバーの高さは OS で違う（macOS 15 以前 28pt・26 以降 32pt。実測 2026-11-22）＝
/// autoresizing の上下フレキシブル余白だと補正量まで比例で伸びるため、自前で配置する（ステップ396）。
private final class TitlebarButtonContainer: NSView {
    private struct Placement {
        let button: NSButton
        let x: CGFloat
        let centerOffset: CGFloat   // 正＝上へ（非フリップ座標）
    }
    private var placements: [Placement] = []
    private static let buttonSize = NSSize(width: 24, height: 22)

    func place(_ button: NSButton, x: CGFloat, centerOffset: CGFloat) {
        placements.append(Placement(button: button, x: x, centerOffset: centerOffset))
        addSubview(button)
        layoutButtons()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutButtons()
    }

    private func layoutButtons() {
        let size = Self.buttonSize
        for p in placements {
            p.button.frame = NSRect(x: p.x,
                                    y: (bounds.height - size.height) / 2 + p.centerOffset,
                                    width: size.width, height: size.height)
        }
    }
}
