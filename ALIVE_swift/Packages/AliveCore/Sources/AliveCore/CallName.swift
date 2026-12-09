import Foundation

/// AL!VE の呼び名。スタート画面で、名前と読み方を入力して登録する。
///
/// 表示（display）は入力した名前、呼び方（spoken）は確かめてもらった読み方。
/// 読み方は名前から推測して入力欄に入れておき、間違っていれば直してもらう
/// （心愛＝ここあ のように、漢字の読みは機械では分からないことがあるため）。
/// 名前を呼ばれたかは、この読み方で聞き分ける。
///
/// 読み（ローマ字）への変換は iOS の機能を使うのでアプリ側で行い、
/// ここでは変換済みの読み同士を比べる（`NameMatcher`）。
public struct CallName: Codable, Equatable, Sendable {
    /// 画面に出す表記（入力した名前）
    public var display: String
    /// 呼び方（読み方）。聞き分けに使う読みを取り出す元の文字列
    public var spoken: String

    public init(display: String, spoken: String) {
        self.display = display
        self.spoken = spoken
    }

    /// 既定の名前（スタート画面の入力欄に最初から入っている）
    public static let standard = CallName(display: "AL!VE", spoken: "アライブ")

    /// 入力した名前と読み方から作る。前後の空白を除き、どちらかが空なら nil
    public static func make(display: String, spoken: String) -> CallName? {
        let d = display.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty || s.isEmpty ? nil : CallName(display: d, spoken: s)
    }

    /// 読み方として使えるか：ひらがな・カタカナ・長音（ー）だけでできている（前後の空白は無視）。
    /// 漢字や英字は読みが一通りに決まらず、呼んでも聞き分けられないことがあるので使わない
    public static func isKanaReading(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !s.isEmpty && s.unicodeScalars.allSatisfy(isKana)
    }

    static func isKana(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x3041...0x3096, 0x309D...0x309F: return true // ひらがな（ゝゞ を含む）
        case 0x30A1...0x30FA, 0x30FC...0x30FF: return true // カタカナ・長音（ー）・ヽヾ
        default: return false
        }
    }
}

/// 聞こえた言葉に呼び名が含まれるかを、読み（ローマ字）で判定する。
///
/// 表記ゆれ（ぽち / ポチ / 歩地）は読みに直した時点でそろう。
/// 長音の書き方の違い（tarō → taro と たろう → tarou）は normalize でそろえる。
/// 聞き違いは、名前の長さに応じて数文字まで許す（編集距離）。
public struct NameMatcher: Equatable, Sendable {
    /// 比べるときの名前の読み（normalize 済み）
    public let key: String

    public init(reading: String) {
        key = Self.normalize(reading)
    }

    /// 英小文字だけを残し、長音をそろえる
    public static func normalize(_ reading: String) -> String {
        // ō → o + 長音の記号、に分けてから英字だけ残す
        let letters = reading.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { $0.isASCII && $0.properties.isAlphabetic }
        var s = String(String.UnicodeScalarView(letters))
        // 長音：「おう」「おお」「ō」などを1文字にそろえる
        for (long, short) in [("ou", "o"), ("oo", "o"), ("aa", "a"), ("ii", "i"), ("uu", "u"), ("ee", "e")] {
            while s.contains(long) { s = s.replacingOccurrences(of: long, with: short) }
        }
        return s
    }

    /// 名前の長さ（読みの文字数）ごとに許す聞き違いの数。短い名前ほど厳しくする
    public static func allowedErrors(forLength n: Int) -> Int {
        switch n {
        case ..<4: return 0
        case ..<7: return 1
        default: return 2
        }
    }

    /// 聞こえた言葉の読みに、名前が（聞き違いの許容内で）含まれるか
    public func matches(_ heardReading: String) -> Bool {
        let name = Array(key)
        guard !name.isEmpty else { return false }
        let heard = Array(Self.normalize(heardReading))
        let k = Self.allowedErrors(forLength: name.count)
        guard heard.count >= name.count - k else { return false }

        // 部分一致の編集距離（Sellers）：聞こえた言葉のどこから始まってもよい
        var prev = Array(0...name.count)
        var best = prev[name.count]
        for c in heard {
            var cur = [0] + Array(repeating: 0, count: name.count)
            for i in 1...name.count {
                let cost = name[i - 1] == c ? 0 : 1
                cur[i] = Swift.min(prev[i - 1] + cost, prev[i] + 1, cur[i - 1] + 1)
            }
            best = Swift.min(best, cur[name.count])
            prev = cur
        }
        return best <= k
    }
}
