import Foundation

/// 0..<1 の乱数。テストでは固定値を渡して揺らぎ・確率判定を決定的にする。
public typealias Rand = () -> Double

public func systemRandom() -> Double { Double.random(in: 0..<1) }

public struct AliveReduceResult: Equatable, Sendable {
    public var state: AliveState
    public var effects: [AliveEffect]
}

/// AL!VE の生命ロジック（純粋関数）。
///
/// 感情(emotion)・睡眠(sleep) を別々の軸として持ち、
/// センサーイベントもタップも同じ `reduce` を通る。
/// 振動・音などの副作用は effects として返すだけで、実行は呼び出し側が行う。
public enum AliveMachine {

    /// 反応タイミングに自然な揺らぎ (±15%) を与える
    public static func jitter(_ ms: Ms, _ rand: Rand) -> Ms {
        (ms * (0.85 + rand() * 0.3)).rounded()
    }

    /// 感情ごとの標準的な振動・音
    public static func expressionEffects(_ emotion: Emotion) -> [AliveEffect] {
        switch emotion {
        case .joy, .linked: return [.haptic(.joy), .sound(.joy)]
        case .surprise: return [.haptic(.surprise), .sound(.surprise)]
        case .anger: return [.haptic(.anger), .sound(.anger)]
        case .question: return [.haptic(.question), .sound(.question)]
        case .confusion: return [.haptic(.confusion), .sound(.confusion)]
        case .relief: return [.haptic(.relief), .sound(.relief)]
        case .sleepy: return [.sound(.yawn)]
        case .dizzy: return [.haptic(.dizzy), .sound(.dizzy)]
        case .content: return [.haptic(.relief)]
        case .squeeze, .mouthShut: return [.haptic(.tap)]
        case .neutral: return []
        }
    }

    // MARK: - reducer

    public static func reduce(
        _ prev: AliveState,
        _ event: AliveEvent,
        now: Ms,
        timings: AliveTimings,
        rand: Rand = systemRandom
    ) -> AliveReduceResult {
        var s = prev
        var fx: [AliveEffect] = []

        switch event {
        case .tick:
            onTick(&s, now, timings, rand, &fx)

        case .motion(let motion):
            onMotion(&s, motion, now, rand, &fx)

        case .touch(let part):
            onTouch(&s, part, now, rand, &fx)

        case .stroke:
            onStroke(&s, now, rand, &fx)

        case .calledByName:
            onCalledByName(&s, now, rand, &fx)

        case .group(let signal):
            onGroup(&s, signal, now, rand, &fx)

        case .appBackground:
            s.suspended = true
            s.pending = nil
            s.strokeEndAt = 0

        case .appForeground:
            s.suspended = false
            s.lastTickAt = now
            s.lastActivityAt = now
            // バックグラウンド中の動きは分からないので、静止も揺れも仮定しない
            s.stillSince = nil
            if s.isAsleep {
                s.sleepStartedAt = now
                s.sleepRhythmEpoch = now
                s.snoreQuietUntil = 0
                s.deepAt = 0
            }

        case .orient(let orientation):
            guard !s.suspended, orientation != s.orientTarget else { break }
            s.orientTarget = orientation
            if orientation == s.orientation {
                // 起き直る前に元の向きへ戻された
                s.orientChangeAt = 0
                break
            }
            if s.isAsleep {
                // 寝ている間は、むにゃむにゃと静かに寝返りをうつ
                s.orientChangeAt = now + jitter(AliveConfig.orientReactionAsleepMs, rand)
                break
            }
            // 「?」と気づいてから、よいしょと起き直る（仲間を探している間は「?」を出さない）
            s.orientChangeAt = now + jitter(AliveConfig.orientReactionAwakeMs, rand)
            if !s.searching && (!emotionActive(s, now) || s.emotion == .question) {
                setEmotion(&s, .question, now, rand, duration: AliveConfig.orientReactionAwakeMs + 300)
                fx.append(contentsOf: expressionEffects(.question))
            }
        }

        return AliveReduceResult(state: s, effects: fx)
    }

    // MARK: - 内部

