import Foundation

public enum EyeShape: String, Sendable {
    case open, wide, half, closed, happy, angry, tilt, soft, dizzy
    /// ぎゅっと閉じた目（＞＜）
    case squeeze
}

public enum MouthShape: String, Sendable {
    case calm, smile, big, o, zigzag, yawn, flat, wavy
    /// きゅっと結んだ口
    case shut
    /// いびきをかく、少し開いた口（いびきに合わせて開き具合が変わる）
    case snore
}

public enum SymbolKind: String, Sendable {
    case bang = "!"
    case doubleBang = "!!"
    case question = "?"
    case interrobang = "!?"
    case zzz = "Zzz"
    case z = "z"
}

/// 色の意味（実際の色はアプリ側の Theme が決める）
public enum FaceTone: String, Sendable {
    case text, joy, question, surprise, anger, confusion, zzz, relief
}

/// 表情の種類。アニメーション（跳ねる・震える等）と読み上げラベルに使う
public enum FaceMood: String, Sendable {
    case surprise, anger, joy, confusion, question, sleepTalk, dizzy, yawn, relief
    case content, squeeze, mouthShut
    /// 仲間とつながった
    case linked
    case deepSleep, lightSleep, drowsy, groggy, normal

    public var label: String {
        switch self {
        case .surprise: return "驚き"
        case .anger: return "怒り"
        case .joy: return "喜び"
        case .confusion: return "混乱"
        case .question: return "疑問"
        case .sleepTalk: return "寝ぼけ"
        case .dizzy: return "目が回る"
        case .yawn: return "あくび"
        case .relief: return "安心"
        case .content: return "なでられて嬉しい"
        case .squeeze: return "目をぎゅっと閉じる"
        case .mouthShut: return "口を閉じる"
        case .linked: return "仲間とつながった"
        case .deepSleep: return "深い睡眠"
        case .lightSleep: return "浅い睡眠"
        case .drowsy: return "眠気"
        case .groggy: return "寝起き"
        case .normal: return "通常"
        }
    }
}

public struct FaceSpec: Equatable, Sendable {
    public var eyes: EyeShape
    public var mouth: MouthShape
    public var symbol: SymbolKind?
    public var tone: FaceTone
    public var asleep: Bool
    /// 首をかしげる角度 (deg)
    public var tiltDeg: Double
    /// まばたき・目の動きを許可するか
    public var lively: Bool
    public var mood: FaceMood
    /// 眉の動き（眉がある見た目のときだけ使う）
    public var brow: BrowPose {
        switch mood {
        case .surprise, .mouthShut: return .high
        case .anger: return .angry
        case .joy, .relief, .content, .linked: return .raised
        case .confusion, .dizzy: return .worried
        case .question: return .quizzical
        case .squeeze: return .squeezed
        case .sleepTalk, .yawn, .deepSleep, .lightSleep, .drowsy, .groggy: return .relaxed
        case .normal: return .neutral
        }
    }

    public var label: String { mood.label }
}

public enum FaceDeriver {
    /// AL!VE の状態から、顔の形・記号・色を決める
    public static func derive(emotion: Emotion, sleep: SleepStage) -> FaceSpec {
        let asleep = sleep == .light || sleep == .deep

        func spec(_ eyes: EyeShape, _ mouth: MouthShape, _ symbol: SymbolKind?, _ tone: FaceTone, _ mood: FaceMood,
                  tilt: Double = 0, lively: Bool? = nil) -> FaceSpec {
            FaceSpec(eyes: eyes, mouth: mouth, symbol: symbol, tone: tone, asleep: asleep,
                     tiltDeg: tilt, lively: lively ?? !asleep, mood: mood)
        }

        switch emotion {
        case .surprise: return spec(.wide, .o, .bang, .surprise, .surprise, lively: false)
        case .anger: return spec(.angry, .zigzag, .doubleBang, .anger, .anger, lively: false)
        case .joy: return spec(.happy, .big, .bang, .joy, .joy, lively: false)
        case .confusion: return spec(.wide, .wavy, .interrobang, .confusion, .confusion, tilt: -6)
        case .question:
            // 寝たまま青い「?」（インタラクション 40・41・45。暗い画面でも見えるように）
            if asleep { return spec(.closed, .flat, .question, .question, .sleepTalk, tilt: 4) }
            return spec(.tilt, .flat, .question, .question, .question, tilt: 10)
        case .dizzy: return spec(.dizzy, .wavy, nil, .confusion, .dizzy, lively: false)
        case .sleepy: return spec(.half, .yawn, nil, .zzz, .yawn, lively: false)
        case .relief: return spec(.soft, .smile, nil, .relief, .relief)
        case .content: return spec(.happy, .smile, nil, .joy, .content, lively: false)
        case .squeeze:
            // 眠そうなら、目を閉じたまま開かない
            if sleep == .drowsy { return spec(.closed, .flat, nil, .zzz, .squeeze, lively: false) }
            return spec(.squeeze, .shut, nil, .text, .squeeze, lively: false)
        case .mouthShut: return spec(.wide, .shut, nil, .text, .mouthShut, lively: false)
        // 記号は顔の側（アプリ）が、輪が絡み合った鎖として描く
        case .linked: return spec(.happy, .big, nil, .joy, .linked, lively: false)
        case .neutral: break
        }

        switch sleep {
        case .deep: return spec(.closed, .snore, .zzz, .zzz, .deepSleep)
        case .light: return spec(.closed, .flat, .z, .zzz, .lightSleep)
        case .drowsy: return spec(.half, .flat, nil, .zzz, .drowsy, lively: false)
        // 寝起き：画面は明るいが、目はまだ半分。まばたきはする（ぼんやり）
        case .groggy: return spec(.half, .calm, nil, .text, .groggy)
        case .awake: break
        }
        return spec(.open, .calm, nil, .text, .normal)
    }
}
