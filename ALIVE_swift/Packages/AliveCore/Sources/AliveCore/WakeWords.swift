import Foundation

/// 声で起こすときの「呼びかけ語」判定（純粋）。
///
/// 音声認識の全文をそのまま信じず、決まった言葉が含まれているかだけを見る。
/// 周りの会話やテレビで起きにくくするため、言葉は短く・はっきりしたものに絞る。
public struct WakeWordMatcher: Sendable {
    /// 判定に使う言葉（ひらがな・英小文字に正規化して比較する）
    public var phrases: [String]

    public static let defaultPhrases = [
        "おきて", "起きて", "おはよう", "おわったよ", "終わったよ", "アライブ", "alive",
    ]

    public init(phrases: [String] = WakeWordMatcher.defaultPhrases) {
        self.phrases = phrases
    }

    /// 音声認識に「認識しやすくしてほしい言葉」として渡す
    public var contextualStrings: [String] { phrases }

    public func matches(_ transcript: String) -> Bool {
        let text = Self.normalize(transcript)
        guard !text.isEmpty else { return false }
        return phrases.contains { p in
            let n = Self.normalize(p)
            return !n.isEmpty && text.contains(n)
        }
    }

    /// カタカナ→ひらがな、英字→小文字、空白・句読点・記号を除去
    public static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in s.lowercased().unicodeScalars {
            let v = scalar.value
            if v >= 0x30A1 && v <= 0x30F6, let h = Unicode.Scalar(v - 0x60) {
                out.append(h) // カタカナ → ひらがな
            } else if v == 0x30FC || CharacterSet.alphanumerics.contains(scalar) {
                out.append(scalar) // 長音「ー」と文字は残す
            }
        }
        return String(out)
    }
}
