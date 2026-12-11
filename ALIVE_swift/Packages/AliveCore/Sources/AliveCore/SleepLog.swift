import Foundation

/// 今日の睡眠画面に描く、AL!VE の過ごし方
public enum SleepActivity: String, Codable, Sendable, CaseIterable {
    /// 起きている（眠そうな drowsy も含む）
    case awake
    /// 寝ている（浅い眠り・深い眠り）
    case asleep
    /// みんなで作業していて、仲間も自分も全員が寝ている（みんなで集中している。仕様書にない）
    case together
    /// アプリを閉じている（記録が始まる前の時間もこれとして扱う）
    case closed
}

/// どうやって起こされたか（グラフにアイコンを付けるもの）
public enum WakeCause: String, Codable, Sendable, CaseIterable {
    /// スマホを持ち上げて起こしてしまった
    case lifted
    /// タスクが終わって起こした（名前を呼んだ・なでた）。名前は前の版のまま（保存データの互換のため）
    case voice
}

public struct ActivitySegment: Codable, Equatable, Sendable {
    public var activity: SleepActivity
    public var start: Ms
    public var end: Ms

    public init(_ activity: SleepActivity, _ start: Ms, _ end: Ms) {
        self.activity = activity
        self.start = start
        self.end = end
    }

    public var duration: Ms { end - start }
}

public struct WakeMark: Codable, Equatable, Sendable {
    public var cause: WakeCause
    public var at: Ms

    public init(_ cause: WakeCause, at: Ms) {
        self.cause = cause
        self.at = at
    }
}

/// AL!VE の過ごし方の記録（純粋。保存はアプリ側）。
///
/// 状態遷移のたびに `record` に前後の状態を渡すと、過ごし方が変わったところで区間を区切る。
/// アプリが閉じていた時間は、裏に回ったとき（appBackground）から戻るまで。
/// 強制終了などで裏に回ったことが分からなかったときは、最後に確かめた時刻（lastSeen）から
/// 次に開いた時刻までを閉じていたとみなす。
public struct SleepLog: Codable, Equatable, Sendable {
    /// 終わった区間（古い順）
    public private(set) var segments: [ActivitySegment] = []
    /// 続いている区間。nil なら記録がまだ始まっていない
    public private(set) var current: SleepActivity?
    public private(set) var currentStart: Ms = 0
    /// 最後に「アプリが動いていた」と確かめた時刻
    public private(set) var lastSeen: Ms = 0
    /// 起こされた時刻（古い順）
    public private(set) var wakes: [WakeMark] = []

    /// これより古い記録は捨てる（画面に出すのは、輪が12時間分、合計がその日の0時から今まで）
    public static let retentionMs: Ms = 24 * 60 * 60 * 1000

    public init() {}

    /// - together: 仲間がいて、仲間も全員寝ている（自分が寝ていれば「みんなで寝ている」にする）
    public static func activity(of s: AliveState, together: Bool = false) -> SleepActivity {
        if s.suspended { return .closed }
        guard s.isAsleep else { return .awake }
        return together && s.inGroup ? .together : .asleep
    }

    /// 寝ていた時間に数える過ごし方か（みんなで寝ていた時間も、寝ていた時間に入る）
    public static func isSleep(_ a: SleepActivity) -> Bool {
        a == .asleep || a == .together
    }

    /// 寝ていた AL!VE（prev）がこの出来事で起きた（next）とき、グラフにアイコンを付けるか（付けるならその種類）。
    /// 寝ていなかった・起きなかったときは nil
    public static func wakeCause(prev: AliveState, event: AliveEvent, next: AliveState) -> WakeCause? {
        guard prev.isAsleep, !next.isAsleep else { return nil }
        switch event {
        case .motion(.lift): return .lifted
        case .calledByName: return .voice
        // なで終わりの TICK で起きた（なでて起こした）
        case .tick where prev.strokeEndAt != 0 && next.strokeEndAt == 0: return .voice
        default: return nil
        }
    }

    /// アプリを開いた（起動した）とき。前回の区間は lastSeen で終わり、そこから今までは閉じていた
    public mutating func open(state: AliveState, together: Bool = false, now: Ms) {
        if let cur = current {
            let end = Swift.max(currentStart, Swift.min(lastSeen, now))
            append(ActivitySegment(cur, currentStart, end))
            append(ActivitySegment(.closed, end, now))
        }
        current = Self.activity(of: state, together: together)
        currentStart = now
        lastSeen = now
        prune(now: now)
    }

