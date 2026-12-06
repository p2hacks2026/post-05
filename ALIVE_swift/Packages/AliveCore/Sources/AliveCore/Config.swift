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
        spontaneousDrowsyMs: 25 * TimeUnit.min,
        focusStillToSleepMs: 4 * TimeUnit.sec
    )

    /// 端末が横になってから AL!VE が起き直るまで (ms)
    public static let orientReactionAwakeMs: Ms = 750
    public static let orientReactionAsleepMs: Ms = 1600

    /// 怒りっぽさの減衰（1秒あたり）
    public static let grumpinessDecayPerSec: Double = 0.5
    /// 起こされた直後、置かれると安心する猶予
    public static let reliefWindowMs: Ms = 60 * TimeUnit.sec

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
    case .eating: return 800
    case .dizzy: return 3200
    case .neutral: return 0
    }
}

// MARK: - 報酬ルール（仮）

public struct RewardRules: Sendable {
    public var studyBlockMs: Ms = 10 * TimeUnit.min
    public var perStudyBlock = 1
    public var taskFirstComplete = 1
    public var sessionGoal = 1
    public var dailyAllTasks = 3
    /// タスクの作成→完了→削除の繰り返しで稼げないよう、1日に報酬対象となるタスク数の上限
    public var maxTaskRewardsPerDay = 10

    public init() {}
    public static let standard = RewardRules()
}

// MARK: - 育成

public struct PetRules: Sendable {
    public var satietyPerFood: Double = 15
    public var moodPerFood: Double = 8
    public var affectionPerFood: Double = 3
    /// 満腹度が 1 減るまでの時間
    public var satietyDecayEveryMs: Ms = 12 * TimeUnit.min
    /// これ未満で「元気のない顔」。0 にはなるが死亡・苦痛は無い
    public var hungryThreshold: Double = 25
    public var fullThreshold: Double = 85

    public init() {}
    public static let standard = PetRules()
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

// MARK: - 選択肢・上限

public enum Options {
    public static let focusPresetsMin = [15, 25, 30, 60]
    public static let drowsyIntervalMin = [10, 25, 45, 60]
    public static let volumes: [Double] = [0.3, 0.5, 0.7, 1]
}

public enum Limits {
    public static let maxLedger = 500
    public static let maxSessions = 1000
    public static let maxTasks = 300
    public static let maxTaskTitle = 80
}
