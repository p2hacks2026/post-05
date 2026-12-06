import Foundation

public struct DayStats: Equatable, Sendable, Identifiable {
    public var key: String
    public var studyMs: Ms
    public var restMs: Ms
    public var sessionsCompleted: Int
    public var tasksCompleted: Int
    public var energyEarned: Int
    public var sleepMs: Ms
    public var wakeUps: Int

    public var id: String { key }
}

public enum Stats {
    public static func day(_ key: String, sessions: [SessionRecord], tasks: [TaskItem], energy: EnergyState,
                           daily: [String: DailyAliveRecord], calendar: Calendar = .current) -> DayStats {
        let onDay = sessions.filter { DayKey.of($0.startAt, calendar: calendar) == key }
        return DayStats(
            key: key,
            studyMs: onDay.filter { $0.kind == .study }.reduce(0) { $0 + $1.effectiveMs },
            restMs: onDay.filter { $0.kind == .rest }.reduce(0) { $0 + $1.effectiveMs },
            sessionsCompleted: onDay.filter { $0.kind == .study && $0.completed }.count,
            tasksCompleted: tasks.filter { t in
                t.done && (t.completedAt.map { DayKey.of($0, calendar: calendar) == key } ?? false)
            }.count,
            energyEarned: Rewards.earnedOn(energy, key: key, calendar: calendar),
            sleepMs: daily[key]?.sleepMs ?? 0,
            wakeUps: daily[key]?.wakeUps ?? 0
        )
    }

    public static func week(now: Ms, sessions: [SessionRecord], tasks: [TaskItem], energy: EnergyState,
                            daily: [String: DailyAliveRecord], calendar: Calendar = .current) -> [DayStats] {
        DayKey.lastNDays(now, 7, calendar: calendar).map {
            day($0, sessions: sessions, tasks: tasks, energy: energy, daily: daily, calendar: calendar)
        }
    }

    public static func totalStudyMs(_ sessions: [SessionRecord]) -> Ms {
        sessions.filter { $0.kind == .study }.reduce(0) { $0 + $1.effectiveMs }
    }

    /// 今日（まだなら昨日）から遡って勉強した日が連続している日数
    public static func studyStreak(_ sessions: [SessionRecord], now: Ms, calendar: Calendar = .current) -> Int {
        let days = Set(sessions.filter { $0.kind == .study && $0.effectiveMs > 0 }.map { DayKey.of($0.startAt, calendar: calendar) })
        let keys = Array(DayKey.lastNDays(now, 366, calendar: calendar).reversed()) // 今日から過去へ
        guard !keys.isEmpty else { return 0 }
        var i = days.contains(keys[0]) ? 0 : 1
        var streak = 0
        while i < keys.count, days.contains(keys[i]) {
            streak += 1
            i += 1
        }
        return streak
    }

    /// 睡眠を日別に加算（日付をまたぐ場合は分割）
    public static func addSleep(_ daily: [String: DailyAliveRecord], from startAt: Ms, to endAt: Ms,
                                calendar: Calendar = .current) -> [String: DailyAliveRecord] {
        guard endAt > startAt else { return daily }
        var next = daily
        var cursor = startAt
        while cursor < endAt {
            let segEnd = Swift.min(endAt, DayKey.nextMidnight(after: cursor, calendar: calendar))
            let key = DayKey.of(cursor, calendar: calendar)
            var cur = next[key] ?? DailyAliveRecord()
            cur.sleepMs += segEnd - cursor
            next[key] = cur
            cursor = segEnd
        }
        return next
    }

    public static func addWakeUp(_ daily: [String: DailyAliveRecord], at: Ms, calendar: Calendar = .current) -> [String: DailyAliveRecord] {
        let key = DayKey.of(at, calendar: calendar)
        var next = daily
        var cur = next[key] ?? DailyAliveRecord()
        cur.wakeUps += 1
        next[key] = cur
        return next
    }
}
