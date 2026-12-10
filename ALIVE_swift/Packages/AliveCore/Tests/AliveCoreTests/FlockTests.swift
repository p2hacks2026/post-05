import XCTest
@testable import AliveCore

private let T = AliveConfig.timings
private let mid: Rand = { 0.5 }

private func reduce(_ s: AliveState, _ e: AliveEvent, _ now: Ms) -> AliveReduceResult {
    AliveMachine.reduce(s, e, now: now, timings: T, rand: mid)
}

private func feed(_ s: AliveState, _ steps: [(AliveEvent, Ms)]) -> AliveState {
    steps.reduce(s) { reduce($0, $1.0, $1.1).state }
}

private func ticks(_ from: Ms, _ to: Ms, every: Ms = 500) -> [(AliveEvent, Ms)] {
    stride(from: from, through: to, by: every).map { (.tick, $0) }
}

private func member(_ id: String, _ stage: SleepStage, still: Ms?, epoch: Ms = 0) -> FlockMember {
    FlockMember(id: id, status: FlockStatus(stage: stage, stillSince: still, epoch: epoch))
}

final class GroupSignalTests: XCTestCase {

    /// みんなで作業している間は、置いておいてもひとりでは眠くならない
    func testInGroupDoesNotDozeAlone() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.motion(.placed), 0)])
        s = feed(s, ticks(0, T.stillToDrowsyMs + T.drowsyToLightMs + 5000))
        XCTAssertEqual(s.sleep, .awake)
        XCTAssertTrue(s.inGroup)
    }

    /// ひとりに戻ったら、いつもどおり眠くなる
    func testLeftGroupDozesAgain() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.motion(.placed), 0), (.group(.left), 1000)])
        s = feed(s, ticks(1000, T.stillToDrowsyMs + 2000))
        XCTAssertEqual(s.sleep, .drowsy)
    }

    /// 合図であくびをし、次の合図で眠る。寝息の周期と深い眠りの時刻は合図のとおり
    func testDrowseThenSleepAtSharedTimes() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.motion(.placed), 0)])
        let r = reduce(s, .group(.drowse), 15_000)
        s = r.state
        XCTAssertEqual(s.sleep, .drowsy)
        XCTAssertTrue(r.effects.contains(.sound(.yawn)))
        // 眠そうなまま待つ（ひとりでは眠らない）
        s = feed(s, ticks(15_000, 40_000))
        XCTAssertEqual(s.sleep, .drowsy)
        s = feed(s, [(.group(.sleep(epoch: 30_000, deepAt: 212_400)), 30_010)])
        XCTAssertEqual(s.sleep, .light)
        XCTAssertEqual(s.sleepRhythmEpoch, 30_000)
        XCTAssertEqual(s.deepAt, 212_400)
        s = feed(s, ticks(30_500, 213_000, every: 1000))
        XCTAssertEqual(s.sleep, .deep)
        XCTAssertEqual(s.sleepRhythmEpoch, 212_400)
    }

    /// 眠そうなときに揺らしても・なでても、ひとりだけ先に眠らない（ゆりかごは使わない）
    func testNoCradleInGroup() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.motion(.placed), 0), (.group(.drowse), 15_000)])
        s = feed(s, [(.motion(.lightShake), 16_000), (.stroke, 16_500)])
        s = feed(s, ticks(16_500, 40_000))
        XCTAssertEqual(s.sleep, .drowsy)
        XCTAssertEqual(s.cradleSleepAt, 0)
    }

    /// あくびの後に持ち上げられたら、その子だけ起きる
    func testLiftWhileDrowsyWakesOnlySelf() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.motion(.placed), 0), (.group(.drowse), 15_000)])
        s = feed(s, [(.motion(.lift), 20_000)])
        XCTAssertEqual(s.sleep, .awake)
    }

    /// 仲間が起こされたら、飛び起きてきょろきょろする（寝起き）
    func testAlarmWakesSleeper() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.motion(.placed), 0), (.group(.drowse), 15_000),
                                         (.group(.sleep(epoch: 30_000, deepAt: 212_400)), 30_000)])
        let seq = s.cueSeq
        let r = reduce(s, .group(.alarm), 60_000)
        s = r.state
        XCTAssertEqual(s.sleep, .groggy)
        XCTAssertEqual(s.emotion, .surprise)
        XCTAssertEqual(s.cue, .lookAround)
        XCTAssertEqual(s.cueSeq, seq + 1)
        XCTAssertTrue(r.effects.contains(.haptic(.surprise)))
        // 自分が無理に起こされたわけではないので、次に持ち上げられても怒りやすくはならない
        XCTAssertEqual(s.lastRudeWakeAt, -.infinity)
        XCTAssertEqual(s.stillSince, 60_000)
    }

    /// 眠そうなときに仲間が起こされても、飛び起きる
    func testAlarmWakesDrowsy() {
        var s = feed(AliveState(now: 0), [(.group(.joined), 0), (.group(.drowse), 15_000)])
        s = reduce(s, .group(.alarm), 20_000).state
        XCTAssertEqual(s.sleep, .awake)
        XCTAssertEqual(s.emotion, .surprise)
    }

    /// 起きているときに届いても何もしない
    func testAlarmIgnoredWhenAwake() {
        let s = AliveState(now: 0)
        let r = reduce(s, .group(.alarm), 1000)
        XCTAssertEqual(r.state, s)
        XCTAssertTrue(r.effects.isEmpty)
    }

    /// 新しい仲間とつながったら、起きていれば鎖を出して喜ぶ。寝ていれば何もしない
    func testMetJoyOnlyWhenAwake() {
        let r = reduce(AliveState(now: 0), .group(.met), 1000)
        XCTAssertEqual(r.state.emotion, .linked)
        var asleep = feed(AliveState(now: 0), [(.group(.joined), 0), (.group(.drowse), 1000),
                                              (.group(.sleep(epoch: 2000, deepAt: 200_000)), 2000)])
        let before = asleep
        asleep = reduce(asleep, .group(.met), 3000).state
        XCTAssertEqual(asleep, before)
    }

    /// あくびの合図を取りこぼしても、眠る合図で眠る
    func testSleepWithoutDrowse() {
        let s = feed(AliveState(now: 0), [(.group(.joined), 0), (.group(.sleep(epoch: 1000, deepAt: 200_000)), 1000)])
        XCTAssertEqual(s.sleep, .light)
    }
}

