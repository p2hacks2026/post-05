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
        s.cradleSleepAt = 0
    }

    /// 寝ている状態から起きて、寝起きになる
    static func wakeToGroggy(_ s: inout AliveState, _ now: Ms) {
        s.sleep = .groggy
        s.sleepStartedAt = nil
        s.deepAt = 0
        s.wokeAt = now
        // 置かれたら安心する（インタラクション 11）
        s.needsComfort = true
    }

    /// 眠気が覚めて、通常に戻る
    static func becomeAwake(_ s: inout AliveState) {
        s.sleep = .awake
        s.spontaneousDrowsy = false
        s.cradleSleepAt = 0
    }

    /// 静止してから眠りに入るまでのしきい値（起きた直後は短い）
    static func dozeThresholds(_ s: AliveState, _ now: Ms, _ t: AliveTimings) -> (toDrowsy: Ms, toLight: Ms) {
        if now - s.wokeAt < AliveConfig.earlyDozeWindowMs {
            return (t.resleepMs / 2, t.resleepMs)
        }
        return (t.stillToDrowsyMs, t.stillToDrowsyMs + t.drowsyToLightMs)
    }

    static func becomeDrowsy(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect], spontaneous: Bool) {
        s.sleep = .drowsy
        s.spontaneousDrowsy = spontaneous
        s.needsComfort = false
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

        // 寝起きで静かに置かれたら、驚き・怒りが収まってから安心する（インタラクション 11）
        if s.needsComfort, s.sleep == .groggy, s.pending == nil, !emotionActive(s, now),
           let still = s.stillSince, now - still >= 600 {
            s.needsComfort = false
            setEmotion(&s, .relief, now, rand)
            fx.append(contentsOf: expressionEffects(.relief))
        }

        let canDoze = s.pending == nil && !emotionActive(s, now)
        let stillFor: Ms = s.stillSince.map { now - $0 } ?? -1
        let th = dozeThresholds(s, now, t)

        switch s.sleep {
        case .awake:
            if s.inGroup || s.searching {
                // みんなで作業している間は、みんなで決めた時刻にそろって眠くなる（GroupSignal.drowse）
                break
            }
            if canDoze && stillFor >= 0 && stillFor >= th.toDrowsy {
                becomeDrowsy(&s, now, rand, &fx, spontaneous: false)
            } else if canDoze && now - s.lastActivityAt >= t.spontaneousDrowsyMs {
                // 自発的な眠気：AL!VE 自身が休息を求める
                becomeDrowsy(&s, now, rand, &fx, spontaneous: true)
            }
        case .groggy:
            if !s.inGroup && canDoze && !s.needsComfort && stillFor >= 0 && stillFor >= th.toDrowsy {
                // 安心したあと、早めに眠くなる（インタラクション 11）
                becomeDrowsy(&s, now, rand, &fx, spontaneous: false)
            } else if canDoze && now - s.wokeAt >= AliveConfig.groggyMs {
                // 目がぱっちり開いて通常になる（インタラクション 12）
                becomeAwake(&s)
                s.needsComfort = false
                cue(&s, .blink)
            }
        case .drowsy:
            if s.inGroup {
                // 眠そうなまま、みんなで決めた時刻を待つ（GroupSignal.sleep）
                break
            }
            if s.cradleSleepAt != 0 && now >= s.cradleSleepAt && s.pending == nil {
                // ゆりかごのように揺られて・なでられて・目を触られて眠る（インタラクション 29・32・33）
                fallAsleep(&s, now, rand)
            } else if canDoze && stillFor >= 0 && stillFor >= th.toLight {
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

    /// 画面を触った（インタラクション 3・4・9・10・15・16・21・22・27・28・33・34・39・46）。
    /// 寝ているときは、どこを触っても起きない・反応しない（目・口は仕様書にないので、タップと同じ扱い）
    static func onTouch(_ s: inout AliveState, _ part: TouchPart, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        // 仲間を探している間は、何にも反応しない
        guard !s.suspended, !s.isAsleep, !s.searching else { return }
        s.lastActivityAt = now

        switch (part, s.sleep) {
        case (.eyes, .drowsy):
            // 目を閉じたまま、しばらく開かない。眠気が進む
            setEmotion(&s, .squeeze, now, rand, duration: 3000)
            soothe(&s, now)
        case (.eyes, _):
            // 目と口をぎゅっと閉じる。しばらくすると開く（寝起きも同じ）
            setEmotion(&s, .squeeze, now, rand)
            fx.append(contentsOf: expressionEffects(.squeeze))
        case (.mouth, _):
            // 口を閉じて、目を開く（眠そうなら眠気が覚めて同じ反応。寝起きも同じ）
            if s.sleep == .drowsy { becomeAwake(&s) }
            setEmotion(&s, .mouthShut, now, rand)
            fx.append(contentsOf: expressionEffects(.mouthShut))
        case (.body, .groggy):
            // 弾むが控えめで、笑顔にはならない（弾み方は画面側）
            fx.append(.haptic(.tap))
        case (.body, _):
            // 眠そうなら眠気が覚めて、通常と同じく弾んで喜ぶ
            if s.sleep == .drowsy {
                becomeAwake(&s)
                s.emotion = .neutral
                s.emotionUntil = 0
            }
            if !emotionActive(s, now) {
                setEmotion(&s, .joy, now, rand, duration: 1200)
                fx.append(.haptic(.tap))
                fx.append(.sound(.joy))
            }
        }

        countRapidTaps(&s, now, rand, &fx)
    }

    /// 続けてタップされたら怒る。部位は問わない。眠そうなときの最初の1回で眠気が覚めるので、数えるのは起きてから
    static func countRapidTaps(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard s.sleep == .awake || s.sleep == .groggy else {
            s.recentTaps = []
            return
        }
        s.recentTaps = s.recentTaps.filter { now - $0 < AliveConfig.rapidTapWindowMs } + [now]
        let limit = s.sleep == .groggy ? AliveConfig.rapidTapsToAngerGroggy : AliveConfig.rapidTapsToAnger
        guard s.recentTaps.count >= limit else { return }
        // 直前の反応（喜び・ぎゅっと閉じた目など）の振動・音は出さず、怒りだけを出す
        fx = expressionEffects(.anger)
        s.recentTaps = []
        s.pending = nil
        setEmotion(&s, .anger, now, rand)
    }

    /// なでられた（インタラクション 8・20・32）。なで続けている間は、その表情を保つ
    static func onStroke(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard !s.suspended, !s.isAsleep, !s.searching else { return }
        // 驚き・怒り・混乱・目を回している最中は、なでても表情を変えない
        let calm: Set<Emotion> = [.neutral, .joy, .question, .relief, .content, .sleepy]
        let changing = s.pending == nil && (!emotionActive(s, now) || calm.contains(s.emotion))

        switch s.sleep {
        case .awake:
            // 目を細めて、嬉しそうな顔になる
            s.lastActivityAt = now
            guard changing else { return }
            if s.emotion != .content { fx.append(contentsOf: expressionEffects(.content)) }
            setEmotion(&s, .content, now, rand)
        case .groggy:
            // 目を細めて落ち着く
            s.lastActivityAt = now
            guard changing else { return }
            if s.emotion != .relief { fx.append(.haptic(.relief)) }
            setEmotion(&s, .relief, now, rand)
        case .drowsy:
            // 目を細めて気持ちよさそうにし、眠気が進む（眠気は覚めない）
            if changing { setEmotion(&s, .content, now, rand) }
            soothe(&s, now)
        case .light, .deep:
            break
        }
    }

    /// 眠そうなときに、なでられた・目を触られた：しばらくすると眠る
    static func soothe(_ s: inout AliveState, _ now: Ms) {
        // みんなで作業している間は、ひとりだけ先に眠らない
        guard s.sleep == .drowsy, s.cradleSleepAt == 0, !s.inGroup else { return }
        s.cradleSleepAt = now + AliveConfig.soothedToSleepMs
    }

    /// 名前を呼ばれた（インタラクション 2・14・26・38・45・51）。
    /// 浅い眠りなら、驚かず怒らずに、閉じた目がゆっくり開いて寝起きになる。
    /// 深い眠りでは1回目は起きず（いびきが止まり、寝たまま「?」でもぞもぞする）、続けてもう一度呼ばれたら同じように起きる。
    /// 名前で呼ぶのはやさしい起こし方なので、持ち上げて起こされた後の驚き・怒りの続きもここで収める。
    static func onCalledByName(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard !s.suspended, !s.searching else { return }
        if s.sleep == .deep && now - s.lastDeepCallAt > AliveConfig.deepSleepRecallWindowMs {
            // 起きない。いびきが一瞬止まり、また続く。
            // 声が届いたと分かるよう、寝たまま「?」を出してもぞもぞする（表情パーツの「?」：
            // 声をかけられてまだ起きない時）。寝ているので音・振動は出さない
            s.lastDeepCallAt = now
            pauseSnoring(&s, now)
            setEmotion(&s, .question, now, rand)
            cue(&s, .wiggle)
            return
        }
        s.lastDeepCallAt = -.infinity
        s.lastActivityAt = now
        // 置いたままなら、眠くなるまでをここから数え直す（すぐ眠り直さないように）
        if s.stillSince != nil { s.stillSince = now }
        s.pending = nil

        switch s.sleep {
        case .light, .deep:
            wakeToGroggy(&s, now)
            s.emotion = .neutral
            s.emotionUntil = 0
            cue(&s, .slowWake)
        case .groggy:
            // 小さな声で、ぼんやり返事をする
            s.emotion = .neutral
            s.emotionUntil = 0
            fx.append(.sound(.mumble))
        case .drowsy:
            // 眠気が覚めて返事をする
            becomeAwake(&s)
            s.emotion = .neutral
            s.emotionUntil = 0
            cue(&s, .blink)
            fx.append(.sound(.joy))
        case .awake:
            // きょろきょろと声の主を探し、返事の鳴き声と笑顔
            s.emotion = .neutral
            s.emotionUntil = 0
            cue(&s, .lookAround)
            s.pending = PendingReaction(
                emotion: .joy,
                at: now + AliveConfig.lookAroundMs,
                durationMs: emotionDurationMs(.joy),
                effects: expressionEffects(.joy)
            )
        }
    }

    /// みんなで作業しているときの合図（仕様書にない。みんなで作業する機能）
    static func onGroup(_ s: inout AliveState, _ signal: GroupSignal, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        switch signal {
        case .joined:
            s.inGroup = true
            // ひとりで眠りかけていた分は取り消し、みんなと一緒に眠る
            s.cradleSleepAt = 0
            s.spontaneousDrowsy = false
        case .left:
            s.inGroup = false
        case .searching(true):
            guard !s.searching else { return }
            s.searching = true
            s.pending = nil
            s.cradleSleepAt = 0
            s.spontaneousDrowsy = false
            s.needsComfort = false
            s.recentTaps = []
            s.lastDeepCallAt = -.infinity
            // 寝ていれば、驚かず怒らずに目がゆっくり開いて起きる。眠そうなら眠気が覚める
            switch s.sleep {
            case .light, .deep:
                s.sleep = .awake
                s.sleepStartedAt = nil
                s.deepAt = 0
                s.wokeAt = now
                s.emotion = .neutral
                s.emotionUntil = 0
                cue(&s, .slowWake)
            case .drowsy:
                becomeAwake(&s)
                s.emotion = .neutral
                s.emotionUntil = 0
                cue(&s, .blink)
            case .groggy:
                // 仲間に起こされて飛び起きた直後なら、驚いた顔はそのまま
                becomeAwake(&s)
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
            guard !s.suspended, s.sleep == .awake || s.sleep == .groggy else { return }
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
                wakeToGroggy(&s, now)
            case .drowsy:
                becomeAwake(&s)
            case .awake, .groggy:
                return
            }
            s.pending = nil
            s.lastDeepCallAt = -.infinity
            s.lastActivityAt = now
            // 置いたままなら、また眠るまでをここから数え直す
            if s.stillSince != nil { s.stillSince = now }
            setEmotion(&s, .surprise, now, rand)
            fx.append(contentsOf: expressionEffects(.surprise))
            cue(&s, .lookAround)
        }
    }

    /// 寝ているところを持ち上げられた（インタラクション 37・44）。
    /// 驚いて飛び起き、続けて戸惑う（深い眠りだった・何度も起こされていれば怒る）。そのあと寝起き
    static func disturbFromSleep(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect], then: Emotion? = nil) {
        let wasDeep = s.sleep == .deep
        let again = now - s.lastRudeWakeAt < AliveConfig.rudeWakeAngerWindowMs
        wakeToGroggy(&s, now)
        s.lastRudeWakeAt = now

        // 最重要演出：顔・「!」・振動・音を同じ瞬間に
        setEmotion(&s, .surprise, now, rand)
        fx.append(contentsOf: expressionEffects(.surprise))

        let follow: Emotion = then ?? (wasDeep || again ? .anger : .confusion)
        s.pending = PendingReaction(
            emotion: follow,
            at: now + jitter(emotionDurationMs(.surprise), rand),
            durationMs: jitter(emotionDurationMs(follow), rand),
            effects: expressionEffects(follow)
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
        case .groggy:
            onMotionGroggy(&s, motion, now, rand, &fx)
        case .drowsy:
            onMotionDrowsy(&s, motion, now, rand, &fx)
        case .awake:
            onMotionAwake(&s, motion, now, rand, &fx)
        }
    }

    /// 寝ている（インタラクション 37・40・41・44・47・48）
    static func onMotionAsleep(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        let deep = s.sleep == .deep
        switch motion {
        case .lift:
            disturbFromSleep(&s, now, rand, &fx)
        case .spin:
            // 回され続けて目が回った（仕様書にない。持ち上げと同じく起きる）
            disturbFromSleep(&s, now, rand, &fx, then: .dizzy)
        case .lightShake:
            // 深い眠りでは反応しない。浅い眠りでは閉じ目のまま「?」、ときどき片目がうっすら開いて閉じる
            guard !deep else { return }
            setEmotion(&s, .question, now, rand)
            if rand() < AliveConfig.peekEyeChance { cue(&s, .peekEye) }
        case .strongShake:
            // 起きない。浅い眠りでは「?」でもぞもぞ動く。深い眠りでは、いびきが一瞬止まってまた続く（インタラクション 48）
            if deep {
                pauseSnoring(&s, now)
                return
            }
            setEmotion(&s, .question, now, rand)
            cue(&s, .wiggle)
        case .tilt, .still, .placed:
            break
        }
    }

    /// いびきを少しの間止め、そこから周期をやり直す
    static func pauseSnoring(_ s: inout AliveState, _ now: Ms) {
        s.snoreQuietUntil = now + AliveConfig.snoreQuietMs
        s.sleepRhythmEpoch = s.snoreQuietUntil
    }

    /// 寝起き（インタラクション 1・5・6・7）
    static func onMotionGroggy(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        switch motion {
        case .strongShake:
            // 紫の「!?」で混乱する。寝起きのまま
            s.pending = nil
            setEmotion(&s, .confusion, now, rand)
            fx.append(contentsOf: expressionEffects(.confusion))
        case .spin:
            s.pending = nil
            setEmotion(&s, .dizzy, now, rand)
            fx.append(contentsOf: expressionEffects(.dizzy))
        case .lift, .lightShake, .tilt, .still, .placed:
            // ぼんやりしたまま、体が揺れるだけ（体の動きは画面側の物理）
            break
        }
    }

    /// 眠そう（インタラクション 25・29・30・31）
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
            // ゆりかごのように感じて眠気が進み、早く眠る（みんなで作業している間は、ひとりだけ先に眠らない）
            if s.cradleSleepAt == 0 && !s.inGroup { s.cradleSleepAt = now + AliveConfig.cradleToSleepMs }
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
