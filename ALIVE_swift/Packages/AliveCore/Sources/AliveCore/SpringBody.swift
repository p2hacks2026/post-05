import Foundation

/// AL!VE の仮想的な身体（純粋関数）。
///
/// 端末の傾きを画面座標にそのまま写すのではなく、
/// 質量を持つ体を「バネ・ダンパー」で顔の中心につなぎ、
/// 重力と慣性力（端末の加速と逆向き）を受けて動かす。
///   x'' = k (drive - x) - c x'      k = (2πf)^2, c = 2ζ(2πf)
///   drive = gravityGain * g + inertiaGain * (-a_device)
/// そのため、
///   - 傾けると重力で低い方へずれる
///   - 急に動かすと取り残され、急に止めると揺り戻される（オーバーシュート）
///   - 画面の端にぶつかると跳ね返る

public struct SpringParams: Sendable {
    public var freqHz: Double
    public var damping: Double
    /// 1G の重力で静止したときのずれ（pt）
    public var gravityPt: Double
    /// 1G の加速で静止したときのずれ（pt）
    public var inertiaPt: Double
    /// 可動範囲（pt）。ここで壁に当たって跳ね返る
    public var maxPt: Double

    public init(freqHz: Double, damping: Double, gravityPt: Double, inertiaPt: Double, maxPt: Double) {
        self.freqHz = freqHz
        self.damping = damping
        self.gravityPt = gravityPt
        self.inertiaPt = inertiaPt
        self.maxPt = maxPt
    }

    /// 比率で書かれた設定を pt に変換
    public init(_ c: SpringConfig, width w: Double) {
        self.init(freqHz: c.freqHz, damping: c.damping, gravityPt: c.gravity * w, inertiaPt: c.inertia * w, maxPt: c.max * w)
    }
}

public struct Spring2D: Equatable, Sendable {
    public var x: Double = 0
    public var y: Double = 0
    public var vx: Double = 0
    public var vy: Double = 0
    public init(x: Double = 0, y: Double = 0, vx: Double = 0, vy: Double = 0) {
        self.x = x
        self.y = y
        self.vx = vx
        self.vy = vy
    }
}

public struct Twist: Equatable, Sendable {
    /// 体の回転 (deg, 時計回り正)
    public var deg: Double = 0
    public var vel: Double = 0
    public init(deg: Double = 0, vel: Double = 0) {
        self.deg = deg
        self.vel = vel
    }
}

public struct DizzyState: Equatable, Sendable {
    public var level: Double = 0
    public var fired = false
    public init(level: Double = 0, fired: Bool = false) {
        self.level = level
        self.fired = fired
    }
}

public struct BodyPose: Equatable, Sendable {
    public var lean: Double
    public var sx: Double
    public var sy: Double
}

public enum SpringBody {
    static let g = 9.81

    /// バネ・ダンパーを dt 秒進める（semi-implicit Euler、内部で細かく分割して安定化）。
    /// gx, gy：画面座標系（x 右・y 下）の重力 (m/s^2)。lx, ly：画面座標系の慣性加速度（端末加速度の逆向き, m/s^2）。
    public static func step(_ s: Spring2D, _ p: SpringParams, gx: Double, gy: Double, lx: Double, ly: Double,
                            dt: Double, subStep: Double, wallBounce: Double) -> Spring2D {
        let w = 2 * Double.pi * p.freqHz
        let k = w * w
        let c = 2 * p.damping * w
        let driveX = (p.gravityPt * gx + p.inertiaPt * lx) / g
        let driveY = (p.gravityPt * gy + p.inertiaPt * ly) / g
        var x = s.x, y = s.y, vx = s.vx, vy = s.vy
        var remaining = dt
        while remaining > 1e-6 {
            let h = remaining < subStep ? remaining : subStep
            remaining -= h
            vx += (k * (driveX - x) - c * vx) * h
            vy += (k * (driveY - y) - c * vy) * h
            x += vx * h
            y += vy * h
            // 円形の可動範囲。外に出たら壁で跳ね返る
            let r = (x * x + y * y).squareRoot()
            if r > p.maxPt && r > 0 {
                let nx = x / r
                let ny = y / r
                x = nx * p.maxPt
                y = ny * p.maxPt
                let vn = vx * nx + vy * ny
                if vn > 0 {
                    vx -= (1 + wallBounce) * vn * nx
                    vy -= (1 + wallBounce) * vn * ny
                }
            }
        }
        return Spring2D(x: x, y: y, vx: vx, vy: vy)
    }

    /// ひねり：端末が画面に垂直な軸で回ると、体は慣性でその場に残ろうとする（＝画面上では逆回転）。
    /// gyroZ は rad/s（反時計回り正）。画面の回転は時計回り正なので、そのまま加算すると「取り残し」になる。
    public static func stepTwist(_ t: Twist, gyroZ: Double, config c: TwistConfig, dt: Double, subStep: Double) -> Twist {
        let w = 2 * Double.pi * c.freqHz
        let k = w * w
        let damp = 2 * c.damping * w
        let spin = gyroZ * 180 / Double.pi
        var deg = t.deg, vel = t.vel
        var remaining = dt
        while remaining > 1e-6 {
            let h = remaining < subStep ? remaining : subStep
            remaining -= h
            vel += (-k * deg - damp * vel) * h
            deg += (vel + spin * c.coupling) * h
            if deg > c.maxDeg {
                deg = c.maxDeg
                if vel > 0 { vel = 0 }
            } else if deg < -c.maxDeg {
                deg = -c.maxDeg
                if vel < 0 { vel = 0 }
            }
        }
        return Twist(deg: deg, vel: vel)
    }

    /// 目を回す度合いを蓄積する。回し続ける・揺らし続けると上がり、放っておくと下がる。
    /// しきい値を超えた瞬間だけ triggered=true（下がるまで再発火しない＝ヒステリシス）。
    public static func stepDizzy(_ d: DizzyState, gyroMag: Double, accMag: Double, dt: Double, params p: DizzyParams) -> (state: DizzyState, triggered: Bool) {
        let acc = accMag > p.accDeadZone ? accMag - p.accDeadZone : 0
        var level = d.level + (gyroMag * p.gyroGain + acc * p.accGain - p.decayPerSec) * dt
        if level < 0 { level = 0 }
        if level > p.max { level = p.max }
        var fired = d.fired
        var triggered = false
        if !fired && level >= p.threshold {
            fired = true
            triggered = true
        } else if fired && level < p.resetBelow {
            fired = false
        }
        return (DizzyState(level: level, fired: fired), triggered)
    }

    /// 速度から、傾き(deg)と伸び縮み(sx, sy)を作る。W は顔の幅
    public static func pose(_ s: Spring2D, width w: Double, leanPerSpeed: Double, squashPerSpeed: Double, maxSquash: Double) -> BodyPose {
        let vx = s.vx / w
        let vy = s.vy / w
        let lean = Swift.max(-12, Swift.min(12, vx * leanPerSpeed))
        // 動いている方向に伸びる（ゼリーのように）
        let st = Swift.max(-maxSquash, Swift.min(maxSquash, (abs(vy) - abs(vx)) * squashPerSpeed))
        let sy = 1 + st
        return BodyPose(lean: lean, sx: 1 / sy, sy: sy)
    }
}
