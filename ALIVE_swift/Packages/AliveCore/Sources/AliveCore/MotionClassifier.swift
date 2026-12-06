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

    public init(t: Ms, acc: Vec3?, accG: Vec3, rot: Vec3?) {
        self.t = t
        self.acc = acc
        self.accG = accG
        self.rot = rot
    }
}

/// センサーのサンプルから「静止・軽い揺れ・強い揺れ・持ち上げ・傾き・机への設置」を推定する。
/// 純粋なクラスで、時刻はサンプルに含める（テスト可能）。
///
/// 高さや机との接触は測れないため、
///   - 「設置」= 平らな姿勢で一定時間静止した
///   - 「持ち上げ」= 静止（休息）状態から姿勢変化 or 重力方向の加速 or 揺れの継続
/// として推定する。EMA・ヒステリシス（休息状態の出入り）・クールダウンで誤検知を抑える。
public final class MotionClassifier {
    public static let gravity = 9.80665

    private let cfg: MotionConfig
    private var factor: Double

    private var ema: Double = 0
    private var quietSince: Ms?
    /// 静止が確定している（休息状態）。ヒステリシスの「内側」
    public private(set) var resting = false
    private var restGravity: Vec3?
    private var movingSince: Ms?
    private var lastFired: [MotionEvent: Ms] = [:]
    private var gravityHistory: [(t: Ms, g: Vec3)] = []
    private var stillEmitted = false
    /// 休息中に軽く揺れた後、再び静止を通知する必要がある
    private var needsRestConfirm = false

    public init(config: MotionConfig = .standard, sensitivityFactor: Double = 1) {
        cfg = config
        factor = sensitivityFactor
    }

    public func setSensitivity(_ f: Double) { factor = f }

    /// バックグラウンド復帰時など：過去の状態を捨てる
    public func reset() {
        ema = 0
        quietSince = nil
        resting = false
        restGravity = nil
        movingSince = nil
        gravityHistory = []
        stillEmitted = false
        needsRestConfirm = false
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
        let f = factor
        var out: [MotionEvent] = []

        let gUnit = s.accG.normalized
        // 重力除去加速度が無い端末では、重力込みの大きさと G の差で代用
        let dyn = s.acc?.length ?? abs(s.accG.length - Self.gravity)
        let gyro = s.rot?.length ?? 0
        let vertical = s.acc.map { abs($0.dot(gUnit)) } ?? dyn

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

        let quiet = ema < c.stillAcc * f && gyro < c.stillGyro * f

        if resting {
            let tilt = restGravity.map { $0.angleDeg(to: s.accG) } ?? 0
            if dyn >= c.strongShakeAcc * f {
                leaveRest()
                fire(.strongShake, s.t, &out)
                return out
            }
            if tilt >= c.liftTiltDeg * f || vertical >= c.liftVerticalAcc * f {
                leaveRest()
                fire(.lift, s.t, &out)
                return out
            }
            if dyn >= c.lightShakeAcc * f {
                if movingSince == nil { movingSince = s.t }
                if let since = movingSince, s.t - since >= c.sustainedMoveToLiftMs {
                    leaveRest()
                    fire(.lift, s.t, &out)
                    return out
                }
                fire(.lightShake, s.t, &out)
                needsRestConfirm = true
                quietSince = nil
            } else if quiet {
                movingSince = nil
                if needsRestConfirm {
                    if quietSince == nil { quietSince = s.t }
                    if let q = quietSince, s.t - q >= c.stillConfirmMs {
                        needsRestConfirm = false
                        out.append(abs(gUnit.z) >= c.flatRatio ? .placed : .still)
                    }
                }
            }
            return out
        }

        // 休息状態ではない（手に持っている・移動中）
        if dyn >= c.strongShakeAcc * f {
            fire(.strongShake, s.t, &out)
        } else if gravityHistory.count > 1, let oldest = gravityHistory.first?.g {
            if oldest.angleDeg(to: s.accG) >= c.tiltDeg * f && gyro > c.stillGyro {
                fire(.tilt, s.t, &out)
            }
        }

        if quiet {
            if quietSince == nil { quietSince = s.t }
            if let q = quietSince, s.t - q >= c.stillConfirmMs, !stillEmitted {
                stillEmitted = true
                resting = true
                restGravity = s.accG
                movingSince = nil
                out.append(abs(gUnit.z) >= c.flatRatio ? .placed : .still)
            }
        } else {
            quietSince = nil
        }
        return out
    }

    private func leaveRest() {
        resting = false
        restGravity = nil
        movingSince = nil
        quietSince = nil
        stillEmitted = false
        needsRestConfirm = false
    }
}
