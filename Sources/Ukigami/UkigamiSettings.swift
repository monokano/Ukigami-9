//
//  UkigamiSettings.swift
//  Ukigami
//
//  アプリ全体の環境設定（UserDefaults）。改行コードの扱いなど。
//  ドキュメントの読み書き（UkigamiDocument）と設定画面（SettingsView）の両方から参照する。
//

import Foundation

nonisolated enum UkigamiSettings {

    /// UserDefaults のキー。SettingsView の @AppStorage と一致させること。
    enum Key {
        static let normalizeToLFOnOpen   = "normalizeToLFOnOpen"
        static let composeOnOpen         = "composeOnOpen"
        static let openDocumentsInTabs   = "openDocumentsInTabs"
        /// ファイルを開いたときに特定文字をチェックするか（既定 OFF。確認パネル仕様 §7.2）。
        static let checkupOnOpen         = "checkupOnOpen"
        /// 上で使うチェックリストの ID（UUID の文字列。**空文字＝選択中のチェックリスト**）。
        /// 整形項目「特定文字をチェックする」の `checkupListID` と同じ流儀。
        static let checkupOnOpenListID   = "checkupOnOpenListID"
        /// 上のリスト名（ID が解決できないときの名前照合と、削除済み表示に使う）。
        static let checkupOnOpenListName = "checkupOnOpenListName"
        static let saveLineEnding        = "saveLineEnding"
        static let cp932ForceCRLF        = "cp932ForceCRLF"
        static let macJapaneseForceCR    = "macJapaneseForceCR"
        /// 非Unicode（CP932 / MacJapanese / ASCII）で開いたファイルを UTF-8 に変換して保存するか
        /// （既定 ON）。OFF＝そのエンコーディングのまま上書きする。
        /// ⚠️ **ステップ284（2026-08-28）で旧キー `saveWithFileEncoding` から意味を反転して改名**
        /// ＝旧 ON ＝ 新 OFF。旧キーの値は registerDefaults() で一度だけ反転して引き継ぐ。
        static let saveNonUnicodeAsUTF8  = "saveNonUnicodeAsUTF8"
        static let warnOnNonUnicodeSave  = "warnOnNonUnicodeSave"
        static let writeEncodingXattr    = "writeEncodingXattr"
        static let showsInvisibles       = "showsInvisibles"
        static let showsTabGuides        = "showsTabGuides"
        static let showsLineNumbers      = "showsLineNumbers"
        static let showsCurrentLineHighlight = "showsCurrentLineHighlight"
        static let wrapsLines            = "wrapsLines"
        // ⚠️ `doubleCopySwitchesApp`（⌘C／⌘X の2度押しで直前のアプリへ切り替え）は
        //    **ステップ290（2026-09-11）で設定・処理とも廃止**＝実際の仕事で使った結果、
        //    コピペ作業でミスを誘発するため（ユーザー指示）。CopySwitchController.swift ごと削除。
        //    キーの定義も消したので、既存 Mac の UserDefaults に残る値は**読まれない**
        //    （害はないので消去処理は入れない）。
        static let allowsNonContiguousLayout = "allowsNonContiguousLayout"
        static let checkupAutoDetect     = "checkupAutoDetect"
        /// チェック時に結合文字列をできるだけ合成する（既定 ON）。**内部キーは旧名のまま**
        /// ＝ステップ255 で設定 UI をパネル上段のチェックボックスから環境設定へ移したが、
        /// キーを変えるとユーザーの ON/OFF が失われるため据え置く。
        static let checkupCompositeOnUpdate = "checkupCompositeOnUpdate"
        /// チェック後に自動展開する項目の上限件数（この件数**以下**のヒットなら展開。0＝展開しない。
        /// 既定 5・範囲 0〜30。ステップ325）。
        static let checkupAutoExpandMaxMatches = "checkupAutoExpandMaxMatches"
        // ⚠️ `checkupResolveCJKRadical` / `checkupResolveVerticalPunctuation`（ステップ255 で
        //    追加した解決系2つ）は **ステップ275（2026-08-25）で設定・処理とも廃止**。
        //    キーの定義も消したので、既存 Mac の UserDefaults に残る値は**読まれない**
        //    （害はないので消去処理は入れない）。解決そのものは整形項目として使える。
        /// 検索パネル・整形項目（行エディタ）・確認項目の正規表現欄を
        /// シンタックスカラーリングするか（既定 ON）。
        static let regexSyntaxColoring   = "regexSyntaxColoring"
        /// 上記3欄で、カラーリングしていないときの不可視文字色をグレーにするか（既定 OFF＝薄い赤）。
        /// 着色中は常にグレー固定（トークンの赤と紛れないため）＝この設定に関わらず不変。
        static let fieldInvisiblesAlwaysGray = "fieldInvisiblesAlwaysGray"
        /// コピーしたテキストの先頭・末尾に空白文字（改行を含む）があるとき警告するか（既定 OFF。切り替えは「ツール」メニュー）。
        static let warnClipboardWhitespace = "warnClipboardWhitespace"
        /// 検索パネル（検索置換欄）のフォントファミリー。空文字＝システムフォント。
        /// FindPanelController.DefaultsKey.fieldFontFamily／FindFieldFontView の
        /// @AppStorage と同じキー（設定 UI は検索パネル ≡▾ メニュー「フォント…」）。
        static let findFieldFontFamily   = "findFieldFontFamily"
        /// 検索パネルのスタイル（書体）の PostScript 名。空文字＝ファミリーの既定書体
        /// （Regular 優先）。既定値は登録しない＝未設定は既定書体の意味。
        static let findFieldFontFace     = "findFieldFontFace"
        /// メニューショートカットのユーザー上書き（JSON データ。MenuShortcuts が読み書き）。
        /// 既定値は登録しない＝未設定はコード上の既定ショートカットの意味。
        static let menuShortcutOverrides = "menuShortcutOverrides"
    }

    /// 初回起動時の既定値。Xojo 版に合わせる。App の init から一度だけ呼ぶ。
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.normalizeToLFOnOpen:  true,
            Key.composeOnOpen:        true,     // 開く時に互換漢字保護つき NFC を適用（既定 ON）
            Key.openDocumentsInTabs:  true,     // 既定 ON（ステップ370）
            Key.checkupOnOpen:        false,    // 既定 OFF（ON 項目全部で全文走査＝大きいファイルで開くのが遅くなるため）
            // ID・名前の既定は登録しない＝未設定（空文字）＝「選択中のチェックリスト」の意味
            Key.saveLineEnding:       LineEnding.lf.rawValue,
            Key.cp932ForceCRLF:       true,
            Key.macJapaneseForceCR:   true,
            Key.saveNonUnicodeAsUTF8: true,    // 既定 ON＝保存は常に Unicode（ステップ241・284）
            Key.warnOnNonUnicodeSave: true,
            Key.writeEncodingXattr:   true,
            Key.showsInvisibles:      false,
            Key.showsTabGuides:       false,
            Key.showsLineNumbers:     true,
            Key.showsCurrentLineHighlight: true, // 既定 ON（現在行の本文背景帯）
            Key.wrapsLines:           true,     // 既定 ON（＝従来どおりウィンドウ幅で折り返す）

            Key.allowsNonContiguousLayout: true,    // 既定 ON（大きなファイルの遅延レイアウト。項目は表示メニューで ⌥ 表示）

            Key.checkupAutoDetect:    false,    // 既定 OFF（パネル表示のみ・検出は「更新」＝待ちストレス回避の原則）
            Key.checkupCompositeOnUpdate: true, // Xojo 版 pCheckupCompositeOnUpdate の既定に合わせる
            Key.checkupAutoExpandMaxMatches: 5, // 1〜5件のヒットを展開（ステップ199 の 2件から拡大）
            Key.regexSyntaxColoring:  true,     // 既定 ON（整形項目・確認項目の正規表現欄を着色）
            Key.fieldInvisiblesAlwaysGray: false, // 既定 OFF（非着色時は薄い赤＝Xojo版準拠）
            Key.warnClipboardWhitespace: false, // 既定 OFF（ステップ370）

            // 検索パネルの検索置換欄の既定フォントを同梱フォント（源ノ角ゴシック Code JP）にする。
            // 未設定＝この既定が効く。検索パネル ≡▾ メニュー「フォント…」で「System Font」を
            // 選ぶと空文字が明示保存され、システムフォントに戻る。同梱フォントの登録に失敗した
            // 環境では resolvedFieldFont() がシステムフォントへフォールバックする。
            Key.findFieldFontFamily: BundledFonts.sourceHanCodeJPFamily,
        ])

        // 旧キー openFilesInTabs（ステップ131「ファイルを開くとき ▸ 最前面ウィンドウのタブで開く」）を
        // 一度だけ引き継ぐ。ステップ250 で対象を新規無題文書（⌘N 等）にも広げ
        // 「文書を常にタブで開く」へ改めた際、意味が変わったのでキーも改名した。
        // 旧キーは registered defaults に無いので、object(forKey:) は明示保存された値だけを返す。
        let defaults = UserDefaults.standard
        if let legacy = defaults.object(forKey: "openFilesInTabs") as? Bool {
            defaults.set(legacy, forKey: Key.openDocumentsInTabs)
            defaults.removeObject(forKey: "openFilesInTabs")
        }

        // 旧キー saveWithFileEncoding（ステップ241「ファイルと同じエンコーディングで保存する」）を
        // 一度だけ引き継ぐ。ステップ284 でトグルの意味を反転して
        // 「非UnicodeをUTF-8で保存する」へ改めたので、**値も反転して**移す（旧 ON ＝ 新 OFF）。
        // 旧キーは registered defaults に無いので、object(forKey:) は明示保存された値だけを返す。
        if let legacy = defaults.object(forKey: "saveWithFileEncoding") as? Bool {
            defaults.set(!legacy, forKey: Key.saveNonUnicodeAsUTF8)
            defaults.removeObject(forKey: "saveWithFileEncoding")
        }
    }

    // MARK: - 値

    /// ファイルを開くとき、改行コードを LF に全置換するか。
    static var normalizeToLFOnOpen: Bool {
        UserDefaults.standard.bool(forKey: Key.normalizeToLFOnOpen)
    }

    /// ファイルを開くとき、結合文字をできるだけ合成するか（互換漢字などを保護した NFC）。
    /// 整形パネルの「結合文字列を合成する」と同じ処理（FormattingEngine.safeNFC）。既定 ON。
    /// 改行 LF 全置換と同じく、開いた瞬間のバッファ側だけの正規化＝Undo を汚さない。
    static var composeOnOpen: Bool {
        UserDefaults.standard.bool(forKey: Key.composeOnOpen)
    }

    /// 文書ウィンドウを常にタブで開くか。既定 OFF（＝独立した新規ウィンドウで開く）。
    /// ON のとき、ファイルを開いた窓も新規無題文書（⌘N・ツール系のダンプ等）の窓も、
    /// 直前の最前面文書ウィンドウへタブとして結合する。
    /// 背面に結合先の文書ウィンドウが無ければ通常の新規ウィンドウで開く。
    static var openDocumentsInTabs: Bool {
        UserDefaults.standard.bool(forKey: Key.openDocumentsInTabs)
    }

    /// ファイルを開いたときに特定文字をチェックするか。既定 OFF（確認パネル仕様 §7.2）。
    /// ON なら、開いた直後に**本文全体**をチェックリストの ON 項目で走査し、
    /// 見つかったらチェックパネルを表示する（整形項目「特定文字をチェックする」と同型）。
    static var checkupOnOpen: Bool {
        UserDefaults.standard.bool(forKey: Key.checkupOnOpen)
    }

    /// 上で使うチェックリストの ID。**nil＝選択中のチェックリスト**（未設定・空文字・不正な UUID）。
    static var checkupOnOpenListID: UUID? {
        guard let raw = UserDefaults.standard.string(forKey: Key.checkupOnOpenListID),
              !raw.isEmpty else { return nil }
        return UUID(uuidString: raw)
    }

    /// 上のリスト名（`CheckupStore.resolveList(id:name:)` の名前照合と削除済み表示に使う）。
    static var checkupOnOpenListName: String {
        UserDefaults.standard.string(forKey: Key.checkupOnOpenListName) ?? ""
    }

    /// 保存時のベースとなる改行コード（全置換）。
    static var saveLineEnding: LineEnding {
        LineEnding(rawValue: UserDefaults.standard.string(forKey: Key.saveLineEnding) ?? "") ?? .lf
    }

    /// CP932 のとき CRLF に置換するか。
    static var cp932ForceCRLF: Bool {
        UserDefaults.standard.bool(forKey: Key.cp932ForceCRLF)
    }

    /// MacJapanese のとき CR に置換するか。
    static var macJapaneseForceCR: Bool {
        UserDefaults.standard.bool(forKey: Key.macJapaneseForceCR)
    }

    /// 非Unicodeで開いたファイルを UTF-8 に変換して保存するか（既定 ON）。
    /// OFF にすると開いたファイルと同じエンコーディングのまま上書きする。ただし OFF でも
    /// 保存パネルに並ばないもの（EUC-JP / ISO-2022-JP）は維持しない
    /// ＝「浮紙が作らないエンコーディング」の一覧を `TextEncoding.saveGroups` 一箇所に保つ。
    static var saveNonUnicodeAsUTF8: Bool {
        UserDefaults.standard.bool(forKey: Key.saveNonUnicodeAsUTF8)
    }

    /// 非Unicode系で保存しようとしたとき警告するか。
    static var warnOnNonUnicodeSave: Bool {
        UserDefaults.standard.bool(forKey: Key.warnOnNonUnicodeSave)
    }

    /// 保存時に拡張属性 com.apple.TextEncoding を書くか（既定 ON）。
    /// OFF のときは既存の属性を削除する（古い属性の「嘘」を残さない。ユーザー決定 2026-07-03）。
    static var writeEncodingXattr: Bool {
        UserDefaults.standard.bool(forKey: Key.writeEncodingXattr)
    }

    /// 不可視文字を表示するか。
    static var showsInvisibles: Bool {
        UserDefaults.standard.bool(forKey: Key.showsInvisibles)
    }

    /// タブ線（タブ位置の縦罫線グリッド）を表示するか。
    static var showsTabGuides: Bool {
        UserDefaults.standard.bool(forKey: Key.showsTabGuides)
    }

    /// 行番号ガター（縦ルーラー）を表示するか。既定 true（従来は常時表示だった）。
    static var showsLineNumbers: Bool {
        UserDefaults.standard.bool(forKey: Key.showsLineNumbers)
    }

    /// 現在行ハイライト（本文側の背景帯）を表示するか。既定 true。
    static var showsCurrentLineHighlight: Bool {
        UserDefaults.standard.bool(forKey: Key.showsCurrentLineHighlight)
    }

    /// 本文を折り返すか。既定 true（ウィンドウ幅で折り返す）。OFF で折り返さず横スクロールになる。
    static var wrapsLines: Bool {
        UserDefaults.standard.bool(forKey: Key.wrapsLines)
    }

    /// Noncontiguous Layout（可視範囲だけの遅延レイアウト）を使うか。既定 false。
    /// ON で大きなファイルの開く/スクロール/リサイズが軽くなる（スクロールバーのつまみは推定になる）。
    static var allowsNonContiguousLayout: Bool {
        UserDefaults.standard.bool(forKey: Key.allowsNonContiguousLayout)
    }

    /// 確認パネルの「自動検出する」（既定 OFF）。ON のときだけ、パネルが表示される
    /// すべての経路（メニュー・整形の CheckupWarningChar 等）で表示時に自動で検出を実行する
    /// （Swift版確認パネル仕様.md §9 決定 8。既定 OFF は決定 7 の待ちストレス回避の原則）。
    static var checkupAutoDetect: Bool {
        UserDefaults.standard.bool(forKey: Key.checkupAutoDetect)
    }

    /// 確認パネルの「チェック時に結合文字列をできるだけ合成する」（既定 ON。Xojo 版踏襲）。
    /// 設定 UI は環境設定「ツール ▸ チェックパネル」（ステップ255 でパネル上段から移設）。
    /// **チェック前の下ごしらえはこれ1つだけ**（解決系2つはステップ275 で廃止）。
    static var checkupCompositeOnUpdate: Bool {
        UserDefaults.standard.bool(forKey: Key.checkupCompositeOnUpdate)
    }

    /// 確認パネルでチェック後に自動展開する項目の上限件数（この件数**以下**なら展開・0＝展開しない）。
    /// 設定 UI は環境設定「ツール ▸ チェックパネル」の Stepper（0〜30）。範囲外の値は丸める。
    static var checkupAutoExpandMaxMatches: Int {
        min(max(UserDefaults.standard.integer(forKey: Key.checkupAutoExpandMaxMatches), 0), 30)
    }

    /// 検索パネル・整形項目（行エディタ）・確認項目の正規表現欄を
    /// シンタックスカラーリングするか（既定 ON）。
    static var regexSyntaxColoring: Bool {
        UserDefaults.standard.bool(forKey: Key.regexSyntaxColoring)
    }

    /// 上記3欄で、カラーリングしていないときの不可視文字色をグレーにするか（既定 OFF＝薄い赤）。
    /// 着色中は常にグレー固定なので、この設定は「非着色時に赤かグレーか」だけを切り替える。
    static var fieldInvisiblesAlwaysGray: Bool {
        UserDefaults.standard.bool(forKey: Key.fieldInvisiblesAlwaysGray)
    }

    /// コピーしたテキストの先頭・末尾に空白文字（改行を含む）があるとき警告するか（既定 OFF。切り替えは「ツール」メニュー）。
    static var warnClipboardWhitespace: Bool {
        UserDefaults.standard.bool(forKey: Key.warnClipboardWhitespace)
    }

    // MARK: - 保存時の改行コード決定

    /// 保存時の改行コードが「どの設定で」そう決まったか。
    /// 改行ポップオーバーが理由を名指しするために使う（「設定によります」では、変わりうるのか
    /// そうなっているのかが読み取れない、というユーザー指摘）。
    enum LineEndingReason {
        case base           // 「改行コードの全置換」の指定どおり
        case cp932          // 「CP932はCRLFに置換する」が効いた
        case macJapanese    // 「MacJapaneseはCRに置換する」が効いた
    }

    /// 保存に使う改行コードを決める純粋関数（優先順位の単一の定義）。理由も併せて返す。
    /// エンコーディング連動設定がベース設定より優先される。
    static func resolveLineEndingWithReason(
        encoding: TextEncoding,
        base: LineEnding,
        cp932ForceCRLF: Bool,
        macJapaneseForceCR: Bool
    ) -> (ending: LineEnding, reason: LineEndingReason) {
        if encoding == .cp932, cp932ForceCRLF { return (.crlf, .cp932) }
        if encoding == .macJapanese, macJapaneseForceCR { return (.cr, .macJapanese) }
        return (base, .base)
    }

    /// 理由が要らない呼び出し向けの薄い包み。
    static func resolveLineEnding(
        encoding: TextEncoding,
        base: LineEnding,
        cp932ForceCRLF: Bool,
        macJapaneseForceCR: Bool
    ) -> LineEnding {
        resolveLineEndingWithReason(
            encoding: encoding,
            base: base,
            cp932ForceCRLF: cp932ForceCRLF,
            macJapaneseForceCR: macJapaneseForceCR
        ).ending
    }

    /// 現在の設定（UserDefaults）から、指定エンコーディングでの保存時改行コードを求める。
    static func effectiveLineEnding(for encoding: TextEncoding) -> LineEnding {
        resolveLineEnding(
            encoding: encoding,
            base: saveLineEnding,
            cp932ForceCRLF: cp932ForceCRLF,
            macJapaneseForceCR: macJapaneseForceCR
        )
    }
}
