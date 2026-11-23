//
//  UkigamiDocument.swift
//  Ukigami
//
//  Created by monokano on 2026/06/28.
//

//  ⚠️ 旧実装は SwiftUI FileDocument だったが、NSDocument ベース移行（案A・2026-07-02）に伴い
//    SwiftUI 非依存の純粋な値型モデルにした。読み書きのライフサイクルは UkigamiNSDocument が担う。

import Foundation

/// エンコーディングという事実を「どうやって知ったか」（確度の出所）。
/// ステータスバーの注記（推定/指定/拡張属性）と「開き直す」メニューの有効判定に使う（ユーザー決定 2026-07-03）。
/// - detected:     自動判定（推測）。注記「（推定）」。開き直し可。
/// - xattr:        拡張属性 com.apple.TextEncoding から（復号検証済み）。メタデータは古くなりうる
///                 ＝確実ではないので注記「（拡張属性）」。開き直し可。
/// - userSelected: ユーザが選択（開き直す・シフトJIS曖昧アラート）。注記「（指定）」。開き直し可。
/// - bom:          ファイルの BOM で確定。表示名自体に BOM が含まれるため無印。開き直し不可。
/// - savedByApp:   浮紙がそのエンコーディングで保存した＝絶対確実。無印。開き直し不可
///                 （保存後の originalData は保存前の古いバイト列のままなので、不整合の防止も兼ねる）。
nonisolated enum EncodingProvenance {
    case detected
    case xattr
    case userSelected
    case bom
    case savedByApp
}

