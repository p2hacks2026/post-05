import Foundation

public enum TimeUnit {
    public static let sec: Ms = 1000
    public static let min: Ms = 60 * sec
}

/// センサー判定パラメータ。実機で調整しやすいよう全てここに集約する。
/// 加速度は m/s^2、角速度は deg/s。
public struct MotionConfig: Sendable {
    /// 起きている間のセンサー判定の間隔 (ms)
    public var updateIntervalMs: Ms = 50
    /// 眠っている間の判定間隔 (ms)。持ち上げ検知に必要な最低限
    public var sleepingUpdateIntervalMs: Ms = 80
    /// 動的加速度の指数移動平均係数
    public var emaAlpha: Double = 0.35
    /// この値未満なら「静か」
    public var stillAcc: Double = 0.18
    public var stillGyro: Double = 10
    /// 静かな状態がこの時間続いたら「静止」確定
    public var stillConfirmMs: Ms = 1500
    /// 平置き判定：重力ベクトルのうち画面法線方向の割合
    public var flatRatio: Double = 0.9
    /// 軽い揺れ（ピーク）
    public var lightShakeAcc: Double = 0.7
    /// 強い揺れ（ピーク）
    public var strongShakeAcc: Double = 7
    /// 持ち上げ：重力方向の加速度
    public var liftVerticalAcc: Double = 1.1
    /// 持ち上げ：静止時の姿勢からの傾き変化 (deg)
    public var liftTiltDeg: Double = 22
    /// 軽い揺れが続いた場合は持ち上げとみなす (ms)
    public var sustainedMoveToLiftMs: Ms = 600
    /// 手に持っている間の傾き検知 (deg / 窓)
    public var tiltDeg: Double = 35
    public var tiltWindowMs: Ms = 600
    /// 同じイベントの再発火を抑えるクールダウン (ms)
    public var cooldownMs: [MotionEvent: Ms] = [.lightShake: 1500, .strongShake: 1200, .lift: 2500, .tilt: 3000]
    /// AL!VE 自身の振動・音の後、センサー判定を止める余白 (ms)
    public var selfMuteMarginMs: Ms = 350

    public init() {}
    public static let standard = MotionConfig()
}

public enum AliveConfig {
    public static let timings = AliveTimings(
        stillToDrowsyMs: 15 * TimeUnit.sec,
        drowsyToLightMs: 15 * TimeUnit.sec,
        lightToDeepMs: 3 * TimeUnit.min,
        resleepMs: 6 * TimeUnit.sec,
        spontaneousDrowsyMs: 25 * TimeUnit.min
    )

    /// 端末が横になってから AL!VE が起き直るまで (ms)
    public static let orientReactionAwakeMs: Ms = 750
    public static let orientReactionAsleepMs: Ms = 1600

    /// 寝起きから、目がぱっちり開いて通常に戻るまで（ユーザが決定）
    public static let groggyMs: Ms = 20 * TimeUnit.sec
    /// 起きてからこの時間のうちに置かれたら、早めに眠くなる
    public static let earlyDozeWindowMs: Ms = 60 * TimeUnit.sec
    /// 前に無理に起こされてからこの時間のうちに、また持ち上げて起こすと怒る（2回目から。ユーザが決定）
    public static let rudeWakeAngerWindowMs: Ms = 10 * TimeUnit.min
    /// 眠そうなときに揺られてから、眠りに落ちるまで
    public static let cradleToSleepMs: Ms = 4 * TimeUnit.sec
    /// 浅い眠りで弱く揺らしたとき、片目がうっすら開きかける確率
    public static let peekEyeChance: Double = 0.35
    /// 連続タップ：この時間のうちに、この回数タップされたら怒る（ユーザが決定）
    public static let rapidTapWindowMs: Ms = 2 * TimeUnit.sec
    public static let rapidTapsToAnger = 5
    /// 寝起きは機嫌が悪く、少ない回数で怒る
    public static let rapidTapsToAngerGroggy = 3
    /// 眠そうなときになでられて・目を触られてから、眠りに落ちるまで
    public static let soothedToSleepMs: Ms = 6 * TimeUnit.sec
    /// 深い眠りでは、名前を1回呼んでも起きない。この時間のうちにもう一度呼ばれたら起きる（ユーザが決定）
    public static let deepSleepRecallWindowMs: Ms = 30 * TimeUnit.sec
    /// 寝息の1周期（浅い眠り）と、いびきの1周期（深い眠り。呼吸がさらに遅くなる）。音のファイルの長さと同じ
    public static let breathCycleMs: Ms = 4800
    public static let snoreCycleMs: Ms = 6000
    /// 深い眠りで強く揺らされた・名前を呼ばれたとき、いびきが止まっている時間
    public static let snoreQuietMs: Ms = 2500
    /// 寝ている間に寝返りを打つ間隔（±15% の揺らぎ）
    public static let rollOverMs: Ms = 45 * TimeUnit.sec
    /// 名前を呼ばれて、声の主を探してから返事をするまで（体ごと左・右・左と見回して、正面に戻る）
    public static let lookAroundMs: Ms = 1300

