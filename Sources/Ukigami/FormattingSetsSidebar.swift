//
//  FormattingSetsSidebar.swift
//  Ukigami
//
//  整形パネルのセット一覧サイドバー（Swift版整形パネル仕様.md §12）。
//  管理シート（旧 FormattingManageSheet）の置き換え＝管理を別モードにせず一覧への直接操作にする:
//  - クリック＝セット切替（単独選択のみ。⌘クリックの複数選択では切り替えない）
//  - ダブルクリック＝名称のインライン編集（セット・グループとも）
//  - ドラッグ＝並べ替え・グループへの出し入れ
//  - 固定ヘッダ: タイトル（「整形セット」）。⚠️ **往復した箇所**＝2026-08-05 に面切替
//    セグメント「ライブラリ｜整形セット」へ置き換えたが、**2026-08-21 にタイトルへ戻した**
//    （面切替が「セット一覧とカタログを排他にする」＝実務で煩雑というユーザー判断。
//    ライブラリはパネル中段の「…」から開く引き出し＝NSPopover へ移設）。
//  - 「…」（削除〈確認付き・複数選択対応〉・グループを追加・書き出し・読み込みのボタン式
//    ポップオーバー。NSMenu にしない＝暴発防止の流儀）。＋−は 2026-07-20
//    廃止＝新規はパネル右上☰「新規整形セット…」・削除は…へ集約（ボタン厳選＝ユーザー確定）。
//    …は 2026-07-25 に下部バー→ヘッダ右端へ移動＝下部バーは空・12pt（ユーザー指定）
//    → 2026-07-27 に下部バー自体を全廃＝一覧のトーン帯がサイドバー下端まで届く（ユーザー要望）
//    → **2026-08-05 に下部バーを再設置して「…」をそこへ**（パネルの＋−…下段化に合わせて
//    左右の線を一直線に揃える。ライブラリ面では無効）＝**往復した箇所**。
//  グループは 1 階層のみ（NSOutlineView。ステップ一覧では開示三角のインセットを嫌って
//  NSTableView 化した経緯があるが、グループではインデントこそが欲しいものなので適材）。
//  区切り線は 2026-07-11 に廃止＝旧データは FormattingStore が読み込み時にグループへ変換する。
//
//  見た目（2026-07-12 刷新）: .sourceList にはしない（左右インセットで幅170ptだと名前の
//  省略が増える・非アクティブ化パネルでのビブランシーが不安定）。.plain のまま
//  角丸インセット選択（アクセント淡色＝現在セットの印。パネルはフォーカスを取らないので
//  フォーカス依存の色switchに頼らない）＋グループはフォルダアイコン＋semibold で寄せる。
//  ⚠️ **背景のトーン差（underPageBackgroundColor）は 2026-08-27・ステップ282 で廃止**
//  ＝サイドバーはパネルの地のまま・境目は sidebarDivider（1pt）だけ。**往復した箇所**なので
//  下に経緯を残す（トーン差を入れた 2026-07-12 → ヘッダ帯へ広げた 2026-07-27 → 282 で全廃）。
//  未保存の ● は名前の先頭に付ける現状の見せ方を維持する（重要な印＝ユーザー確定）。
//  実機確認後の調整（同日ユーザー指定）: 上マージン10pt・開示三角は左へ寄りすぎ/本文と
//  空きすぎ（実測 三角x=2..14・本文x=26）を三角+4/本文−6で調整（左6pt・アイコン間4pt）・
//  行高21（セット数が多くなる業務前提）。トーン差は当初「一覧まで」（ヘッダ・下部バーは
//  パネル背景）だったが、2026-07-27 にヘッダも同トーン化＋下部バー全廃＝上端から下端まで一続き。
//  タイトルは 2026-07-25 に「一覧の先頭行」→「リスト外の固定ヘッダ（タイトル＋…）」へ変更
//  （ユーザー確定。先頭行方式はスクロールでタイトルと…が一緒に隠れるのが許容できないため。
//  データソースの「先頭 +1 ずらし」特別扱いもこれで撤去）。
//  ヘッダの背景は当初パネル背景のまま（下記の背景色帯問題を踏まないため）だったが、
//  2026-07-27 に一覧と同じトーンへ変更（ユーザー要望）＝別ビューに同じ色を塗るのではなく、
//  HeaderBackdropView（クリック素通しの NSScrollView＋空の NSTableView）に「一覧と同じ構造」
//  で描かせてピクセル一致を構造的に保証していた（実測ライト235・ダーク26 で一覧と完全一致）。
//  **ステップ282 でトーン差ごと廃止＝HeaderBackdropView も削除**（塗るものが無くなったため）。
//  ⚠️ トーン差を復活させるなら回避策も一緒に戻すこと: NSTableView は backgroundColor を
//  独自経路で塗るため（underPage 指定でライト実測235・ダーク26）、同じ NSColor を別ビューに
//  塗っても同色にならない＝上に濃い帯が出る（ユーザー指摘 2026-07-12。レイヤー塗りも
//  draw(_:) 塗りも実測148/44 で不一致＝2026-07-27 再確認）。
//  ⚠️ 上マージンは scroll の contentInsets で取る（外側の制約マージンにしない）＝この形は据え置き。
//

import AppKit
import UniformTypeIdentifiers

@MainActor
final class FormattingSetsSidebar: NSView {

    /// 単独クリックでセットが選ばれた（＝現在セットの切替）
    var onSelectSet: ((UUID) -> Void)?

