import CoreMotion
import Observation
import QuartzCore
import AliveCore

/// 画面に出す身体の姿勢（pt・deg）
struct BodyOffsets: Equatable {
    var x: Double = 0
    var y: Double = 0
    var rot: Double = 0
    var sx: Double = 1
    var sy: Double = 1
    var eyeX: Double = 0
    var eyeY: Double = 0
}

/// 仮想的な身体を毎フレーム動かす。表示中の顔ごとに1つ持ち、画面から消えたら止める。
///
/// Core Motion の座標（x 右・y 上・z 画面の手前）を画面座標（x 右・y 下）に直して、
/// AliveCore の SpringBody に渡す。
///   gravity          … 重力の向き（G 単位）
///   userAcceleration … 端末自身の加速度（G 単位）。慣性力はその逆向き
///   rotationRate.z   … 画面に垂直な軸の回転（rad/s、反時計回り正）
@MainActor
@Observable
final class BodyPhysics {
    private(set) var offsets = BodyOffsets()

    @ObservationIgnored var asleep = false
    @ObservationIgnored var onDizzy: (@MainActor () -> Void)?

    private let config = PhysicsConfig.standard
    @ObservationIgnored private var width: Double = 300
    @ObservationIgnored private var eyeSize: Double = 60
    @ObservationIgnored private var body = Spring2D()
    @ObservationIgnored private var eyes = Spring2D()
    @ObservationIgnored private var twist = Twist()
    @ObservationIgnored private var dizzy = DizzyState()
    @ObservationIgnored private var pendingPoke: Double = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private weak var motion: MotionService?

    func start(motion: MotionService, width: Double, eyeSize: Double) {
        self.width = width
        self.eyeSize = eyeSize
        guard link == nil else { return }
        self.motion = motion
        motion.physicsStarted()
        let proxy = DisplayLinkProxy(self)
        let l = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        lastTimestamp = 0
    }

    /// 物理を止め、顔を中心に戻す
    func stop() {
        link?.invalidate()
        link = nil
        motion?.physicsStopped()
        motion = nil
        body = Spring2D()
        eyes = Spring2D()
        twist = Twist()
        dizzy = DizzyState()
        offsets = BodyOffsets()
    }

    /// タップしたときに顔を押し込む。strength は 1 が通常（寝起きは控えめ）
    func poke(strength: Double = 1) {
        pendingPoke = config.pokeSpeed * width * strength
    }

    fileprivate func step(timestamp: CFTimeInterval) {
        let raw = lastTimestamp == 0 ? 1.0 / 60 : timestamp - lastTimestamp
        lastTimestamp = timestamp
        let dt = min(raw, config.maxDt)
        guard dt > 0 else { return }

        let G = MotionClassifier.gravity
        var gx = 0.0, gy = 0.0, lx = 0.0, ly = 0.0, gz = 0.0
        var gyroMag = 0.0, accMag = 0.0
        if let m = motion?.latest {
            // 画面座標（x 右・y 下）。端末座標は y が上向きなので y を反転する
            gx = m.gravity.x * G
            gy = -m.gravity.y * G
            // 慣性力は端末の加速と逆向き
            lx = -m.userAcceleration.x * G
            ly = m.userAcceleration.y * G
            gz = m.rotationRate.z
            let r = m.rotationRate
            gyroMag = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
            let az = m.userAcceleration.z * G
            accMag = (lx * lx + ly * ly + az * az).squareRoot()
        }

        if pendingPoke != 0 {
            body.vy += pendingPoke
            pendingPoke = 0
        }

        let bodyParams = SpringParams(asleep ? config.bodyAsleep : config.body, width: width)
        var eyeParams = SpringParams(config.eyes, width: width)
        eyeParams.maxPt = min(eyeParams.maxPt, eyeSize * 0.55)

        body = SpringBody.step(body, bodyParams, gx: gx, gy: gy, lx: lx, ly: ly, dt: dt, subStep: config.subStep, wallBounce: config.wallBounce)
        eyes = SpringBody.step(eyes, eyeParams, gx: gx, gy: gy, lx: lx, ly: ly, dt: dt, subStep: config.subStep, wallBounce: config.wallBounce)
        twist = SpringBody.stepTwist(twist, gyroZ: gz, config: config.twist, dt: dt, subStep: config.subStep)

        if motion?.latest != nil {
            let r = SpringBody.stepDizzy(dizzy, gyroMag: gyroMag, accMag: accMag, dt: dt, params: config.dizzy)
            dizzy = r.state
            if r.triggered { onDizzy?() }
        }

        let pose = SpringBody.pose(body, width: width, leanPerSpeed: config.leanPerSpeed,
                                   squashPerSpeed: config.squashPerSpeed, maxSquash: config.maxSquash)
        offsets = BodyOffsets(
            x: body.x,
            y: body.y,
            rot: twist.deg + pose.lean,
            sx: pose.sx,
            sy: pose.sy,
            // 目は体の上でさらに遅れて揺れる（体との差分）
            eyeX: eyes.x - body.x * 0.5,
            eyeY: eyes.y - body.y * 0.5
        )
    }
}

/// CADisplayLink は target を強参照するので、弱参照の中継役をはさむ
private final class DisplayLinkProxy: NSObject {
    weak var target: BodyPhysics?

    init(_ target: BodyPhysics) {
        self.target = target
    }

    @objc func tick(_ link: CADisplayLink) {
        let ts = link.timestamp
        MainActor.assumeIsolated {
            target?.step(timestamp: ts)
        }
    }
}