final class FlockPlanTests: XCTestCase {

    func testLeaderIsSmallestID() {
        XCTAssertEqual(Flock.leader(of: ["c3", "a1", "b2"]), "a1")
        XCTAssertNil(Flock.leader(of: []))
    }

    /// ひとりでは予定を作らない
    func testNeedsTwo() {
        XCTAssertNil(Flock.plan(members: [member("a", .awake, still: 0)], now: 0, timings: T))
    }

    /// 誰かが手に持っている間は眠らない
    func testWaitsUntilEveryoneIsPlaced() {
        let ms = [member("a", .awake, still: 0), member("b", .awake, still: nil)]
        XCTAssertNil(Flock.plan(members: ms, now: 1000, timings: T))
    }

    /// 最後に置かれた時刻から 15 秒であくび、さらに 15 秒で眠る
    func testPlanFromLastPlaced() throws {
        let ms = [member("b", .awake, still: 1000), member("a", .awake, still: 4000)]
        let p = try XCTUnwrap(Flock.plan(members: ms, now: 5000, timings: T))
        XCTAssertEqual(p.drowseAt, 4000 + T.stillToDrowsyMs)
        XCTAssertEqual(p.sleepAt, 4000 + T.stillToDrowsyMs + T.drowsyToLightMs)
        XCTAssertEqual(p.epoch, p.sleepAt)
        XCTAssertEqual(p.targets, ["a", "b"])
        // 深い眠りは、寝息の切れ目ちょうど
        let cycles = (p.deepAt - p.epoch) / AliveConfig.breathCycleMs
        XCTAssertEqual(cycles, cycles.rounded())
        XCTAssertGreaterThanOrEqual(p.deepAt - p.epoch, T.lightToDeepMs)
    }

