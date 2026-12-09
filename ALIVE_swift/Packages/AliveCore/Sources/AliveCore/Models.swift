import Foundation

/// ミリ秒（UNIX 時刻 or 経過時間）。Expo 版と同じ単位で移植している。
public typealias Ms = Double

public func nowMs() -> Ms { Date().timeIntervalSince1970 * 1000 }

// MARK: - AL!VE 生命・感情

/// 睡眠の深さ（OS のスリープとは無関係なアプリ内状態）
public enum SleepStage: String, Codable, Sendable {
    case awake, drowsy, light, deep
}

/// 一時的に表に出る感情
public enum Emotion: String, Codable, Sendable, CaseIterable {
    case neutral, joy, question, surprise, anger, confusion, sleepy, relief, dizzy
}

/// センサーから推定される動きイベント
public enum MotionEvent: String, Codable, Sendable, CaseIterable {
    case still, placed, lightShake, strongShake, lift, tilt, spin
}

/// AL!VE にとっての「上」（端末をどう回したか）
public enum FaceOrientation: String, Codable, Sendable, CaseIterable {
    case portrait, left, right, upsideDown
}

public enum HapticPattern: String, Codable, Sendable, CaseIterable {
    case surprise, anger, joy, question, confusion, relief, dizzy, tap
}

public enum SoundName: String, Codable, Sendable, CaseIterable {
    case surprise, anger, joy, question, confusion, yawn, relief, dizzy
}

/// reducer が返す副作用。実行は呼び出し側（AliveEngine）が行う。
public enum AliveEffect: Equatable, Sendable {
    case haptic(HapticPattern)
    case sound(SoundName)
}

public struct PendingReaction: Equatable, Sendable {
    public var emotion: Emotion
    public var at: Ms
    public var durationMs: Ms
    public var effects: [AliveEffect]

    public init(emotion: Emotion, at: Ms, durationMs: Ms, effects: [AliveEffect]) {
        self.emotion = emotion
        self.at = at
        self.durationMs = durationMs
        self.effects = effects
    }
}

public struct AliveState: Equatable, Sendable {
    public var sleep: SleepStage = .awake
    public var emotion: Emotion = .neutral
    /// emotion が neutral に戻る時刻。0 なら持続
    public var emotionUntil: Ms = 0
    /// 静止が始まった時刻。動いている間は nil
    public var stillSince: Ms?
    /// 最後に何かが起きた時刻（自発的な眠気の基準）
    public var lastActivityAt: Ms
    /// 浅い睡眠に入った時刻
    public var sleepStartedAt: Ms?
    /// 直近の起こされ具合 0...100（時間で減衰）
    public var grumpiness: Double = 0
    /// 最後に起こされた／乱暴にされた時刻
    public var lastDisturbAt: Ms = 0
    /// 自発的な眠気で眠くなっているか
    public var spontaneousDrowsy = false
    /// 少し遅れて出す反応（驚き→怒り など）
    public var pending: PendingReaction?
    /// アプリがバックグラウンドにある間 true
    public var suspended = false
    /// 起こされた後、まだ安心させてもらっていない
    public var needsComfort = false
    public var lastTickAt: Ms
    public var lastYawnAt: Ms = 0
    /// 顔が今向いている向き（表示）
    public var orientation: FaceOrientation = .portrait
    /// 端末の向き（感じ取った向き）。orientation はこれに少し遅れて追いつく
    public var orientTarget: FaceOrientation = .portrait
    /// orientation を orientTarget に合わせる時刻。0 なら予定なし
    public var orientChangeAt: Ms = 0

    public init(now: Ms) {
        lastActivityAt = now
        lastTickAt = now
    }

    public var isAsleep: Bool { sleep == .light || sleep == .deep }
}

/// 経過時間しきい値（ms）
public struct AliveTimings: Equatable, Sendable {
    public var stillToDrowsyMs: Ms
    public var drowsyToLightMs: Ms
    public var lightToDeepMs: Ms
    /// 起こされた後、置き直して眠り直すまで（短め）
    public var resleepMs: Ms
    /// 自発的な眠気の間隔
    public var spontaneousDrowsyMs: Ms

    public init(stillToDrowsyMs: Ms, drowsyToLightMs: Ms, lightToDeepMs: Ms, resleepMs: Ms, spontaneousDrowsyMs: Ms) {
        self.stillToDrowsyMs = stillToDrowsyMs
        self.drowsyToLightMs = drowsyToLightMs
        self.lightToDeepMs = lightToDeepMs
        self.resleepMs = resleepMs
        self.spontaneousDrowsyMs = spontaneousDrowsyMs
    }
}

/// AL!VE に届くすべての出来事。センサー・タップから同じ経路で入る。
public enum AliveEvent: Equatable, Sendable {
    case tick
    case motion(MotionEvent)
    case touch
    case appBackground
    case appForeground
    case orient(FaceOrientation)
    /// 登録した名前で呼ばれた（音声認識。判定はアプリ側で NameMatcher を使う）
    case calledByName
}

// MARK: - 設定

public struct Settings: Codable, Equatable, Sendable {
    /// 音声出力（鳴き声・効果音）
    public var soundEnabled = true
    /// 振動出力
    public var hapticsEnabled = true

    public init() {}

    /// 欠けた・型の違うフィールドは初期値で補う（旧版データ・破損対策）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        soundEnabled = c.value(.soundEnabled, default: d.soundEnabled)
        hapticsEnabled = c.value(.hapticsEnabled, default: d.hapticsEnabled)
    }
}

extension KeyedDecodingContainer {
    /// 値が無い・壊れている場合は既定値を返す
    public func value<T: Decodable>(_ key: Key, default fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}
