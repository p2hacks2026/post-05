import Foundation
import Observation
import SwiftUI
import AliveCore

/// AL!VE を「生かす」中心。Expo 版の useAliveStore + useAliveEngine にあたる。
///
///   センサー／タップ
///     → dispatch(event)
///     → AliveMachine.reduce（純粋関数）
///     → { 新しい状態, effects[] }
///     → effects（振動・音）をサービスで実行
///
/// ほかに、定期的な TICK、バックグラウンド・復帰、設定の反映、
/// 名前で呼ばれたかの判定（VoiceService で聞こえた言葉 → NameMatcher）を受け持つ。
@MainActor
@Observable
final class AliveEngine {
    private(set) var alive = AliveState(now: nowMs())
    /// センサーが使えるか（nil = 確認前）
    private(set) var sensorAvailable: Bool?

    let app: AppStore
    let motion: MotionService
    let voice: VoiceService
    private let muteGuard: SelfMotionGuard
    private let haptics: HapticsService
    private let audio: AudioService
    /// 寝息・いびき
    private let sleepSound = SleepSoundService()

    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var started = false
    /// 睡眠の記録を最後に保存した時刻。強制終了に備えて、変化がなくても時々保存する
    @ObservationIgnored private var sleepLogSavedAt: Ms = 0
    private static let sleepLogSaveIntervalMs: Ms = 60 * 1000
    /// 登録した呼び名の読み
    @ObservationIgnored private var nameMatcher: NameMatcher
    /// 最後に名前で呼ばれたと判定した時刻（続けて何度も反応しないように）
    @ObservationIgnored private var lastCallAt: Ms = 0
    private static let callCooldownMs: Ms = 1500

    init(app: AppStore) {
        self.app = app
        // 自分の振動・音でセンサーが反応しないよう、3つのサービスで同じタイマーを共有する
        let guardTimer = SelfMotionGuard()
        muteGuard = guardTimer
        haptics = HapticsService(muteGuard: guardTimer)
        audio = AudioService(muteGuard: guardTimer)
        motion = MotionService(muteGuard: guardTimer)
        voice = VoiceService()
        nameMatcher = NameMatcher(reading: NameReading.romaji(app.callName.spoken))

        motion.onEvent = { [weak self] e in self?.dispatch(.motion(e)) }
        motion.onOrientation = { [weak self] o in self?.dispatch(.orient(o)) }
        app.onSettingsChanged = { [weak self] s in self?.apply(settings: s) }
        voice.onHeard = { [weak self] text in self?.heard(text) }
        voice.setHints(Self.hints(for: app.callName))
        apply(settings: app.settings)
        // 前回閉じてから今までは「閉じていた」として、記録を再開する。
        // スタート画面の間は記録しない（終えたときに始める）
        if app.onboarded { openSleepLog() }
    }

    private func openSleepLog() {
        let now = nowMs()
        let state = alive
        app.updateSleepLog(save: true) { $0.open(state: state, now: now) }
        sleepLogSavedAt = now
    }

    /// アプリ起動時に一度だけ
    func start() {
        guard !started else { return }
        started = true
        voice.setWanted(true)
        // スタート画面の間は、揺らしたり時間が経ったりしても反応しない（名前の登録に集中してもらう）
        if app.onboarded { startLiving() }
    }

    /// センサーと TICK を動かし始める（スタート画面を終えてから）
    private func startLiving() {
        if motion.available {
            motion.start()
            sensorAvailable = true
        } else {
            // センサーの無い環境（シミュレータ等）では「机に置かれている」とみなし、
            // 自然に眠る様子を確認できるようにする
            sensorAvailable = false
            dispatch(.motion(.placed))
        }
        restartTicking()
    }

    // MARK: 名前

    /// スタート画面で呼び名を決めた
    func register(callName: CallName) {
        let first = !app.onboarded
        app.completeOnboarding(callName: callName)
        if first {
            // スタート画面の間は止まっていたので、ここから過ごし始める（タイムラインの記録もここから）
            let now = nowMs()
            alive.lastActivityAt = now
            alive.lastTickAt = now
            openSleepLog()
            if started, isActive { startLiving() }
        }
        nameMatcher = NameMatcher(reading: NameReading.romaji(callName.spoken))
        voice.setHints(Self.hints(for: callName))
    }

