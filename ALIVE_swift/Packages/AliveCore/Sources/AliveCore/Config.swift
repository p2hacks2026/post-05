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
    /// 手に持っている間の「弱く揺らす」: 揺れがこの強さを超え直すのが、heldShakeWindowMs のうちに heldShakePeaks 回
    public var heldShakeAcc: Double = 2.0
    public var heldShakeWindowMs: Ms = 800
    public var heldShakePeaks = 3
    /// 「強く揺らす」: 揺れが strongShakeAcc を超え直すのが、strongShakeWindowMs のうちに strongShakePeaks 回。
    /// 置いたときの「カタン」のような一度の衝撃では出さず、意図して強く振り続けたときだけ
    public var strongShakeWindowMs: Ms = 1000
    public var strongShakePeaks = 4
    /// 揺れと数えるには、最初と最後の超え直しがこれだけ離れている（一度の衝撃の細かい揺れ返しを数えない）
    public var shakeMinSpanMs: Ms = 300
    /// 強い揺れの強さ（m/s^2）
    public var strongShakeAcc: Double = 7
    /// 「強く揺らす」のもう1つの判定: 直近 strongSustainWindowMs のうち strongSustainRatio 以上の時間、
    /// 揺れが strongShakeAcc を超えていて、超えていた時間が shakeMinSpanMs 以上に広がっている。
    /// チョップのように弧を描いて振ると、振っている途中は遠心力、振り返しでは急な減速がかかり、
    /// 揺れの強さがほとんど下がらない（超え直しを数えられない）ため
    public var strongSustainWindowMs: Ms = 600
    public var strongSustainRatio: Double = 0.5
    /// 持ち上げ（手に持った）の判定。置いてある間は、加速の大きさだけでは判定しない
    /// （机を叩いた振動は強くても一瞬で、ほとんど回らず、置いた向きにぴったり戻るため）。
    /// ① 置いた向きから liftTiltDeg 以上傾いた状態が liftTiltHoldMs 続いたら持ち上げ
    public var liftTiltDeg: Double = 10
    public var liftTiltHoldMs: Ms = 300
    /// ② 直近 holdWindowMs のうち holdRatio 以上の時間、回転が holdGyro (deg/s) を超えていたら持ち上げ
    ///   （手は止まっていられないので、そっと水平に持ち上げても小さな回転が続く）
    public var holdGyro: Double = 4
    public var holdWindowMs: Ms = 1000
    public var holdRatio: Double = 0.7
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
        stillToDrowsyMs: 5 * TimeUnit.sec,
        drowsyToLightMs: 5 * TimeUnit.sec,
        lightToDeepMs: 3 * TimeUnit.min,
        spontaneousDrowsyMs: 25 * TimeUnit.min
    )

    /// 端末が横になってから AL!VE が起き直るまで (ms)
    public static let orientReactionAwakeMs: Ms = 750
    public static let orientReactionAsleepMs: Ms = 1600

    /// 名前で起こされて、閉じた目が開くまで。開ききったら喜ぶ（ユーザが決定）
    public static let slowWakeMs: Ms = 600
    /// なでられている間、ごく弱い振動（HapticPattern.pat）を出す間隔の下限
    public static let patIntervalMs: Ms = 250
    /// 最後のなでからこの時間たったら、なで終わったとする
    public static let strokeEndMs: Ms = 700
    /// 寝ているときに触られて、もぞもぞする間隔の下限（連打されても1秒に1回まで）
    public static let stirIntervalMs: Ms = 1000
    /// 連続タップ：この時間のうちに、この回数タップされたら怒る（ユーザが決定）
    public static let rapidTapWindowMs: Ms = 2 * TimeUnit.sec
    public static let rapidTapsToAnger = 5
    /// 寝息の1周期（浅い眠り）と、いびきの1周期（深い眠り。呼吸がさらに遅くなる）。音のファイルの長さと同じ
    public static let breathCycleMs: Ms = 4800
    public static let snoreCycleMs: Ms = 6000
    /// 深い眠りで触られたとき、いびきが止まっている時間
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