    /// 起きている／眠っている間の TICK 間隔 (秒)
    public static let tickAwakeSec: Double = 0.4
    public static let tickAsleepSec: Double = 1.0
}

/// 感情ごとの表示時間 (ms)
public func emotionDurationMs(_ e: Emotion) -> Ms {
    switch e {
    case .joy: return 2200
    case .question: return 2000
    case .surprise: return 900
    case .anger: return 2600
    case .confusion: return 1800
    case .sleepy: return 3500
    case .relief: return 2200
    case .dizzy: return 3200
    case .content: return 1600
    case .squeeze: return 1400
    case .mouthShut: return 1200
    case .linked: return 2200
    case .neutral: return 0
    }
}

// MARK: - 仮想的な身体

/// 長さは顔の幅 W に対する比率（pt = 比率 × W）、周波数は Hz、damping は減衰比 ζ。
/// gravity / inertia は「1G (9.81 m/s^2) の入力で静止したときに何 W ずれるか」。
public struct SpringConfig: Sendable {
    public var freqHz: Double
    public var damping: Double
    public var gravity: Double
    public var inertia: Double
    public var max: Double
}

public struct TwistConfig: Sendable {
    public var freqHz: Double
    public var damping: Double
    public var coupling: Double
    public var maxDeg: Double
}

public struct DizzyParams: Sendable {
    public var gyroGain: Double
    public var accGain: Double
    public var accDeadZone: Double
    public var decayPerSec: Double
    public var threshold: Double
    public var resetBelow: Double
    public var max: Double
}

public struct PhysicsConfig: Sendable {
    /// 1フレームの dt 上限（秒）。処理落ち時の発散を防ぐ
    public var maxDt: Double = 0.05
    /// 積分の内部ステップ（秒）
    public var subStep: Double = 0.008
    public var body = SpringConfig(freqHz: 2.2, damping: 0.18, gravity: 0.1, inertia: 0.06, max: 0.22)
    /// 眠っている間は力が抜けてふにゃっとする
    public var bodyAsleep = SpringConfig(freqHz: 1.2, damping: 0.12, gravity: 0.13, inertia: 0.08, max: 0.24)
    /// 目は軽く、減衰が小さい二次的な揺れ（目玉の慣性）
    public var eyes = SpringConfig(freqHz: 1.5, damping: 0.1, gravity: 0.06, inertia: 0.07, max: 0.11)
    /// 画面の端にぶつかったときの反発係数
    public var wallBounce: Double = 0.35
    /// ひねり：端末の回転に対して体が取り残される量と戻り
    public var twist = TwistConfig(freqHz: 1.6, damping: 0.22, coupling: 0.7, maxDeg: 25)
    /// 速度による傾き (deg / (W/s)) と伸び縮み
    public var leanPerSpeed: Double = 6
    public var squashPerSpeed: Double = 0.12
    public var maxSquash: Double = 0.12
    /// タップしたときに押し込む速度 (W/s)
    public var pokeSpeed: Double = 1.2
    /// 目を回す：回転 (rad/s) と揺れ (m/s^2) の蓄積
    public var dizzy = DizzyParams(gyroGain: 0.065, accGain: 0.05, accDeadZone: 1.0, decayPerSec: 0.18, threshold: 1, resetBelow: 0.3, max: 1.6)

    public init() {}
    public static let standard = PhysicsConfig()
}
