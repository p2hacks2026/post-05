import AVFoundation
import AliveCore

/// 鳴き声・効果音。音源は Expo 版の scripts/generate-sounds.js で生成したオリジナルの WAV。
/// 再生に失敗してもアプリは止めない。
@MainActor
final class AudioService {
    var enabled = true
    /// 再生音量（固定）
    private let volume: Float = 0.7

    private let muteGuard: SelfMotionGuard
    private var players: [SoundName: AVAudioPlayer] = [:]

    /// 各音のおおよその長さ（ms）。センサーの自己ミュートに使う
    static let durationMs: [SoundName: Ms] = [
        .surprise: 350, .anger: 750, .joy: 450, .question: 400, .confusion: 600,
        .yawn: 1100, .relief: 700, .dizzy: 1000, .mumble: 600,
    ]

    init(muteGuard: SelfMotionGuard) {
        self.muteGuard = muteGuard
        Self.useAmbientSession()
        for name in SoundName.allCases {
            guard let url = Bundle.main.url(forResource: name.rawValue, withExtension: "wav") else {
                print("[audio] missing \(name.rawValue).wav")
                continue
            }
            do {
                let p = try AVAudioPlayer(contentsOf: url)
                p.prepareToPlay()
                players[name] = p
            } catch {
                print("[audio] could not load \(name.rawValue): \(error)")
            }
        }
    }

    func play(_ name: SoundName) {
        guard enabled, let p = players[name] else { return }
        muteGuard.mute(for: (Self.durationMs[name] ?? 500) * 0.6)
        p.volume = volume
        p.currentTime = 0
        p.play()
    }

    // MARK: オーディオセッション
    // マイクを使わない間は、iPhone のサイレントスイッチを尊重する（.ambient）。
    // 名前を聞き取っている間はマイクを開くため .playAndRecord にする（このときはサイレントモードでも鳴る）。

    nonisolated static func useAmbientSession() {
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try s.setActive(true)
        } catch {
            print("[audio] ambient session failed: \(error)")
        }
    }

    /// 名前を聞き取るとき（VoiceService）。鳴き声は受話口ではなくスピーカーから出す。
    /// 録音中は iOS がアプリの振動を止めるので、振動を許可しておく（しないと、マイクを開いている間ずっと振動しない）
    nonisolated static func useRecordSession() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try s.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try s.setActive(true)
    }
}
