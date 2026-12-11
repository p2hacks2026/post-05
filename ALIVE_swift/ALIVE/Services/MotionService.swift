import CoreMotion
import AliveCore

/// Core Motion の購読。アプリ全体で CMMotionManager を1つだけ持ち（Apple の推奨）、
///   - MotionClassifier（持ち上げ・揺れ・設置などのイベント判定）
///   - OrientationTracker（AL!VE が起き直る向き）
///   - BodyPhysics（仮想的な身体。latest を毎フレーム読む）
/// の3つに同じデータを配る。
@MainActor
final class MotionService {
    var onEvent: (@MainActor (MotionEvent) -> Void)?
    var onOrientation: (@MainActor (FaceOrientation) -> Void)?

    /// 物理演算用の最新値（画面の顔が毎フレーム読む）
    private(set) var latest: CMDeviceMotion?

    var available: Bool { manager.isDeviceMotionAvailable }

    private let manager = CMMotionManager()
    private let classifier: MotionClassifier
    private let orientation = OrientationTracker()
    private let muteGuard: SelfMotionGuard
    private let config = MotionConfig.standard

    /// イベント判定の間隔 (ms)。Expo 版の調整値（50ms）に合わせて間引く
    private var classifyIntervalMs: Ms
    private var lastClassifiedAt: Ms = 0
    /// 物理演算が動いている間はセンサーを 60Hz で回す
    private var physicsClients = 0
    private var asleep = false

    init(muteGuard: SelfMotionGuard) {
        self.muteGuard = muteGuard
        classifier = MotionClassifier(config: .standard)
        classifyIntervalMs = MotionConfig.standard.updateIntervalMs
    }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        applyInterval()
        // 重力の向きは端末基準でよいので参照座標系は既定のまま
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated {
                self?.handle(motion)
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        latest = nil
    }

    /// 眠っている間はサンプリングを落として省電力
    func setAsleep(_ v: Bool) {
        asleep = v
        classifyIntervalMs = v ? config.sleepingUpdateIntervalMs : config.updateIntervalMs
        applyInterval()
    }

    func physicsStarted() {
        physicsClients += 1
        applyInterval()
    }

    func physicsStopped() {
        physicsClients = max(0, physicsClients - 1)
        applyInterval()
    }

    /// バックグラウンド復帰時など：過去の状態を捨てる
    func reset() {
        classifier.reset()
        orientation.reset()
        lastClassifiedAt = 0
    }

    private func applyInterval() {
        let sec = physicsClients > 0 ? 1.0 / 60.0 : classifyIntervalMs / 1000
        manager.deviceMotionUpdateInterval = sec
    }

    private func handle(_ m: CMDeviceMotion) {
        latest = m
        let now = nowMs()
        guard now - lastClassifiedAt >= classifyIntervalMs * 0.9 else { return }
        lastClassifiedAt = now

        let sample = Self.sample(from: m, t: now)
        for e in classifier.process(sample, muted: muteGuard.isMuted(now: now)) {
            #if DEBUG
            // しきい値を実機で合わせるため、持ち上げと判定した理由を出す
            if e == .lift { print("[motion] lift: \(classifier.lastLiftReason ?? "?")") }
            if e == .strongShake { print("[motion] strong shake: \(classifier.lastStrongShakeReason ?? "?")") }
            #endif
            onEvent?(e)
        }
        // 向きは自分の振動の影響を受けにくい（重力成分を見る）のでミュート中も追う
        if let o = orientation.process(gx: sample.accG.x, gy: sample.accG.y, t: now) {
            onOrientation?(o)
        }
    }

    /// Core Motion（G 単位・rad/s）→ 判定ロジックの単位（m/s^2・deg/s）
    static func sample(from m: CMDeviceMotion, t: Ms) -> MotionSample {
        let G = MotionClassifier.gravity
        let ua = m.userAcceleration
        let g = m.gravity
        let r = m.rotationRate
        let toDeg = 180 / Double.pi
        return MotionSample(
            t: t,
            acc: Vec3(ua.x * G, ua.y * G, ua.z * G),
            accG: Vec3((g.x + ua.x) * G, (g.y + ua.y) * G, (g.z + ua.z) * G),
            rot: Vec3(r.x * toDeg, r.y * toDeg, r.z * toDeg),
            gravity: Vec3(g.x * G, g.y * G, g.z * G)
        )
    }
}
