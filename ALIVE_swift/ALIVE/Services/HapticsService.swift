import CoreHaptics
import UIKit
import AliveCore

/// 感情に応じた触覚フィードバック（Core Haptics）。
///
/// Expo 版は決まった効果を並べるだけだったが、Core Haptics では
/// 強さ（intensity）と鋭さ（sharpness）、持続する振動を自由に組み合わせられる。
/// Core Haptics が使えない端末では UIFeedbackGenerator にフォールバックする。
/// 振動しなくても、画面上の反応だけで体験が成り立つ設計。
@MainActor
final class HapticsService {
    var enabled = true

    private let muteGuard: SelfMotionGuard
    private var engine: CHHapticEngine?
    private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var fallbackWork: [Task<Void, Never>] = []

    init(muteGuard: SelfMotionGuard) {
        self.muteGuard = muteGuard
        prepareEngine()
    }

    // MARK: パターン定義

    /// 1回の「コツン」（transient）または「ブーン」（continuous）
    struct Beat {
        var at: Double // 秒
        var intensity: Float
        var sharpness: Float
        var duration: Double = 0 // 0 なら transient
    }

    static func beats(_ p: HapticPattern) -> [Beat] {
        switch p {
        case .surprise:
            // 驚き：瞬間的な強い一撃 ＋ 余韻
            return [Beat(at: 0, intensity: 1, sharpness: 0.7),
                    Beat(at: 0.02, intensity: 0.5, sharpness: 0.2, duration: 0.12)]
        case .anger:
            // 怒り：複数回の強い振動と、うなるような低い振動
            return [Beat(at: 0, intensity: 1, sharpness: 0.6),
                    Beat(at: 0.11, intensity: 0.9, sharpness: 1),
                    Beat(at: 0.23, intensity: 1, sharpness: 0.6),
                    Beat(at: 0.3, intensity: 0.6, sharpness: 0.1, duration: 0.25)]
        case .joy:
            // 喜び：軽快なリズム
            return [Beat(at: 0, intensity: 0.45, sharpness: 0.5),
                    Beat(at: 0.09, intensity: 0.45, sharpness: 0.5),
                    Beat(at: 0.2, intensity: 0.75, sharpness: 0.8)]
        case .question:
            // 疑問：弱く短い
            return [Beat(at: 0, intensity: 0.35, sharpness: 0.2)]
        case .confusion:
            // 混乱：不規則
            return [Beat(at: 0, intensity: 0.7, sharpness: 0.5),
                    Beat(at: 0.07, intensity: 0.4, sharpness: 0.4),
                    Beat(at: 0.23, intensity: 0.9, sharpness: 1),
                    Beat(at: 0.3, intensity: 0.35, sharpness: 0.1)]
        case .relief:
            // 安心：やわらかく、ふわっと消える
            return [Beat(at: 0, intensity: 0.35, sharpness: 0.05, duration: 0.35)]
        case .eating:
            // 食事：もぐもぐ
            return [Beat(at: 0, intensity: 0.45, sharpness: 0.3),
                    Beat(at: 0.16, intensity: 0.45, sharpness: 0.3),
                    Beat(at: 0.32, intensity: 0.45, sharpness: 0.3)]
        case .dizzy:
            // 目が回る：ふらふらと弱まっていく
            return [Beat(at: 0, intensity: 0.7, sharpness: 0.4),
                    Beat(at: 0.14, intensity: 0.45, sharpness: 0.1),
                    Beat(at: 0.26, intensity: 0.4, sharpness: 0.4),
                    Beat(at: 0.45, intensity: 0.3, sharpness: 0.1),
                    Beat(at: 0.7, intensity: 0.2, sharpness: 0.1)]
        case .tap:
            return [Beat(at: 0, intensity: 0.3, sharpness: 0.8)]
        }
    }

    static func durationMs(_ p: HapticPattern) -> Ms {
        let end = beats(p).map { $0.at + $0.duration }.max() ?? 0
        return end * 1000 + 120
    }

    // MARK: 再生

    func play(_ p: HapticPattern) {
        guard enabled else { return }
        muteGuard.mute(for: Self.durationMs(p))
        if supportsHaptics, playCoreHaptics(p) { return }
        playFallback(p)
    }

    func cancel() {
        fallbackWork.forEach { $0.cancel() }
        fallbackWork.removeAll()
        engine?.stop(completionHandler: nil)
    }

    private func prepareEngine() {
        guard supportsHaptics else { return }
        do {
            let e = try CHHapticEngine()
            e.playsHapticsOnly = true
            e.isAutoShutdownEnabled = true
            // 着信やバックグラウンドで止められても、次の再生で作り直す
            e.resetHandler = { [weak e] in try? e?.start() }
            e.stoppedHandler = { _ in }
            engine = e
        } catch {
            print("[haptics] engine unavailable: \(error)")
        }
    }

    private func playCoreHaptics(_ p: HapticPattern) -> Bool {
        guard let engine else { return false }
        do {
            let events = Self.beats(p).map { b -> CHHapticEvent in
                let params = [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: b.intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: b.sharpness),
                ]
                if b.duration > 0 {
                    return CHHapticEvent(eventType: .hapticContinuous, parameters: params, relativeTime: b.at, duration: b.duration)
                }
                return CHHapticEvent(eventType: .hapticTransient, parameters: params, relativeTime: b.at)
            }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            try engine.start()
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            print("[haptics] play failed: \(error)")
            return false
        }
    }

    /// Core Haptics が使えない端末向け：強さに応じて Light/Medium/Heavy を並べる
    private func playFallback(_ p: HapticPattern) {
        for b in Self.beats(p) {
            let style: UIImpactFeedbackGenerator.FeedbackStyle =
                b.intensity >= 0.85 ? .heavy : b.intensity >= 0.6 ? .medium : b.sharpness < 0.2 ? .soft : .light
            let intensity = CGFloat(b.intensity)
            let delay = b.at
            let work = Task { @MainActor in
                if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                guard !Task.isCancelled else { return }
                UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: intensity)
            }
            fallbackWork.append(work)
        }
        // 終わったものは捨てる（配列が増え続けないように）
        if fallbackWork.count > 32 { fallbackWork.removeFirst(fallbackWork.count - 32) }
    }
}