    // ステップ236（2026-08-06）＝パネル右上☰の廃止に伴い、セット操作の入口がここへ集約された。
    // シート表示・現在セットの付け替えはパネル側の仕事なので、実処理はコールバックで委譲する。
    // ⚠️ ＋−は 2026-07-20（ステップ166）に一度**廃止**した箇所＝**復活＝往復している。**
    //   当時の集約先（☰・ヘッダ「…」）が無くなったため、ここが唯一の置き場になった。
    /// ＋＝新規整形セット…
    var onNewSet: (() -> Void)?
    /// 「…」＝保存／別名で保存…／名称を変更…／元に戻す
    var onSave: (() -> Void)?
    var onSaveAs: (() -> Void)?
    var onRename: (() -> Void)?
    var onRevert: (() -> Void)?

    // ※ 第2面＝ライブラリ（2026-08-05〜）は **2026-08-21 に廃止**＝ライブラリは
    //   パネル中段の「…」から開く引き出し（NSPopover）へ移った。サイドバーは
    //   **整形セット一覧の専用面**に戻り、ヘッダは固定タイトルへ戻った（ステップ179 の形）。

    static let defaultWidth: CGFloat = 170
    static let minWidth: CGFloat = 120

    private static let dragType = NSPasteboard.PasteboardType("com.monokano.ukigami.formatset")

    /// アウトラインの行（セット or グループのスナップショット）。
    private final class Node: NSObject {
        let id: UUID
        let isGroup: Bool
        let name: String
        let isDirty: Bool          // セットのみ
        let isExpanded: Bool       // グループのみ
        var children: [Node]

        init(id: UUID, isGroup: Bool, name: String,
             isDirty: Bool = false, isExpanded: Bool = false, children: [Node] = []) {
            self.id = id
            self.isGroup = isGroup
            self.name = name
            self.isDirty = isDirty
            self.isExpanded = isExpanded
            self.children = children
        }
    }

    /// 固定ヘッダのタイトル。小さめグレーは先頭行時代の見た目を踏襲（ユーザー指定 2026-07-18）。
    /// ⚠️ 2026-08-05〜08-21 は面切替セグメント（ライブラリ｜整形セット）だった＝**往復した箇所**。
    /// ライブラリが引き出しへ移り、面が1つに戻ったのでタイトルへ戻した（ユーザー指定）。
    private let titleLabel: NSTextField = {
        let field = NSTextField(labelWithString: String(localized: "Formatting Sets"))
        field.font = NSFont.systemFont(ofSize: 11)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        // 圧縮抵抗は既定 750 のままだとサイドバー幅より優先され、ウィンドウ／スプリットの
        // 幅を押し広げる（windowSizeStayPut=500 の罠と同型。オフスクリーン実測で
        // 幅 170 指定が 191 に膨らんだ）。「足りなければ省略記号」に振る
        field.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }()

    private let outlineView: NSOutlineView = SidebarOutlineView()
    private let setsScroll = NSScrollView()
    /// 下部バーの＋−（＋＝新規整形セット…／−＝削除。ステップ236 で復活）。
    /// 右ペインの `[＋ − …]` と同じ並び・同じ寸法。
    private let addRemoveButton = AddRemoveButton()
    /// 「…」（削除・フォルダ・書き出し・読み込み）。2026-08-05 にヘッダ右端→下部バーへ移動
    /// （パネル右ペインの下部バー[＋−…]と線・高さを揃える）。2026-08-21 から常に有効
    /// （ライブラリ面が無くなったため＝面による出し分けは廃止）。
    private let moreButton = AddRemoveButton.makeFlatButton(
        symbol: "ellipsis",
        accessibilityDescription: String(localized: "More Actions"))
    /// 下部バーの上の線（右ペインの一覧下の線と bottom-28 で一直線に揃う）
    private let barLine = NSBox()
    private var actionsPopover: NSPopover?

    private var nodes: [Node] = []
    /// refresh による選択合わせ・開閉合わせを Store へ流さないためのガード
    private var isRefreshing = false
    /// 一覧に表示中の現在セット（ハイライト対象）
    private var currentSetID: UUID?

    private var items: [FormattingItem] { FormattingStore.shared.items }

    // MARK: - 初期化

    // ※ 下部バーは 2026-07-27 に一度全廃（ステップ190）したが、**2026-08-05 のライブラリ化で
    //   再設置**＝往復した箇所。「ボタン類は下部バーに集める（ストック／チェック編集と統一）」
    //   というパネル側の下段化に合わせ、「…」がヘッダ右端からここへ移った（ユーザー確定）。

    /// ヘッダ（タイトル）の縦中心。持ち主（パネル）が右ペイン上段（サイドバートグル）と
    /// 横一直線に揃えるために公開する（2026-07-25 ユーザー指定。「…」→セグメント→
    /// **タイトル**と担い手は替わったが、意味は一貫して「ヘッダの縦中心」）。
    var headerButtonCenterY: NSLayoutYAxisAnchor { titleLabel.centerYAnchor }

    /// ヘッダ下の区切り線（2026-07-25 ユーザー指定）
    private let headerLine = NSBox()

