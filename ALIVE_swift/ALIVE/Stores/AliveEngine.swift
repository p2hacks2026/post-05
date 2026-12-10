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
/// みんなで作業する機能（GroupService）で、仲間とそろって眠る・飛び起きるのもここで決める。
@MainActor
@Observable
final class AliveEngine {
    private(set) var alive = AliveState(now: nowMs())
    /// センサーが使えるか（nil = 確認前）
    private(set) var sensorAvailable: Bool?
    /// みんなで作業しているときの知らせ（「『名前』が起きたようだ…」）。seq が変わるたびに画面に出す
    private(set) var groupNotice: GroupNotice?

    let app: AppStore
    let motion: MotionService
    let voice: VoiceService
    /// みんなで作業する機能の通信
    let group: GroupService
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

    // みんなで作業する
    /// 仲間の様子（時刻は相手の時計のまま）
    @ObservationIgnored private var peerStatus: [String: FlockStatus] = [:]
    /// 最後に仲間へ送った自分の様子（変わったときだけ送る）
    @ObservationIgnored private var sentStatus: FlockStatus?
    /// リーダーとして配った予定（自分の時計）
    @ObservationIgnored private var leaderPlan: FlockPlan?
    /// 自分が従っている予定と、その時刻にあくびする・眠るタイマー
    @ObservationIgnored private var myPlanID: String?
    @ObservationIgnored private var planTasks: [Task<Void, Never>] = []
    /// 自分の AL!VE が起こされた時刻（同じ呼びかけで起きた仲間の知らせは出さない）
    @ObservationIgnored private var selfWokeAt: Ms = -.infinity
    @ObservationIgnored private var lastNoticeAt: Ms = -.infinity
    /// 知らせを出し続ける時間と、続けて届いた知らせを1つにまとめる時間
    static let noticeSeconds: Double = 3
    private static let noticeMergeMs: Ms = 3000
    private static let selfWakeQuietMs: Ms = 2000

