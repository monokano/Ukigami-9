import AppKit

/// 可視領域の先頭に見えている行を「文字位置＋ビューポート内オフセット」で覚える。
/// スクロール座標そのものではなく内容基準なので、置換・整形で文書が伸縮しても「見ていた行」を保てる。
/// 検索パネル「すべて置換」・整形パネル「実行」・エディタの Undo/Redo が共用する（各所にコピーを増やさない）。
struct ViewportAnchor {
    let characterIndex: Int
    /// 可視領域上端から、その行フラグメント上端までの距離（部分的に見えている行なら負値）。
    let offsetInViewport: CGFloat
    let x: CGFloat
}

extension NSTextView {

    func viewportAnchor() -> ViewportAnchor? {
        // numberOfGlyphs は参照すると全文レイアウトを強制するので、文字数の有無で判定する（noncontiguous 対応）。
        guard let layoutManager,
              let textContainer,
              (string as NSString).length > 0 else { return nil }
        let visible = visibleRect
        let inset = textContainerInset
        let topPoint = CGPoint(x: 0, y: max(0, visible.minY - inset.height))
        let glyphIndex = layoutManager.glyphIndex(for: topPoint, in: textContainer)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        return ViewportAnchor(
            characterIndex: layoutManager.characterIndexForGlyph(at: glyphIndex),
            offsetInViewport: (fragment.minY + inset.height) - visible.minY,
            x: visible.minX)
    }

    /// 記録したアンカーを、old→new の文字位置写像 `map` で写した先へスクロールを合わせ直す。
    func restoreViewport(_ anchor: ViewportAnchor?, mappedBy map: (Int) -> Int) {
        guard let anchor, let layoutManager else { return }
        let length = (string as NSString).length
        guard length > 0 else {
            scroll(NSPoint(x: 0, y: 0))
            return
        }
        let newCharacter = min(max(0, map(anchor.characterIndex)), length - 1)
        // 目的の文字位置だけ確実にレイアウトしてから行フラグメントを取る。
        // numberOfGlyphs ガードは全文レイアウトを強制するので使わない（noncontiguous 対応）。
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: newCharacter, length: 1))
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: newCharacter)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let inset = textContainerInset
        let targetY = max(0, fragment.minY + inset.height - anchor.offsetInViewport)
        scroll(NSPoint(x: anchor.x, y: targetY))
    }
}

/// old 文書座標 → new 文書座標の写像を作る。マッチ範囲が得られない置換——整形エンジンの
/// 全文結果・Undo/Redo の前後テキスト——向けに、精度の高い順の3段構えで対応づける：
/// 1. 置換領域 `range` の外＝不変／一律シフト（正確）。
/// 2. 領域内でも共通プレフィックス／サフィックスの中＝不変／一律シフト（正確）。
///    実際に変わった中央部の外なら、行数が変わる編集でも正しく追従する。
/// 3. 実際に変わった中央部＝**行の内容**で対応づける（`LineAnchorMap`）。両テキストに一意な
///    同一内容行をアンカーにするので、空行まとめ等でアンカーより上の行数が変わっても
///    「見ていた行」自体が残っていれば正確に写る（行内の列も保存）。
///    ※当初の「先頭からの行番号を保つ」方式は、上方で行が減ると同じ行番号が別内容を指して
///    画面が下へ行き過ぎた（実機フィードバック 2026-07-13）ため内容基準へ変更。
/// 注意: 用途はキャレット・ビューポートアンカーの**1点写像**。行順を入れ替える編集では
/// 写像全体の単調性を保証しないので、範囲の両端をペアで写す用途に流用しない。
enum TextLocationMapper {

    static func make(range: NSRange, oldTarget: String, newTarget: String) -> (Int) -> Int {
        let oldNS = oldTarget as NSString
        let newNS = newTarget as NSString
        let delta = newNS.length - oldNS.length
        let tStart = range.location
        let tEndOld = range.location + range.length
        let (prefix, suffix) = commonAffixLengths(oldNS, newNS)
        var lineMap: LineAnchorMap?   // 構築は O(n log n)＝中央部に落ちた呼び出しがあるときだけ作る
        return { oldLoc in
            if oldLoc <= tStart { return oldLoc }                 // 変更領域より前＝不変
            if oldLoc >= tEndOld { return oldLoc + delta }        // 変更領域より後＝一律シフト
            let offset = oldLoc - tStart
            if offset <= prefix { return oldLoc }                 // 共通プレフィックス内＝不変
            if offset >= oldNS.length - suffix { return oldLoc + delta }   // 共通サフィックス内＝一律シフト
            if lineMap == nil { lineMap = LineAnchorMap(old: oldNS, new: newNS) }
            return tStart + lineMap!.mappedOffset(for: offset)    // 変わった中央部＝行の内容で対応づけ
        }
    }