    init() {
        super.init(frame: .zero)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("set"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowHeight = 21      // 業務ではセット数が多くなる＝詰めて見渡せる方を優先
        outlineView.style = .plain
        outlineView.indentationPerLevel = 13
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.allowsMultipleSelection = true
        // ⚠️ **背景は塗らない＝パネルの地（windowBackgroundColor）をそのまま見せる**
        //   （ステップ282・2026-08-27 ユーザー指定）。**往復した箇所**＝2026-07-12 に
        //   `underPageBackgroundColor` のトーン差を入れ、2026-07-27 にヘッダ帯まで同トーンに広げ、
        //   282 で**トーン差そのものを廃止**した。境目は `sidebarDivider`（1pt）が受け持つ。
        //   ⚠️ 既定（`controlBackgroundColor`）ではなく **`.clear` を明示**する
        //   ＝既定はライトで白＝パネルの地とは別物。
        outlineView.backgroundColor = .clear
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(outlineDoubleClicked(_:))
        outlineView.registerForDraggedTypes([Self.dragType])

        setsScroll.documentView = outlineView
        setsScroll.hasVerticalScroller = true
        setsScroll.autohidesScrollers = true
        setsScroll.borderType = .noBorder
        setsScroll.drawsBackground = false      // 地はパネルのまま（outlineView も塗らない）
        // 一覧の上マージン。制約でなくインセットで取る（スクロールしても先頭行が線に食い込まない）
        setsScroll.automaticallyAdjustsContentInsets = false
        setsScroll.contentInsets = NSEdgeInsets(top: 10, left: 0, bottom: 0, right: 0)
        setsScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(setsScroll)

        headerLine.boxType = .separator
        headerLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerLine)

        addSubview(titleLabel)

        // 下部バー（線＋[＋ − …]）。右ペインの下部バーと同じ高さ 28pt・並び・線は一直線
        barLine.boxType = .separator
        barLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(barLine)
        addRemoveButton.onAdd = { [weak self] in self?.onNewSet?() }
        addRemoveButton.onRemove = { [weak self] in self?.removeSelected() }
        addRemoveButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(addRemoveButton)
        moreButton.target = self
        moreButton.action = #selector(showActionsPopover(_:))
        addSubview(moreButton)

        // ヘッダの縦位置＝持ち主が headerButtonCenterY への required 制約で決める（パネルは
        // 右ペイン上段のトグルボタンと横一直線＝2026-07-25 ユーザー指定）。単体使用時の
        // フォールバックとして top+4 を low で置く
        // ⚠️ ヘッダの高さはセグメント時代（small＝20pt高＋線まで4pt）と揃える。タイトルは
        //   ラベル（約14pt高）なので bottom 基準だとヘッダが縮む＝**centerY 基準**で
        //   「20pt のボタンが居たときと同じ」14pt 下に線を置く（ステップ179 の geometry）。
        let headerTopFallback = titleLabel.centerYAnchor.constraint(equalTo: topAnchor,
                                                                    constant: 14)
        headerTopFallback.priority = .defaultLow

        NSLayoutConstraint.activate([
            // 固定ヘッダ（タイトル）＝スクロール領域の外。一覧をスクロールしても隠れない。
            // 背景は塗らない＝パネルの地のまま（ステップ282。HeaderBackdropView は廃止）
            headerTopFallback,
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor,
                                                 constant: -10),

            headerLine.topAnchor.constraint(equalTo: titleLabel.centerYAnchor, constant: 14),
            headerLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: trailingAnchor),

            setsScroll.topAnchor.constraint(equalTo: headerLine.bottomAnchor),
            setsScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            setsScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            setsScroll.bottomAnchor.constraint(equalTo: barLine.topAnchor),

            // 下部バー＝28pt（右ペイン・チェック編集ウィンドウの bottomBarHeight と同値）
            barLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            barLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            barLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -28),
            addRemoveButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            addRemoveButton.centerYAnchor.constraint(equalTo: barLine.bottomAnchor, constant: 14),
            moreButton.leadingAnchor.constraint(equalTo: addRemoveButton.trailingAnchor,
                                                constant: 8),
            moreButton.centerYAnchor.constraint(equalTo: addRemoveButton.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 28),
            moreButton.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    // ※ 面切替（faceChanged / applyFace / Face / formattingSidebarFace）は 2026-08-21 に削除。
    //   ライブラリはパネル中段の☰の引き出しへ移り、サイドバーは1面に戻った。
    //   下部バーの `[＋ − …]` は**常に有効**（ライブラリ面のときだけ隠す分岐も一緒に消えた）。
    //   ※ showLibrary()（パネルの＋から呼んでいた）は 2026-08-06 に削除済み。

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - 表示更新

    /// Store の内容で一覧を組み立て直し、開閉状態を復元して現在セットの行を選択する。
    /// `revealCurrentSet` なら、現在セットの所属グループがたたまれていても展開して見せる
    /// （サイドバーを開いた瞬間に使う。通常の refresh では開閉状態を尊重する）。
    func refresh(currentSetID: UUID?, revealCurrentSet: Bool = false) {
        self.currentSetID = currentSetID
        isRefreshing = true
        nodes = items.compactMap { item -> Node? in
            switch item {
            case .set(let set):
                return Node(id: set.id, isGroup: false, name: set.name, isDirty: set.isDirty)
            case .group(let group):
                let children = group.sets.map {
                    Node(id: $0.id, isGroup: false, name: $0.name, isDirty: $0.isDirty)
                }
                return Node(id: group.id, isGroup: true, name: group.name,
                            isExpanded: group.isExpanded, children: children)
            case .separator:
                return nil   // 実行時には存在しない（読み込み時にグループへ変換済み）
            }
        }
        outlineView.reloadData()
        for node in nodes where node.isGroup {
            if node.isExpanded {
                outlineView.expandItem(node)
            } else {
                outlineView.collapseItem(node)
            }
        }
        if let id = currentSetID, let node = findNode(id: id) {
            var row = outlineView.row(forItem: node)
            if row < 0 && revealCurrentSet,
               let parent = nodes.first(where: { group in
                   group.children.contains { $0.id == id }
               }) {
                outlineView.expandItem(parent)
                FormattingStore.shared.setGroupExpanded(id: parent.id, true)   // 見た目と一致させる
                row = outlineView.row(forItem: node)
            }
            if row >= 0 {
                outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                outlineView.scrollRowToVisible(row)
            } else {
                outlineView.deselectAll(nil)   // たたまれたグループの中＝選択表示なし
            }
        } else {
            outlineView.deselectAll(nil)
        }
        isRefreshing = false
        updateRemoveEnabled()
    }

