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

    func testLiftWhileAsleepSurprisesThenAnger() {
        let asleep = sleepAt(0)
        let now = asleep.lastTickAt + 100
        let r = AliveMachine.reduce(asleep, .motion(.lift), now: now, timings: T, rand: mid)
        // 寝起きを通らず、すぐ通常
        XCTAssertEqual(r.state.sleep, .awake)
        XCTAssertEqual(r.state.emotion, .surprise)
        // 最重要演出：同じ瞬間に 驚き・強い振動・鳴き声
        XCTAssertTrue(r.effects.contains(.haptic(.surprise)))
        XCTAssertTrue(r.effects.contains(.sound(.surprise)))
        XCTAssertEqual(FaceDeriver.derive(emotion: r.state.emotion, sleep: r.state.sleep).symbol, .bang)

        // 浅い眠りから、1回目でも怒る
        let after = play(r.state, [Step(event: .tick, now: r.state.pending!.at)])
        XCTAssertEqual(after.s.emotion, .anger)
        XCTAssertEqual(after.s.sleep, .awake)
        XCTAssertEqual(after.effects, [.haptic(.anger), .sound(.anger)])
    }

    func testLiftFromDeepSleepIsAnger() {
        let deep = deepAt(0)
        let woke = AliveMachine.reduce(deep, .motion(.lift), now: deep.lastTickAt + 10, timings: T, rand: mid).state
        XCTAssertEqual(woke.sleep, .awake)
        let angry = play(woke, [Step(event: .tick, now: woke.pending!.at)]).s
        XCTAssertEqual(angry.emotion, .anger)
        XCTAssertEqual(FaceDeriver.derive(emotion: angry.emotion, sleep: angry.sleep).symbol, .doubleBang)
    }

    func testSpinWhileAsleepSurprisesThenDizzy() {
        let s = sleepAt(0)
        let r = play(s, [Step(event: .motion(.spin), now: s.lastTickAt + 10)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .surprise)
        XCTAssertEqual(r.s.pending?.emotion, .dizzy)
    }

    func testShakingNeverWakesOrStirsFromSleep() {
        for s in [sleepAt(0), deepAt(0)] {
            let stage = s.sleep
            let t = s.lastTickAt + 10
            let r = play(s, [
                Step(event: .motion(.lightShake), now: t),
                Step(event: .motion(.strongShake), now: t + 2000),
                Step(event: .motion(.tilt), now: t + 4000),
            ], rand: low)
            XCTAssertEqual(r.s.sleep, stage)
            XCTAssertEqual(r.s.emotion, .neutral)
            XCTAssertEqual(r.s.cueSeq, s.cueSeq)
            XCTAssertEqual(r.s.snoreQuietUntil, s.snoreQuietUntil)
            XCTAssertTrue(r.effects.isEmpty)
        }
    }

    func testTouchWhileAsleepStirsWithoutWaking() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        // どこをタップしても起きない。もぞもぞと小さな振動（1秒に1回まで）
        var r = play(s, [Step(event: .touch(.body), now: t)])
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertEqual(r.s.cue, .wiggle)
        XCTAssertEqual(r.effects, [.haptic(.tap)])
        r = play(r.s, [
            Step(event: .touch(.eyes), now: t + 300),
            Step(event: .touch(.mouth), now: t + 600),
            Step(event: .touch(.body), now: t + 900),
        ])
        XCTAssertTrue(r.effects.isEmpty)
        r = play(r.s, [Step(event: .touch(.eyes), now: t + 1000)])
        XCTAssertEqual(r.effects, [.haptic(.tap)])
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertEqual(r.s.snoreQuietUntil, 0) // 浅い眠りにはいびきがない
        XCTAssertTrue(r.s.recentTaps.isEmpty) // 連続タップは数えない
    }

    func testStrokeWhileAsleepWakesAfterStrokingEnds() {
        for s in [sleepAt(0), deepAt(0)] {
            let stage = s.sleep
            let now = s.lastTickAt + 10
            // なでている間は、目を閉じたまま眠っていて、口元がゆるむ。なでるたびにごく弱く振動する（間隔を空ける）
            var r = play(s, [
                Step(event: .stroke, now: now),
                Step(event: .stroke, now: now + 100),
                Step(event: .stroke, now: now + 300),
                Step(event: .tick, now: now + 600),
                Step(event: .stroke, now: now + 600),
                Step(event: .tick, now: now + 1200),
            ])
            XCTAssertEqual(r.s.sleep, stage)
            XCTAssertEqual(r.s.emotion, .content)
            let face = FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep)
            XCTAssertEqual(face.eyes, .closed)
            XCTAssertEqual(face.mouth, .smile)
            XCTAssertTrue(face.asleep)
            XCTAssertEqual(r.effects, [.haptic(.pat), .haptic(.pat), .haptic(.pat)])
            if stage == .deep { XCTAssertEqual(r.s.snoreQuietUntil, now + 600 + AliveConfig.snoreQuietMs) }
            // なで終わってしばらくすると、目が開いてから喜ぶ
            r = play(r.s, [Step(event: .tick, now: now + 600 + AliveConfig.strokeEndMs)])
            XCTAssertEqual(r.s.sleep, .awake)
            XCTAssertEqual(r.s.cue, .slowWake)
            XCTAssertEqual(r.s.strokeEndAt, 0)
            r = play(r.s, [Step(event: .tick, now: now + 600 + AliveConfig.strokeEndMs + AliveConfig.slowWakeMs)])
            XCTAssertEqual(r.s.emotion, .joy)
            XCTAssertEqual(r.effects, [.haptic(.joy), .sound(.joy)])
        }
    }

    func testStrokeInterruptedByShakeDoesNotTurnToJoy() {
        let t0: Ms = 1_000_000
        var r = play(AliveState(now: t0), [Step(event: .stroke, now: t0), Step(event: .motion(.strongShake), now: t0 + 200)])
        r = play(r.s, [Step(event: .tick, now: t0 + AliveConfig.strokeEndMs + 10)])
        XCTAssertEqual(r.s.emotion, .confusion)
    }

    func testStrokeThenLiftIsTheLiftReaction() {
        let s = sleepAt(0)
        let now = s.lastTickAt + 10
        var r = play(s, [Step(event: .stroke, now: now), Step(event: .motion(.lift), now: now + 200)])
        XCTAssertEqual(r.s.emotion, .surprise)
        XCTAssertEqual(r.s.strokeEndAt, 0)
        r = play(r.s, [Step(event: .tick, now: now + 200 + AliveConfig.strokeEndMs)])
        XCTAssertNotEqual(r.s.cue, .slowWake)
    }

    func testTouchInDeepSleepPausesSnoring() {
        let d = deepAt(0)
        let t = d.lastTickAt + 10
        let r = play(d, [Step(event: .touch(.body), now: t)])
        XCTAssertEqual(r.s.sleep, .deep)
        XCTAssertEqual(r.s.cue, .wiggle)
        XCTAssertEqual(r.s.snoreQuietUntil, t + AliveConfig.snoreQuietMs)
        XCTAssertEqual(r.s.sleepRhythmEpoch, r.s.snoreQuietUntil) // 止まったあと、周期をやり直す
        XCTAssertEqual(r.effects, [.haptic(.tap)])
    }

    func testResleepsAfterBeingPutBack() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        var r = play(s, [Step(event: .motion(.lift), now: t)])
        r = play(r.s, [Step(event: .motion(.placed), now: t + 300)])
        var sleptAt: Ms = -1
        var emotions: Set<Emotion> = []
        for x in stride(from: t + 500, to: t + 30_000, by: 250) {
            r = play(r.s, [Step(event: .tick, now: x)])
            emotions.insert(r.s.emotion)
            if r.s.sleep == .light && sleptAt < 0 { sleptAt = x }
        }
        XCTAssertGreaterThan(sleptAt, 0)
        XCTAssertFalse(emotions.contains(.relief)) // 寝起きの「安心」はない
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

    func testCallingNameOnceWakesFromDeepSleepThenJoy() {
        let d = deepAt(1_000_000)
        XCTAssertEqual(d.sleep, .deep)
        let now = d.lastTickAt + 10
        var r = play(d, [Step(event: .calledByName, now: now)])
        // 1回で起きて、すぐ通常。驚かず、怒らない
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertEqual(r.s.cue, .slowWake)
        XCTAssertTrue(r.effects.isEmpty)
        XCTAssertEqual(r.s.stillSince, now)
        // 目が開ききったら喜ぶ
        XCTAssertEqual(r.s.pending?.at, now + AliveConfig.slowWakeMs)
        r = play(r.s, [Step(event: .tick, now: now + AliveConfig.slowWakeMs)])
        XCTAssertEqual(r.s.emotion, .joy)
        XCTAssertEqual(r.effects, [.haptic(.joy), .sound(.joy)])
        XCTAssertEqual(FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep).symbol, .bang)
    }

    func testCallingNameOnceWakesFromLightSleepThenJoy() {
        let s = sleepAt(0)
        XCTAssertEqual(s.sleep, .light)
        let now = s.lastTickAt + 10
        var r = play(s, [Step(event: .calledByName, now: now)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.cue, .slowWake)
        r = play(r.s, [Step(event: .tick, now: now + AliveConfig.slowWakeMs)])
        XCTAssertEqual(r.s.emotion, .joy)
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

    func testCallingNameCalmsRudeWake() {
        let t0: Ms = 1_000_000
        let rude = play(sleepAt(t0), [Step(event: .motion(.lift), now: t0 + 40_000)]).s
        XCTAssertEqual(rude.pending?.emotion, .anger)
        let r = play(rude, [Step(event: .calledByName, now: t0 + 40_300)])
        // 怒りの続きは取り消して、声の主を探して喜ぶ
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertEqual(r.s.pending?.emotion, .joy)
        XCTAssertEqual(r.s.cue, .lookAround)
    }

    func testCallingNameIsIgnoredInBackground() {
        let t0: Ms = 1_000_000
        let r = play(AliveState(now: t0), [Step(event: .appBackground, now: t0), Step(event: .calledByName, now: t0 + 100)])
        XCTAssertEqual(r.s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
    }

    // MARK: 眠そう

    private func drowsyAt(_ t0: Ms) -> AliveState {
        play(AliveState(now: t0), [Step(event: .motion(.placed), now: t0)] + ticks(from: t0, to: t0 + T.stillToDrowsyMs + 4000)).s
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
        // 弱く揺らす：眠気が覚めて「?」
        r = play(d, [Step(event: .motion(.lightShake), now: t)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .question)
        // 目を触る：眠気が覚めて、目をぎゅっと閉じる
        r = play(d, [Step(event: .touch(.eyes), now: t)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .squeeze)
        XCTAssertEqual(FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep).eyes, .squeeze)
        // なでる：眠気が覚めて、気持ちよさそう（なで終わったら喜ぶ）
        r = play(d, [Step(event: .stroke, now: t)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .content)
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

    func testTouchRestartsTheCountdownToDrowsy() {
        let t0: Ms = 1_000_000
        // 置いてしばらくしてから触ると、そこから5秒は眠くならない
        var r = play(AliveState(now: t0), [Step(event: .motion(.placed), now: t0), Step(event: .touch(.body), now: t0 + 4000)])
        r = play(r.s, ticks(from: t0 + 4500, to: t0 + 8500))
        XCTAssertEqual(r.s.sleep, .awake)
        r = play(r.s, ticks(from: t0 + 9000, to: t0 + 9500))
        XCTAssertEqual(r.s.sleep, .drowsy)
    }

    func testDrowsyMouthTouchedWakesUp() {
        let t0: Ms = 1_000_000
        let r = play(drowsyAt(t0), [Step(event: .touch(.mouth), now: t0 + T.stillToDrowsyMs + 4500)])
        XCTAssertEqual(r.s.sleep, .awake)
        XCTAssertEqual(r.s.emotion, .mouthShut)
    }

    func testStroking() {
        let t0: Ms = 1_000_000
        // 起きている：なでられている間は目を細めて気持ちよさそう。なでるたびにごく弱く振動する
        var r = play(AliveState(now: t0), [Step(event: .stroke, now: t0 + 10)])
        XCTAssertEqual(r.s.emotion, .content)
        XCTAssertEqual(r.effects, [.haptic(.pat)])
        r = play(r.s, stride(from: t0 + 500, through: t0 + 5000, by: 500).flatMap { [Step(event: .stroke, now: $0), Step(event: .tick, now: $0 + 1)] })
        XCTAssertEqual(r.s.emotion, .content)
        XCTAssertTrue(r.effects.allSatisfy { $0 == .haptic(.pat) })
        // なで終わったら喜ぶ
        r = play(r.s, [Step(event: .tick, now: t0 + 5000 + AliveConfig.strokeEndMs)])
        XCTAssertEqual(r.s.emotion, .joy)
        XCTAssertEqual(r.effects, [.haptic(.joy), .sound(.joy)])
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
