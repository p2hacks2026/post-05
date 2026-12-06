import Foundation

/// 集中・休息セッションの時間計算。
/// 単純なカウントダウンではなく、開始時刻・一時停止の累計から都度計算するため、
/// バックグラウンドや再起動を挟んでもずれない。
extension ActiveSession {
    public static func start(id: String, kind: SessionKind, plannedMs: Ms, now: Ms, taskId: String? = nil) -> ActiveSession {
        ActiveSession(
            id: id,
            kind: kind,
            plannedMs: Swift.max(1000, plannedMs.rounded()),
            startAt: now,
            pausedAt: nil,
            pausedTotalMs: 0,
            taskId: taskId,
            wakeUps: 0
        )
    }

    public var isPaused: Bool { pausedAt != nil }

    /// 一時停止時間を除いた経過時間
    public func elapsedMs(_ now: Ms) -> Ms {
        let end = pausedAt ?? now
        return Swift.max(0, end - startAt - pausedTotalMs)
    }

    public func remainingMs(_ now: Ms) -> Ms {
        Swift.max(0, plannedMs - elapsedMs(now))
    }

    public func isFinished(_ now: Ms) -> Bool { remainingMs(now) <= 0 }

    /// 予定終了時刻（一時停止中は再開しないと決まらないので nil）
    public func expectedEndAt(_ now: Ms) -> Ms? {
        pausedAt == nil ? now + remainingMs(now) : nil
    }

    public func paused(_ now: Ms) -> ActiveSession {
        guard pausedAt == nil else { return self }
        var s = self
        s.pausedAt = now
        return s
    }

    public func resumed(_ now: Ms) -> ActiveSession {
        guard let p = pausedAt else { return self }
        var s = self
        s.pausedTotalMs += Swift.max(0, now - p)
        s.pausedAt = nil
        return s
    }

    /// セッションを終了して記録を作る。
    /// completed は「予定時間に達したか」で判定し、有効時間は予定時間を上限とする。
    public func finish(_ now: Ms) -> SessionRecord {
        let elapsed = elapsedMs(now)
        let completed = elapsed >= plannedMs
        let effective = Swift.min(elapsed, plannedMs)
        // 完了済みなら終了時刻は「予定どおり終わった時刻」に揃える（再起動後に開いた場合など）
        let endAt = completed && pausedAt == nil ? Swift.min(now, startAt + pausedTotalMs + plannedMs) : now
        return SessionRecord(
            id: id,
            kind: kind,
            plannedMs: plannedMs,
            startAt: startAt,
            endAt: endAt,
            effectiveMs: effective,
            completed: completed,
            taskId: taskId,
            wakeUps: wakeUps
        )
    }
}
