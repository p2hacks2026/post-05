import SwiftUI
import AliveCore

enum Palette {
    static let bgAwake = Color(hex: 0x121214)
    static let bgSleep = Color(hex: 0x000000)
    static let surface = Color(hex: 0x1E1E22)
    static let surfaceHigh = Color(hex: 0x2A2A30)
    static let border = Color(hex: 0x34343C)
    static let face = Color(hex: 0xF4EFE2)
    static let faceSleep = Color(hex: 0x3B4150)
    static let text = Color(hex: 0xECE8DE)
    static let textDim = Color(hex: 0x8E8B84)
    static let textFaint = Color(hex: 0x55534F)
    static let energy = Color(hex: 0xFFC94A)
    static let joy = Color(hex: 0x8CF2B5)
    static let question = Color(hex: 0x7CC8FF)
    static let surprise = Color(hex: 0xFFD84A)
    static let anger = Color(hex: 0xFF6A4A)
    static let confusion = Color(hex: 0xC9A0FF)
    static let zzz = Color(hex: 0x6F7B95)
    static let relief = Color(hex: 0xBFE8D6)
    static let danger = Color(hex: 0xFF7A6A)

    static func tone(_ t: FaceTone) -> Color {
        switch t {
        case .text: return text
        case .textDim: return textDim
        case .energy: return energy
        case .joy: return joy
        case .question: return question
        case .surprise: return surprise
        case .anger: return anger
        case .confusion: return confusion
        case .zzz: return zzz
        case .relief: return relief
        }
    }
}

enum Metrics {
    /// タップ領域の最小サイズ（iOS HIG 44pt）
    static let minTouch: CGFloat = 44
    static let radiusSm: CGFloat = 10
    static let radiusMd: CGFloat = 16
    static let radiusLg: CGFloat = 24
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
