import XCTest
@testable import AliveCore

private let T = AliveConfig.timings
private let mid: Rand = { 0.5 } // 揺らぎなし・確率判定は 0.5
private let low: Rand = { 0.1 } // 確率判定が通る
private let high: Rand = { 0.9 } // 確率判定が通らない

private struct Step {
    let event: AliveEvent
    let now: Ms
}

private func play(_ state: AliveState, _ steps: [Step], rand: Rand = mid) -> (s: AliveState, effects: [AliveEffect]) {
    var s = state
    var effects: [AliveEffect] = []
    for step in steps {
        let r = AliveMachine.reduce(s, step.event, now: step.now, timings: T, rand: rand)
        s = r.state
        effects += r.effects
    }
    return (s, effects)
}

private func ticks(from: Ms, to: Ms, every: Ms = 500) -> [Step] {
    stride(from: from, through: to, by: every).map { Step(event: .tick, now: $0) }
}

/// t0 から静止させ、眠りに落ちるまで TICK を進める
private func sleepAt(_ t0: Ms) -> AliveState {
    play(AliveState(now: t0), [Step(event: .motion(.placed), now: t0)] + ticks(from: t0, to: t0 + T.stillToDrowsyMs + T.drowsyToLightMs + 2000)).s
}

private func isHapticOrSound(_ e: AliveEffect) -> Bool {
    switch e {
    case .haptic, .sound: return true
    default: return false
    }
}

final class AliveMachineTests: XCTestCase {

    // MARK: 睡眠・覚醒

    func testPlacedAndStillBecomesDrowsyThenLightSleep() {
        let t0: Ms = 1_000_000
        var r = play(AliveState(now: t0), [
            Step(event: .motion(.placed), now: t0),
            Step(event: .tick, now: t0 + T.stillToDrowsyMs + 10),
        ])
        XCTAssertEqual(r.s.sleep, .drowsy)
        r = play(r.s, [Step(event: .tick, now: t0 + T.stillToDrowsyMs + 5000)]) // あくびの表示が終わるのを待つ
        r = play(r.s, [Step(event: .tick, now: t0 + T.stillToDrowsyMs + T.drowsyToLightMs + 10)])
        XCTAssertEqual(r.s.sleep, .light)
    }

    func testLongStillnessBecomesDeepSleep() {
        let s = sleepAt(0)
        XCTAssertEqual(s.sleep, .light)
        XCTAssertEqual(deepAt(0).sleep, .deep)
    }

    func testKeepsAwakeWhileMoved() {
        let r = play(AliveState(now: 0), [
            Step(event: .motion(.placed), now: 0),
            Step(event: .motion(.lightShake), now: 5000),
            Step(event: .tick, now: T.stillToDrowsyMs + T.drowsyToLightMs + 100),
        ])
        XCTAssertEqual(r.s.sleep, .awake)
    }

    func testLiftWhileAsleepSurprisesThenAngerOrConfusion() {
        let asleep = sleepAt(0)
        let now = asleep.lastTickAt + 100
        let r = AliveMachine.reduce(asleep, .motion(.lift), now: now, timings: T, rand: mid)
        XCTAssertEqual(r.state.sleep, .groggy)
        XCTAssertEqual(r.state.emotion, .surprise)
        // 最重要演出：同じ瞬間に 驚き・強い振動・鳴き声
        XCTAssertTrue(r.effects.contains(.haptic(.surprise)))
        XCTAssertTrue(r.effects.contains(.sound(.surprise)))
        XCTAssertNotNil(r.state.pending)
        XCTAssertEqual(FaceDeriver.derive(emotion: r.state.emotion, sleep: r.state.sleep).symbol, .bang)

        let after = play(r.state, [Step(event: .tick, now: r.state.pending!.at)])
        XCTAssertEqual(after.s.emotion, .confusion) // 初めて起こされたので戸惑う
        XCTAssertEqual(after.s.sleep, .groggy)
        XCTAssertTrue(after.effects.contains { if case .haptic = $0 { return true }; return false })
    }