    /// old/new の共通プレフィックス長と共通サフィックス長（UTF-16 単位）。
    /// サフィックスはプレフィックスと重ならない範囲で数える（"aa"→"a" 等で二重に数えない）。
    private static func commonAffixLengths(_ old: NSString, _ new: NSString) -> (prefix: Int, suffix: Int) {
        let minLength = min(old.length, new.length)
        var prefix = 0
        while prefix < minLength && old.character(at: prefix) == new.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < minLength - prefix
                && old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) {
            suffix += 1
        }
        return (prefix, suffix)
    }

    /// old→new を「行の内容」で対応づける写像表（patience diff のアンカーマッチ＋拡張）。
    /// ①両テキストに一意な同一内容行をペアにし、交差は最長増加部分列（LIS）で除外して単調化
    /// ②アンカーの前後を「隣接行の内容が一致する限り」押し広げる（＝空行・重複行もアンカー隣接なら
    ///   正確に対応づく。patience diff の拡張パスに相当）
    /// ③それでもペアにない行は「近い方のアンカーからの相対行数」で補間し、近傍に同じ内容の行が
    ///   あればそこへ寄せる（まとめられた空行の中のキャレットは残った空行へ着地）。
    /// diff 全体（O(n²)）は計算しない。
    private struct LineAnchorMap {
        private let old: NSString
        private let new: NSString
        private let oldLines: [NSRange]   // 各行の lineRange（改行を含む・全体を隙間なく被覆）
        private let newLines: [NSRange]
        private let pairs: [(old: Int, new: Int)]   // アンカー行の対（old・new とも狭義単調増加）

        init(old: NSString, new: NSString) {
            self.old = old
            self.new = new
            oldLines = Self.lineRanges(of: old)
            newLines = Self.lineRanges(of: new)
            let oldUnique = Self.uniqueLineIndices(of: old, lines: oldLines)
            let newUnique = Self.uniqueLineIndices(of: new, lines: newLines)
            var matches: [(old: Int, new: Int)] = []
            for (content, oldIndex) in oldUnique {
                if let newIndex = newUnique[content] {
                    matches.append((oldIndex, newIndex))
                }
            }
            matches.sort { $0.old < $1.old }
            pairs = Self.expandingAnchors(Self.longestIncreasingByNew(matches),
                                          old: old, oldLines: oldLines,
                                          new: new, newLines: newLines)
        }

        /// old 内のオフセットを new 内のオフセットへ写す（行内の列は行の内容長でクランプして保存）。
        func mappedOffset(for oldOffset: Int) -> Int {
            guard !oldLines.isEmpty, !newLines.isEmpty else { return min(oldOffset, new.length) }
            let lineIndex = Self.lineIndex(containing: oldOffset, in: oldLines)
            let column = oldOffset - oldLines[lineIndex].location
            let newLineIndex = mappedLineIndex(for: lineIndex)
            let newLineRange = newLines[newLineIndex]
            var start = 0, end = 0, contentsEnd = 0
            new.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: newLineRange)
            return newLineRange.location + min(column, max(0, contentsEnd - newLineRange.location))
        }

        /// old の行番号 → new の行番号。アンカー行は正確。隙間は「近い方のアンカーからの相対行数」で
        /// 補間し（遠い側基準だと削除された行数ぶん流される）、近傍の同内容行があれば寄せる。
        private func mappedLineIndex(for lineIndex: Int) -> Int {
            // アンカーが1つも無い（全行が変わった/重複だらけ）＝行番号を保つ従来方式へフォールバック
            guard !pairs.isEmpty else { return min(lineIndex, newLines.count - 1) }
            // pairs（old 昇順）で old <= lineIndex の最後の位置を二分探索
            var low = -1
            var high = pairs.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if pairs[mid].old <= lineIndex { low = mid } else { high = mid - 1 }
            }
            if low >= 0 && pairs[low].old == lineIndex { return pairs[low].new }   // アンカー行＝正確
            let before = low >= 0 ? pairs[low] : (old: -1, new: -1)                       // 番兵（先頭の外）
            let next = low + 1 < pairs.count ? pairs[low + 1]
                                             : (old: oldLines.count, new: newLines.count) // 番兵（末尾の外）
            let gapLow = before.new + 1
            let gapHigh = next.new - 1
            let nearerToBefore = lineIndex - before.old <= next.old - lineIndex
            let candidate: Int
            if gapLow > gapHigh {
                // new 側に対応する行が残っていない（隙間の行が全部消えた）＝近い方のアンカー行へ寄せる
                candidate = nearerToBefore ? before.new : next.new
            } else {
                let interpolated = nearerToBefore ? before.new + (lineIndex - before.old)
                                                  : next.new - (next.old - lineIndex)
                candidate = min(max(interpolated, gapLow), gapHigh)
            }
            let clamped = min(max(candidate, 0), newLines.count - 1)
            return snappedToMatchingContent(oldLineIndex: lineIndex, around: clamped,
                                            lowerBound: max(before.new, 0),
                                            upperBound: min(next.new, newLines.count - 1))
        }

        /// 補間先の近傍（隣接アンカーの内側）に old と同じ内容の行があれば、最も近いそれへ寄せる。
        private func snappedToMatchingContent(oldLineIndex: Int, around center: Int,
                                              lowerBound: Int, upperBound: Int) -> Int {
            guard lowerBound <= upperBound else { return center }
            let target = old.substring(with: oldLines[oldLineIndex])
            if new.substring(with: newLines[center]) == target { return center }
            let maxRadius = 64   // 病的に広い隙間を全走査しない
            var radius = 1
            while radius <= maxRadius {
                let down = center + radius
                if down <= upperBound, new.substring(with: newLines[down]) == target { return down }
                let up = center - radius
                if up >= lowerBound, new.substring(with: newLines[up]) == target { return up }
                if down > upperBound && up < lowerBound { break }
                radius += 1
            }
            return center
        }

        /// アンカーの隙間を、隣接行の内容が一致する限り前後へ押し広げる（patience diff の拡張に相当）。
        /// 一意でない行（空行・繰り返し行）も、アンカーに連なっていれば正確に対応づくようになる。
        private static func expandingAnchors(_ anchors: [(old: Int, new: Int)],
                                             old: NSString, oldLines: [NSRange],
                                             new: NSString, newLines: [NSRange]) -> [(old: Int, new: Int)] {
            guard !anchors.isEmpty else { return anchors }
            func sameLine(_ o: Int, _ n: Int) -> Bool {
                old.substring(with: oldLines[o]) == new.substring(with: newLines[n])
            }
            var result: [(old: Int, new: Int)] = []
            var prev: (old: Int, new: Int) = (old: -1, new: -1)   // 番兵（先頭の外）
            for anchor in anchors + [(old: oldLines.count, new: newLines.count)] {   // 番兵（末尾の外）
                // anchor から上へ（prev とぶつからない範囲）
                var backward: [(old: Int, new: Int)] = []
                var o = anchor.old - 1
                var n = anchor.new - 1
                while o > prev.old, n > prev.new, sameLine(o, n) {
                    backward.append((old: o, new: n))
                    o -= 1
                    n -= 1
                }
                // prev から下へ（上の backward とぶつからない範囲）
                let limitOld = backward.last?.old ?? anchor.old
                let limitNew = backward.last?.new ?? anchor.new
                var o2 = prev.old + 1
                var n2 = prev.new + 1
                while o2 < limitOld, n2 < limitNew, sameLine(o2, n2) {
                    result.append((old: o2, new: n2))
                    o2 += 1
                    n2 += 1
                }
                result.append(contentsOf: backward.reversed())
                if anchor.old < oldLines.count { result.append(anchor) }   // 番兵は結果に含めない
                prev = anchor
            }
            return result
        }

        private static func lineRanges(of s: NSString) -> [NSRange] {
            var ranges: [NSRange] = []
            var loc = 0
            while loc < s.length {
                let range = s.lineRange(for: NSRange(location: loc, length: 0))
                ranges.append(range)
                if range.upperBound <= loc { break }
                loc = range.upperBound
            }
            return ranges
        }

        /// 内容（改行を含む行全体）→行番号。**その内容が1回しか現れない行だけ**を残す。
        private static func uniqueLineIndices(of s: NSString, lines: [NSRange]) -> [String: Int] {
            var first: [String: Int] = [:]
            var duplicated: Set<String> = []
            for (index, range) in lines.enumerated() {
                let content = s.substring(with: range)
                if first[content] != nil {
                    duplicated.insert(content)
                } else {
                    first[content] = index
                }
            }
            for content in duplicated { first.removeValue(forKey: content) }
            return first
        }

        /// old 昇順の対から、new も狭義単調増加になる最長部分列を取る（patience ソート方式）。
        private static func longestIncreasingByNew(_ matches: [(old: Int, new: Int)]) -> [(old: Int, new: Int)] {
            guard !matches.isEmpty else { return [] }
            var tailIndices: [Int] = []          // 長さ k の増加列の最小末尾（matches の添字）
            var parent = [Int](repeating: -1, count: matches.count)
            for i in matches.indices {
                let value = matches[i].new
                // tailIndices 内で「末尾の new が value 以上」の最左位置を二分探索
                var low = 0, high = tailIndices.count
                while low < high {
                    let mid = (low + high) / 2
                    if matches[tailIndices[mid]].new < value { low = mid + 1 } else { high = mid }
                }
                parent[i] = low > 0 ? tailIndices[low - 1] : -1
                if low == tailIndices.count { tailIndices.append(i) } else { tailIndices[low] = i }
            }
            var result: [(old: Int, new: Int)] = []
            var i = tailIndices.last!
            while i >= 0 {
                result.append(matches[i])
                i = parent[i]
            }
            return result.reversed()
        }

        /// offset が属する行の添字（lines は位置昇順で全体を被覆している前提の二分探索）。
        private static func lineIndex(containing offset: Int, in lines: [NSRange]) -> Int {
            var low = 0, high = lines.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if lines[mid].location <= offset { low = mid } else { high = mid - 1 }
            }
            return low
        }
    }
}
