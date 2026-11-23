//
//  KanaReading.swift
//  Ukigami
//
//  ツール ▸「選択範囲を仮名に変換」の変換処理（ソート用の読み仮名づくり）。
//
//  macOS の公開 API だけで読みを得る＝CFStringTokenizer（ロケール ja）で単語に分け、
//  各単語の読みをローマ字（kCFStringTokenizerAttributeLatinTranscription）で取り出し、
//  CFStringTransform（kCFStringTransformLatinHiragana）でひらがなへ戻す。
//  読みをかなで直接返す API は無いのでローマ字を経由する（ぢ/づ・を・長音は崩れないことを実測済み）。
//  MeCab 等の同梱は採らない＝ユーザー判断「思ったほど精度はよくない・この API で十分」（2026-10-22）。
//

import Foundation

enum KanaReading {
    /// `text` のうち**漢字を含む単語だけ**をひらがなの読みにする。
    /// ひらがな・カタカナ・英数字・記号・空白・改行は元のまま（単語の隙間も元のまま写す）。
    ///
    /// 漢字を含まない単語を変換しない理由＝API は英字やカタカナにも読みを返し、
    /// 「DTP→でぃいてぃいぴい」「全角スペース→にる」のように壊すため（実測）。
    /// カタカナを残してもソートは崩れない＝`localizedStandardCompare` は「てすと」と「テスト」を
    /// ほぼ同一に扱う（実測）。
    /// 変換結果がひらがな（＋長音記号）だけでない・空のときは、その単語を元のまま残す
    /// （例＝「〆切→〆 きえ̀」「𠮷→空」と壊れた読みが返る。実測）。
    nonisolated static func hiraganaReading(of text: String) -> String {
        let ns = text as NSString
        let length = ns.length
        guard length > 0,
              let tokenizer = CFStringTokenizerCreate(
                  nil, text as CFString, CFRangeMake(0, length),
                  kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
        else { return text }

        var result = ""
        var cursor = 0   // 直前のトークンの末尾（UTF-16）。隙間はそのまま写す。
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let cfRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard cfRange.location != kCFNotFound, cfRange.location >= cursor else { continue }
            if cfRange.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: cfRange.location - cursor))
            }
            let surface = ns.substring(with: NSRange(location: cfRange.location, length: cfRange.length))
            result += reading(ofToken: surface, tokenizer: tokenizer) ?? surface
            cursor = cfRange.location + cfRange.length
        }
        if cursor < length {
            result += ns.substring(from: cursor)
        }
        return result
    }

    /// 現在のトークンの読み（ひらがな）。漢字を含まない・読みが得られない・壊れているときは nil。
    nonisolated private static func reading(ofToken surface: String, tokenizer: CFStringTokenizer) -> String? {
        guard surface.unicodeScalars.contains(where: isKanjiLike) else { return nil }
        guard let latin = CFStringTokenizerCopyCurrentTokenAttribute(
            tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String else { return nil }
        let kana = NSMutableString(string: latin)
        guard CFStringTransform(kana, nil, kCFStringTransformLatinHiragana, false) else { return nil }
        let reading = kana as String
        guard !reading.isEmpty, reading.unicodeScalars.allSatisfy(isHiraganaOrProlonged) else { return nil }
        return reading
    }

    /// 漢字として扱う文字＝Unicode の Ideographic（〆〇 を含む）＋々・ヶ・ヵ
    /// （々は Ideographic に含まれず、ヶ・ヵは「三ヶ月」のように漢字の一部として読まれるため）。
    nonisolated private static func isKanjiLike(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isIdeographic { return true }
        switch scalar.value {
        case 0x3005, 0x30F6, 0x30F5: return true   // 々 ヶ ヵ
        default: return false
        }
    }

    /// ひらがなブロック（ゔ・ゝゞ を含む）または長音記号「ー」。
    nonisolated private static func isHiraganaOrProlonged(_ scalar: Unicode.Scalar) -> Bool {
        (0x3041...0x309F).contains(scalar.value) || scalar.value == 0x30FC
    }
}