    /// −（削除）は旧「…」の削除と同じ条件＝何か選択されていれば有効（グループも消せる）。
    private func updateRemoveEnabled() {
        addRemoveButton.canRemove = !outlineView.selectedRowIndexes.isEmpty
    }

    private func findNode(id: UUID) -> Node? {
        for node in nodes {
            if node.id == id { return node }
            if let child = node.children.first(where: { $0.id == id }) { return child }
        }
        return nil
    }

    private func selectedNodes() -> [Node] {
        outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? Node }
    }

    // MARK: - 削除（「…」の「削除」。確認付き・複数選択対応。旧−ボタンの処理そのまま）

    private func removeSelected() {
        let selected = selectedNodes()
        guard !selected.isEmpty else { NSSound.beep(); return }
        let selectedGroupIDs = Set(selected.filter(\.isGroup).map(\.id))
        // 削除されるセットの総数（選択セット＋選択グループの中身。二重数えを避ける）
        let directSetIDs = Set(selected.filter { !$0.isGroup }.map(\.id))
        var deletedSetCount = directSetIDs.count
        for node in selected where node.isGroup {
            deletedSetCount += node.children.filter { !directSetIDs.contains($0.id) }.count
        }

        // セットが消えないとき（空グループだけの削除）は確認不要＝即実行（従来どおり）
        guard deletedSetCount > 0 else {
            performRemoval(directSetIDs: directSetIDs, selectedGroupIDs: selectedGroupIDs)
            return
        }
        guard let window else { NSSound.beep(); return }

        let title: String
        let message: String
        if !selectedGroupIDs.isEmpty {
            // グループを含む削除＝セットが消えるので件数を明示
            let selectedGroups = selected.filter(\.isGroup)
            if selectedGroups.count == 1, let group = selectedGroups.first {
                title = String(localized: "Delete Folder “\(group.name)”")
            } else {
                title = String(localized: "Delete Folder")
            }
            message = String(localized: """
                Delete the selected items (including \(deletedSetCount) formatting sets)? \
                This cannot be undone.
                """)
        } else {
            title = String(localized: "Delete Formatting Set")
            if deletedSetCount == 1, let node = selected.first {
                message = String(localized:
                    "Delete the formatting set “\(node.name)”? This cannot be undone.")
            } else {
                message = String(localized:
                    "Delete \(deletedSetCount) formatting sets? This cannot be undone.")
            }
        }
        // アプリモーダルでなくパネルのシート＝確認中に他のパネルが一斉に消えない（2026-07-19）
        UkigamiAlert.beginSheet(on: window, title: title, message: message,
                                buttons: [String(localized: "Delete"),
                                          String(localized: "Cancel")]) { [weak self] choice in
            guard choice == 0 else { return }
            self?.performRemoval(directSetIDs: directSetIDs, selectedGroupIDs: selectedGroupIDs)
        }
    }

    /// 確認後の実削除。
    private func performRemoval(directSetIDs: Set<UUID>, selectedGroupIDs: Set<UUID>) {
        var newItems: [FormattingItem] = []
        for item in items {
            switch item {
            case .set(let set):
                if !directSetIDs.contains(set.id) { newItems.append(item) }
            case .group(var group):
                guard !selectedGroupIDs.contains(group.id) else { continue }
                group.sets.removeAll { directSetIDs.contains($0.id) }
                newItems.append(.group(group))
            case .separator:
                newItems.append(item)
            }
        }
        FormattingStore.shared.replaceItems(newItems)   // didChange 通知でパネルごと更新される
    }

    // MARK: - 「…」ポップオーバー（削除・グループ・書き出し・読み込み）

    @objc private func showActionsPopover(_ sender: NSButton) {
        actionsPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        // セット操作（保存・別名・改名・元に戻す）は**現在セット**が対象＝サイドバーの選択とは
        // 無関係（複数選択・フォルダ選択でも現在セットに効く。パネル中段の赤丸と同じ対象）。
        // **例外＝名称を変更…**: フォルダを1つだけ選んでいるときはそのフォルダを改名する
        // （ステップ344。現在セットの名前が出て混乱するというユーザー指摘）。
        let current = currentSetID.flatMap { FormattingStore.shared.set(withID: $0) }
        let folderToRename = singleSelectedGroup()
        popover.contentViewController = SidebarActionsViewController(
            hasCurrentSet: current != nil,
            canRename: current != nil || folderToRename != nil,
            isCurrentSetDirty: current?.isDirty ?? false,
            hasExportableSelection: !selectedSetIDs(includeGroupContents: true).isEmpty,
            onSave: { [weak self] in
                self?.actionsPopover?.close()
                self?.onSave?()
            },
            onSaveAs: { [weak self] in
                self?.actionsPopover?.close()
                self?.onSaveAs?()
            },
            onRename: { [weak self] in
                self?.actionsPopover?.close()
                if let folderToRename {
                    self?.renameGroup(folderToRename)
                } else {
                    self?.onRename?()
                }
            },
            onRevert: { [weak self] in
                self?.actionsPopover?.close()
                self?.onRevert?()
            },
            onAddGroup: { [weak self] in
                self?.actionsPopover?.close()
                self?.addGroup()
            },
            onExport: { [weak self] in
                self?.actionsPopover?.close()
                self?.exportSelected()
            },
            onImport: { [weak self] in
                self?.actionsPopover?.close()
                self?.importSets()
            })
        actionsPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// 選択がフォルダ1つだけならそのノード（「名称を変更…」の対象判定）。
    private func singleSelectedGroup() -> Node? {
        let selected = selectedNodes()
        guard selected.count == 1, let node = selected.first, node.isGroup else { return nil }
        return node
    }

    /// フォルダの改名シート。同名チェックはしない＝インライン編集と同じ（空だけ不可）。
    private func renameGroup(_ node: Node) {
        guard let window else { NSSound.beep(); return }
        FormattingNameSheet.begin(on: window, title: String(localized: "Change Name"),
                                  initialName: node.name,
                                  placeholder: String(localized: "Folder name"))
        { name in
            guard let name, name != node.name else { return }
            FormattingStore.shared.renameGroup(id: node.id, to: name)   // 通知経由で表示更新
        }
    }

    /// 選択中のセット ID（出現順）。`includeGroupContents` なら選択グループの中身も含める
    /// （書き出し用）。
    private func selectedSetIDs(includeGroupContents: Bool) -> [UUID] {
        var ids: [UUID] = []
        for node in selectedNodes() {
            if node.isGroup {
                if includeGroupContents {
                    ids.append(contentsOf: node.children.map(\.id))
                }
            } else {
                ids.append(node.id)
            }
        }
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    // ※ 複製（duplicateSelected）は 2026-07-20 の「…」整理（複製→削除へ差し替え）で
    //   削除＝複製機能は不要と判断（ユーザー確定）。

    /// 新しい空グループを追加して、名前のインライン編集を開始する。
    private func addGroup() {
        // 挿入位置＝選択行が属するトップレベル項目の直後（未選択なら末尾）
        var afterItemID: UUID?
        if let node = selectedNodes().last {
            if nodes.contains(where: { $0.id == node.id }) {
                afterItemID = node.id
            } else if let parent = nodes.first(where: { group in
                group.children.contains { $0.id == node.id }
            }) {
                afterItemID = parent.id
            }
        }
        let id = FormattingStore.shared.addGroup(named: String(localized: "New Folder"),
                                                 afterItemID: afterItemID)
        // addGroup の didChange 通知で refresh 済み＝行を探して編集に入る
        beginRenaming(itemID: id)
    }

    private func exportSelected() {
        // 選択からフォルダ構造を組み立てる（v2＝フォルダ選択はフォルダごと記録され、
        // 読み込みでフォルダとして復元される。2026-07-20）。
        // フォルダ選択＝中の全セットをそのフォルダ所属で書き出す。フォルダ内のセットを
        // 個別にも選択していた場合はフォルダ側に一本化（二重に書き出さない）。
        let selected = selectedNodes()
        var folders: [FormattingStore.ExportFolder] = []
        var coveredByFolder = Set<UUID>()
        for node in selected where node.isGroup {
            folders.append(.init(name: node.name, setIDs: node.children.map(\.id)))
            coveredByFolder.formUnion(node.children.map(\.id))
        }
        var rootIDs: [UUID] = []
        for node in selected where !node.isGroup {
            if !coveredByFolder.contains(node.id) && !rootIDs.contains(node.id) {
                rootIDs.append(node.id)
            }
        }
        let totalSetCount = rootIDs.count + folders.reduce(0) { $0 + $1.setIDs.count }
        guard totalSetCount > 0, let window else { NSSound.beep(); return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        if folders.isEmpty, rootIDs.count == 1,
           let name = FormattingStore.shared.setName(forID: rootIDs[0]) {
            panel.nameFieldStringValue = name + ".json"
        } else if folders.count == 1, rootIDs.isEmpty {
            panel.nameFieldStringValue = folders[0].name + ".json"   // フォルダ単体＝フォルダ名
        } else {
            panel.nameFieldStringValue = String(localized: "Formatting Sets") + ".json"
        }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try FormattingStore.shared.exportData(setIDs: rootIDs,
                                                                 folders: folders)
                try data.write(to: url, options: .atomic)
            } catch {
                UkigamiAlert.beginSheet(on: window, title: String(localized: "Export failed"),
                                        message: error.localizedDescription,
                                        buttons: [String(localized: "OK")]) { _ in }
            }
        }
    }

    private func importSets() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .xml]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                _ = try FormattingStore.shared.importSets(from: url)
            } catch {
                UkigamiAlert.beginSheet(on: window, title: String(localized: "Import failed"),
                                        message: error.localizedDescription,
                                        buttons: [String(localized: "OK")]) { _ in }
            }
        }
    }

    // MARK: - 名称のインライン編集（ダブルクリック）

    @objc private func outlineDoubleClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node else { return }
        beginRenaming(row: row, node: node)
    }

    private func beginRenaming(itemID: UUID) {
        guard let node = findNode(id: itemID) else { return }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        beginRenaming(row: row, node: node)
    }

    /// ⚠️ パネルは becomesKeyOnlyIfNeeded=true（UkigamiPanelStyle）＝行のダブルクリックだけでは
    /// キーウィンドウにならず、編集中フィールドにキー入力が届かない（カーソルは出るのに入力できない）。
    /// 編集に入る前に明示的にキーにする（＋対象行を可視化する）。ストックパネルと同流儀。
    private func beginRenaming(row: Int, node: Node) {
        guard row >= 0 else { return }
        outlineView.scrollRowToVisible(row)
        guard let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true)
                as? NSTableCellView,
              let field = cell.textField else { return }
        // 表示用の ● 印を外した素の名前に差し替えてから編集に入る
        field.stringValue = node.name
        window?.makeKeyAndOrderFront(nil)
        field.isEditable = true
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }
}