    /// 聞き取りのヒントには読み方だけを渡す。表示の名前（漢字など）を渡すと、その表記で文字にされやすくなり、
    /// 読みに直したときに外れることがある（「ここあ」と呼んで「心愛」と書かれると「しない」になる）
    private static func hints(for name: CallName) -> [String] {
        [name.spoken]
    }

    /// 聞こえた言葉に呼び名が含まれていれば、名前で呼ばれたことにする
    private func heard(_ text: String) {
        // スタート画面では、聞こえた言葉は名前の登録に使う
        guard app.onboarded else { return }
        let now = nowMs()
        guard now - lastCallAt >= Self.callCooldownMs else { return }
        guard nameMatcher.matches(NameReading.romaji(text)) else { return }
        // 同じ呼びかけの続き（確定前 → 確定）では、もう反応しない
        voice.markHandled()
        lastCallAt = now
        dispatch(.calledByName, now: now)
    }

    // MARK: dispatch

    func dispatch(_ event: AliveEvent, now: Ms = nowMs()) {
        let prev = alive
        let r = AliveMachine.reduce(alive, event, now: now, timings: AliveConfig.timings)
        for fx in r.effects { run(fx) }
        if r.state != alive { alive = r.state }
        sleepSound.update(alive)
        recordSleep(prev: prev, event: event, now: now)
        if prev.isAsleep != alive.isAsleep {
            sleepChanged()
        }
    }

    /// 今日の睡眠画面のための記録。過ごし方が変わったときと、1分ごとに保存する
    private func recordSleep(prev: AliveState, event: AliveEvent, now: Ms) {
        guard app.onboarded else { return }
        let next = alive
        // 過ごし方が変わったか、起こされたときだけ記録を書き換える（毎回書き換えると画面が無駄に描き直される）
        var changed = app.sleepLog.current != SleepLog.activity(of: next)
        if prev.isAsleep, !next.isAsleep, SleepLog.wakeCause(of: event) != nil { changed = true }
        let due = now - sleepLogSavedAt >= Self.sleepLogSaveIntervalMs
        guard changed || due else { return }
        app.updateSleepLog(save: true) { log in
            log.record(prev: prev, event: event, next: next, now: now)
            log.see(now: now)
        }
        sleepLogSavedAt = now
    }

    /// 状態は変えずに、感情の振動・音だけを出す（スタート画面の、見た目だけの AL!VE 用）
    func express(_ emotion: Emotion) {
        for fx in AliveMachine.expressionEffects(emotion) { run(fx) }
    }

    private func run(_ fx: AliveEffect) {
        switch fx {
        case .haptic(let p):
            haptics.play(p)
        case .sound(let n):
            audio.play(n)
        }
    }

    // MARK: 睡眠に合わせた切り替え

    private func sleepChanged() {
        // 眠っている間はサンプリングと TICK を落として省電力
        motion.setAsleep(alive.isAsleep)
        restartTicking()
    }

    private func restartTicking() {
        tickTask?.cancel()
        let interval = alive.isAsleep ? AliveConfig.tickAsleepSec : AliveConfig.tickAwakeSec
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.dispatch(.tick)
            }
        }
    }

    // MARK: 設定

    private func apply(settings s: Settings) {
        audio.enabled = s.soundEnabled
        sleepSound.enabled = s.soundEnabled
        haptics.enabled = s.hapticsEnabled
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
            dispatch(.appForeground)
            if app.onboarded {
                motion.start()
                restartTicking()
            }
            voice.setWanted(true)
        case .background, .inactive:
            guard isActive else { return }
            isActive = false
            haptics.cancel()
            dispatch(.appBackground)
            motion.stop()
            tickTask?.cancel()
            voice.setWanted(false)
        @unknown default:
            break
        }
    }
}
