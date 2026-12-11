import Foundation

public struct Vec3: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(0, 0, 0)

    public var length: Double { (x * x + y * y + z * z).squareRoot() }

    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }

    public var normalized: Vec3 {
        let l = length
        let d = l == 0 ? 1 : l
        return Vec3(x / d, y / d, z / d)
    }

    /// 2つのベクトルのなす角 (deg)
    public func angleDeg(to o: Vec3) -> Double {
        let c = Swift.max(-1, Swift.min(1, normalized.dot(o.normalized)))
        return acos(c) * 180 / Double.pi
    }
}

public struct MotionSample: Sendable {
    public var t: Ms
    /// 重力を除いた加速度 (m/s^2)。取得できない端末は nil
    public var acc: Vec3?
    /// 重力込みの加速度 (m/s^2)。縦持ちで (0, -9.8, 0)、平置きで (0, 0, -9.8)
    public var accG: Vec3
    /// 角速度 (deg/s)。取得できない場合 nil
    public var rot: Vec3?
    /// センサーがならした重力 (m/s^2。CMDeviceMotion.gravity)。一瞬の揺れでは向きが変わらない。
    /// 取得できない場合 nil（accG で代用する）
    public var gravity: Vec3?

    public init(t: Ms, acc: Vec3?, accG: Vec3, rot: Vec3?, gravity: Vec3? = nil) {
        self.t = t
        self.acc = acc
        self.accG = accG
        self.rot = rot
        self.gravity = gravity
    }
}

/// センサーのサンプルから「静止・軽い揺れ・強い揺れ・持ち上げ・傾き・机への設置」を推定する。
/// 純粋なクラスで、時刻はサンプルに含める（テスト可能）。
///
/// 高さや机との接触は測れないため、
///   - 「設置」= 平らな姿勢で一定時間静止した
///   - 「持ち上げ」= 静止（休息）状態から、置いた向きからの傾きが続く or 手の小さな回転が続く
/// として推定する。置いてある間の一瞬の揺れ（机を叩いた・別のスマホが震えた）は何も返さない。
/// EMA・ヒステリシス（休息状態の出入り）・クールダウンで誤検知を抑える。
public final class MotionClassifier {
    public static let gravity = 9.80665

    private let cfg: MotionConfig

    private var ema: Double = 0
    private var quietSince: Ms?
    /// 静止が確定している（休息状態）。ヒステリシスの「内側」
    public private(set) var resting = false
    private var restGravity: Vec3?
    /// 休息中、置いた向きから liftTiltDeg 以上傾き始めた時刻
    private var tiltedSince: Ms?
    /// 休息中の回転の記録（時刻、holdGyro を超えていたか）
    private var spinHistory: [(t: Ms, turning: Bool)] = []
    private var lastFired: [MotionEvent: Ms] = [:]
    private var gravityHistory: [(t: Ms, g: Vec3)] = []
    private var stillEmitted = false
    /// 手に持っている間、揺れが heldShakeAcc を超え直した時刻（行ったり来たりの回数を数える）
    private var shakePeaks: [Ms] = []
    private var aboveShake = false
    /// 同じく、strongShakeAcc を超え直した時刻
    private var strongPeaks: [Ms] = []
    private var aboveStrong = false
    /// 手に持っている間の、揺れが strongShakeAcc を超えていたかの記録（強い揺れが続いたかを見る）
    private var strongHistory: [(t: Ms, above: Bool)] = []
    /// 最後に持ち上げと判定した理由（開発中のログ用）
    public private(set) var lastLiftReason: String?
    /// 最後に強い揺れと判定した理由（開発中のログ用）
    public private(set) var lastStrongShakeReason: String?

    public init(config: MotionConfig = .standard) {
        cfg = config
    }

    /// バックグラウンド復帰時など：過去の状態を捨てる
    public func reset() {
        ema = 0
        quietSince = nil
        resting = false
        restGravity = nil
        tiltedSince = nil
        spinHistory = []
        shakePeaks = []
        aboveShake = false
        strongPeaks = []
        aboveStrong = false
        strongHistory = []
        gravityHistory = []
        stillEmitted = false
    }

    private func cooled(_ e: MotionEvent, _ t: Ms) -> Bool {
        let cd = cfg.cooldownMs[e] ?? 0
        guard let last = lastFired[e] else { return true }
        return t - last >= cd
    }

    private func fire(_ e: MotionEvent, _ t: Ms, _ out: inout [MotionEvent]) {
        guard cooled(e, t) else { return }
        lastFired[e] = t
        out.append(e)
    }