// ※ `HeaderBackdropView`（固定ヘッダの背景を一覧と同じ underPage トーンで塗るための
//   「NSScrollView＋空の NSTableView」。ステップ189・2026-07-27）は **ステップ282 で削除**した。
//   別ビューに同じ NSColor を塗ってもピクセル一致しない（実測148/44 vs 一覧235/26）ため
//   一覧と同じ構造そのものに描かせていた回避策だったが、**サイドバーのトーン差を廃止して
//   パネルの地をそのまま見せる**ようにしたので、塗るもの自体が無くなった。
//   ⚠️ トーン差を復活させるなら、この回避策も一緒に戻すこと（同じ色を素の NSView に
//   塗るだけでは一致しない＝上に濃い帯が出る。QUIRKS）。

// MARK: - 開示三角の位置調整

/// .plain の既定は三角が左端に寄りすぎ（x=2..14）・本文が離れすぎ（x=26）＝ユーザー指摘。
/// 三角を +4 右へ・セル本文を −6 左へ寄せて、左 6pt／三角とフォルダアイコンの空き 4pt にする
/// （実測較正。値はユーザー指定 2026-07-12）。
private final class SidebarOutlineView: NSOutlineView {
    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        frame.origin.x += 4
        return frame
    }
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        frame.origin.x -= 6
        frame.size.width += 6
        return frame
    }
}