nonisolated struct UkigamiDocument {
    /// 編集中のテキスト。
    var text: String
    /// 読み書きに用いるエンコーディング。
    var encoding: TextEncoding
    /// `encoding` の確度の出所（自動判定/ユーザ選択/BOM/浮紙が保存）。
    var encodingProvenance: EncodingProvenance
    /// 開いたときの元バイト列。別エンコーディングでの「開き直す（再解釈）」に使う。
    var originalData: Data?
    /// シフトJIS系で CP932 / MacJapanese を確定できないまま開いた。
    var needsShiftJISDisambiguation: Bool
    /// いずれの候補でも妥当に判定できず、フォールバックでデコードした。
    var detectionFailed: Bool
    /// どのエンコーディングでもデコードできず、本文が空のまま開いている（判定不能ファイル）。
    /// ContentView がエンコーディング選択アラートを出す（キャンセルでウィンドウを閉じる）。
    /// 空文書のまま放置すると「空のファイル」と区別が付かず、上書き保存で元データが消える罠になる
    /// （漢字入りの EUC-JP がここに落ちることを CLI 検証で確認。2026-07-03）。
    var needsEncodingSelection: Bool
    /// 開いたファイル名（曖昧アラートの表示に使う）。
    var fileName: String?
    /// ディスク上のファイルの改行構成（＝事実）。開いた時に判定し、保存成功時に更新する
    /// （UkigamiNSDocument.save(to:)）。新規未保存の文書は nil。
    /// ステータスバーの「ファイル: …」表示に使う（開く時のLF正規化はバッファ側だけの話なので、
    /// ここには正規化前の原文の内訳を入れる）。
    var fileLineEndingCounts: LineEndingCounts?
    /// 本文を「読み直した」ことの印（ファイルから読んだ・開き直した＝再解釈のたびに新しい値）。
    /// エディタ（UkigamiTextView.updateNSView）はこれが変わったら本文を必ず差し替える（ステップ339）。
    /// 文字列の `!=` は正準等価なので、合成の有無だけ違う本文（例「最後に保存した状態に戻す」で
    /// 整形の「結合文字の合成」を戻す）では差し替わらなかった。エンコーディングの変換（converted）では変えない。
    var loadID = UUID()

    init(text: String = "", encoding: TextEncoding = .utf8) {
        self.text = text
        self.encoding = encoding
        // 新規文書がファイルになる経路は「浮紙が保存する」だけなので、先取りで savedByApp。
        // （未保存の間は「保存予定」表示＝注記は出ないため、この値が見えることはない。）
        self.encodingProvenance = .savedByApp
        self.originalData = nil
        self.needsShiftJISDisambiguation = false
        self.detectionFailed = false
        self.needsEncodingSelection = false
        self.fileName = nil
        self.fileLineEndingCounts = nil
    }

    /// ファイルのバイト列から読み込む（エンコーディング自動判定つき）。
    /// `xattrEncoding` は拡張属性 com.apple.TextEncoding から読んだ値（UkigamiNSDocument が渡す）。
    init(data: Data, fileName: String?, xattrEncoding: TextEncoding? = nil) throws {
        self.originalData = data
        self.fileName = fileName
        self.needsEncodingSelection = false

        let detection = EncodingDetector.detect(data, xattrEncoding: xattrEncoding)
        switch detection {
        case .determined(let enc), .determinedByAttribute(let enc):
            self.encoding = enc
            self.needsShiftJISDisambiguation = false
            self.detectionFailed = false
        case .ambiguousShiftJIS:
            self.encoding = .cp932            // 既定はアラートの第一候補 CP932
            self.needsShiftJISDisambiguation = true
            self.detectionFailed = false
        case .unknown:
            self.encoding = .cp932            // フォールバック
            self.needsShiftJISDisambiguation = false
            self.detectionFailed = true
        }

        let rawText: String
        if let decoded = encoding.decode(data) {
            rawText = decoded
        } else if let utf8 = String(data: data, encoding: .utf8) {
            rawText = utf8
            self.encoding = .utf8
            self.detectionFailed = true
        } else {
            // どのエンコーディングでもデコードできない（漢字入り EUC-JP・バイナリ等）。
            // ⚠️ String(data:encoding:) は厳密で「寛容なデコード」はできない＝ここに来たら本文は
            //    空にしかならない。空文書のまま普通に開くと上書き保存の罠になるため、
            //    選択アラート行きにする（UkigamiNSDocument.promptEncodingSelection。2026-07-03）。
            rawText = ""
            self.encoding = .cp932   // アラートで選ぶ／ウィンドウを閉じるまでの仮置き
            self.detectionFailed = true
            self.needsEncodingSelection = true
        }
        // 出所: 拡張属性で決まったなら xattr（デコード失敗のフォールバックで encoding が
        // 差し替わった場合は除く）、BOM で決まったなら確実（表示名にも BOM が含まれる）、
        // それ以外の自動判定は推測。曖昧シフトJISのアラートでユーザが選んだ場合は
        // reinterpreted(as:) 経由で userSelected になる。
        if case .determinedByAttribute(let enc) = detection, enc == encoding {
            self.encodingProvenance = .xattr
        } else {
            self.encodingProvenance = (encoding == .utf8BOM || encoding == .utf16BOM) ? .bom : .detected
        }
        // ファイルの改行構成は正規化前の原文から記録する（＝ディスク上の事実）。
        self.fileLineEndingCounts = LineEndingCounts(of: rawText)
        // 設定により、開く時に改行コードを LF へ全置換／結合文字を合成する（バッファ側だけ）。
        self.text = Self.processedOnOpen(rawText, encoding: encoding)
    }

    /// 保存に使うエンコーディング＝Xojo版の「自動」（ユーザー決定 2026-07-03）。
    /// 文字化け回避のため保存は Unicode が必須。ただし目的は「UTF-8にすること」ではなく
    /// 「Unicodeであること」（InDesign は UTF-16 を読めるので UTF-16 まで UTF-8 に変換しない）:
    /// - Unicode系（UTF-8 / UTF-8 BOM / UTF-16 BOM）→ そのまま。
    /// - 開いたファイル由来のレガシー（推定/指定/拡張属性の非Unicode）→ UTF-8。
    ///   「開いたファイルがレガシーだからといって同じレガシーで保存するメリットは皆無」（ユーザー 2026-07-03）。
    ///
    /// ⚠️ **設定「非UnicodeをUTF-8で保存する」が OFF のときはレガシーも維持する**
    /// （ステップ241・2026-08-07。ステップ284・2026-08-28 でトグルの意味を反転＝旧 ON ＝ 新 OFF）。
    /// ただし保存パネルに並ばない EUC-JP / ISO-2022-JP は対象外。
    /// 出所（`encodingProvenance`）では分岐しない＝**推定でも維持する**（ユーザー決定 2026-08-07）。
    /// ここで分岐を増やすと「窓ごとに違う隠れた条件」が生えるため。
    ///
    /// ⚠️ **かつてあった `encodingProvenance == .savedByApp` の特別扱いは廃止した**（ステップ241）。
    /// 別名保存でレガシーを選ぶと**その窓に限り**以後の ⌘S もレガシーになる仕様だったが、
    /// 窓を閉じて開き直すと維持が消える＝**同じ操作の結果が窓の寿命で変わる**のが分かりにくかった
    /// （ユーザー指摘 2026-08-07）。保存パネルでの指定は「その1回の書き出し」だけを意味する。
    ///
    /// ⚠️ **BOM 無し UTF-16（LE / BE。開き直し専用）は UTF-16 (with BOM) で保存する**（ステップ359・
    /// ユーザー決定 2026-10-25）。BOM 付きにすれば次回から BOM で自動判定でき、保存が LE 限定という
    /// 既存の決定（HANDOFF §5）とも揃う。BOM 無しで書き戻すと LE/BE を確認できない状態を再生産する。
    var resolvedSaveEncoding: TextEncoding {
        if encoding == .utf16LE || encoding == .utf16BE { return .utf16BOM }
        if encoding.isUnicode { return encoding }
        if !UkigamiSettings.saveNonUnicodeAsUTF8, encoding.isOfferedForSaving { return encoding }
        return .utf8
    }

    /// 保存するバイト列を作る。改行コードはエンコーディングと設定から決めて適用する。
    /// `lineEnding` を渡すと設定より優先する（保存パネルで選ばれた改行＝その1回の書き出しだけ。ステップ314）。
    /// ⚠️ 呼び出しは明示的な保存操作（⌘S・閉じる時の「保存」等）に限られる
    ///   （autosavesInPlace=false のため自動保存では呼ばれない）。
    func fileData(lineEnding override: LineEnding? = nil) throws -> Data {
        let lineEnding = override ?? UkigamiSettings.effectiveLineEnding(for: encoding)
        let output = lineEnding.converted(text)
        guard let data = encoding.encode(output) else {
            // 選択中のエンコーディングで表現できない文字が含まれている。
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return data
    }

    /// ファイルを開くときの正規化（設定でそれぞれ ON/OFF）。バッファ側だけの処理＝
    /// 改行 LF 全置換・結合文字の合成（互換漢字保護つき NFC）。どちらも Undo を汚さない
    /// （ドキュメント生成時の初期テキストに畳み込む）。順序は改行→合成（相互に独立）。
    ///
    /// 合成（safeNFC）は **Unicode 系エンコーディングのときだけ**行う。CP932・EUC-JP 等の
    /// 非Unicodeレガシーはデコードすると必ず合成済み（結合マークが分解された列を含まない）ため、
    /// safeNFC は確実に no-op＝全文スキャンが無駄になる。ここでスキップして省く（ユーザー提案 2026-07-05）。
    private static func processedOnOpen(_ text: String, encoding: TextEncoding) -> String {
        var result = text
        if UkigamiSettings.normalizeToLFOnOpen { result = LineEnding.normalizedToLF(result) }
        if UkigamiSettings.composeOnOpen, encoding.isUnicode {
            result = FormattingEngine.safeNFC(result)
        }
        return result
    }

    /// 元バイト列を `enc` で再デコードした新しいドキュメントを返す（開き直す＝再解釈）。
    /// 元バイト列が無い（新規作成など）場合はテキストを保ったままエンコーディングだけ変える。
    func reinterpreted(as enc: TextEncoding) -> UkigamiDocument {
        var copy = self
        copy.encoding = enc
        copy.encodingProvenance = .userSelected
        copy.needsShiftJISDisambiguation = false
        copy.detectionFailed = false
        copy.needsEncodingSelection = false
        copy.loadID = UUID()   // 読み直した＝エディタの本文を必ず差し替える
        if let data = originalData, let decoded = enc.decode(data) {
            copy.fileLineEndingCounts = LineEndingCounts(of: decoded)
            copy.text = Self.processedOnOpen(decoded, encoding: enc)
        }
        return copy
    }

    /// テキストはそのままに、保存時のエンコーディングだけを変える（変換）。
    func converted(to enc: TextEncoding) -> UkigamiDocument {
        var copy = self
        copy.encoding = enc
        copy.needsShiftJISDisambiguation = false
        return copy
    }
}
