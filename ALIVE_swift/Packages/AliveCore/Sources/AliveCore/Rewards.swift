import Foundation

/// 生命エネルギー「!」の報酬計算。
/// すべての報酬に決定的な一意IDを振り、grantedIds で重複付与を防ぐ。
///   session:<id>:block:<n>  勉強10分ごと
///   session:<id>:goal       設定した集中時間を達成
///   task:<id>:first         タスクの初回完了
///   daily:<YYYY-MM-DD>:all  その日のタスクをすべて完了
public enum Rewards {
    public static func forSession(_ rec: SessionRecord, rules: RewardRules = .standard) -> [RewardEntry] {
        guard rec.kind == .study else { return [] } // 休息は勉強に加算しない
        var out: [RewardEntry] = []
        let blocks = Int((rec.effectiveMs / rules.studyBlockMs).rounded(.down))
        if blocks >= 1 {
            for i in 1...blocks {
                out.append(RewardEntry(id: "session:\(rec.id):block:\(i)", amount: rules.perStudyBlock, reason: .studyBlock, at: rec.endAt))
            }
        }
        if rec.completed {
            out.append(RewardEntry(id: "session:\(rec.id):goal", amount: rules.sessionGoal, reason: .sessionGoal, at: rec.endAt))
        }
        return out
    }

    public static func taskFirstComplete(_ task: TaskItem, now: Ms, rules: RewardRules = .standard) -> RewardEntry {
        RewardEntry(id: "task:\(task.id):first", amount: rules.taskFirstComplete, reason: .taskFirstComplete, at: now)
    }

    /// 「その日のタスク」= 今日作成したもの + 今日完了したもの + まだ未完了のもの。
    public static func todaysTasks(_ tasks: [TaskItem], now: Ms, calendar: Calendar = .current) -> [TaskItem] {
        let today = DayKey.of(now, calendar: calendar)
        return tasks.filter { t in
            !t.done
                || DayKey.of(t.createdAt, calendar: calendar) == today
                || (t.completedAt.map { DayKey.of($0, calendar: calendar) == today } ?? false)
        }
    }

    /// 一日のタスクをすべて完了したボーナス。空のリストでは付与しない。その日のうちに一度だけ。
    public static func dailyAllTasks(_ tasks: [TaskItem], now: Ms, rules: RewardRules = .standard, calendar: Calendar = .current) -> RewardEntry? {
        let list = todaysTasks(tasks, now: now, calendar: calendar)
        guard !list.isEmpty, list.allSatisfy({ $0.done }) else { return nil }
        return RewardEntry(id: "daily:\(DayKey.of(now, calendar: calendar)):all", amount: rules.dailyAllTasks, reason: .dailyAllTasks, at: now)
    }

    /// 未付与の報酬のみ適用する。付与された分だけ返す
    public static func grant(_ energy: EnergyState, _ entries: [RewardEntry]) -> (energy: EnergyState, granted: [RewardEntry]) {
        var granted: [RewardEntry] = []
        var ids = energy.grantedIds
        for e in entries where !ids.contains(e.id) && e.amount > 0 {
            ids.insert(e.id)
            granted.append(e)
        }
        guard !granted.isEmpty else { return (energy, []) }
        let sum = granted.reduce(0) { $0 + $1.amount }
        var next = energy
        next.balance += sum
        next.totalEarned += sum
        next.ledger = Array((energy.ledger + granted).suffix(Limits.maxLedger))
        next.grantedIds = ids
        return (next, granted)
    }

    /// その日すでにタスク完了報酬を何件もらったか
    public static func taskRewardsOn(_ energy: EnergyState, key: String, calendar: Calendar = .current) -> Int {
        energy.ledger.filter { $0.reason == .taskFirstComplete && DayKey.of($0.at, calendar: calendar) == key }.count
    }

    public static func earnedOn(_ energy: EnergyState, key: String, calendar: Calendar = .current) -> Int {
        energy.ledger.filter { DayKey.of($0.at, calendar: calendar) == key }.reduce(0) { $0 + $1.amount }
    }
}