// MARK: - 角丸インセット選択の行

/// 選択を「左右に余白を取った角丸・アクセント淡色」で描く（macOS 標準サイドバーの見た目に寄せる）。
/// パネルはフォーカスを取らない（nonactivating）ので、キーウインドウ依存の青/グレー切替ではなく
/// 常に同じ色＝「現在セットの印」として描く。
/// ※ internal＝チェックパネルのサイドバー・ライブラリ面（CheckupSidebar/CheckupLibraryView）と
///   共用（ステップ188 で共用化→193 で編集ウィンドウへ→254 の1パネル統合でパネルへ戻った）。
final class SidebarRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1),
                     xRadius: 5, yRadius: 5).fill()
    }

    /// 選択行でもラベルを白反転させない（ハイライトが淡色なので通常の文字色が合う。
    /// 既定では選択＝emphasized がセルへ伝わり labelColor が白に置き換わる）。
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

// MARK: - NSOutlineViewDataSource / Delegate

extension FormattingSetsSidebar: NSOutlineViewDataSource, NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        SidebarRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return nodes.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? Node else { return nodes[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Node)?.isGroup ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        // セルはセット用／グループ用で別（グループはフォルダアイコン付き＝レイアウトが違う）
        let identifier = NSUserInterfaceItemIdentifier(
            node.isGroup ? "sidebarGroupCell" : "sidebarSetCell")
        let cell: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier,
                                             owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.lineBreakMode = .byTruncatingTail
            field.isEditable = false          // 編集はダブルクリックで明示的に入る
            field.isBordered = false
            field.drawsBackground = false
            field.delegate = self
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            var leading: CGFloat = 2
            if node.isGroup {
                // 「入れ物」であることを一目で伝えるフォルダアイコン
                let icon = NSImageView()
                icon.image = NSImage(systemSymbolName: "folder",
                                     accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
                icon.contentTintColor = .secondaryLabelColor
                icon.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(icon)
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 16),
                ])
                leading = 21
            }
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        if node.isGroup {
            cell.textField?.stringValue = node.name
            cell.textField?.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            cell.textField?.textColor = .labelColor
        } else {
            // 未保存の ● は名前の先頭（重要な印＝この見せ方を維持する。ユーザー確定 2026-07-12）
            let marker = node.isDirty ? "● " : ""
            cell.textField?.stringValue = marker + node.name
            cell.textField?.font = NSFont.systemFont(ofSize: 13)
            cell.textField?.textColor = .labelColor
        }
        cell.textField?.isEditable = false
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateRemoveEnabled()   // refresh 中でも−の有効状態は合わせる
        guard !isRefreshing else { return }
        let selected = selectedNodes()
        // 単独選択のセットだけ切替。複数選択・グループ選択では現在セットを変えない
        guard selected.count == 1, let node = selected.first, !node.isGroup,
              node.id != currentSetID else { return }
        currentSetID = node.id
        onSelectSet?(node.id)
    }

    // MARK: 開閉状態の保存

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !isRefreshing,
              let node = notification.userInfo?["NSObject"] as? Node, node.isGroup else { return }
        FormattingStore.shared.setGroupExpanded(id: node.id, true)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !isRefreshing,
              let node = notification.userInfo?["NSObject"] as? Node, node.isGroup else { return }
        FormattingStore.shared.setGroupExpanded(id: node.id, false)
    }

    // MARK: 並べ替え・グループへの出し入れ（ドラッグ）

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? Node else { return nil }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(node.id.uuidString, forType: Self.dragType)
        return pasteboardItem
    }

    /// ドラッグ中の全ノードを取り出す（複数選択のドラッグに対応）。
    /// 複数選択の行を掴むと選択全行がペーストボードに書かれる＝それらを順に解決する。
    private func draggedNodes(_ info: NSDraggingInfo) -> [Node] {
        guard let pasteboardItems = info.draggingPasteboard.pasteboardItems else { return [] }
        return pasteboardItems.compactMap { pbItem -> Node? in
            guard let string = pbItem.string(forType: Self.dragType),
                  let id = UUID(uuidString: string) else { return nil }
            return findNode(id: id)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard (info.draggingSource as? NSOutlineView) === outlineView else { return [] }
        let dragged = draggedNodes(info)
        guard !dragged.isEmpty else { return [] }
        let draggedIDs = Set(dragged.map(\.id))
        let hasGroup = dragged.contains(where: \.isGroup)

        if item == nil {
            guard index >= 0 else { return [] }
            return .move                                 // トップレベルの行間＝セットもグループも置ける
        }
        guard let target = item as? Node, target.isGroup else { return [] }
        // グループ行の上 or グループ内の行間へのドロップ
        if hasGroup {
            // グループはグループの中に入れられない＝掴んだものにグループが含まれるなら、
            // その対象グループの直後（トップレベル）へ付け替える（単独グループ移動の従来挙動を踏襲）。
            // root の childIndex は nodes のインデックスそのまま＝対象グループの直後は +1。
            guard !draggedIDs.contains(target.id),
                  let topIndex = nodes.firstIndex(where: { $0.id == target.id }) else { return [] }
            outlineView.setDropItem(nil, dropChildIndex: topIndex + 1)
            return .move
        }
        return .move                                     // すべてセット → グループへ入れられる
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        let dragged = draggedNodes(info)
        guard !dragged.isEmpty else { return false }
        let draggedIDs = Set(dragged.map(\.id))

        if let target = item as? Node, target.isGroup {
            return dropIntoGroup(target, at: index, draggedIDs: draggedIDs)
        }
        // root の childIndex は nodes のインデックスそのまま（タイトル行はヘッダへ出た）
        guard index >= 0 else { return false }
        return dropAtTopLevel(childIndex: index, draggedIDs: draggedIDs)
    }

    /// ドラッグされた全項目を document 順で取り出し、`remaining`（残り）と `moved`（挿入用）に分ける。
    /// グループが掴まれていれば中身ごと 1 単位で移す（中のセットを個別に選んでいても二重に扱わない）。
    private func extractDragged(_ draggedIDs: Set<UUID>)
        -> (remaining: [FormattingItem], moved: [FormattingItem]) {
        var remaining: [FormattingItem] = []
        var moved: [FormattingItem] = []
        for item in items {
            switch item {
            case .set(let set):
                if draggedIDs.contains(set.id) { moved.append(.set(set)) }
                else { remaining.append(item) }
            case .group(var group):
                if draggedIDs.contains(group.id) {
                    moved.append(.group(group))           // グループごと移動＝中身も一緒に
                } else {
                    var kept: [FormatSet] = []
                    for set in group.sets {
                        if draggedIDs.contains(set.id) { moved.append(.set(set)) }
                        else { kept.append(set) }
                    }
                    group.sets = kept
                    remaining.append(.group(group))
                }
            case .separator:
                remaining.append(item)                    // 実行時には来ない（読み込み時にグループへ変換済み）
            }
        }
        return (remaining, moved)
    }

    /// トップレベルの childIndex 位置へ、ドラッグされた項目（セット／グループ）を document 順でまとめて移す。
    private func dropAtTopLevel(childIndex index: Int, draggedIDs: Set<UUID>) -> Bool {
        // 挿入位置のアンカー＝index 以降で最初の「ドラッグされていない」トップレベル項目の ID。
        // 削除でインデックスがずれても、この ID を残った配列内で引き直して挿入位置を決める。
        var anchorID: UUID?
        if index < nodes.count {
            for j in index..<nodes.count where !draggedIDs.contains(nodes[j].id) {
                anchorID = nodes[j].id
                break
            }
        }
        let (remaining, moved) = extractDragged(draggedIDs)
        guard !moved.isEmpty else { return false }

        var newItems = remaining
        let insertAt = anchorID.flatMap { id in newItems.firstIndex { $0.id == id } } ?? newItems.count
        newItems.insert(contentsOf: moved, at: insertAt)
        FormattingStore.shared.replaceItems(newItems)
        return true
    }

    /// グループ target の childIndex 位置へ、ドラッグされたセットをまとめて入れる。
    /// （validateDrop の付け替えにより、ここへ来るのは掴んだものが全てセットのときだけ。）
    private func dropIntoGroup(_ target: Node, at index: Int, draggedIDs: Set<UUID>) -> Bool {
        guard let groupObj = items.first(where: { $0.asGroup?.id == target.id })?.asGroup
        else { return false }
        // グループ内の挿入アンカー（行の上＝末尾に追加、行間＝その位置の「ドラッグされていない」セット）
        var anchorID: UUID?
        if index != NSOutlineViewDropOnItemIndex, index >= 0, index < groupObj.sets.count {
            for j in index..<groupObj.sets.count where !draggedIDs.contains(groupObj.sets[j].id) {
                anchorID = groupObj.sets[j].id
                break
            }
        }
        let (remaining, moved) = extractDragged(draggedIDs)
        // グループへ入れられるのはセットのみ。グループが混ざっていたら弾く（通常 validate で来ない）。
        let movedSets = moved.compactMap(\.asSet)
        guard movedSets.count == moved.count, !movedSets.isEmpty else { return false }

        var newItems = remaining
        guard let groupIndex = newItems.firstIndex(where: { $0.asGroup?.id == target.id }),
              var group = newItems[groupIndex].asGroup else { return false }
        let insertAt = anchorID.flatMap { id in group.sets.firstIndex { $0.id == id } }
            ?? group.sets.count
        group.sets.insert(contentsOf: movedSets, at: insertAt)
        newItems[groupIndex] = .group(group)
        FormattingStore.shared.replaceItems(newItems)
        return true
    }
}

