import Foundation

/// ドーナツの輪の一部分。輪の始まりから一周を 1 とした割合で表す
public struct DonutArc: Equatable, Sendable {
    public var activity: SleepActivity
    public var start: Double
    public var sweep: Double

    public init(_ activity: SleepActivity, start: Double, sweep: Double) {
        self.activity = activity
        self.start = start
        self.sweep = sweep
    }
}

/// 今日の睡眠画面のドーナツ型タイムラインの並べ方（純粋）。
///
/// collapse が 0 のときは、時間の長さどおりに並べる（12時間で一周）。
/// collapse を 1 に近づけるほど、閉じている区間（.closed）が縮み、残りの区間がそのぶん伸びて輪を埋める。
/// 途中の値も使えるので、アニメーションで「グレーが縮まっていく」様子を描ける。
public enum SleepDonut {
    /// 区間ごとの重み（closed は collapse に合わせて縮む）
    private static func weight(_ seg: ActivitySegment, _ collapse: Double) -> Double {
        let c = Swift.min(1, Swift.max(0, collapse))
        return seg.duration * (seg.activity == .closed ? 1 - c : 1)
    }

    /// 重みの合計。0 なら描くものがない（閉じている時間しかないのに collapse = 1 など）
    public static func totalWeight(_ segments: [ActivitySegment], collapse: Double) -> Double {
        segments.reduce(0) { $0 + weight($1, collapse) }
    }

    /// 区間の列を、輪の上の位置に直す
    public static func arcs(_ segments: [ActivitySegment], collapse: Double) -> [DonutArc] {
        let total = totalWeight(segments, collapse: collapse)
        guard total > 0 else { return [] }
        var at = 0.0
        return segments.map { seg in
            let sweep = weight(seg, collapse) / total
            defer { at += sweep }
            return DonutArc(seg.activity, start: at, sweep: sweep)
        }
    }

    /// 時刻 t が輪の上のどこか（輪の始まりからの割合）。区間の外なら nil
    public static func position(of t: Ms, in segments: [ActivitySegment], collapse: Double) -> Double? {
        let total = totalWeight(segments, collapse: collapse)
        guard total > 0 else { return nil }
        var acc = 0.0
        for seg in segments {
            let w = weight(seg, collapse)
            if t >= seg.start && t <= seg.end {
                let inner = seg.duration > 0 ? (t - seg.start) / seg.duration : 0
                return (acc + w * inner) / total
            }
            acc += w
        }
        return nil
    }
}
