import XCTest
@testable import AliveCore

/// 日付の境界をテストで固定するため、東京のカレンダーを使う
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()

private func ms(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Ms {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!.timeIntervalSince1970 * 1000
}

final class SessionTests: XCTestCase {
    func testPauseIsExcluded() {
        var s = ActiveSession.start(id: "a", kind: .study, plannedMs: 25 * 60_000, now: 0)
        s = s.paused(10 * 60_000)
        XCTAssertEqual(s.remainingMs(20 * 60_000), 15 * 60_000)
        s = s.resumed(20 * 60_000)
        XCTAssertEqual(s.remainingMs(30 * 60_000), 5 * 60_000)
        XCTAssertNil(s.paused(31 * 60_000).expectedEndAt(31 * 60_000))
    }

    func testFinishAfterRelaunchUsesPlannedEnd() {
        let s = ActiveSession.start(id: "a", kind: .study, plannedMs: 25 * 60_000, now: 0)
        let rec = s.finish(60 * 60_000)
        XCTAssertTrue(rec.completed)
        XCTAssertEqual(rec.effectiveMs, 25 * 60_000)
        XCTAssertEqual(rec.endAt, 25 * 60_000)
    }

    func testEarlyFinishIsNotCompleted() {
        let s = ActiveSession.start(id: "a", kind: .study, plannedMs: 25 * 60_000, now: 0)
        let rec = s.finish(10 * 60_000)
        XCTAssertFalse(rec.completed)
        XCTAssertEqual(rec.effectiveMs, 10 * 60_000)
    }
}

final class RewardsTests: XCTestCase {
    private func record(kind: SessionKind = .study, effective: Ms, completed: Bool) -> SessionRecord {
        SessionRecord(id: "s1", kind: kind, plannedMs: 25 * 60_000, startAt: 0, endAt: effective,
                      effectiveMs: effective, completed: completed, taskId: nil, wakeUps: 0)
    }

    func testStudyBlocksAndGoal() {
        let entries = Rewards.forSession(record(effective: 25 * 60_000, completed: true))
        XCTAssertEqual(entries.map(\.id), ["session:s1:block:1", "session:s1:block:2", "session:s1:goal"])
    }

    func testRestGivesNothing() {
        XCTAssertTrue(Rewards.forSession(record(kind: .rest, effective: 30 * 60_000, completed: true)).isEmpty)
    }

    func testGrantIsIdempotent() {
        let entries = Rewards.forSession(record(effective: 25 * 60_000, completed: true))
        let a = Rewards.grant(EnergyState(), entries)
        XCTAssertEqual(a.energy.balance, 3)
        let b = Rewards.grant(a.energy, entries)
        XCTAssertTrue(b.granted.isEmpty)
        XCTAssertEqual(b.energy.balance, 3)
    }

    func testDailyBonusOnlyWhenAllDoneAndNotEmpty() {
        let now = ms(2026, 12, 6)
        XCTAssertNil(Rewards.dailyAllTasks([], now: now, calendar: cal))
        var t1 = Tasks.create(id: "t1", title: "英単語", now: now)!
        let t2 = Tasks.create(id: "t2", title: "数学", now: now)!
        t1 = Tasks.toggle(t1, now: now).task
        XCTAssertNil(Rewards.dailyAllTasks([t1, t2], now: now, calendar: cal))
        let done2 = Tasks.toggle(t2, now: now).task
        XCTAssertEqual(Rewards.dailyAllTasks([t1, done2], now: now, calendar: cal)?.id, "daily:2026-12-06:all")
    }

    func testToggleOffAndOnIsNotFirstCompletionAgain() {
        let t = Tasks.create(id: "t", title: "  レポート   提出 ", now: 0)!
        XCTAssertEqual(t.title, "レポート 提出")
        let a = Tasks.toggle(t, now: 1)
        XCTAssertTrue(a.firstCompletion)
        let b = Tasks.toggle(a.task, now: 2)
        let c = Tasks.toggle(b.task, now: 3)
        XCTAssertFalse(c.firstCompletion)
    }
}

final class FeedingAndStatsTests: XCTestCase {
    func testFeedNeedsEnergy() {
        let pet = PetState(now: 0)
        if case .failure(let e) = Feeding.feed(pet, EnergyState(), now: 0) {
            XCTAssertEqual(e, .noEnergy)
        } else {
            XCTFail("「!」が無いのに食べられた")
        }
    }

    func testFeedConsumesOneAndRaisesSatiety() throws {
        var energy = EnergyState()
        energy.balance = 2
        let r = try Feeding.feed(PetState(now: 0), energy, now: 0).get()
        XCTAssertEqual(r.energy.balance, 1)
        XCTAssertEqual(r.pet.satiety, 75)
        XCTAssertEqual(r.pet.totalEaten, 1)
    }

    func testSatietyDecaysSlowlyAndNeverBelowZero() {
        let pet = PetState(now: 0)
        XCTAssertEqual(Feeding.applyDecay(pet, now: 12 * 60_000 * 10).satiety, 50)
        XCTAssertEqual(Feeding.applyDecay(pet, now: 12 * 60_000 * 1000).satiety, 0)
    }

    func testSleepSplitsAcrossMidnight() {
        let start = ms(2026, 12, 5, 23, 30)
        let end = ms(2026, 12, 6, 0, 45)
        let daily = Stats.addSleep([:], from: start, to: end, calendar: cal)
        XCTAssertEqual(daily["2026-12-05"]?.sleepMs, 30 * 60_000)
        XCTAssertEqual(daily["2026-12-06"]?.sleepMs, 45 * 60_000)
    }

    func testStreakCountsFromYesterdayIfTodayEmpty() {
        func rec(_ id: String, _ at: Ms) -> SessionRecord {
            SessionRecord(id: id, kind: .study, plannedMs: 1, startAt: at, endAt: at, effectiveMs: 60_000, completed: true, taskId: nil, wakeUps: 0)
        }
        let sessions = [rec("a", ms(2026, 12, 4)), rec("b", ms(2026, 12, 5))]
        XCTAssertEqual(Stats.studyStreak(sessions, now: ms(2026, 12, 6), calendar: cal), 2)
    }

    func testWeekHasSevenDaysOldestFirst() {
        let week = Stats.week(now: ms(2026, 12, 6), sessions: [], tasks: [], energy: EnergyState(), daily: [:], calendar: cal)
        XCTAssertEqual(week.map(\.key).first, "2026-11-30")
        XCTAssertEqual(week.map(\.key).last, "2026-12-06")
        XCTAssertEqual(DayKey.weekdayLabel("2026-12-06", calendar: cal), "日")
    }
}

final class WakeWordTests: XCTestCase {
    func testMatchesKatakanaKanjiAndSpaces() {
        let m = WakeWordMatcher()
        XCTAssertTrue(m.matches("ねえ、起きて！"))
        XCTAssertTrue(m.matches("オキテ"))
        XCTAssertTrue(m.matches("おわった よ"))
        XCTAssertTrue(m.matches("Alive"))
        XCTAssertFalse(m.matches("今日の天気は晴れです"))
        XCTAssertFalse(m.matches(""))
    }
}