    /// 同じ条件なら同じ ID（作り直しても送り直さない）。置き直したら ID が変わる
    func testPlanIDStable() throws {
        let ms = [member("a", .awake, still: 1000), member("b", .awake, still: 2000)]
        let p1 = try XCTUnwrap(Flock.plan(members: ms, now: 3000, timings: T))
        let p2 = try XCTUnwrap(Flock.plan(members: ms, now: 9000, timings: T))
        XCTAssertEqual(p1, p2)
        let moved = [member("a", .awake, still: 1000), member("b", .awake, still: 8000)]
        let p3 = try XCTUnwrap(Flock.plan(members: moved, now: 9000, timings: T))
        XCTAssertNotEqual(p1.id, p3.id)
    }

    /// ずっと置いてあった仲間とつながったときは、届くまでの余裕をあけてすぐあくびする
    func testDrowseNotInPast() throws {
        let ms = [member("a", .awake, still: 0), member("b", .awake, still: 0)]
        let p = try XCTUnwrap(Flock.plan(members: ms, now: 100_000, timings: T))
        XCTAssertEqual(p.drowseAt, 100_000 + Flock.leadMs)
    }

    /// 眠そうなまま待っている子も、もう一度あくびから一緒にやり直す
    func testDrowsyMembersAreTargets() throws {
        let ms = [member("a", .drowsy, still: 0), member("b", .awake, still: 5000)]
        let p = try XCTUnwrap(Flock.plan(members: ms, now: 6000, timings: T))
        XCTAssertEqual(p.targets, ["a", "b"])
    }

    /// 全員寝ていれば予定はない
    func testAllAsleepNoPlan() {
        let ms = [member("a", .light, still: 0), member("b", .deep, still: 0)]
        XCTAssertNil(Flock.plan(members: ms, now: 1000, timings: T))
    }

    /// 途中で加わった子は、寝ている仲間の寝息の周期の切れ目で眠る
    func testLatecomerAlignsToBreathing() throws {
        let breath = AliveConfig.breathCycleMs
        let ms = [member("a", .light, still: nil, epoch: 10_000), member("b", .awake, still: 50_000)]
        let p = try XCTUnwrap(Flock.plan(members: ms, now: 51_000, timings: T))
        XCTAssertEqual(p.targets, ["b"])
        XCTAssertGreaterThanOrEqual(p.epoch, p.sleepAt)
        XCTAssertLessThan(p.epoch - p.sleepAt, breath)
        let cycles = (p.epoch - 10_000) / breath
        XCTAssertEqual(cycles, cycles.rounded())
    }

    func testShiftedPlanAndStatus() {
        let p = FlockPlan(id: "x", drowseAt: 10, sleepAt: 20, epoch: 30, deepAt: 40, targets: ["a"])
        let q = p.shifted(by: -5)
        XCTAssertEqual([q.drowseAt, q.sleepAt, q.epoch, q.deepAt], [5, 15, 25, 35])
        let st = FlockStatus(stage: .awake, stillSince: 100, epoch: 0).shifted(by: 50)
        XCTAssertEqual(st.stillSince, 150)
        XCTAssertNil(FlockStatus(stage: .awake, stillSince: nil, epoch: 0).shifted(by: 50).stillSince)
    }

    /// メッセージは JSON にして送れる
    func testMessageRoundTrip() throws {
        let msgs: [FlockMessage] = [
            .hello(token: Data([1, 2, 3])),
            .hello(token: nil),
            .intro(nickname: "わた", name: "ここあ"),
            .away, .request, .cancelRequest, .accept, .reject,
            .members(["a", "b"]),
            .status(FlockStatus(stage: .light, stillSince: nil, epoch: 12)),
            .plan(FlockPlan(id: "p", drowseAt: 1, sleepAt: 2, epoch: 3, deepAt: 4, targets: ["a"])),
            .cancelPlan(id: "p"),
            .woke(name: "AL!VE"),
            .leaving(name: "AL!VE"),
            .ping(t0: 1.5),
            .pong(t0: 1.5, t1: 2.5),
        ]
        for m in msgs {
            let data = try JSONEncoder().encode(m)
            XCTAssertEqual(try JSONDecoder().decode(FlockMessage.self, from: data), m)
        }
    }
}

