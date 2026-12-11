import SwiftUI
import AliveCore

enum Palette {
    static let bgAwake = Color(hex: 0x121214)
    static let bgSleep = Color(hex: 0x000000)
    static let face = Color(hex: 0xF4EFE2)
    static let faceSleep = Color(hex: 0x3B4150)
    static let text = Color(hex: 0xECE8DE)
    static let textDim = Color(hex: 0x8E8B84)
    static let textFaint = Color(hex: 0x55534F)
    static let joy = Color(hex: 0x8CF2B5)
    static let question = Color(hex: 0x7CC8FF)
    static let surprise = Color(hex: 0xFFD84A)
    static let anger = Color(hex: 0xFF6A4A)
    static let confusion = Color(hex: 0xC9A0FF)
    static let zzz = Color(hex: 0x6F7B95)
    static let relief = Color(hex: 0xBFE8D6)
    /// 仲間を探している間の輪（つながったら joy の緑の鎖になる）
    static let linkSearching = Color(hex: 0x74C99A)
    // 今日の睡眠画面のドーナツ
    static let sleepAwake = Color(hex: 0xFFA552) // 起きている：オレンジ
    static let sleepAsleep = Color(hex: 0x8FD3FF) // 寝ている：水色
    static let sleepTogether = Color(hex: 0x74C99A) // みんなで寝ている：緑（みんなで作業の輪と同じ緑）
    static let sleepClosed = Color(hex: 0x4A4A52) // 閉じている：グレー
    // 起こした時刻のアイコン（白い丸の上に描く）
    static let wakeLifted = Color(hex: 0xE5484D) // 持ち上げて起こした：赤
    static let wakeVoice = Color(hex: 0x2FB36A) // 名前を呼んで・なでて起こした：緑

    static func tone(_ t: FaceTone) -> Color {
        switch t {
        case .text: return text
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

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