    /// サンプルを1つ処理し、発生したイベントを返す。
    /// muted=true の間（AL!VE 自身が振動・発音中）は判定を行わない。
    public func process(_ s: MotionSample, muted: Bool = false) -> [MotionEvent] {
        let c = cfg
        var out: [MotionEvent] = []

        let gUnit = s.accG.normalized
        // 重力除去加速度が無い端末では、重力込みの大きさと G の差で代用
        let dyn = s.acc?.length ?? abs(s.accG.length - Self.gravity)
        let gyro = s.rot?.length ?? 0

        ema += c.emaAlpha * (dyn - ema)
        gravityHistory.append((t: s.t, g: s.accG))
        while let first = gravityHistory.first, s.t - first.t > c.tiltWindowMs {
            gravityHistory.removeFirst()
        }

        if muted {
            // 自分の振動で動いたと勘違いしないよう、判定も静止カウントも止める
            quietSince = nil
            return out
        }

        let quiet = ema < c.stillAcc && gyro < c.stillGyro

        if resting {
            // 置いてある。加速の大きさでは判定しない（机の振動は強くても一瞬で、回らず、向きも戻る）
            let g = s.gravity ?? s.accG
            let tilt = restGravity.map { $0.angleDeg(to: g) } ?? 0
            // ① 置いた向きから傾いたまま
            if tilt >= c.liftTiltDeg {
                if tiltedSince == nil { tiltedSince = s.t }
                if let since = tiltedSince, s.t - since >= c.liftTiltHoldMs {
                    return lift(s.t, String(format: "tilt %.0f°", tilt), &out)
                }
            } else {
                tiltedSince = nil
            }
            // ② 手の小さな回転が続く
            spinHistory.append((t: s.t, turning: gyro >= c.holdGyro))
            while let first = spinHistory.first, s.t - first.t > c.holdWindowMs {
                spinHistory.removeFirst()
            }
            if let first = spinHistory.first, s.t - first.t >= c.holdWindowMs * 0.9 {
                let ratio = Double(spinHistory.filter(\.turning).count) / Double(spinHistory.count)
                if ratio >= c.holdRatio {
                    return lift(s.t, String(format: "turning %.0f%% (%.1f°/s)", ratio * 100, gyro), &out)
                }
            }
            return out
        }

        // 休息状態ではない（手に持っている・移動中）
        // 揺れが強さの境目を超え直した回数を数える（揺らすと行ったり来たりする。持ち上げた瞬間の加速は1回で終わる）
        if dyn >= c.heldShakeAcc {
            if !aboveShake { shakePeaks.append(s.t) }
            aboveShake = true
        } else {
            aboveShake = false
        }
        if dyn >= c.strongShakeAcc {
            if !aboveStrong { strongPeaks.append(s.t) }
            aboveStrong = true
        } else {
            aboveStrong = false
        }
        shakePeaks.removeAll { s.t - $0 > c.heldShakeWindowMs }
        strongPeaks.removeAll { s.t - $0 > c.strongShakeWindowMs }
        strongHistory.append((t: s.t, above: dyn >= c.strongShakeAcc))
        while let first = strongHistory.first, s.t - first.t > c.strongSustainWindowMs {
            strongHistory.removeFirst()
        }
        /// 超え直しが n 回以上あり、一度の衝撃ではない（時間に広がっている）
        func shaking(_ peaks: [Ms], _ n: Int) -> Bool {
            peaks.count >= n && (peaks.last ?? 0) - (peaks.first ?? 0) >= c.shakeMinSpanMs
        }

        if shaking(strongPeaks, c.strongShakePeaks) {
            lastStrongShakeReason = "peaks \(strongPeaks.count)"
            fire(.strongShake, s.t, &out)
        } else if let ratio = sustainedStrongRatio() {
            lastStrongShakeReason = String(format: "sustained %.0f%%", ratio * 100)
            fire(.strongShake, s.t, &out)
        } else if shaking(shakePeaks, c.heldShakePeaks) {
            fire(.lightShake, s.t, &out)
        } else if gravityHistory.count > 1, let oldest = gravityHistory.first?.g {
            if oldest.angleDeg(to: s.accG) >= c.tiltDeg && gyro > c.stillGyro {
                fire(.tilt, s.t, &out)
            }
        }

        if quiet {
            if quietSince == nil { quietSince = s.t }
            if let q = quietSince, s.t - q >= c.stillConfirmMs, !stillEmitted {
                stillEmitted = true
                resting = true
                restGravity = s.gravity ?? s.accG
                tiltedSince = nil
                spinHistory = []
                out.append(abs(gUnit.z) >= c.flatRatio ? .placed : .still)
            }
        } else {
            quietSince = nil
        }
        return out
    }

    /// 強い揺れが続いていれば、超えていた時間の割合を返す（続いていなければ nil）。
    /// 一度の衝撃（置いたときの「カタン」・すばやく持ち上げた瞬間）は短いので当たらない
    private func sustainedStrongRatio() -> Double? {
        let c = cfg
        guard let first = strongHistory.first, let last = strongHistory.last,
              last.t - first.t >= c.strongSustainWindowMs * 0.9 else { return nil }
        let above = strongHistory.filter(\.above)
        guard let a = above.first, let b = above.last, b.t - a.t >= c.shakeMinSpanMs else { return nil }
        let ratio = Double(above.count) / Double(strongHistory.count)
        return ratio >= c.strongSustainRatio ? ratio : nil
    }

    /// 手に持たれた：休息状態を出て、持ち上げを返す
    private func lift(_ t: Ms, _ reason: String, _ out: inout [MotionEvent]) -> [MotionEvent] {
        leaveRest()
        lastLiftReason = reason
        fire(.lift, t, &out)
        return out
    }

    private func leaveRest() {
        resting = false
        restGravity = nil
        tiltedSince = nil
        spinHistory = []
        shakePeaks = []
        aboveShake = false
        strongPeaks = []
        aboveStrong = false
        strongHistory = []
        quietSince = nil
        stillEmitted = false
    }
}
