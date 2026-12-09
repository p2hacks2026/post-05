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
        case .joy: return [.haptic(.joy), .sound(.joy)]
        case .surprise: return [.haptic(.surprise), .sound(.surprise)]
        case .anger: return [.haptic(.anger), .sound(.anger)]
        case .question: return [.haptic(.question), .sound(.question)]
        case .confusion: return [.haptic(.confusion), .sound(.confusion)]
        case .relief: return [.haptic(.relief), .sound(.relief)]
        case .sleepy: return [.sound(.yawn)]
        case .dizzy: return [.haptic(.dizzy), .sound(.dizzy)]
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

        case .touch:
            guard !s.suspended else { break }
            s.lastActivityAt = now
            if s.isAsleep || s.sleep == .drowsy {
                onMotion(&s, .lightShake, now, rand, &fx)
                // onMotion が静止をリセットするが、画面タップは置いたままなので静止を維持
                s.stillSince = prev.stillSince
            } else if !emotionActive(s, now) {
                setEmotion(&s, .joy, now, rand, duration: 1200)
                fx.append(.haptic(.tap))
                fx.append(.sound(.joy))
            }

        case .calledByName:
            onCalledByName(&s, now, rand, &fx)

        case .appBackground:
            s.suspended = true
            s.pending = nil

        case .appForeground:
            s.suspended = false
            s.lastTickAt = now
            s.lastActivityAt = now
            // バックグラウンド中の動きは分からないので、静止も揺れも仮定しない
            s.stillSince = nil
            if s.isAsleep { s.sleepStartedAt = now }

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
            // 「?」と気づいてから、よいしょと起き直る
            s.orientChangeAt = now + jitter(AliveConfig.orientReactionAwakeMs, rand)
            if !emotionActive(s, now) || s.emotion == .question {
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

    static func fallAsleep(_ s: inout AliveState, _ now: Ms) {
        s.sleep = .light
        s.sleepStartedAt = now
        s.emotion = .neutral
        s.emotionUntil = 0
        s.spontaneousDrowsy = false
    }

    static func leaveSleep(_ s: inout AliveState, to stage: SleepStage) {
        s.sleep = stage
        s.sleepStartedAt = nil
    }

    /// 静止してから眠りに入るまでのしきい値（起こされた直後は短い）
    static func dozeThresholds(_ s: AliveState, _ now: Ms, _ t: AliveTimings) -> (toDrowsy: Ms, toLight: Ms) {
        if now - s.lastDisturbAt < AliveConfig.reliefWindowMs {
            return (t.resleepMs / 2, t.resleepMs)
        }
        return (t.stillToDrowsyMs, t.stillToDrowsyMs + t.drowsyToLightMs)
    }

    static func onTick(_ s: inout AliveState, _ now: Ms, _ t: AliveTimings, _ rand: Rand, _ fx: inout [AliveEffect]) {
        let dt = Swift.max(0, now - s.lastTickAt)
        s.lastTickAt = now
        if s.suspended { return }

        s.grumpiness = Swift.max(0, s.grumpiness - (dt / 1000) * AliveConfig.grumpinessDecayPerSec)

        // 遅れて出す反応（驚き → 怒り など）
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

        // 起こされた後に静かに置かれたら、怒りが収まってから安心する
        if s.needsComfort, !s.isAsleep, s.pending == nil, !emotionActive(s, now),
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
            if canDoze && stillFor >= 0 && stillFor >= th.toDrowsy {
                s.sleep = .drowsy
                setEmotion(&s, .sleepy, now, rand)
                s.lastYawnAt = now
                fx.append(contentsOf: expressionEffects(.sleepy))
            } else if canDoze && now - s.lastActivityAt >= t.spontaneousDrowsyMs {
                // 自発的な眠気：AL!VE 自身が休息を求める
                s.sleep = .drowsy
                s.spontaneousDrowsy = true
                s.lastYawnAt = now
                setEmotion(&s, .sleepy, now, rand)
                fx.append(contentsOf: expressionEffects(.sleepy))
            }
        case .drowsy:
            if canDoze && stillFor >= 0 && stillFor >= th.toLight {
                fallAsleep(&s, now)
            } else if s.spontaneousDrowsy && canDoze && now - s.lastYawnAt >= jitter(90_000, rand) {
                s.lastYawnAt = now
                setEmotion(&s, .sleepy, now, rand)
                fx.append(contentsOf: expressionEffects(.sleepy))
            }
        case .light:
            if let started = s.sleepStartedAt, now - started >= t.lightToDeepMs {
                s.sleep = .deep
            }
        case .deep:
            break
        }
    }

    /// 名前を呼ばれた（インタラクション 14・26・38・45）。
    /// 寝ていれば、驚かず怒らずに起きる。起きていれば返事をして笑う。
    /// 名前で呼ぶのはやさしい起こし方なので、持ち上げて起こされた後の不機嫌もここで収める。
    /// 「寝起き」の状態（インタラクション 2）はまだ無いので、起きたら通常の状態にする。
    static func onCalledByName(_ s: inout AliveState, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        guard !s.suspended else { return }
        s.lastActivityAt = now
        // 置いたままなら、眠くなるまでをここから数え直す（すぐ眠り直さないように）
        if s.stillSince != nil { s.stillSince = now }
        s.pending = nil
        s.needsComfort = false
        s.spontaneousDrowsy = false

        if s.isAsleep {
            // 閉じた目がゆっくり開き、画面が明るくなる。驚かず、怒らない
            leaveSleep(&s, to: .awake)
            s.emotion = .neutral
            s.emotionUntil = 0
            return
        }
        // 眠気が覚めて返事をする／声の主を探して、返事の鳴き声と笑顔
        s.sleep = .awake
        setEmotion(&s, .joy, now, rand)
        fx.append(contentsOf: expressionEffects(.joy))
    }

    static func disturbFromSleep(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        let wasDeep = s.sleep == .deep
        leaveSleep(&s, to: .awake)

        // 最重要演出：顔・「!」・振動・音を同じ瞬間に
        setEmotion(&s, .surprise, now, rand)
        fx.append(contentsOf: expressionEffects(.surprise))

        let angry = wasDeep || s.grumpiness >= 30 || motion == .strongShake
        let follow: Emotion = angry ? .anger : .confusion
        s.pending = PendingReaction(
            emotion: follow,
            at: now + jitter(emotionDurationMs(.surprise), rand),
            durationMs: jitter(emotionDurationMs(follow), rand),
            effects: expressionEffects(follow)
        )
        s.grumpiness = Swift.min(100, s.grumpiness + (wasDeep ? 40 : 25))
        s.lastDisturbAt = now
        s.needsComfort = true
    }

    static func onMotion(_ s: inout AliveState, _ motion: MotionEvent, _ now: Ms, _ rand: Rand, _ fx: inout [AliveEffect]) {
        if s.suspended { return }

        if motion == .still || motion == .placed {
            if s.stillSince == nil { s.stillSince = now }
            return
        }

        s.stillSince = nil
        s.lastActivityAt = now

        if motion == .spin {
            // 回され続けて目が回った
            if s.isAsleep {
                disturbFromSleep(&s, .strongShake, now, rand, &fx)
                if let p = s.pending {
                    s.pending = PendingReaction(
                        emotion: .dizzy,
                        at: p.at,
                        durationMs: emotionDurationMs(.dizzy),
                        effects: expressionEffects(.dizzy)
                    )
                }
                return
            }
            s.sleep = .awake
            s.spontaneousDrowsy = false
            s.pending = nil
            setEmotion(&s, .dizzy, now, rand)
            fx.append(contentsOf: expressionEffects(.dizzy))
            s.grumpiness = Swift.min(100, s.grumpiness + 8)
            s.lastDisturbAt = now
            s.needsComfort = true
            return
        }

        if motion == .lift || motion == .strongShake {
            if s.isAsleep {
                disturbFromSleep(&s, motion, now, rand, &fx)
            } else if s.sleep == .drowsy {
                s.sleep = .awake
                s.spontaneousDrowsy = false
                setEmotion(&s, .surprise, now, rand)
                fx.append(contentsOf: expressionEffects(.surprise))
            } else if motion == .strongShake {
                s.grumpiness = Swift.min(100, s.grumpiness + 12)
                let e: Emotion = s.grumpiness > 60 ? .anger : .confusion
                setEmotion(&s, e, now, rand)
                fx.append(contentsOf: expressionEffects(e))
                s.lastDisturbAt = now
                s.needsComfort = true
            }
            return
        }

        // lightShake / tilt
        switch s.sleep {
        case .deep:
            // 深い眠りではほとんど気づかない。たまに寝ぼけて「?」
            if rand() < 0.35 { setEmotion(&s, .question, now, rand) }
        case .light:
            setEmotion(&s, .question, now, rand)
            if rand() < 0.5 {
                // むにゃっとするが、そのまま眠り続ける
                return
            }
            // 目が覚めかけて、しばらく静かなら再び眠る
            leaveSleep(&s, to: .drowsy)
            s.lastDisturbAt = now
        case .drowsy:
            setEmotion(&s, .question, now, rand)
            fx.append(.haptic(.question))
        case .awake:
            if !emotionActive(s, now) && rand() < (motion == .tilt ? 0.5 : 0.7) {
                setEmotion(&s, .question, now, rand)
                fx.append(contentsOf: expressionEffects(.question))
            }
        }
    }
}
