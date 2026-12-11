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
    /// みんなで作業しているときの知らせ（「ニックネームの『名前』が起きたようだ…」）。seq が変わるたびに画面に出す
    private(set) var groupNotice: GroupNotice?
    /// 増えたら、設定画面・今日の睡眠画面を閉じる（RootView）
    private(set) var closePanelsSeq = 0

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
    /// 最後に様子・予定を送り直した時刻（行き違いで届かなかったときのため、ときどき送り直す）
    @ObservationIgnored private var lastHeartbeatAt: Ms = 0
    /// 予定を作れなかった理由（開発中のログで、変わったときだけ出す）
    @ObservationIgnored private var lastNoPlanReason = ""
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
    /// 様子・予定を送り直す間隔
    private static let heartbeatMs: Ms = 3000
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
        group.setProfile(nickname: app.nickname, name: app.callName.display)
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
        #if DEBUG
        // 開発中だけ：起動オプション -groupAutoJoin YES で、距離を確かめずに探し始める（シミュレータ2台で試すため）
        if app.onboarded, UserDefaults.standard.bool(forKey: "groupAutoJoin") {
            if app.nickname.isEmpty { setNickname("テスト") }
            group.skipDistance = true
            setGroupSearching(true)
        }
        installDebugHooks()
        #endif
    }

    #if DEBUG
    /// 開発中だけ：Mac から合図を送って、持ち上げた・名前を呼んだ・置いたことにする（シミュレータで試すため）。
    ///   xcrun simctl spawn <端末> notifyutil -p alive.debug.lift   （.call / .place）
    ///   alive.debug.tapall で、浮かんでいる名前を全部タップしたことにする
    private func installDebugHooks() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in ["lift", "call", "place", "tapall"] {
            CFNotificationCenterAddObserver(center, Unmanaged.passUnretained(self).toOpaque(), { _, observer, name, _, _ in
                guard let observer, let name = name?.rawValue as String? else { return }
                let engine = Unmanaged<AliveEngine>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in engine.debugHook(name) }
            }, "alive.debug.\(name)" as CFString, nil, .deliverImmediately)
        }
    }

    private func debugHook(_ name: String) {
        switch name {
        case "alive.debug.lift": dispatch(.motion(.lift))
        case "alive.debug.call": dispatch(.calledByName)
        case "alive.debug.place": dispatch(.motion(.placed))
        case "alive.debug.tapall": for b in group.bubbles { tapBubble(b.id) }
        default: break
        }
    }
    #endif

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
    func register(callName: CallName, nickname: String, look: FaceLook) {
        let first = !app.onboarded
        app.completeOnboarding(callName: callName, nickname: nickname, look: look)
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
        group.setProfile(nickname: nickname, name: callName.display)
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
        scheduleStrokeEnd()
    }

    /// 寝ているときになでられたら、なで終わりの時刻ちょうどに TICK を送る（寝ている間の TICK は1秒おきで、遅れるため）
    @ObservationIgnored private var strokeEndTask: Task<Void, Never>?
    @ObservationIgnored private var scheduledStrokeEndAt: Ms = 0
    private func scheduleStrokeEnd() {
        let at = alive.strokeEndAt
        guard at != scheduledStrokeEndAt else { return }
        scheduledStrokeEndAt = at
        strokeEndTask?.cancel()
        guard at != 0 else { return }
        strokeEndTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(max(0, at - nowMs()) + 10)))
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.tick)
        }
    }

    /// 今日の睡眠画面のための記録。過ごし方が変わったときと、1分ごとに保存する
    private func recordSleep(prev: AliveState, event: AliveEvent, now: Ms) {
        guard app.onboarded else { return }
        let next = alive
        // 過ごし方が変わったか、起こされたときだけ記録を書き換える（毎回書き換えると画面が無駄に描き直される）
        let together = flockAsleep
        var changed = app.sleepLog.current != SleepLog.activity(of: next, together: together)
        if prev.isAsleep, !next.isAsleep, SleepLog.wakeCause(of: event) != nil { changed = true }
        let due = now - sleepLogSavedAt >= Self.sleepLogSaveIntervalMs
        guard changed || due else { return }
        app.updateSleepLog(save: true) { log in
            log.record(prev: prev, event: event, next: next, together: together, now: now)
            log.see(now: now)
        }
        sleepLogSavedAt = now
    }

    /// 仲間がいて、自分も仲間も全員が寝ているか（今日の睡眠画面の「みんなで寝ている」）
    private var flockAsleep: Bool {
        alive.isAsleep && alive.inGroup && !group.members.isEmpty
            && group.members.allSatisfy { peerStatus[$0]?.isAsleep == true }
    }

    /// 仲間の様子が変わったとき（自分の状態は変わっていない）に、過ごし方を記録し直す
    private func refreshSleepLog() {
        guard app.onboarded else { return }
        let state = alive, together = flockAsleep, now = nowMs()
        guard app.sleepLog.current != SleepLog.activity(of: state, together: together) else { return }
        app.updateSleepLog(save: true) { $0.refresh(state: state, together: together, now: now) }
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
    //   - 全員が机に置いて 5 秒でそろってあくび、さらに 5 秒でそろって眠る（予定はリーダーが配る）
    //   - 寝ている子が持ち上げられる・回される（誘惑に負けた）と、仲間が全員飛び起きて知らせが出る
//   - 寝ている子を名前・なでるで起こした（作業を終えた）ときは、仲間は眠ったまま「「ニックネーム」が作業を終えたようだ…」と出る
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
        // 寝ているところを起こされた。持ち上げ・回す（誘惑に負けた）なら仲間を起こす。
        // 名前・なでる（作業を終えた）なら、仲間は眠ったままで、知らせだけ出してもらう。
        // なでて起こしたときは、なで終わりの TICK で起きる
        if prev.isAsleep, !alive.isAsleep {
            let wokeByStroke = event == .tick && prev.strokeEndAt != 0 && alive.strokeEndAt == 0
            if Self.wakesFlock(event) {
                selfWokeAt = now
                group.send(.woke(name: app.callName.display))
            } else if event == .calledByName || wokeByStroke {
                group.send(.finished)
            }
        }
        sendStatusIfChanged()
        if event == .tick {
            // つながった直後は、相手がまだこちらを仲間に数えておらず、様子・予定が捨てられることがある。
            // 置いたままだと様子が変わらず送り直されないので、ときどき送り直す
            if now - lastHeartbeatAt >= Self.heartbeatMs {
                lastHeartbeatAt = now
                sentStatus = nil
                sendStatusIfChanged()
                if let lp = leaderPlan, now < lp.sleepAt { group.send(.plan(lp)) }
            }
            leaderStep(now: now)
        }
    }

    /// 仲間も起こす起こし方（持ち上げる・回す＝誘惑に負けた）
    private static func wakesFlock(_ event: AliveEvent) -> Bool {
        switch event {
        case .motion(.lift), .motion(.spin): return true
        default: return false
        }
    }

    private func sendStatusIfChanged() {
        let st = FlockStatus(alive)
        guard st != sentStatus else { return }
        sentStatus = st
        group.send(.status(st))
    }

    /// 設定画面の「近くの AL!VE を探す」。ニックネームがまだ無ければ ON にしない（false を返す）。
    /// ON にしたら設定画面を閉じて、顔のまわりに浮かぶ名前を見てもらう
    @discardableResult
    func setGroupSearching(_ on: Bool) -> Bool {
        if on, app.nickname.isEmpty { return false }
        group.setSearching(on)
        updateSearching()
        if on { closePanelsSeq += 1 }
        return true
    }

    /// 設定画面でニックネームを変えた
    func setNickname(_ nickname: String) {
        app.setNickname(nickname)
        group.setProfile(nickname: nickname, name: app.callName.display)
    }

    /// 浮かんでいる名前をタップした
    func tapBubble(_ id: String) {
        group.tap(id)
    }

    /// トグルが ON で、まだ仲間がいない間は「探している」（起きたまま何にも反応せず、輪が回る）
    private func updateSearching() {
        let want = app.onboarded && group.searching && group.members.isEmpty
        if want != alive.searching { dispatch(.group(.searching(want))) }
    }

    private func memberAdded(_ id: String) {
        debugLog("member + \(id) -> \(group.members)")
        if !alive.inGroup { dispatch(.group(.joined)) }
        updateSearching()
        // 輪が絡み合って鎖になり、喜ぶ
        dispatch(.group(.met))
        // 新しい仲間に、今の様子を伝える
        sentStatus = nil
        sendStatusIfChanged()
        // 寝ている途中で新しい人が加わったら、全員が寝るまでは「みんなで寝ている」に数えない
        refreshSleepLog()
    }

    private func memberRemoved(_ id: String, _ removal: GroupService.Removal) {
        let status = peerStatus.removeValue(forKey: id)
        if removal != .selfStopped, status?.isAsleep == true {
            alarm(notice: notice(id, name: group.names[id] ?? CallName.standard.display, "いなくなった…"))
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
        // 起きていた仲間が抜けて、残りが全員寝ていれば「みんなで寝ている」になる
        refreshSleepLog()
    }

    private func received(_ message: FlockMessage, from id: String) {
        let now = nowMs()
        switch message {
        case .status(let st):
            peerStatus[id] = st
            refreshSleepLog()
            leaderStep(now: now)
        case .plan(let p):
            // リーダーの予定だけに従う。時刻は自分の時計に直す
            guard Flock.leader(of: group.members + [group.myID]) == id else { return }
            follow(p.shifted(by: group.toLocal(0, from: id)))
        case .cancelPlan(let planID):
            if myPlanID == planID { cancelMyPlan() }
        case .woke(let name):
            alarm(notice: notice(id, name: name, "起きたようだ…"))
        case .finished:
            // 仲間が作業を終えた：起こさず、知らせだけ出す
            let nick = group.nicknames[id] ?? ""
            let who = nick.isEmpty ? "『\(group.names[id] ?? CallName.standard.display)』が" : "「\(nick)」が"
            show(GroupNotice(owner: nil, name: who, predicate: "作業を終えたようだ…"))
        default:
            break
        }
    }

    /// 仲間が起こされた・抜けた：飛び起きて、知らせを出す
    private func alarm(notice: GroupNotice) {
        guard alive.inGroup else { return }
        dispatch(.group(.alarm))
        let now = nowMs()
        // 同じ呼びかけで自分も起きたなら、知らせは出さない。続けて届いた知らせは1つにまとめる
        guard now - selfWokeAt >= Self.selfWakeQuietMs, now - lastNoticeAt >= Self.noticeMergeMs else { return }
        show(notice)
    }

    private func show(_ notice: GroupNotice) {
        lastNoticeAt = nowMs()
        var next = notice
        next.seq = (groupNotice?.seq ?? 0) + 1
        groupNotice = next
    }

    /// 知らせ。同じ名前の AL!VE がいても分かるよう、ニックネームを添える（「テストの『AL!VE』が起きたようだ…」）
    private func notice(_ id: String, name: String, _ predicate: String) -> GroupNotice {
        let nick = group.nicknames[id] ?? ""
        return GroupNotice(owner: nick.isEmpty ? nil : "\(nick)の", name: "『\(name)』が", predicate: predicate)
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
        #if DEBUG
        if plan == nil {
            let reason = known
                ? "no plan: " + members.map { "\($0.id):\($0.status.stage.rawValue):still=\($0.status.stillSince != nil)" }.joined(separator: " ")
                : "no plan: status unknown for \(group.members.filter { peerStatus[$0] == nil })"
            if reason != lastNoPlanReason { lastNoPlanReason = reason; debugLog(reason) }
        } else {
            lastNoPlanReason = ""
        }
        #endif
        if let plan {
            guard plan.id != leaderPlan?.id else { return }
            leaderPlan = plan
            debugLog("leader plan \(plan.id) drowse+\(Int(plan.drowseAt - now)) sleep+\(Int(plan.sleepAt - now))")
            group.send(.plan(plan))
            follow(plan)
        } else if let lp = leaderPlan {
            if now < lp.sleepAt {
                debugLog("leader cancel \(lp.id) members=\(members.map { "\($0.id):\($0.status.stage.rawValue):\($0.status.stillSince != nil)" })")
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
        debugLog("follow \(p.id) drowse+\(Int(p.drowseAt - now)) sleep+\(Int(p.sleepAt - now))")
        if p.drowseAt > now {
            planTasks.append(at(p.drowseAt) { [weak self] in self?.dispatch(.group(.drowse)) })
        }
        planTasks.append(at(p.sleepAt) { [weak self] in
            guard let self else { return }
            self.myPlanID = nil
            self.dispatch(.group(.sleep(epoch: p.epoch, deepAt: p.deepAt)))
            self.debugLog("sleep signal -> \(self.alive.sleep.rawValue)")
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

    private func debugLog(_ text: String) {
        #if DEBUG
        print("[group] \(group.myID) \(text)")
        #endif
    }

    private func cancelMyPlan() {
        if myPlanID != nil { debugLog("cancel my plan \(myPlanID!)") }
        for t in planTasks { t.cancel() }
        planTasks = []
        myPlanID = nil
    }
}

/// みんなで作業しているときの知らせ
/// みんなで作業しているときの知らせ。1行に収まらなければ、言葉の切れ目（「の」「が」の後）で折り返す
struct GroupNotice: Equatable {
    /// 「テストの」（ニックネームが分からなければ nil）
    var owner: String?
    /// 「『ポチ』が」
    var name: String
    /// 「起きたようだ…」
    var predicate: String
    var seq = 0

    var text: String { (owner ?? "") + name + predicate }
}
