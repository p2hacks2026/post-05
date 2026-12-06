import Foundation
import Observation
import SwiftUI
import AliveCore

/// AL!VE を「生かす」中心。Expo 版の useAliveStore + useAliveEngine にあたる。
///
///   センサー／タップ／声／デバッグ／集中画面
///     → dispatch(event)
///     → AliveMachine.reduce（純粋関数）
///     → { 新しい状態, effects[] }
///     → effects（振動・音・睡眠記録・起こされた回数）をサービスで実行
///
/// ほかに、定期的な TICK、バックグラウンド・復帰、設定の反映、声の待ち受けの開始・停止を受け持つ。
@MainActor
@Observable
final class AliveEngine {
    private(set) var alive = AliveState(now: nowMs())
    /// センサーが使えるか（nil = 確認前）
    private(set) var sensorAvailable: Bool?
    /// 声の待ち受けの状態（設定画面に表示）
    private(set) var voiceStatus: VoiceWakeService.Status = .off

    let app: AppStore
    let motion: MotionService
    private let muteGuard: SelfMotionGuard
    private let haptics: HapticsService
    private let audio: AudioService
    private let voice: VoiceWakeService

    /// 現在記録中の睡眠の開始時刻
    @ObservationIgnored private var sleepOpenAt: Ms?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var lastDecayCheck: Ms = 0
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var started = false

    init(app: AppStore) {
        self.app = app
        // 自分の振動・音でセンサーが反応しないよう、3つのサービスで同じタイマーを共有する
        let guardTimer = SelfMotionGuard()
        muteGuard = guardTimer
        haptics = HapticsService(muteGuard: guardTimer)
        audio = AudioService(muteGuard: guardTimer)
        motion = MotionService(muteGuard: guardTimer, sensitivityFactor: app.settings.sensitivity.factor)
        voice = VoiceWakeService()

        motion.onEvent = { [weak self] e in self?.dispatch(.motion(e)) }
        motion.onOrientation = { [weak self] o in self?.dispatch(.orient(o)) }
        voice.onWake = { [weak self] in self?.dispatch(.voiceCall) }
        voice.onStatusChange = { [weak self] s in self?.voiceStatus = s }
        app.onSettingsChanged = { [weak self] s in self?.apply(settings: s) }
        apply(settings: app.settings)
    }

    /// アプリ起動時に一度だけ
    func start() {
        guard !started else { return }
        started = true
        if motion.available {
            motion.start()
            sensorAvailable = true
        } else {
            // センサーの無い環境（シミュレータ等）では「机に置かれている」とみなし、
            // 自然に眠る様子をデバッグ画面やタップで確認できるようにする
            sensorAvailable = false
            dispatch(.motion(.placed))
        }
        app.decayPet()
        restartTicking()
    }

    // MARK: dispatch

    func dispatch(_ event: AliveEvent, now: Ms = nowMs()) {
        let wasAsleep = alive.isAsleep
        let r = AliveMachine.reduce(alive, event, now: now, timings: currentTimings())
        for fx in r.effects { run(fx) }
        if r.state != alive { alive = r.state }
        if wasAsleep != alive.isAsleep {
            sleepChanged()
        }
    }

    private func currentTimings() -> AliveTimings {
        let s = app.settings
        #if DEBUG
        let scale = s.debugTimeScale
        #else
        let scale = 1.0
        #endif
        return AliveMachine.scaleTimings(AliveConfig.timings, drowsyIntervalMin: s.drowsyIntervalMin, timeScale: scale)
    }

    private func run(_ fx: AliveEffect) {
        switch fx {
        case .haptic(let p):
            haptics.play(p)
        case .sound(let n):
            audio.play(n)
        case .sleepStart(let at):
            if sleepOpenAt == nil { sleepOpenAt = at }
        case .sleepEnd(let at):
            if let open = sleepOpenAt { app.logSleep(from: open, to: at) }
            sleepOpenAt = nil
        case .wokenUp(let at):
            app.logWakeUp(at: at)
            app.noteSessionWakeUp()
        }
    }

    // MARK: 睡眠に合わせた切り替え

    private func sleepChanged() {
        // 眠っている間はサンプリングと TICK を落として省電力
        motion.setAsleep(alive.isAsleep)
        restartTicking()
        updateVoiceListening()
    }

    /// 声の待ち受けは「眠っている」「前面」「設定 ON」のときだけ
    private func updateVoiceListening() {
        let want = app.settings.voiceWakeEnabled && alive.isAsleep && isActive
        voice.setWanted(want)
    }

    private func restartTicking() {
        tickTask?.cancel()
        let interval = alive.isAsleep ? AliveConfig.tickAsleepSec : AliveConfig.tickAwakeSec
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.dispatch(.tick)
                // 満腹度の自然減少（1分ごと）
                let now = nowMs()
                if now - self.lastDecayCheck >= 60_000 {
                    self.lastDecayCheck = now
                    self.app.decayPet()
                }
            }
        }
    }

    // MARK: 設定

    private func apply(settings s: Settings) {
        audio.enabled = s.soundEnabled
        audio.volume = Float(s.volume)
        haptics.enabled = s.hapticsEnabled
        motion.setSensitivity(s.sensitivity.factor)
        updateVoiceListening()
    }

    /// 設定画面で「声で起こす」を ON にしたとき
    func enableVoiceWake() async -> Bool {
        let ok = await VoiceWakeService.requestAuthorization()
        app.updateSettings { $0.voiceWakeEnabled = ok }
        return ok
    }

    // MARK: フォアグラウンド / バックグラウンド

    func handle(scenePhase: ScenePhase) {
        switch scenePhase {
        case .active:
            guard !isActive else { return }
            isActive = true
            // バックグラウンド中に検知できなかった動きは無かったことにする
            motion.reset()
            muteGuard.reset()
            motion.start()
            dispatch(.appForeground)
            app.decayPet()
            restartTicking()
            updateVoiceListening()
        case .background, .inactive:
            guard isActive else { return }
            isActive = false
            haptics.cancel()
            dispatch(.appBackground)
            motion.stop()
            tickTask?.cancel()
            updateVoiceListening()
        @unknown default:
            break
        }
    }
}