final class ClockSyncTests: XCTestCase {

    /// 往復が同じ時間なら、ずれを正しく求められる
    func testOffset() {
        var c = ClockSync()
        XCTAssertNil(c.offset)
        // 相手の時計が 1000ms 進んでいて、片道 20ms
        c.add(t0: 0, t1: 1020, t3: 40)
        XCTAssertEqual(c.offset, 1000)
        XCTAssertEqual(c.toLocal(5000), 4000)
    }

    /// 往復がいちばん短かった測定を使う
    func testPrefersShortestRoundTrip() {
        var c = ClockSync()
        c.add(t0: 0, t1: 1300, t3: 400) // 行きが遅れた：ずれを 1100 と見誤る
        c.add(t0: 1000, t1: 2010, t3: 1020) // 速い：正しく 1000
        XCTAssertEqual(c.offset, 1000)
    }

    func testKeepsRecentSamples() {
        var c = ClockSync()
        for i in 0..<20 { c.add(t0: Ms(i), t1: Ms(i), t3: Ms(i)) }
        XCTAssertEqual(c.samples.count, ClockSync.keep)
    }

    func testRejectsNegativeRoundTrip() {
        var c = ClockSync()
        c.add(t0: 100, t1: 0, t3: 50)
        XCTAssertNil(c.offset)
    }
}

/// 時計のずれた3台を、テストの中で動かす（通信はすぐ届くものとする）
final class FlockSimulationTests: XCTestCase {

    private struct Device {
        let id: String
        /// この端末の時計 - 本当の時刻
        let skew: Ms
        var state: AliveState
        var clock = ClockSync()
        func local(_ trueTime: Ms) -> Ms { trueTime + skew }
    }

    func testThreeDevicesFallAsleepTogether() throws {
        var devices = [
            Device(id: "a", skew: 0, state: AliveState(now: 0)),
            Device(id: "b", skew: 1234, state: AliveState(now: 1234)),
            Device(id: "c", skew: -870, state: AliveState(now: -870)),
        ]
        // 時計のずれを測る（片道 15ms・帰り 25ms の非対称な通信。誤差は 5ms 以内に収まるはず）
        for i in devices.indices where devices[i].id != "a" {
            let t0 = devices[i].local(100)
            let t1 = devices[0].local(115)
            let t3 = devices[i].local(140)
            devices[i].clock.add(t0: t0, t1: t1, t3: t3) // 相手（リーダー a）の時計 - 自分
        }
        // 全員つながり、b は 1000、c は 3000、a は 2000 に置かれる（本当の時刻）
        let placedAt: [String: Ms] = ["a": 2000, "b": 1000, "c": 3000]
        for i in devices.indices {
            let d = devices[i]
            var s = AliveMachine.reduce(d.state, .group(.joined), now: d.local(0), timings: T, rand: mid).state
            s = AliveMachine.reduce(s, .motion(.placed), now: d.local(placedAt[d.id]!), timings: T, rand: mid).state
            devices[i].state = s
        }
        // リーダー a が、みんなの様子を自分の時計に直して予定を作る
        let now = devices[0].local(3500)
        let members = devices.map { d -> FlockMember in
            // 相手の時計 → リーダーの時計（リーダーから見た相手のずれ = -(相手から見たリーダーのずれ)）
            let delta = d.id == "a" ? 0 : (d.clock.offset ?? 0)
            return FlockMember(id: d.id, status: FlockStatus(d.state).shifted(by: delta))
        }
        let plan = try XCTUnwrap(Flock.plan(members: members, now: now, timings: T))
        // 各端末は自分の時計に直して、その時刻に動く
        var asleepAt: [Ms] = []
        var epochs: [Ms] = []
        for i in devices.indices {
            let d = devices[i]
            let p = d.id == "a" ? plan : plan.shifted(by: -(d.clock.offset ?? 0))
            var s = AliveMachine.reduce(d.state, .group(.drowse), now: p.drowseAt, timings: T, rand: mid).state
            XCTAssertEqual(s.sleep, .drowsy)
            s = AliveMachine.reduce(s, .group(.sleep(epoch: p.epoch, deepAt: p.deepAt)), now: p.sleepAt, timings: T, rand: mid).state
            XCTAssertEqual(s.sleep, .light)
            asleepAt.append(p.sleepAt - d.skew) // 本当の時刻に直す
            epochs.append(s.sleepRhythmEpoch - d.skew)
            devices[i].state = s
        }
        // 最後に置かれた 3000 から 15 秒であくび、さらに 15 秒で眠る。3台とも 5ms 以内にそろう
        XCTAssertEqual(asleepAt[0], 3000 + T.stillToDrowsyMs + T.drowsyToLightMs, accuracy: 5)
        XCTAssertLessThanOrEqual(asleepAt.max()! - asleepAt.min()!, 5)
        XCTAssertLessThanOrEqual(epochs.max()! - epochs.min()!, 5)
    }
}