// MARK: - 名称編集の確定（NSTextFieldDelegate）

extension FormattingSetsSidebar: NSTextFieldDelegate {

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        field.isEditable = false
        let row = outlineView.row(for: field)
        guard row >= 0, let node = outlineView.item(atRow: row) as? Node else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // セットの同名は完全に防止（Xojo 版踏襲・2026-07-12）: 使用中の名前は拒否して元に戻す
        let takenBySet = !node.isGroup
            && FormattingStore.shared.isSetNameTaken(name, excludingID: node.id)
        if takenBySet { NSSound.beep() }
        if !name.isEmpty, name != node.name, !takenBySet {
            if node.isGroup {
                FormattingStore.shared.renameGroup(id: node.id, to: name)
            } else {
                FormattingStore.shared.renameSet(id: node.id, to: name)   // 通知経由で表示が戻る
            }
        } else {
            // 空・変更なし・使用中の名前は表示を元に戻すだけ
            let marker = (!node.isGroup && node.isDirty) ? "● " : ""
            field.stringValue = marker + node.name
        }
    }
}

// MARK: - 「…」のアクションポップオーバー

/// セット操作（保存／別名で保存…／名称を変更…／元に戻す）＋一覧操作（フォルダを追加／
/// 書き出し…／読み込み…）のボタン7つ。**ステップ236（2026-08-06）で構成が変わった**＝
/// パネル右上☰の廃止に伴いセット操作4つがここへ移り、**「削除」は−ボタンへ移した**。
/// キー equivalent は付けない＝必ず明示クリック（「セット未保存」ポップオーバーと同じ流儀）。
/// ⚠️ 上段4つは**現在セット**が対象・下段3つは**サイドバーの選択**が対象＝**対象が違う**ので
/// 10pt 空けて段を分ける（左ペイン「…」の「別名で保存…」と同じ分け方＝確認仕様 §12.2）。
/// 例外＝「名称を変更…」はフォルダを1つだけ選んでいればそのフォルダが対象（ステップ344）。
@MainActor
private final class SidebarActionsViewController: NSViewController {