    static func setEmotion(_ s: inout AliveState, _ emotion: Emotion, _ now: Ms, _ rand: Rand, duration: Ms? = nil) {
        s.emotion = emotion
        let base = duration ?? emotionDurationMs(emotion)
        s.emotionUntil = base > 0 ? now + jitter(base, rand) : 0
    }

    static func emotionActive(_ s: AliveState, _ now: Ms) -> Bool {
        s.emotion != .neutral && (s.emotionUntil == 0 || now < s.emotionUntil)
    }

    static func cue(_ s: inout AliveState, _ c: FaceCue) {
        s.cue = c
        s.cueSeq &+= 1
    }

    static func fallAsleep(_ s: inout AliveState, _ now: Ms, _ rand: Rand) {
        s.sleep = .light
        s.sleepStartedAt = now
        s.sleepRhythmEpoch = now
        s.snoreQuietUntil = 0
        s.deepAt = 0
        s.nextRollAt = now + jitter(AliveConfig.rollOverMs, rand)
        s.emotion = .neutral
        s.emotionUntil = 0
        s.spontaneousDrowsy = false
    }

    /// 寝ている状態から起きて、すぐ通常になる（「寝起き」の状態はない）
    static func wakeUp(_ s: inout AliveState, _ now: Ms) {
        s.sleep = .awake
        s.sleepStartedAt = nil
        s.deepAt = 0
        s.snoreQuietUntil = 0
        s.spontaneousDrowsy = false
        s.strokeEndAt = 0
        interacted(&s, now)
    }

    /// 眠気が覚めて、通常に戻る
    static func becomeAwake(_ s: inout AliveState) {
        s.sleep = .awake
        s.spontaneousDrowsy = false
    }

    /// 触られた・呼ばれた：置いたままなら、眠くなるまでをここから数え直す（すぐ眠り直さないように）
    static func interacted(_ s: inout AliveState, _ now: Ms) {
        s.lastActivityAt = now
        if s.stillSince != nil { s.stillSince = now }
    }

