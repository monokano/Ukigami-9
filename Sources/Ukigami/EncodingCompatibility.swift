//
//  EncodingCompatibility.swift
//  Ukigami
//
//  エンコーディング互換性の判定（ステップ242・2026-08-07）。
//
//  **判定は「往復一致」**＝encode して decode し、元の文字列と一致するか（ユーザー決定 2026-08-07）。
//  「エンコードできるか」だけを見ると、**エンコードは通るのに開き直すと別の文字になる**もの
//  （CP932 の 〜 U+301C→U+FF5E・‖ U+2016→U+2225・− U+2212→U+FF0D・¢ £ ¬ →全角形）を
//  すべて見逃す。これらは浮紙自身が「開くとき」の説明で警告している種類の化けなので、
//  互換性チェックが見逃すのでは意味がない。
//
//  走査は**書記素クラスタ単位**＝結合文字列・異体字セレクタ（葛+U+E0100）を1つの塊として扱い、
//  ハイライトもクラスタ全体に掛かる（選択子だけが光る、という読みにくい見え方を避ける）。
//  隣接する非互換クラスタは1つの範囲にまとめる（ハイライトが1文字ずつ分断されない）。
//
//  性能: 単一スカラーは BMP の判定表（65,536 要素）を引くだけ。表の作成は初回のみで、
//  実測 CP932 0.052 秒・MacJapanese 0.028 秒・ASCII 0.003 秒。走査は 368,000 UTF-16 単位・
//  28,000 箇所で 0.019 秒（いずれも開発機 macOS 15・2026-08-07 の CLI 実測）。
//

import Foundation

/// 1エンコーディング分の互換性判定器。`table(for:)` で取得する（表は使い回す）。
struct EncodingCompatibility {

    /// 互換性チェックの対象＝**Unicode でないもの**だけ（Unicode 系は常に互換なので選ばせない）。
    /// 並び順がポップアップの並び順。**既定は先頭＝CP932**（ユーザー決定 2026-08-07）。
    static let checkableEncodings: [TextEncoding] = [.cp932, .macJapanese, .ascii]

    let encoding: TextEncoding

    /// BMP の単一スカラー用の判定表。非 BMP（U+10000 以上）は上記3種では表現できないので
    /// 表を持たず常に非互換として扱う。
    private let bmp: [Bool]

    private init(_ encoding: TextEncoding) {
        self.encoding = encoding
        var table = [Bool](repeating: false, count: 0x10000)
        for codePoint in 0..<0x10000 where !(0xD800...0xDFFF).contains(codePoint) {
            guard let scalar = Unicode.Scalar(UInt32(codePoint)) else { continue }
            table[codePoint] = Self.roundTrips(String(Character(scalar)), in: encoding)
        }
        self.bmp = table
    }

    /// 往復一致するか＝そのエンコーディングで書いて読み直しても同じ文字列か。
    /// 比較は**文字どおり**（UTF-16 単位。ステップ337）。`==` は正準等価＝「か＋U+3099」が CP932 で
    /// 「が U+304C」に変わっても一致と判定し、互換と誤表示していた（単一コードポイントの判定表は差 0 件）。
    static func roundTrips(_ text: String, in encoding: TextEncoding) -> Bool {
        guard let data = encoding.encode(text), let restored = encoding.decode(data) else { return false }
        return FormattingEngine.literallyEqual(restored, text)
    }

    // MARK: - 表のキャッシュ

    /// 作成済みの判定表。パネルからしか触らないので MainActor に閉じる。
    @MainActor private static var cache: [TextEncoding: EncodingCompatibility] = [:]

    /// 判定器を得る（初回だけ表を作る）。
    @MainActor static func table(for encoding: TextEncoding) -> EncodingCompatibility {
        if let cached = cache[encoding] { return cached }
        let made = EncodingCompatibility(encoding)
        cache[encoding] = made
        return made
    }

    // MARK: - 走査

    /// 往復一致しない箇所の範囲（UTF-16 単位＝そのまま `NSRange` として使える）。
    /// 隣接する非互換クラスタはまとめる。
    func incompatibleRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        var location = 0
        for cluster in text {
            let length = cluster.utf16.count
            defer { location += length }

            let scalars = cluster.unicodeScalars
            let isCompatible: Bool
            if scalars.count == 1, let only = scalars.first, only.value < 0x10000 {
                isCompatible = bmp[Int(only.value)]          // 大多数はこの経路（表引き）
            } else {
                // 結合文字列・異体字セレクタ・非BMP＝クラスタごと往復させる
                // （か+濁点が「が」に合成されて往復一致しない、等を正しく拾う）。
                isCompatible = Self.roundTrips(String(cluster), in: encoding)
            }
            guard !isCompatible else { continue }

            if var last = ranges.last, last.location + last.length == location {
                last.length += length
                ranges[ranges.count - 1] = last
            } else {
                ranges.append(NSRange(location: location, length: length))
            }
        }
        return ranges
    }
}