    private let hasCurrentSet: Bool
    private let canRename: Bool
    private let isCurrentSetDirty: Bool
    private let hasExportableSelection: Bool
    private let onSave: () -> Void
    private let onSaveAs: () -> Void
    private let onRename: () -> Void
    private let onRevert: () -> Void
    private let onAddGroup: () -> Void
    private let onExport: () -> Void
    private let onImport: () -> Void

    init(hasCurrentSet: Bool, canRename: Bool, isCurrentSetDirty: Bool, hasExportableSelection: Bool,
         onSave: @escaping () -> Void, onSaveAs: @escaping () -> Void,
         onRename: @escaping () -> Void, onRevert: @escaping () -> Void,
         onAddGroup: @escaping () -> Void,
         onExport: @escaping () -> Void, onImport: @escaping () -> Void) {
        self.hasCurrentSet = hasCurrentSet
        self.canRename = canRename
        self.isCurrentSetDirty = isCurrentSetDirty
        self.hasExportableSelection = hasExportableSelection
        self.onSave = onSave
        self.onSaveAs = onSaveAs
        self.onRename = onRename
        self.onRevert = onRevert
        self.onAddGroup = onAddGroup
        self.onExport = onExport
        self.onImport = onImport
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        func button(_ title: String, _ action: Selector, enabled: Bool = true) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.isEnabled = enabled
            return button
        }
        // 並びは☰時代の順（保存／別名で保存…／名称を変更…／元に戻す）を踏襲＝ユーザー指定
        let saveButton = button(String(localized: "Save"),
                                #selector(savePressed), enabled: isCurrentSetDirty)
        let saveAsButton = button(String(localized: "Save As…"),
                                  #selector(saveAsPressed), enabled: hasCurrentSet)
        let renameButton = button(String(localized: "Change Name…"),
                                  #selector(renamePressed), enabled: canRename)
        let revertButton = button(String(localized: "Revert"),
                                  #selector(revertPressed), enabled: isCurrentSetDirty)
        let groupButton = button(String(localized: "Add Folder"), #selector(addGroupPressed))
        let exportButton = button(String(localized: "Export…"),
                                  #selector(exportPressed), enabled: hasExportableSelection)
        let importButton = button(String(localized: "Import…"), #selector(importPressed))

        let buttons = [saveButton, saveAsButton, renameButton, revertButton,
                       groupButton, exportButton, importButton]
        let stack = NSStackView(views: buttons)
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 6
        stack.setCustomSpacing(10, after: revertButton)   // 対象が変わる境目
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        var constraints = [
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(equalToConstant: 150),
        ]
        constraints += buttons.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) }
        NSLayoutConstraint.activate(constraints)
        view = container
    }

    @objc private func savePressed(_ sender: Any?) { onSave() }
    @objc private func saveAsPressed(_ sender: Any?) { onSaveAs() }
    @objc private func renamePressed(_ sender: Any?) { onRename() }
    @objc private func revertPressed(_ sender: Any?) { onRevert() }
    @objc private func addGroupPressed(_ sender: Any?) { onAddGroup() }
    @objc private func exportPressed(_ sender: Any?) { onExport() }
    @objc private func importPressed(_ sender: Any?) { onImport() }
}