    /// 状態遷移のたび。過ごし方が変わったか、起こされたら true（保存のきっかけにする）
    @discardableResult
    public mutating func record(prev: AliveState, event: AliveEvent, next: AliveState, together: Bool = false,
                                now: Ms) -> Bool {
        lastSeen = Swift.max(lastSeen, now)
        var changed = false

        if !next.suspended, let cause = Self.wakeCause(prev: prev, event: event, next: next) {
            wakes.append(WakeMark(cause, at: now))
            changed = true
        }

        if switchTo(Self.activity(of: next, together: together), now: now) { changed = true }
        if changed { prune(now: now) }
        return changed
    }

    /// 状態遷移なしに過ごし方が変わったとき（仲間が寝た・起きた・加わった・抜けた）。変わったら true
    @discardableResult
    public mutating func refresh(state: AliveState, together: Bool, now: Ms) -> Bool {
        lastSeen = Swift.max(lastSeen, now)
        let changed = switchTo(Self.activity(of: state, together: together), now: now)
        if changed { prune(now: now) }
        return changed
    }

    /// 過ごし方を a にする。変わったら true
    private mutating func switchTo(_ a: SleepActivity, now: Ms) -> Bool {
        var changed = false
        if let cur = current {
            if a != cur {
                append(ActivitySegment(cur, currentStart, now))
                current = a
                currentStart = now
                changed = true
            }
        } else {
            current = a
            currentStart = now
            changed = true
        }
        return changed
    }

    /// アプリが動いていることを確かめた（定期的に呼ぶ）
    public mutating func see(now: Ms) {
        lastSeen = Swift.max(lastSeen, now)
    }

    /// [from, to] を隙間なく埋めた区間の列（古い順）。記録の無い時間は .closed、
    /// 隣り合う同じ過ごし方はまとめる
    public func timeline(from: Ms, to: Ms) -> [ActivitySegment] {
        guard to > from else { return [] }
        var all = segments
        if let cur = current, to > currentStart {
            all.append(ActivitySegment(cur, currentStart, to))
        }
        var out: [ActivitySegment] = []
        var cursor = from
        func push(_ seg: ActivitySegment) {
            guard seg.end > seg.start else { return }
            if var last = out.last, last.activity == seg.activity, last.end >= seg.start {
                last.end = Swift.max(last.end, seg.end)
                out[out.count - 1] = last
            } else {
                out.append(seg)
            }
        }
        for seg in all {
            let s = Swift.max(seg.start, cursor)
            let e = Swift.min(seg.end, to)
            guard e > s else { continue }
            if s > cursor { push(ActivitySegment(.closed, cursor, s)) }
            push(ActivitySegment(seg.activity, s, e))
            cursor = e
            if cursor >= to { break }
        }
        if cursor < to { push(ActivitySegment(.closed, cursor, to)) }
        return out
    }

    /// [from, to] の間に、その過ごし方をしていた時間の合計。範囲をまたぐ区間は、範囲の中の分だけ数える
    public func total(_ activity: SleepActivity, from: Ms, to: Ms) -> Ms {
        timeline(from: from, to: to).filter { $0.activity == activity }.reduce(0) { $0 + $1.duration }
    }

    /// [from, to] の間に寝ていた時間（みんなで寝ていた時間も含む）
    public func sleptTotal(from: Ms, to: Ms) -> Ms {
        total(.asleep, from: from, to: to) + total(.together, from: from, to: to)
    }

    /// [from, to] の間に起こされた時刻
    public func wakes(from: Ms, to: Ms) -> [WakeMark] {
        wakes.filter { $0.at >= from && $0.at <= to }
    }

    // MARK: 内部

    private mutating func append(_ seg: ActivitySegment) {
        guard seg.end > seg.start else { return }
        if var last = segments.last, last.activity == seg.activity, last.end >= seg.start {
            last.end = Swift.max(last.end, seg.end)
            segments[segments.count - 1] = last
        } else {
            segments.append(seg)
        }
    }

    private mutating func prune(now: Ms) {
        let limit = now - Self.retentionMs
        segments.removeAll { $0.end < limit }
        wakes.removeAll { $0.at < limit }
    }
}
