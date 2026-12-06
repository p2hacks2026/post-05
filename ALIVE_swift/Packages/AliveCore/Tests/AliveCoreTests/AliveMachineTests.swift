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
        let r = play(s, [Step(event: .tick, now: s.sleepStartedAt! + T.lightToDeepMs + 1)])
        XCTAssertEqual(r.s.sleep, .deep)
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
        XCTAssertEqual(r.state.sleep, .awake)
        XCTAssertEqual(r.state.emotion, .surprise)
        // 最重要演出：同じ瞬間に 驚き・強い振動・鳴き声
        XCTAssertTrue(r.effects.contains(.haptic(.surprise)))
        XCTAssertTrue(r.effects.contains(.sound(.surprise)))
        XCTAssertTrue(r.effects.contains(.wokenUp(at: now)))
        XCTAssertTrue(r.effects.contains(.sleepEnd(at: now)))
        XCTAssertNotNil(r.state.pending)
        XCTAssertEqual(FaceDeriver.derive(emotion: r.state.emotion, sleep: r.state.sleep, satiety: 50).symbol, .bang)

        let after = play(r.state, [Step(event: .tick, now: r.state.pending!.at)])
        XCTAssertTrue([.anger, .confusion].contains(after.s.emotion))
        XCTAssertTrue(after.effects.contains { if case .haptic = $0 { return true }; return false })
    }

    func testLiftFromDeepSleepIsAnger() {
        let s = sleepAt(0)
        let deep = play(s, [Step(event: .tick, now: s.sleepStartedAt! + T.lightToDeepMs + 1)]).s
        let woke = AliveMachine.reduce(deep, .motion(.lift), now: deep.lastTickAt + 10, timings: T, rand: mid).state
        let angry = play(woke, [Step(event: .tick, now: woke.pending!.at)]).s
        XCTAssertEqual(angry.emotion, .anger)
        XCTAssertEqual(FaceDeriver.derive(emotion: angry.emotion, sleep: angry.sleep, satiety: 50).symbol, .doubleBang)
    }

    func testLightShakeDuringLightSleepIsQuestionAndMayKeepSleeping() {
        let s = sleepAt(0)
        let r = AliveMachine.reduce(s, .motion(.lightShake), now: s.lastTickAt + 10, timings: T, rand: low)
        XCTAssertEqual(r.state.emotion, .question)
        XCTAssertEqual(r.state.sleep, .light)
        // 睡眠中は振動・音を出さない
        XCTAssertTrue(r.effects.filter(isHapticOrSound).isEmpty)
    }

    func testAlmostWokenButResleepsWhenQuiet() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        var r = play(s, [Step(event: .motion(.lightShake), now: t)], rand: high)
        XCTAssertEqual(r.s.sleep, .drowsy)
        r = play(r.s, [Step(event: .motion(.placed), now: t + 1500)])
        r = play(r.s, ticks(from: t + 2000, to: t + 2000 + T.resleepMs + 4000))
        XCTAssertEqual(r.s.sleep, .light)
    }

    func testReliefAfterBeingPutBackThenResleepsFaster() {
        let s = sleepAt(0)
        let t = s.lastTickAt + 10
        var r = play(s, [Step(event: .motion(.strongShake), now: t)])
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

    func testScaleTimings() {
        let t = AliveMachine.scaleTimings(T, drowsyIntervalMin: 10, timeScale: 60)
        XCTAssertEqual(t.spontaneousDrowsyMs, 10_000, accuracy: 0.001)
    }

    // MARK: 集中セッション

    func testSessionStartPutsToSleepQuickly() {
        var r = play(AliveState(now: 0), [Step(event: .sessionStart(.study), now: 0)])
        XCTAssertEqual(r.s.focus, .study)
        r = play(r.s, ticks(from: 500, to: 9_500))
        XCTAssertEqual(r.s.sleep, .light)
    }

    func testLiftDuringFocusAngersButIntentionalEndDoesNot() {
        var r = play(AliveState(now: 0), [Step(event: .sessionStart(.study), now: 0)])
        r = play(r.s, ticks(from: 500, to: 9_500))
        r = play(r.s, [Step(event: .motion(.lift), now: 10_000)], rand: high)
        XCTAssertEqual(r.s.emotion, .surprise)
        XCTAssertEqual(r.s.pending?.emotion, .anger)

        let end = play(r.s, [Step(event: .sessionEnd(completed: false), now: 10_100)])
        XCTAssertNil(end.s.pending)
        XCTAssertNotEqual(end.s.emotion, .anger)
        XCTAssertFalse(end.effects.contains(.haptic(.anger)))
        let later = play(end.s, [Step(event: .tick, now: 12_000)])
        XCTAssertNotEqual(later.s.emotion, .anger)
    }

    func testCompletedSessionMakesJoy() {
        let r = play(AliveState(now: 0), [
            Step(event: .sessionStart(.study), now: 0),
            Step(event: .sessionEnd(completed: true), now: 1000),
        ])
        XCTAssertEqual(r.s.emotion, .joy)
        XCTAssertTrue(r.effects.contains(.sound(.joy)))
    }

    // MARK: 声で起こす

    func testVoiceCallWakesGentlyWithoutAnger() {
        let s = sleepAt(0)
        let now = s.lastTickAt + 10
        let r = AliveMachine.reduce(s, .voiceCall, now: now, timings: T, rand: mid)
        XCTAssertEqual(r.state.sleep, .awake)
        XCTAssertEqual(r.state.emotion, .joy)
        XCTAssertNil(r.state.pending)
        XCTAssertFalse(r.state.needsComfort)
        XCTAssertTrue(r.effects.contains(.sleepEnd(at: now)))
        // 優しく起こした場合は「起こした回数」に数えない
        XCTAssertFalse(r.effects.contains(.wokenUp(at: now)))
        XCTAssertFalse(r.effects.contains(.haptic(.anger)))
    }

    func testVoiceCallIsIgnoredInBackground() {
        let s = sleepAt(0)
        let bg = play(s, [Step(event: .appBackground, now: s.lastTickAt + 10)]).s
        let r = AliveMachine.reduce(bg, .voiceCall, now: s.lastTickAt + 20, timings: T, rand: mid)
        XCTAssertEqual(r.state.sleep, .light)
    }

    // MARK: 餌やり

    func testFeedingEatsThenJoy() {
        var r = play(AliveState(now: 0), [Step(event: .fed, now: 100)])
        XCTAssertEqual(r.s.emotion, .eating)
        XCTAssertTrue(r.effects.contains(.sound(.chomp)))
        r = play(r.s, [Step(event: .tick, now: r.s.pending!.at)])
        XCTAssertEqual(r.s.emotion, .joy)
        XCTAssertTrue(r.effects.contains(.haptic(.joy)))
        XCTAssertTrue(r.effects.contains(.sound(.joy)))
        let face = FaceDeriver.derive(emotion: r.s.emotion, sleep: r.s.sleep, satiety: 80)
        XCTAssertEqual(face.eyes, .happy)
        XCTAssertEqual(face.symbol, .bang)
    }

    // MARK: バックグラウンド

    func testBackgroundIgnoresEventsAndForegroundAssumesNothing() {
        let s = sleepAt(0)
        var r = play(s, [Step(event: .appBackground, now: s.lastTickAt + 10)])
        XCTAssertTrue(r.effects.contains(.sleepEnd(at: s.lastTickAt + 10)))
        r = play(r.s, [Step(event: .motion(.lift), now: s.lastTickAt + 20)])
        XCTAssertEqual(r.s.sleep, .light) // 無視される
        r = play(r.s, [Step(event: .appForeground, now: s.lastTickAt + 60_000)])
        XCTAssertEqual(r.s.sleep, .light)
        XCTAssertNil(r.s.stillSince)
        XCTAssertFalse(r.effects.contains { if case .wokenUp = $0 { return true }; return false })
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
        let joy = FaceDeriver.derive(emotion: .joy, sleep: .awake, satiety: 50)
        let surprise = FaceDeriver.derive(emotion: .surprise, sleep: .awake, satiety: 50)
        XCTAssertEqual(joy.symbol, .bang)
        XCTAssertEqual(surprise.symbol, .bang)
        XCTAssertNotEqual(joy.tone, surprise.tone)
        XCTAssertNotEqual(joy.eyes, surprise.eyes)
    }

    func testHungryAndFullFaces() {
        XCTAssertEqual(FaceDeriver.derive(emotion: .neutral, sleep: .awake, satiety: 5).mood, .hungry)
        XCTAssertEqual(FaceDeriver.derive(emotion: .neutral, sleep: .awake, satiety: 95).mood, .full)
    }
}
