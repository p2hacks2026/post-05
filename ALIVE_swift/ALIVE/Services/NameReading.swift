import Foundation
import AliveCore

/// 日本語の文字列を読み（ローマ字）に直す。漢字・ひらがな・カタカナのどれでも同じ読みになる。
/// （例：ポチ・ぽち → pochi、太郎・たろう → tarou）
/// 読みのそろえ方と比べ方は AliveCore の NameMatcher。
enum NameReading {
    static func romaji(_ text: String) -> String {
        let cf = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cf))
        let tokenizer = CFStringTokenizerCreate(nil, cf, range, kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja_JP") as CFLocale)
        var out = ""
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                out += latin
            } else {
                // 英字など、読みを持たないものはそのまま
                let r = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                out += (text as NSString).substring(with: NSRange(location: r.location, length: r.length))
            }
        }
        return out
    }

    /// 名前から読み方（ひらがな）を推測する。スタート画面の読み方の入力欄に最初から入れておく。
    /// かなだけの名前はそのまま、既定の名前「AL!VE」は「アライブ」。
    /// 漢字は外れることがある（心愛 → しない）ので、ユーザに直してもらう
    static func guessKana(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == CallName.standard.display { return CallName.standard.spoken }
        if CallName.isKanaReading(name) { return name }
        return romaji(name).lowercased().applyingTransform(.latinToHiragana, reverse: false) ?? name
    }
}