    static func becomeDrowsy(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect], spontaneous: Bool) {
        s.sleep = .drowsy
        s.spontaneousDrowsy = spontaneous
        s.lastYawnAt = now
        setEmotion(&s, .sleepy, now, rand)
        fx.append(contentsOf: expressionEffects(.sleepy))
    }

    static func onTick(_ s: inout AliveState, _ now: Ms, _ t: AliveTimings, _ rand: Rand, _ fx: inout [AliveEffect]) {
        s.lastTickAt = now
        if s.suspended { return }

        // 遅れて出す反応（驚き → 怒り、声の主を探す → 返事 など）
        if let p = s.pending, now >= p.at {
            s.pending = nil
            setEmotion(&s, p.emotion, now, rand, duration: p.durationMs)
            fx.append(contentsOf: p.effects)
        }

        // なで終わった：寝ていれば目が開いてから喜んで起きる。起きていれば喜ぶ
        if s.strokeEndAt != 0 && now >= s.strokeEndAt {
            s.strokeEndAt = 0
            if s.isAsleep && !s.searching {
                s.pending = nil
                s.emotion = .neutral
                s.emotionUntil = 0
                wakeWithJoy(&s, now)
            } else if s.emotion == .content && s.pending == nil {
                // なでられている途中で、ほかの感情（驚き・混乱など）に変わっていなければ
                setEmotion(&s, .joy, now, rand)
                fx.append(contentsOf: expressionEffects(.joy))
            }
        }

        // 端末が横になった：少し反応してから起き直る
        if s.orientChangeAt != 0 && now >= s.orientChangeAt {
            s.orientChangeAt = 0
            if s.orientation != s.orientTarget {
                s.orientation = s.orientTarget
                if !s.isAsleep { fx.append(.haptic(.tap)) } // よいしょ
            }
        }

        // 一時的な感情の終了
        if s.emotion != .neutral && s.emotionUntil != 0 && now >= s.emotionUntil {
            s.emotion = .neutral
            s.emotionUntil = 0
        }

        let canDoze = s.pending == nil && !emotionActive(s, now)
        let stillFor: Ms = s.stillSince.map { now - $0 } ?? -1

        switch s.sleep {
        case .awake:
            if s.inGroup || s.searching {
                // みんなで作業している間は、みんなで決めた時刻にそろって眠くなる（GroupSignal.drowse）
                break
            }
            if canDoze && stillFor >= 0 && stillFor >= t.stillToDrowsyMs {
                becomeDrowsy(&s, now, rand, &fx, spontaneous: false)
            } else if canDoze && now - s.lastActivityAt >= t.spontaneousDrowsyMs {
                // 自発的な眠気：AL!VE 自身が休息を求める
                becomeDrowsy(&s, now, rand, &fx, spontaneous: true)
            }
        case .drowsy:
            if s.inGroup {
                // 眠そうなまま、みんなで決めた時刻を待つ（GroupSignal.sleep）
                break
            }
            if canDoze && stillFor >= 0 && stillFor >= t.stillToDrowsyMs + t.drowsyToLightMs {
                fallAsleep(&s, now, rand)
            } else if s.spontaneousDrowsy && canDoze && now - s.lastYawnAt >= jitter(90_000, rand) {
                s.lastYawnAt = now
                setEmotion(&s, .sleepy, now, rand)
                fx.append(contentsOf: expressionEffects(.sleepy))
            }
        case .light:
            if s.deepAt != 0 {
                if now >= s.deepAt {
                    // 呼吸がさらに遅くなり、いびきが始まる（インタラクション 42）
                    s.sleep = .deep
                    s.sleepRhythmEpoch = s.deepAt
                    s.snoreQuietUntil = 0
                    s.deepAt = 0
                }
            } else if let started = s.sleepStartedAt, now - started >= t.lightToDeepMs {
                // 寝息の途中でいびきに変わらないよう、今の寝息の1回分が終わる切れ目で深い眠りに移る
                let cycles = ((now - s.sleepRhythmEpoch) / AliveConfig.breathCycleMs).rounded(.up)
                s.deepAt = s.sleepRhythmEpoch + Swift.max(1, cycles) * AliveConfig.breathCycleMs
            }
        case .deep:
            break
        }

        // 一定の間隔で、音も振動もなくゆっくり寝返りを打つ（インタラクション 43・49）
        if s.isAsleep && s.nextRollAt != 0 && now >= s.nextRollAt {
            s.nextRollAt = now + jitter(AliveConfig.rollOverMs, rand)
            cue(&s, .rollOver)
        }
    }

    /// 画面をタップした。
    /// 寝ているときは、どこをタップしても起きない。寝たままもぞもぞして、小さな振動で感じたことだけ返す。
    /// 眠そうなときは、眠気が覚めて通常に戻り、起きているときと同じ反応をする
    static func onTouch(_ s: inout AliveState, _ part: TouchPart, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        // 仲間を探している間は、何にも反応しない
        guard !s.suspended, !s.searching else { return }
        if s.isAsleep {
            stir(&s, now, &fx)
            return
        }
        interacted(&s, now)
        wakeFromDrowsy(&s)

        switch part {
        case .eyes:
            // 目と口をぎゅっと閉じる。しばらくすると開く
            setEmotion(&s, .squeeze, now, rand)
            fx.append(contentsOf: expressionEffects(.squeeze))
        case .mouth:
            // 口を閉じて、目を開く
            setEmotion(&s, .mouthShut, now, rand)
            fx.append(contentsOf: expressionEffects(.mouthShut))
        case .body:
            // 弾んで喜ぶ
            if !emotionActive(s, now) {
                setEmotion(&s, .joy, now, rand, duration: 1200)
                fx.append(.haptic(.tap))
                fx.append(.sound(.joy))
            }
        }

        countRapidTaps(&s, now, rand, &fx)
    }

    /// 眠そうなら、眠気が覚めて通常に戻る（あくびの顔も消す）
    static func wakeFromDrowsy(_ s: inout AliveState) {
        guard s.sleep == .drowsy else { return }
        becomeAwake(&s)
        s.emotion = .neutral
        s.emotionUntil = 0
    }

    /// 寝ているときにタップされた：起きずに、もぞもぞと小さな振動（連打されても1秒に1回まで）。
    /// 深い眠りなら、いびきも少しの間止まる
    static func stir(_ s: inout AliveState, _ now: Ms, _ fx: inout [AliveEffect]) {
        guard now - s.lastStirAt >= AliveConfig.stirIntervalMs else { return }
        s.lastStirAt = now
        cue(&s, .wiggle)
        fx.append(.haptic(.tap))
        if s.sleep == .deep { pauseSnoring(&s, now) }
    }

    /// 続けてタップされたら怒る。部位は問わない。眠そうなときの最初の1回で眠気が覚めるので、数えるのは起きてから
    static func countRapidTaps(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard s.sleep == .awake else {
            s.recentTaps = []
            return
        }
        s.recentTaps = s.recentTaps.filter { now - $0 < AliveConfig.rapidTapWindowMs } + [now]
        guard s.recentTaps.count >= AliveConfig.rapidTapsToAnger else { return }
        // 直前の反応（喜び・ぎゅっと閉じた目など）の振動・音は出さず、怒りだけを出す
        fx = expressionEffects(.anger)
        s.recentTaps = []
        s.pending = nil
        setEmotion(&s, .anger, now, rand)
    }

    /// なでられた（ユーザが決定）。
    /// 寝ているときは、なでられている間は目を閉じたまま眠っていて、なで終わってから（AliveConfig.strokeEndMs）
    /// 名前を呼ばれたときと同じく、目が開いてから喜んで起きる（onTick）。
    /// 起きているときは、なでられている間は目を細めて気持ちよさそうにし、なで終わってから喜ぶ。
    /// 眠そうなときは眠気が覚めて、同じ反応
    static func onStroke(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard !s.suspended, !s.searching else { return }
        if s.isAsleep {
            // 目を閉じたまま口元がゆるむ（気持ちよさそう）。いびきは止まる。なでるたびにごく弱く振動する
            s.strokeEndAt = now + AliveConfig.strokeEndMs
            setEmotion(&s, .content, now, rand)
            if s.sleep == .deep { pauseSnoring(&s, now) }
            pat(&s, now, &fx)
            return
        }
        interacted(&s, now)
        wakeFromDrowsy(&s)
        // 驚き・怒り・混乱・目を回している最中は、なでても表情を変えない
        let calm: Set<Emotion> = [.neutral, .joy, .question, .relief, .content, .sleepy]
        guard s.pending == nil && (!emotionActive(s, now) || calm.contains(s.emotion)) else { return }
        // 目を細めて気持ちよさそう。なでるたびにごく弱く振動する。なで終わったら喜ぶ（onTick）
        setEmotion(&s, .content, now, rand)
        pat(&s, now, &fx)
        s.strokeEndAt = now + AliveConfig.strokeEndMs
    }

    /// なでられた手ごたえの、ごく弱い振動（間隔を空ける）
    static func pat(_ s: inout AliveState, _ now: Ms, _ fx: inout [AliveEffect]) {
        guard now - s.lastPatAt >= AliveConfig.patIntervalMs else { return }
        s.lastPatAt = now
        fx.append(.haptic(.pat))
    }

    /// 名前を呼ばれた。
    /// 寝ていれば、浅い眠りでも深い眠りでも1回で起きる。閉じた目が開いてから（AliveConfig.slowWakeMs）喜び、そのまま通常になる。
    /// 名前で呼ぶのはやさしい起こし方なので、持ち上げて起こされた後の驚き・怒りの続きもここで収める。
    static func onCalledByName(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard !s.suspended, !s.searching else { return }
        interacted(&s, now)
        s.pending = nil
        s.emotion = .neutral
        s.emotionUntil = 0

        switch s.sleep {
        case .light, .deep:
            wakeWithJoy(&s, now)
        case .drowsy:
            // 眠気が覚めて返事をする
            becomeAwake(&s)
            cue(&s, .blink)
            fx.append(.sound(.joy))
        case .awake:
            // きょろきょろと声の主を探し、返事の鳴き声と笑顔
            cue(&s, .lookAround)
            s.pending = PendingReaction(
                emotion: .joy,
                at: now + AliveConfig.lookAroundMs,
                durationMs: emotionDurationMs(.joy),
                effects: expressionEffects(.joy)
            )
        }
    }

    /// 寝ている状態から、やさしく起こされた（名前を呼ばれた・なでられた）。
    /// 閉じた目が開いてから（AliveConfig.slowWakeMs）、笑顔・振動・鳴き声で喜ぶ。そのまま通常
    static func wakeWithJoy(_ s: inout AliveState, _ now: Ms) {
        wakeUp(&s, now)
        cue(&s, .slowWake)
        s.pending = PendingReaction(
            emotion: .joy,
            at: now + AliveConfig.slowWakeMs,
            durationMs: emotionDurationMs(.joy),
            effects: expressionEffects(.joy)
        )
    }

    /// みんなで作業しているときの合図（仕様書にない。みんなで作業する機能）
    static func onGroup(_ s: inout AliveState, _ signal: GroupSignal, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        switch signal {
        case .joined:
            s.inGroup = true
            // ひとりで眠りかけていた分は取り消し、みんなと一緒に眠る
            s.spontaneousDrowsy = false
        case .left:
            s.inGroup = false
        case .searching(true):
            guard !s.searching else { return }
            s.searching = true
            s.pending = nil
            s.spontaneousDrowsy = false
            s.recentTaps = []
            // 寝ていれば、驚かず怒らずに目が開いて起きる。眠そうなら眠気が覚める
            switch s.sleep {
            case .light, .deep:
                wakeUp(&s, now)
                s.emotion = .neutral
                s.emotionUntil = 0
                cue(&s, .slowWake)
            case .drowsy:
                becomeAwake(&s)
                s.emotion = .neutral
                s.emotionUntil = 0
                cue(&s, .blink)
            case .awake:
                break
            }
        case .searching(false):
            guard s.searching else { return }
            s.searching = false
            s.lastActivityAt = now
            // 置いたままなら、眠くなるまでをここから数え直す
            if s.stillSince != nil { s.stillSince = now }
        case .met:
            // 仲間とつながって、鎖を出して喜ぶ（起きていれば、ほかの感情の最中でも）
            guard !s.suspended, s.sleep == .awake else { return }
            s.pending = nil
            setEmotion(&s, .linked, now, rand)
            fx.append(contentsOf: expressionEffects(.linked))
        case .drowse:
            // みんなでそろってあくびをする。すでに眠そうなら、あくびからやり直す
            guard !s.suspended, !s.isAsleep else { return }
            s.pending = nil
            becomeDrowsy(&s, now, rand, &fx, spontaneous: false)
        case .sleep(let epoch, let deepAt):
            // みんなでそろって眠る。寝息の周期と深い眠りに移る時刻を全員でそろえる
            // （あくびの合図を取りこぼしていても、ここで眠る。動かされた端末には、そもそも届かない）
            guard !s.suspended, !s.isAsleep else { return }
            fallAsleep(&s, now, rand)
            s.sleepStartedAt = epoch
            s.sleepRhythmEpoch = epoch
            s.deepAt = deepAt
        case .alarm:
            // 仲間が起こされた：飛び起きて、きょろきょろと様子をうかがう
            guard !s.suspended else { return }
            switch s.sleep {
            case .light, .deep:
                wakeUp(&s, now)
            case .drowsy:
                becomeAwake(&s)
            case .awake:
                return
            }
            s.pending = nil
            // 置いたままなら、また眠るまでをここから数え直す
            interacted(&s, now)
            setEmotion(&s, .surprise, now, rand)
            fx.append(contentsOf: expressionEffects(.surprise))
            cue(&s, .lookAround)
        }
    }

    /// 寝ているところを持ち上げられた。
    /// 驚いて飛び起き、続けて怒る（回されたときは目を回す）。そのまま通常になる
    static func disturbFromSleep(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect], then: Emotion = .anger) {
        wakeUp(&s, now)

        // 最重要演出：顔・「!」・振動・音を同じ瞬間に
        setEmotion(&s, .surprise, now, rand)
        fx.append(contentsOf: expressionEffects(.surprise))

        s.pending = PendingReaction(
            emotion: then,
            at: now + jitter(emotionDurationMs(.surprise), rand),
            durationMs: jitter(emotionDurationMs(then), rand),
            effects: expressionEffects(then)
        )
    }

    static func onMotion(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        if s.suspended { return }

        if motion == .still || motion == .placed {
            if s.stillSince == nil { s.stillSince = now }
            return
        }

        s.stillSince = nil
        s.lastActivityAt = now
        // 仲間を探している間は、動かされても反応しない
        if s.searching { return }

        switch s.sleep {
        case .light, .deep:
            onMotionAsleep(&s, motion, now, rand, &fx)
        case .drowsy:
            onMotionDrowsy(&s, motion, now, rand, &fx)
        case .awake:
            onMotionAwake(&s, motion, now, rand, &fx)
        }
    }

    /// 寝ている。起きるのは手に持たれた・回されたときだけ。
    /// 置いてある間の一瞬の揺れ（机の振動など）はセンサーの判定で捨てるので、ここには来ない
    static func onMotionAsleep(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        switch motion {
        case .lift:
            disturbFromSleep(&s, now, rand, &fx)
        case .spin:
            // 回され続けて目が回った（持ち上げと同じく起きる）
            disturbFromSleep(&s, now, rand, &fx, then: .dizzy)
        case .lightShake, .strongShake, .tilt, .still, .placed:
            break
        }
    }

    /// いびきを少しの間止め、そこから周期をやり直す
    static func pauseSnoring(_ s: inout AliveState, _ now: Ms) {
        s.snoreQuietUntil = now + AliveConfig.snoreQuietMs
        s.sleepRhythmEpoch = s.snoreQuietUntil
    }

    /// 眠そう。傾ける以外は眠気が覚めて、起きているときと同じ反応をする
    static func onMotionDrowsy(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        switch motion {
        case .lift:
            // 眠気が覚めて、目がぱっちり開く
            becomeAwake(&s)
            s.emotion = .neutral
            s.emotionUntil = 0
            cue(&s, .blink)
        case .strongShake:
            // 眠気が覚めて、通常と同じく混乱する
            becomeAwake(&s)
            setEmotion(&s, .confusion, now, rand)
            fx.append(contentsOf: expressionEffects(.confusion))
        case .spin:
            becomeAwake(&s)
            setEmotion(&s, .dizzy, now, rand)
            fx.append(contentsOf: expressionEffects(.dizzy))
        case .lightShake:
            // 眠気が覚めて、通常と同じく「?」で首をかしげる
            becomeAwake(&s)
            setEmotion(&s, .question, now, rand)
            fx.append(contentsOf: expressionEffects(.question))
        case .tilt, .still, .placed:
            // 顔が低いほうへずれるだけ。眠気は覚めない
            break
        }
    }

    /// 起きている（インタラクション 13・17・18・19）
    static func onMotionAwake(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        switch motion {
        case .lift:
            // 体が下に取り残されて揺り戻す（物理）。目をぱちくりさせる
            cue(&s, .blink)
        case .lightShake:
            // 青い「?」で首をかしげる。弱く短い振動
            if !emotionActive(s, now) || s.emotion == .question {
                setEmotion(&s, .question, now, rand)
                fx.append(contentsOf: expressionEffects(.question))
            }
        case .strongShake:
            // 紫の「!?」が不規則に揺れる。揺らし続けると目を回す（spin）
            if s.emotion != .dizzy {
                s.pending = nil
                setEmotion(&s, .confusion, now, rand)
                fx.append(contentsOf: expressionEffects(.confusion))
            }
        case .spin:
            s.pending = nil
            setEmotion(&s, .dizzy, now, rand)
            fx.append(contentsOf: expressionEffects(.dizzy))
        case .tilt, .still, .placed:
            // 顔が低いほうへずれるだけ（物理）
            break
        }
    }
}
