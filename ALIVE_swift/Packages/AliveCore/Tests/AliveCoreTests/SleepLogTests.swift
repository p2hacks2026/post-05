import XCTest
@testable import AliveCore

private let min: Ms = 60 * 1000
private let hour: Ms = 60 * min

private func state(_ sleep: SleepStage, suspended: Bool = false) -> AliveState {
    var s = AliveState(now: 0)
    s.sleep = sleep
    s.suspended = suspended
    return s
}

final class SleepLogTests: XCTestCase {
    func testRecordsActivityChanges() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.awake), now: t0)
        log.record(prev: state(.awake), event: .tick, next: state(.drowsy), now: t0 + 10 * min)
        log.record(prev: state(.drowsy), event: .tick, next: state(.light), now: t0 + 20 * min)
        log.record(prev: state(.light), event: .tick, next: state(.deep), now: t0 + 30 * min)

        // drowsy は起きている、light と deep は寝ている。同じ過ごし方は区切らない
        XCTAssertEqual(log.timeline(from: t0, to: t0 + hour), [
            ActivitySegment(.awake, t0, t0 + 20 * min),
            ActivitySegment(.asleep, t0 + 20 * min, t0 + hour),
        ])
    }

    /// みんなで作業していて、仲間も全員寝ている間は「みんなで寝ている」。誰かが起きたら「寝ている」に戻る
    func testTogetherWhileWholeGroupAsleep() {
        var log = SleepLog()
        let t0 = 100 * hour
        var me = state(.light)
        me.inGroup = true
        log.open(state: me, now: t0)
        // 仲間が遅れて眠った
        XCTAssertTrue(log.refresh(state: me, together: true, now: t0 + 5 * min))
        XCTAssertFalse(log.refresh(state: me, together: true, now: t0 + 6 * min))
        // 仲間が起こされた（自分はまだ寝ている）
        log.refresh(state: me, together: false, now: t0 + 30 * min)
        // 自分も飛び起きた
        var woke = me
        woke.sleep = .awake
        log.record(prev: me, event: .group(.alarm), next: woke, together: false, now: t0 + 31 * min)
        XCTAssertEqual(log.timeline(from: t0, to: t0 + hour), [
            ActivitySegment(.asleep, t0, t0 + 5 * min),
            ActivitySegment(.together, t0 + 5 * min, t0 + 30 * min),
            ActivitySegment(.asleep, t0 + 30 * min, t0 + 31 * min),
            ActivitySegment(.awake, t0 + 31 * min, t0 + hour),
        ])
    }

    /// 仲間がいなければ、together と言われても「寝ている」。起きていれば「起きている」
    func testTogetherNeedsGroupAndSleep() {
        XCTAssertEqual(SleepLog.activity(of: state(.light), together: true), .asleep)
        var awake = state(.awake)
        awake.inGroup = true
        XCTAssertEqual(SleepLog.activity(of: awake, together: true), .awake)
        XCTAssertTrue(SleepLog.isSleep(.together))
        XCTAssertFalse(SleepLog.isSleep(.closed))
    }

    func testBackgroundIsClosed() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.awake), now: t0)
        log.record(prev: state(.awake), event: .appBackground, next: state(.awake, suspended: true), now: t0 + 10 * min)
        log.record(prev: state(.awake, suspended: true), event: .appForeground, next: state(.awake), now: t0 + 40 * min)

        XCTAssertEqual(log.timeline(from: t0, to: t0 + hour), [
            ActivitySegment(.awake, t0, t0 + 10 * min),
            ActivitySegment(.closed, t0 + 10 * min, t0 + 40 * min),
            ActivitySegment(.awake, t0 + 40 * min, t0 + hour),
        ])
    }

    func testRelaunchFillsGapAsClosed() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.awake), now: t0)
        log.record(prev: state(.awake), event: .tick, next: state(.light), now: t0 + 10 * min)
        log.see(now: t0 + 30 * min) // ここで強制終了された
        log.open(state: state(.awake), now: t0 + 2 * hour)

        XCTAssertEqual(log.timeline(from: t0, to: t0 + 3 * hour), [
            ActivitySegment(.awake, t0, t0 + 10 * min),
            ActivitySegment(.asleep, t0 + 10 * min, t0 + 30 * min),
            ActivitySegment(.closed, t0 + 30 * min, t0 + 2 * hour),
            ActivitySegment(.awake, t0 + 2 * hour, t0 + 3 * hour),
        ])
    }

    func testTimeBeforeRecordingIsClosed() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.awake), now: t0)
        XCTAssertEqual(log.timeline(from: t0 - hour, to: t0 + hour), [
            ActivitySegment(.closed, t0 - hour, t0),
            ActivitySegment(.awake, t0, t0 + hour),
        ])
        // 記録が始まる前は全部閉じている扱い
        XCTAssertEqual(SleepLog().timeline(from: t0, to: t0 + hour), [ActivitySegment(.closed, t0, t0 + hour)])
    }

    func testLiftWakeIsMarked() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.light), now: t0)
        // 揺らして起きたときは付けない
        log.record(prev: state(.light), event: .motion(.strongShake), next: state(.awake), now: t0 + min)
        log.record(prev: state(.awake), event: .tick, next: state(.light), now: t0 + 10 * min)
        XCTAssertTrue(log.record(prev: state(.deep), event: .motion(.lift), next: state(.awake), now: t0 + 20 * min))
        // 起きているときに持ち上げても付けない
        log.record(prev: state(.awake), event: .motion(.lift), next: state(.awake), now: t0 + 30 * min)

        XCTAssertEqual(log.wakes(from: t0, to: t0 + hour), [WakeMark(.lifted, at: t0 + 20 * min)])
    }

    func testVoiceWakeIsMarked() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.deep), now: t0)
        XCTAssertTrue(log.record(prev: state(.deep), event: .calledByName, next: state(.awake), now: t0 + min))
        // 起きているときに名前を呼んでも付けない
        log.record(prev: state(.awake), event: .calledByName, next: state(.awake), now: t0 + 2 * min)

        XCTAssertEqual(log.wakes(from: t0, to: t0 + hour), [WakeMark(.voice, at: t0 + min)])
    }

    func testStrokeWakeIsMarkedLikeVoice() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.light), now: t0)
        // なでている間（なで終わりの時刻が決まっている）はまだ寝ている
        var stroked = state(.light)
        stroked.strokeEndAt = t0 + min
        log.record(prev: state(.light), event: .stroke, next: stroked, now: t0 + min - 700)
        // なで終わりの TICK で起きたら、名前と同じ緑のアイコン
        XCTAssertTrue(log.record(prev: stroked, event: .tick, next: state(.awake), now: t0 + min))
        // 寝ていて、なで終わり以外の TICK で起きた（ほかの理由）ときは付けない
        log.record(prev: state(.awake), event: .tick, next: state(.light), now: t0 + 10 * min)
        log.record(prev: state(.light), event: .tick, next: state(.awake), now: t0 + 20 * min)

        XCTAssertEqual(log.wakes(from: t0, to: t0 + hour), [WakeMark(.voice, at: t0 + min)])
    }

    /// 今日寝た時間：0時をまたいで寝ていたら、0時から後の分だけを数える（みんなで寝た時間も入る）
    func testSleptTotalCountsOnlyInsideRange() {
        var log = SleepLog()
        let midnight = 100 * hour
        var group = state(.light)
        group.inGroup = true
        log.open(state: state(.awake), now: midnight - 3 * hour)
        log.record(prev: state(.awake), event: .tick, next: state(.light), now: midnight - hour)   // 23時に寝る
        log.record(prev: state(.light), event: .tick, next: state(.awake), now: midnight + 2 * hour) // 2時に起きる
        log.record(prev: state(.awake), event: .tick, next: group, together: true, now: midnight + 3 * hour)
        log.record(prev: group, event: .tick, next: state(.awake), now: midnight + 4 * hour)

        XCTAssertEqual(log.sleptTotal(from: midnight, to: midnight + 5 * hour), 3 * hour)
        XCTAssertEqual(log.total(.together, from: midnight, to: midnight + 5 * hour), hour)
        // 前の日の分
        XCTAssertEqual(log.sleptTotal(from: midnight - 24 * hour, to: midnight), hour)
    }

    /// 23時59分でも、その日の0時からの記録は捨てずに残っている
    func testDayStaysWithinRetention() {
        var log = SleepLog()
        let midnight = 100 * hour
        log.open(state: state(.light), now: midnight)
        log.record(prev: state(.light), event: .tick, next: state(.awake), now: midnight + hour)
        // 過ごし方が変わると古い記録を捨てる
        log.record(prev: state(.awake), event: .tick, next: state(.light), now: midnight + 24 * hour - min)
        XCTAssertEqual(log.sleptTotal(from: midnight, to: midnight + 24 * hour - min), hour)
    }

    func testOldRecordsArePruned() {
        var log = SleepLog()
        let t0 = 100 * hour
        log.open(state: state(.awake), now: t0)
        log.record(prev: state(.awake), event: .tick, next: state(.light), now: t0 + hour)
        log.record(prev: state(.deep), event: .motion(.lift), next: state(.awake), now: t0 + 2 * hour)
        log.open(state: state(.awake), now: t0 + 30 * hour)
        XCTAssertTrue(log.wakes.isEmpty)
        XCTAssertTrue(log.segments.allSatisfy { $0.end >= t0 + 30 * hour - SleepLog.retentionMs })
    }

    func testCodableRoundTrip() throws {
        var log = SleepLog()
        log.open(state: state(.awake), now: 1000)
        log.record(prev: state(.light), event: .motion(.lift), next: state(.awake), now: 5000)
        let decoded = try JSONDecoder().decode(SleepLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(decoded, log)
    }
}

