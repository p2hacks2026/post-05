import Foundation

public enum EyeShape: String, Sendable {
    case open, wide, half, closed, happy, angry, tilt, soft, tired, dizzy
}

public enum MouthShape: String, Sendable {
    case calm, smile, big, o, zigzag, yawn, chew, flat, wavy, droop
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
    case text, textDim, energy, joy, question, surprise, anger, confusion, zzz, relief
}

/// 表情の種類。アニメーション（跳ねる・震える等）と読み上げラベルに使う
public enum FaceMood: String, Sendable {
    case surprise, anger, joy, confusion, question, sleepTalk, dizzy, yawn, relief, eating
    case deepSleep, lightSleep, drowsy, hungry, full, normal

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
        case .eating: return "食事中"
        case .deepSleep: return "深い睡眠"
        case .lightSleep: return "浅い睡眠"
        case .drowsy: return "眠気"
        case .hungry: return "空腹"
        case .full: return "満腹"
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

    public var label: String { mood.label }
}

public enum FaceDeriver {
    /// AL!VE の状態と満腹度から、顔の形・記号・色を決める
    public static func derive(emotion: Emotion, sleep: SleepStage, satiety: Double, rules: PetRules = .standard) -> FaceSpec {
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
            if asleep { return spec(.closed, .flat, .question, .zzz, .sleepTalk, tilt: 4) }
            return spec(.tilt, .flat, .question, .question, .question, tilt: 10)
        case .dizzy: return spec(.dizzy, .wavy, nil, .confusion, .dizzy, lively: false)
        case .sleepy: return spec(.half, .yawn, nil, .zzz, .yawn, lively: false)
        case .relief: return spec(.soft, .smile, nil, .relief, .relief)
        case .eating: return spec(.happy, .chew, nil, .energy, .eating, lively: false)
        case .neutral: break
        }

        switch sleep {
        case .deep: return spec(.closed, .flat, .zzz, .zzz, .deepSleep)
        case .light: return spec(.closed, .flat, .z, .zzz, .lightSleep)
        case .drowsy: return spec(.half, .flat, nil, .zzz, .drowsy, lively: false)
        case .awake: break
        }
        if satiety < rules.hungryThreshold { return spec(.tired, .droop, nil, .textDim, .hungry) }
        if satiety >= rules.fullThreshold { return spec(.soft, .smile, nil, .joy, .full) }
        return spec(.open, .calm, nil, .text, .normal)
    }
}