    func testLiftFromDeepSleepIsAnger() {
        let s = sleepAt(0)
        let deep = deepAt(0)
        let woke = AliveMachine.reduce(deep, .motion(.lift), now: deep.lastTickAt + 10, timings: T, rand: mid).state
        let angry = play(woke, [Step(event: .tick, now: woke.pending!.at)]).s
        XCTAssertEqual(angry.emotion, .anger)
        XCTAssertEqual(FaceDeriver.derive(emotion: angry.emotion, sleep: angry.sleep).symbol, .doubleBang)
    }

    func testLightShakeDuringLightSleepIsQuestionAndMayKeepSleeping() {
        let s = sleepAt(0)
        let r = AliveMachine.reduce(s, .motion(.lightShake), now: s.lastTickAt + 10, timings: T, rand: low)
        XCTAssertEqual(r.state.emotion, .question)
        XCTAssertEqual(r.state.sleep, .light)
        // 睡眠中は振動・音を出さない
        XCTAssertTrue(r.effects.filter(isHapticOrSound).isEmpty)
    }

    func testShakingNeverWakesFromSleep() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        // 浅い眠り：弱く揺らすと「?」、強く揺らすと「?」でもぞもぞ。どちらも起きない
        var r = play(s, [Step(event: .motion(.lightShake), now: t)], rand: high)
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertNil(r.s.cue)
        r = play(s, [Step(event: .motion(.strongShake), now: t)])
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertEqual(r.s.emotion, .question)
        XCTAssertEqual(r.s.cue, .wiggle)
        XCTAssertTrue(r.effects.isEmpty)
        // 片目がうっすら開きかけることがある
        r = play(s, [Step(event: .motion(.lightShake), now: t)], rand: low)
        XCTAssertEqual(r.s.cue, .peekEye)
    }

    func testDeepSleepIgnoresShakesAndTaps() {
        let deep = deepAt(0)
        XCTAssertEqual(deep.sleep, .deep)
        let t = deep.lastTickAt + 10
        let r = play(deep, [
            Step(event: .motion(.lightShake), now: t),
            Step(event: .motion(.strongShake), now: t + 2000),
            Step(event: .touch(.body), now: t + 4000),
        ], rand: low)
        XCTAssertEqual(r.s.sleep, .deep)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
    }

    func testTapWhileAsleepDoesNothing() {
        let s = sleepAt(0)
        let r = play(s, [Step(event: .touch(.body), now: s.lastTickAt + 10)])
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
    }

    func testReliefAfterBeingPutBackThenResleepsFaster() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        var r = play(s, [Step(event: .motion(.lift), now: t - 60_000)]) // 1回目
        r = play(r.s, [Step(event: .motion(.placed), now: t - 59_000)] + ticks(from: t - 58_000, to: t - 1000))
        XCTAssertEqual(r.s.sleep, .light)
        r = play(r.s, [Step(event: .motion(.lift), now: t)]) // 10分以内の2回目なので怒る
        r = play(r.s, [Step(event: .motion(.placed), now: t + 300)])
        var emotions: [Emotion] = []
        var sleptAt: Ms = -1
        for x in stride(from: t + 500, to: t + 20_000, by: 250) {
            r = play(r.s, [Step(event: .tick, now: x)])
            emotions.append(r.s.emotion)
            if r.s.sleep == .light && sleptAt < 0 { sleptAt = x }
        }
        let angerIdx = emotions.firstIndex(of: .anger)
        let reliefIdx = emotions.firstIndex(of: .relief)
        XCTAssertNotNil(angerIdx)
        XCTAssertNotNil(reliefIdx)
        XCTAssertGreaterThan(reliefIdx ?? -1, angerIdx ?? Int.max)
        XCTAssertGreaterThan(sleptAt, 0)
        XCTAssertLessThan(sleptAt - t, T.stillToDrowsyMs + T.drowsyToLightMs) // 再入眠は通常より早い
    }

    func testNoSoundOrHapticWhileSleepingTicks() {
        let s = sleepAt(0)
        let steps = (1...50).map { Step(event: .tick, now: s.lastTickAt + Ms($0) * 1000) }
        let r = play(s, steps)
        XCTAssertTrue(r.effects.filter(isHapticOrSound).isEmpty)
    }

    // MARK: 自発的な眠気

    func testSpontaneousDrowsiness() {
        let r = AliveMachine.reduce(AliveState(now: 0), .tick, now: T.spontaneousDrowsyMs + 1, timings: T, rand: mid)
        XCTAssertEqual(r.state.sleep, .drowsy)
        XCTAssertTrue(r.state.spontaneousDrowsy)
        XCTAssertTrue(r.effects.contains(.sound(.yawn)))
    }

    // MARK: バックグラウンド

    func testBackgroundIgnoresEventsAndForegroundAssumesNothing() {
        let s = sleepAt(0)
        var r = play(s, [Step(event: .appBackground, now: s.lastTickAt + 10)])
        r = play(r.s, [Step(event: .motion(.lift), now: s.lastTickAt + 20)])
        XCTAssertEqual(r.s.sleep, .light) // 無視される
        r = play(r.s, [Step(event: .appForeground, now: s.lastTickAt + 60_000)])
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertNil(r.s.stillSince)
        XCTAssertTrue(r.effects.isEmpty)
    }

    // MARK: 向き

    func testTurningSidewaysAsksThenRightsItself() {
        var r = play(AliveState(now: 0), [Step(event: .orient(.left), now: 0)])
        XCTAssertEqual(r.s.emotion, .question)
        XCTAssertEqual(r.s.orientation, .portrait)
        r = play(r.s, [Step(event: .tick, now: r.s.orientChangeAt)])
        XCTAssertEqual(r.s.orientation, .left)
        XCTAssertTrue(r.effects.contains(.haptic(.tap)))
    }

    // MARK: 顔

    func testSameBangDiffersByEmotion() {
        let joy = FaceDeriver.derive(emotion: .joy, sleep: .awake)
        let surprise = FaceDeriver.derive(emotion: .surprise, sleep: .awake)
        XCTAssertEqual(joy.symbol, .bang)
        XCTAssertEqual(surprise.symbol, .bang)
        XCTAssertNotEqual(joy.tone, surprise.tone)
        XCTAssertNotEqual(joy.eyes, surprise.eyes)
    }

    // MARK: 名前を呼ぶ

    func testCallingNameTwiceWakesGentlyFromDeepSleep() {
        let t0: Ms = 1_000_000
        var s = sleepAt(t0)
        s = play(s, ticks(from: t0 + 40_000, to: t0 + 40_000 + T.lightToDeepMs + 2000)).s
        XCTAssertEqual(s.sleep, .deep)
        // 1回目は起きない。いびきが止まり、寝たまま「?」でもぞもぞする（音・振動はなし）
        let first = t0 + 40_000 + T.lightToDeepMs + 3000
        let once = play(s, [Step(event: .calledByName, now: first)])
        XCTAssertEqual(once.s.sleep, .deep)
        XCTAssertTrue(once.effects.isEmpty)
        XCTAssertEqual(once.s.emotion, .question)
        XCTAssertEqual(once.s.cue, .wiggle)
        XCTAssertEqual(once.s.snoreQuietUntil, first + AliveConfig.snoreQuietMs)
        XCTAssertEqual(FaceDeriver.derive(emotion: once.s.emotion, sleep: once.s.sleep).symbol, .question)
        // 30秒より空けて呼んでも、1回目と数え直す
        let late = play(once.s, [Step(event: .calledByName, now: first + AliveConfig.deepSleepRecallWindowMs + 1)])
        XCTAssertEqual(late.s.sleep, .deep)
        // 続けてもう一度呼ぶと起きる
        let now = first + AliveConfig.deepSleepRecallWindowMs + 5000
        let r = play(late.s, [Step(event: .calledByName, now: now)])
        // 驚かず、怒らずに、閉じた目がゆっくり開いて寝起きになる
        XCTAssertEqual(r.s.sleep, .groggy)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertNil(r.s.pending)
        XCTAssertEqual(r.s.cue, .slowWake)
        XCTAssertTrue(r.effects.isEmpty)
        XCTAssertEqual(r.s.stillSince, now)
    }

    func testCallingNameWhenAwakeLooksAroundThenRepliesWithJoy() {
        let t0: Ms = 1_000_000
        var r = play(AliveState(now: t0), [Step(event: .calledByName, now: t0 + 100)])
        XCTAssertEqual(r.s.cue, .lookAround)
        XCTAssertTrue(r.effects.isEmpty)
        r = play(r.s, [Step(event: .tick, now: t0 + 100 + AliveConfig.lookAroundMs)])
        XCTAssertEqual(r.s.emotion, .joy)
        XCTAssertEqual(r.effects, [.haptic(.joy), .sound(.joy)])
    }

    func testCallingNameWakesFromDrowsy() {
        let t0: Ms = 1_000_000
        let drowsy = play(AliveState(now: t0), [Step(event: .motion(.placed), now: t0)] + ticks(from: t0, to: t0 + T.stillToDrowsyMs + 1000)).s
        XCTAssertEqual(drowsy.sleep, .drowsy)
        let r = play(drowsy, [Step(event: .calledByName, now: t0 + T.stillToDrowsyMs + 1500)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.effects, [.sound(.joy)])
    }

    func testCallingNameWhenGroggyMumblesAndCalmsRudeWake() {
        let t0: Ms = 1_000_000
        let rude = play(sleepAt(t0), [Step(event: .motion(.lift), now: t0 + 40_000)]).s
        XCTAssertNotNil(rude.pending)
        let r = play(rude, [Step(event: .calledByName, now: t0 + 40_300)])
        XCTAssertNil(r.s.pending)
        XCTAssertEqual(r.s.sleep, .groggy)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertEqual(r.effects, [.sound(.mumble)])
    }

    func testCallingNameIsIgnoredInBackground() {
        let t0: Ms = 1_000_000
        let r = play(AliveState(now: t0), [Step(event: .appBackground, now: t0), Step(event: .calledByName, now: t0 + 100)])
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
    }

    func testCallingNameOnceWakesFromLightSleep() {
        let s = sleepAt(0)
        XCTAssertEqual(s.sleep, .light)
        let r = play(s, [Step(event: .calledByName, now: s.lastTickAt + 10)])
        XCTAssertEqual(r.s.sleep, .groggy)
        XCTAssertEqual(r.s.cue, .slowWake)
    }

    // MARK: 寝起き

    private func groggyAt(_ t0: Ms) -> AliveState {
        play(sleepAt(t0), [Step(event: .calledByName, now: t0 + 40_000)]).s
    }

    func testGroggyBecomesNormalAfterAWhileWhenHeld() {
        let t0: Ms = 1_000_000
        var r = play(groggyAt(t0), [Step(event: .motion(.lightShake), now: t0 + 40_100)])
        r = play(r.s, ticks(from: t0 + 40_500, to: t0 + 40_000 + AliveConfig.groggyMs - 500))
        XCTAssertEqual(r.s.sleep, .groggy)
        r = play(r.s, ticks(from: t0 + 40_000 + AliveConfig.groggyMs, to: t0 + 40_000 + AliveConfig.groggyMs + 500))
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.cue, .blink)
    }

    func testGroggyPlacedFeelsReliefThenDozesEarly() {
        let t0: Ms = 1_000_000
        var r = play(groggyAt(t0), [Step(event: .motion(.placed), now: t0 + 40_000)])
        var sawRelief = false
        var drowsyAt: Ms = -1
        for x in stride(from: t0 + 40_250, to: t0 + 60_000, by: 250) {
            r = play(r.s, [Step(event: .tick, now: x)])
            if r.s.emotion == .relief { sawRelief = true }
            if r.s.sleep == .drowsy && drowsyAt < 0 { drowsyAt = x }
        }
        XCTAssertTrue(sawRelief)
        XCTAssertGreaterThan(drowsyAt, 0)
        XCTAssertLessThan(drowsyAt - (t0 + 40_000), T.stillToDrowsyMs) // 通常より早い
    }

    func testGroggyReactions() {
        let t0: Ms = 1_000_000
        let g = groggyAt(t0)
        let t = t0 + 40_100
        // 持ち上げる・弱く揺らす・傾ける：反応しない
        var r = play(g, [
            Step(event: .motion(.lift), now: t),
            Step(event: .motion(.lightShake), now: t + 100),
            Step(event: .motion(.tilt), now: t + 200),
        ])
        XCTAssertEqual(r.s.sleep, .groggy)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
        // タップ：控えめに弾むが、笑顔にならない
        r = play(g, [Step(event: .touch(.body), now: t)])
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertEqual(r.effects, [.haptic(.tap)])
        // 強く揺らす：混乱して、寝起きのまま
        r = play(g, [Step(event: .motion(.strongShake), now: t)])
        XCTAssertEqual(r.s.emotion, .confusion)
        XCTAssertEqual(r.s.sleep, .groggy)
    }

    func testWokenAgainWithinTenMinutesIsAngerAfterThatConfusion() {
        let t0: Ms = 1_000_000
        func wakeAndResleep(_ s: AliveState, at t: Ms) -> (woke: AliveState, resleep: AliveState) {
            let woke = play(s, [Step(event: .motion(.lift), now: t)]).s
            let followed = play(woke, [Step(event: .tick, now: woke.pending!.at)]).s
            let back = play(followed, [Step(event: .motion(.placed), now: t + 5000)] + ticks(from: t + 5000, to: t + 40_000)).s
            return (followed, back)
        }
        let first = wakeAndResleep(sleepAt(t0), at: t0 + 40_000)
        XCTAssertEqual(first.woke.emotion, .confusion)
        XCTAssertEqual(first.resleep.sleep, .light)
        let second = wakeAndResleep(first.resleep, at: t0 + 90_000)
        XCTAssertEqual(second.woke.emotion, .anger)
        let late = wakeAndResleep(second.resleep, at: t0 + 90_000 + AliveConfig.rudeWakeAngerWindowMs + 1)
        XCTAssertEqual(late.woke.emotion, .confusion)
    }

    // MARK: 眠そう

    private func drowsyAt(_ t0: Ms) -> AliveState {
        play(AliveState(now: t0), [Step(event: .motion(.placed), now: t0)] + ticks(from: t0, to: t0 + T.stillToDrowsyMs + 4000)).s
    }

    func testDrowsyRockedFallsAsleepEarly() {
        let t0: Ms = 1_000_000
        let d = drowsyAt(t0)
        XCTAssertEqual(d.sleep, .drowsy)
        let t = t0 + T.stillToDrowsyMs + 4500
        var r = play(d, [Step(event: .motion(.lightShake), now: t)])
        XCTAssertEqual(r.s.sleep, .drowsy)
        XCTAssertEqual(r.s.emotion, .neutral)
        r = play(r.s, [Step(event: .motion(.lightShake), now: t + 1500)] + ticks(from: t + 2000, to: t + AliveConfig.cradleToSleepMs + 500))
        XCTAssertEqual(r.s.sleep, .light)
    }

    func testDrowsyReactions() {
        let t0: Ms = 1_000_000
        let d = drowsyAt(t0)
        let t = t0 + T.stillToDrowsyMs + 4500
        // 持ち上げる：驚かずに目がぱっちり開いて通常
        var r = play(d, [Step(event: .motion(.lift), now: t)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertEqual(r.s.cue, .blink)
        XCTAssertTrue(r.effects.isEmpty)
        // タップ：眠気が覚めて喜ぶ
        r = play(d, [Step(event: .touch(.body), now: t)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .joy)
        // 強く揺らす：眠気が覚めて混乱
        r = play(d, [Step(event: .motion(.strongShake), now: t)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .confusion)
        // 傾ける：眠気は覚めない
        r = play(d, [Step(event: .motion(.tilt), now: t)])
        XCTAssertEqual(r.s.sleep, .drowsy)
        XCTAssertTrue(r.effects.isEmpty)
    }

    // MARK: 起きている

    func testAwakeReactions() {
        let t0: Ms = 1_000_000
        let a = AliveState(now: t0)
        // 弱く揺らす：必ず「?」と弱い振動
        var r = play(a, [Step(event: .motion(.lightShake), now: t0 + 10)], rand: high)
        XCTAssertEqual(r.s.emotion, .question)
        XCTAssertTrue(r.effects.contains(.haptic(.question)))
        // 強く揺らす：混乱
        r = play(a, [Step(event: .motion(.strongShake), now: t0 + 10)])
        XCTAssertEqual(r.s.emotion, .confusion)
        // 傾ける：顔がずれるだけ
        r = play(a, [Step(event: .motion(.tilt), now: t0 + 10)], rand: low)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
        // 持ち上げる：目をぱちくり
        r = play(a, [Step(event: .motion(.lift), now: t0 + 10)])
        XCTAssertEqual(r.s.cue, .blink)
        XCTAssertEqual(r.s.emotion, .neutral)
        // タップ：喜ぶ
        r = play(a, [Step(event: .touch(.body), now: t0 + 10)])
        XCTAssertEqual(r.s.emotion, .joy)
    }

    // MARK: 触り方

    func testRapidTapsMakeAngry() {
        let t0: Ms = 1_000_000
        // 通常：4回までは怒らず、5回目で怒る
        var r = play(AliveState(now: t0), (0..<4).map { Step(event: .touch(.body), now: t0 + Ms($0) * 300) })
        XCTAssertNotEqual(r.s.emotion, .anger)
        r = play(r.s, [Step(event: .touch(.body), now: t0 + 1200)])
        XCTAssertEqual(r.s.emotion, .anger)
        XCTAssertEqual(r.effects.suffix(2), [.haptic(.anger), .sound(.anger)])
        // 間が空けば数え直す
        r = play(AliveState(now: t0), (0..<5).map { Step(event: .touch(.body), now: t0 + Ms($0) * 700) })
        XCTAssertNotEqual(r.s.emotion, .anger)
    }

    func testRapidTapsWhenGroggyAngerSooner() {
        let t0: Ms = 1_000_000
        let g = groggyAt(t0)
        let r = play(g, (0..<3).map { Step(event: .touch(.body), now: t0 + 40_100 + Ms($0) * 300) })
        XCTAssertEqual(r.s.emotion, .anger)
        XCTAssertEqual(r.s.sleep, .groggy)
    }

    func testTouchingEyesAndMouth() {
        let t0: Ms = 1_000_000
        // 目：ぎゅっと閉じて、しばらくすると戻る
        var r = play(AliveState(now: t0), [Step(event: .touch(.eyes), now: t0 + 10)])
        XCTAssertEqual(r.s.emotion, .squeeze)
        XCTAssertEqual(FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep).eyes, .squeeze)
        r = play(r.s, [Step(event: .tick, now: t0 + 10 + emotionDurationMs(.squeeze) * 1.2)])
        XCTAssertEqual(r.s.emotion, .neutral)
        // 口：口を閉じて目を開く
        r = play(AliveState(now: t0), [Step(event: .touch(.mouth), now: t0 + 10)])
        XCTAssertEqual(r.s.emotion, .mouthShut)
        let face = FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep)
        XCTAssertEqual(face.mouth, .shut)
        XCTAssertEqual(face.eyes, .wide)
    }

    func testDrowsyEyesTouchedStayClosedAndFallsAsleep() {
        let t0: Ms = 1_000_000
        let d = drowsyAt(t0)
        let t = t0 + T.stillToDrowsyMs + 4500
        var r = play(d, [Step(event: .touch(.eyes), now: t)])
        XCTAssertEqual(r.s.sleep, .drowsy)
        XCTAssertEqual(FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep).eyes, .closed)
        // 持ち上げたまま（静止していない）でも、しばらくすると眠る
        r = play(r.s, [Step(event: .motion(.tilt), now: t + 100)] + ticks(from: t + 500, to: t + AliveConfig.soothedToSleepMs + 500))
        XCTAssertEqual(r.s.sleep, .light)
    }

    func testDrowsyMouthTouchedWakesUp() {
        let t0: Ms = 1_000_000
        let r = play(drowsyAt(t0), [Step(event: .touch(.mouth), now: t0 + T.stillToDrowsyMs + 4500)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .mouthShut)
    }

    func testStroking() {
        let t0: Ms = 1_000_000
        // 起きている：目を細めて嬉しそう。なで続けている間は保つ
        var r = play(AliveState(now: t0), [Step(event: .stroke, now: t0 + 10)])
        XCTAssertEqual(r.s.emotion, .content)
        XCTAssertEqual(r.effects, [.haptic(.relief)])
        r = play(r.s, stride(from: t0 + 500, through: t0 + 5000, by: 500).flatMap { [Step(event: .stroke, now: $0), Step(event: .tick, now: $0 + 1)] })
        XCTAssertEqual(r.s.emotion, .content)
        XCTAssertTrue(r.effects.isEmpty) // 振動は、なで始めの1回だけ
        // 寝起き：落ち着く
        r = play(groggyAt(t0), [Step(event: .stroke, now: t0 + 40_100)])
        XCTAssertEqual(r.s.emotion, .relief)
        XCTAssertEqual(r.s.sleep, .groggy)
        // 眠そう：眠気が進み、なで続けると眠る
        let d = drowsyAt(t0)
        let t = t0 + T.stillToDrowsyMs + 4500
        r = play(d, stride(from: t, through: t + AliveConfig.soothedToSleepMs + 500, by: 500).flatMap { [Step(event: .stroke, now: $0), Step(event: .tick, now: $0 + 1)] })
        XCTAssertEqual(r.s.sleep, .light)
    }

    func testTouchingWhileAsleepDoesNothing() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        let r = play(s, [
            Step(event: .touch(.eyes), now: t),
            Step(event: .touch(.mouth), now: t + 100),
            Step(event: .stroke, now: t + 200),
        ] + (0..<6).map { Step(event: .touch(.body), now: t + 300 + Ms($0) * 100) })
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
    }

    // MARK: 寝ている間

    private func deepAt(_ t0: Ms) -> AliveState {
        let s = sleepAt(t0)
        return play(s, ticks(from: s.sleepStartedAt! + T.lightToDeepMs, to: s.sleepStartedAt! + T.lightToDeepMs + AliveConfig.breathCycleMs + 1000, every: 1000)).s
    }

    func testDeepensAtTheEndOfABreath() {
        let s = sleepAt(0)
        XCTAssertEqual(s.sleepRhythmEpoch, s.sleepStartedAt)
        let start = s.sleepStartedAt!
        // 3分たったら、寝息の1回分が終わる切れ目を予定する（まだ浅い眠り）
        var r = play(s, [Step(event: .tick, now: start + T.lightToDeepMs + 100)])
        XCTAssertEqual(r.s.sleep, .light)
        let at = r.s.deepAt
        XCTAssertGreaterThan(at, start + T.lightToDeepMs + 100)
        XCTAssertEqual((at - start).truncatingRemainder(dividingBy: AliveConfig.breathCycleMs), 0) // 周期の切れ目
        XCTAssertLessThanOrEqual(at - (start + T.lightToDeepMs + 100), AliveConfig.breathCycleMs)
        // 切れ目を過ぎたら深い眠り。いびきの周期は切れ目から始まる
        r = play(r.s, [Step(event: .tick, now: at + 300)])
        XCTAssertEqual(r.s.sleep, .deep)
        XCTAssertEqual(r.s.sleepRhythmEpoch, at)
        XCTAssertEqual(r.s.deepAt, 0)
        XCTAssertEqual(FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep).mouth, .snore)
    }

    func testSnoringPausesOnStrongShakeAndFirstCall() {
        let d = deepAt(0)
        let t = d.lastTickAt + 10
        var r = play(d, [Step(event: .motion(.strongShake), now: t)])
        XCTAssertEqual(r.s.sleep, .deep)
        XCTAssertEqual(r.s.snoreQuietUntil, t + AliveConfig.snoreQuietMs)
        XCTAssertEqual(r.s.sleepRhythmEpoch, r.s.snoreQuietUntil) // 止まったあと、周期をやり直す
        XCTAssertTrue(r.effects.isEmpty)
        r = play(d, [Step(event: .calledByName, now: t)])
        XCTAssertEqual(r.s.sleep, .deep)
        XCTAssertEqual(r.s.snoreQuietUntil, t + AliveConfig.snoreQuietMs)
    }

    func testRollsOverPeriodicallyWithoutSoundOrHaptics() {
        let s = sleepAt(0)
        XCTAssertGreaterThan(s.nextRollAt, s.sleepStartedAt!)
        let seq = s.cueSeq
        let r = play(s, ticks(from: s.lastTickAt + 1000, to: s.lastTickAt + AliveConfig.rollOverMs * 3, every: 1000))
        XCTAssertEqual(r.s.cue, .rollOver)
        XCTAssertGreaterThanOrEqual(r.s.cueSeq - seq, 2)
        XCTAssertTrue(r.effects.isEmpty)
    }
}