final class SleepDonutTests: XCTestCase {
    private let segs = [
        ActivitySegment(.closed, 0, 6 * hour),
        ActivitySegment(.awake, 6 * hour, 9 * hour),
        ActivitySegment(.asleep, 9 * hour, 12 * hour),
    ]

    func testTimeProportionalWhenNotCollapsed() {
        let arcs = SleepDonut.arcs(segs, collapse: 0)
        XCTAssertEqual(arcs.map(\.sweep), [0.5, 0.25, 0.25])
        XCTAssertEqual(arcs.map(\.start), [0, 0.5, 0.75])
    }

    func testClosedShrinksAway() {
        let arcs = SleepDonut.arcs(segs, collapse: 1)
        XCTAssertEqual(arcs.map(\.sweep), [0, 0.5, 0.5])
        let half = SleepDonut.arcs(segs, collapse: 0.5)
        // 閉じている 6時間 × 0.5 = 3時間と、起きている 3時間・寝ている 3時間で、3等分
        XCTAssertEqual(half.map(\.sweep), [1.0 / 3, 1.0 / 3, 1.0 / 3], accuracy: 1e-9)
        XCTAssertEqual(half.reduce(0) { $0 + $1.sweep }, 1, accuracy: 1e-9)
    }

    func testPositionFollowsCollapse() {
        XCTAssertEqual(SleepDonut.position(of: 9 * hour, in: segs, collapse: 0)!, 0.75, accuracy: 1e-9)
        XCTAssertEqual(SleepDonut.position(of: 9 * hour, in: segs, collapse: 1)!, 0.5, accuracy: 1e-9)
        XCTAssertNil(SleepDonut.position(of: 13 * hour, in: segs, collapse: 0))
    }

    func testNothingToDrawWhenOnlyClosed() {
        let closed = [ActivitySegment(.closed, 0, 12 * hour)]
        XCTAssertEqual(SleepDonut.arcs(closed, collapse: 0).map(\.sweep), [1])
        XCTAssertTrue(SleepDonut.arcs(closed, collapse: 1).isEmpty)
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
