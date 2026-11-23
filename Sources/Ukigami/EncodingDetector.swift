//
//  EncodingDetector.swift
//  Ukigami
//
//  ファイルを開く際のエンコーディング自動判定。
//  Xojo 版が Perl の Encode::Guess で行っていたカスケードを Foundation で再現する。
//
//    1. BOM があればそのエンコーディング（バイト列そのものの物理的証拠＝最優先）
//    2. 拡張属性 com.apple.TextEncoding（呼び出し側が読んで渡す。実際にデコードできる場合のみ採用
//       ＝他アプリが更新しなかった古い属性の「嘘」を検証で弾く。2026-07-03 追加・位置はユーザー決定）
//    3. Guess0 相当: 厳密 UTF-8（ASCII を含む）なら UTF-8
//    4. Guess1 相当: CP932 / MacJapanese のどちらか一方だけ妥当ならそれ
//                    両方妥当なら曖昧 → Guess2 へ
//    5. Guess2 相当: シフトJIS構造として妥当なら CP932/MacJapanese 判別不能 →
//                    ユーザーに選択させる（ambiguousShiftJIS）
//    上記いずれにも当てはまらなければ判定不能（unknown）。
//
//  Xojo 版（Guess0/1/2.pl）に忠実に、内容からの推測は UTF-8 とシフトJIS系のみを対象とする。
//  EUC-JP / ISO-2022-JP / UTF-16 等は手動選択（再解釈）と拡張属性経由でのみ扱う
//  （「EUC/JIS を自動判定に戻さない」は内容推測の話。明示的なメタデータで開くのは矛盾しない）。
//

import Foundation

/// エンコーディング判定の結果。
nonisolated enum EncodingDetection: Equatable {
    /// エンコーディングを確定できた。
    case determined(TextEncoding)
    /// 拡張属性 com.apple.TextEncoding で確定できた（確度注記「（拡張属性）」の区別用）。
    case determinedByAttribute(TextEncoding)
    /// シフトJIS系だが CP932 / MacJapanese を判別できない（ユーザーに選択させる）。
    case ambiguousShiftJIS
    /// いずれの候補でも妥当にデコードできなかった。
    case unknown
}

nonisolated enum EncodingDetector {

    /// `xattrEncoding` はファイルの拡張属性 com.apple.TextEncoding から読んだ値
    /// （呼び出し側＝UkigamiNSDocument が TextEncodingXattr.read で取得して渡す。無ければ nil）。
    static func detect(_ data: Data, xattrEncoding: TextEncoding? = nil) -> EncodingDetection {
        // 1. BOM（バイト列の物理的証拠が最優先。拡張属性と食い違う場合も BOM が勝つ）
        if let bomEnc = detectBOM(data) {
            return .determined(bomEnc)
        }

        // 2. 拡張属性（復号検証つき＝実際にデコードできない属性は古い「嘘」とみなして無視）
        if let xattrEnc = xattrEncoding, xattrEnc.decode(data) != nil {
            return .determinedByAttribute(xattrEnc)
        }

        // 空ファイルは UTF-8 として扱う。
        if data.isEmpty { return .determined(.utf8) }

        // 3. Guess0: 厳密 UTF-8
        if isValid(data, as: .utf8) {
            return .determined(.utf8)
        }

        // 4. Guess1: CP932 / MacJapanese
        let okCP932 = isValid(data, as: .cp932)
        let okMac   = isValid(data, as: .macJapanese)
        switch (okCP932, okMac) {
        case (true, false):
            return .determined(.cp932)
        case (false, true):
            return .determined(.macJapanese)
        case (true, true):
            // 両方妥当＝曖昧（5. Guess2 相当）。CP932 として妥当な時点でシフトJIS構造は
            // 確認済み（旧実装の .shiftJIS チェックは実体が CP932 と同一で常に真＝無意味だった。
            // TextEncoding の Shift JIS ケース廃止と併せて撤去。2026-07-02）。
            return .ambiguousShiftJIS
        case (false, false):
            break
        }

        // 上記いずれにも当てはまらない（UTF-8 でもシフトJIS系でもない）。
        return .unknown
    }

    // MARK: - Helpers

    private static func isValid(_ data: Data, as enc: TextEncoding) -> Bool {
        String(data: data, encoding: enc.stringEncoding) != nil
    }

    private static func detectBOM(_ data: Data) -> TextEncoding? {
        let b = [UInt8](data.prefix(3))
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return .utf8BOM }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE { return .utf16BOM } // LE
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF { return .utf16BOM } // BE
        return nil
    }
}