    init(app: AppStore) {
        self.app = app
        // 自分の振動・音でセンサーが反応しないよう、3つのサービスで同じタイマーを共有する
        let guardTimer = SelfMotionGuard()
        muteGuard = guardTimer
        haptics = HapticsService(muteGuard: guardTimer)
        audio = AudioService(muteGuard: guardTimer)
        motion = MotionService(muteGuard: guardTimer)
        voice = VoiceService()
        group = GroupService()
        nameMatcher = NameMatcher(reading: NameReading.romaji(app.callName.spoken))

        motion.onEvent = { [weak self] e in self?.dispatch(.motion(e)) }
        motion.onOrientation = { [weak self] o in self?.dispatch(.orient(o)) }
        app.onSettingsChanged = { [weak self] s in self?.apply(settings: s) }
        voice.onHeard = { [weak self] text in self?.heard(text) }
        voice.setHints(Self.hints(for: app.callName))
        group.myName = app.callName.display
        group.onMemberAdded = { [weak self] id in self?.memberAdded(id) }
        group.onMemberRemoved = { [weak self] id, removal in self?.memberRemoved(id, removal) }
        group.onMessage = { [weak self] id, message in self?.received(message, from: id) }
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
        group.myName = callName.display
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
        groupAfter(event: event, prev: prev, now: now)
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
            group.resume()
        case .background, .inactive:
            guard isActive else { return }
            isActive = false
            haptics.cancel()
            dispatch(.appBackground)
            // 裏に回ったら、みんなで作業するのは抜ける（寝ていたら、仲間が飛び起きる）
            group.suspend()
            motion.stop()
            tickTask?.cancel()
            voice.setWanted(false)
        @unknown default:
            break
        }
    }

    // MARK: みんなで作業する
    //
    // 仕様書にない機能（チームに確認する）。
    //   - 全員が机に置いて 15 秒でそろってあくび、さらに 15 秒でそろって眠る（予定はリーダーが配る）
    //   - 寝ている子が起こされる（持ち上げる・回す・名前を呼ぶ）と、仲間が全員飛び起きて知らせが出る
    //   - 寝ている子が抜ける（トグルを OFF・アプリを裏に回す・離れて切れる）と、同じく飛び起きる

    /// 状態が変わったあとに、仲間に知らせる・予定を進める
    private func groupAfter(event: AliveEvent, prev: AliveState, now: Ms) {
        guard alive.inGroup else { return }
        switch event {
        case .motion(let m) where m != .still && m != .placed:
            // 動かされたら、そろって眠る予定から外れる（置き直したら、リーダーが予定を作り直す）
            cancelMyPlan()
        case .group(.alarm):
            cancelMyPlan()
        default:
            break
        }
        // 寝ているところを起こされた：仲間を起こす
        if prev.isAsleep, !alive.isAsleep, Self.wakesFlock(event) {
            selfWokeAt = now
            group.send(.woke(name: app.callName.display))
        }
        sendStatusIfChanged()
        if event == .tick { leaderStep(now: now) }
    }

    /// 仲間も起こす起こし方（持ち上げる・回す・名前を呼ぶ）
    private static func wakesFlock(_ event: AliveEvent) -> Bool {
        switch event {
        case .motion(.lift), .motion(.spin), .calledByName: return true
        default: return false
        }
    }

    private func sendStatusIfChanged() {
        let st = FlockStatus(alive)
        guard st != sentStatus else { return }
        sentStatus = st
        group.send(.status(st))
    }

    /// 設定画面の「近くの AL!VE を探す」
    func setGroupSearching(_ on: Bool) {
        group.setSearching(on)
        updateSearching()
    }

    /// トグルが ON で、まだ仲間がいない間は「探している」（起きたまま何にも反応せず、輪が回る）
    private func updateSearching() {
        let want = app.onboarded && group.searching && group.members.isEmpty
        if want != alive.searching { dispatch(.group(.searching(want))) }
    }

    private func memberAdded(_ id: String) {
        if !alive.inGroup { dispatch(.group(.joined)) }
        updateSearching()
        // 輪が絡み合って鎖になり、喜ぶ
        dispatch(.group(.met))
        // 新しい仲間に、今の様子を伝える
        sentStatus = nil
        sendStatusIfChanged()
    }

    private func memberRemoved(_ id: String, _ removal: GroupService.Removal) {
        let status = peerStatus.removeValue(forKey: id)
        if removal != .selfStopped, status?.isAsleep == true {
            let name = group.names[id] ?? CallName.standard.display
            alarm(notice: "『\(name)』がいなくなった…")
        }
        if group.members.isEmpty {
            cancelMyPlan()
            leaderPlan = nil
            sentStatus = nil
            peerStatus = [:]
            if alive.inGroup { dispatch(.group(.left)) }
        }
        // ひとりに戻って、トグルが ON のままなら、また探す
        updateSearching()
    }

    private func received(_ message: FlockMessage, from id: String) {
        let now = nowMs()
        switch message {
        case .status(let st):
            peerStatus[id] = st
            leaderStep(now: now)
        case .plan(let p):
            // リーダーの予定だけに従う。時刻は自分の時計に直す
            guard Flock.leader(of: group.members + [group.myID]) == id else { return }
            follow(p.shifted(by: group.toLocal(0, from: id)))
        case .cancelPlan(let planID):
            if myPlanID == planID { cancelMyPlan() }
        case .woke(let name):
            alarm(notice: "『\(name)』が起きたようだ…")
        default:
            break
        }
    }

    /// 仲間が起こされた・抜けた：飛び起きて、知らせを出す
    private func alarm(notice text: String) {
        guard alive.inGroup else { return }
        dispatch(.group(.alarm))
        let now = nowMs()
        // 同じ呼びかけで自分も起きたなら、知らせは出さない。続けて届いた知らせは1つにまとめる
        guard now - selfWokeAt >= Self.selfWakeQuietMs, now - lastNoticeAt >= Self.noticeMergeMs else { return }
        lastNoticeAt = now
        groupNotice = GroupNotice(text: text, seq: (groupNotice?.seq ?? 0) + 1)
    }

    /// リーダー（いちばん小さい ID）なら、全員の様子から予定を作って配る。眠れなくなったら取り消す
    private func leaderStep(now: Ms) {
        guard alive.inGroup, !alive.suspended else { return }
        let ids = group.members + [group.myID]
        guard Flock.leader(of: ids) == group.myID else {
            leaderPlan = nil
            return
        }
        var members = [FlockMember(id: group.myID, status: FlockStatus(alive))]
        var known = true
        for id in group.members {
            guard let st = peerStatus[id] else { known = false; break }
            members.append(FlockMember(id: id, status: st.shifted(by: group.toLocal(0, from: id))))
        }
        let plan = known ? Flock.plan(members: members, now: now, timings: AliveConfig.timings) : nil
        if let plan {
            guard plan.id != leaderPlan?.id else { return }
            leaderPlan = plan
            group.send(.plan(plan))
            follow(plan)
        } else if let lp = leaderPlan {
            if now < lp.sleepAt {
                group.send(.cancelPlan(id: lp.id))
                if myPlanID == lp.id { cancelMyPlan() }
            }
            leaderPlan = nil
        }
    }

    /// 予定（自分の時計）に入っていれば、その時刻ちょうどにあくびをして、眠る
    private func follow(_ p: FlockPlan) {
        guard p.targets.contains(group.myID), p.id != myPlanID else { return }
        cancelMyPlan()
        myPlanID = p.id
        let now = nowMs()
        if p.drowseAt > now {
            planTasks.append(at(p.drowseAt) { [weak self] in self?.dispatch(.group(.drowse)) })
        }
        planTasks.append(at(p.sleepAt) { [weak self] in
            guard let self else { return }
            self.myPlanID = nil
            self.dispatch(.group(.sleep(epoch: p.epoch, deepAt: p.deepAt)))
        })
    }

    /// 自分の時計の time ちょうどに action を行う（TICK を待たずに、全員で同じ瞬間に動くため）
    private func at(_ time: Ms, _ action: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            let delay = time - nowMs()
            if delay > 0 { try? await Task.sleep(for: .milliseconds(Int(delay))) }
            guard !Task.isCancelled else { return }
            action()
        }
    }

    private func cancelMyPlan() {
        for t in planTasks { t.cancel() }
        planTasks = []
        myPlanID = nil
    }
}

/// みんなで作業しているときの知らせ
struct GroupNotice: Equatable {
    var text: String
    var seq: Int
}