/// 仲間を探している間（「近くの AL!VE を探す」が ON で、まだ仲間がいない）
final class SearchingTests: XCTestCase {

    /// 寝ていれば、驚かず怒らずにゆっくり起きる
    func testSearchingWakesGently() {
        var s = feed(AliveState(now: 0), [(.motion(.placed), 0)] + ticks(0, T.stillToDrowsyMs + T.drowsyToLightMs + 2000))
        XCTAssertEqual(s.sleep, .light)
        let r = reduce(s, .group(.searching(true)), 40_000)
        s = r.state
        XCTAssertEqual(s.sleep, .awake)
        XCTAssertTrue(s.searching)
        XCTAssertEqual(s.cue, .slowWake)
        XCTAssertEqual(s.emotion, .neutral)
        XCTAssertTrue(r.effects.isEmpty)
    }

    /// 探している間は眠くならない
    func testSearchingNeverDozes() {
        var s = feed(AliveState(now: 0), [(.group(.searching(true)), 0), (.motion(.placed), 0)])
        s = feed(s, ticks(0, T.spontaneousDrowsyMs + 5000, every: 5000))
        XCTAssertEqual(s.sleep, .awake)
    }

    /// 探している間は、触る・なでる・揺らす・持ち上げる・名前のどれにも反応しない
    func testSearchingIgnoresInput() {
        let s = feed(AliveState(now: 0), [(.group(.searching(true)), 0)])
        for e in [AliveEvent.touch(.body), .touch(.eyes), .touch(.mouth), .stroke, .motion(.lift),
                  .motion(.lightShake), .motion(.strongShake), .motion(.spin), .calledByName] {
            let r = reduce(s, e, 1000)
            XCTAssertEqual(r.state.emotion, .neutral, "\(e)")
            XCTAssertEqual(r.state.cueSeq, s.cueSeq, "\(e)")
            XCTAssertTrue(r.effects.isEmpty, "\(e)")
        }
    }

    /// やめたら、置いたままなら そこから数え直して、いつもどおり眠くなる
    func testStopSearchingDozesAgain() {
        var s = feed(AliveState(now: 0), [(.group(.searching(true)), 0), (.motion(.placed), 0)])
        s = feed(s, ticks(0, 60_000))
        s = feed(s, [(.group(.searching(false)), 60_000)])
        XCTAssertFalse(s.searching)
        XCTAssertEqual(s.stillSince, 60_000)
        s = feed(s, ticks(60_000, 60_000 + T.stillToDrowsyMs + 1000))
        XCTAssertEqual(s.sleep, .drowsy)
    }

    /// つながったら、探すのをやめて鎖を出して喜ぶ（ほかの感情の最中でも）
    func testLinkedOverridesEmotion() {
        var s = feed(AliveState(now: 0), [(.motion(.strongShake), 0)])
        XCTAssertEqual(s.emotion, .confusion)
        let r = reduce(s, .group(.met), 500)
        s = r.state
        XCTAssertEqual(s.emotion, .linked)
        XCTAssertTrue(r.effects.contains(.haptic(.joy)))
        let face = FaceDeriver.derive(emotion: s.emotion, sleep: s.sleep)
        XCTAssertEqual(face.eyes, .happy)
        XCTAssertNil(face.symbol)
    }
}
