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
    case neutral, joy, question, surprise, anger, confusion, sleepy, relief, eating, dizzy
}

/// センサー（またはデバッグ画面）から推定される動きイベント
public enum MotionEvent: String, Codable, Sendable, CaseIterable {
    case still, placed, lightShake, strongShake, lift, tilt, spin
}

/// AL!VE にとっての「上」（端末をどう回したか）
public enum FaceOrientation: String, Codable, Sendable, CaseIterable {
    case portrait, left, right, upsideDown
}

/// 集中セッションとの関係（AL!VE から見た状態）
public enum FocusMode: String, Codable, Sendable {
    case off, study, rest, paused
}

public enum HapticPattern: String, Codable, Sendable, CaseIterable {
    case surprise, anger, joy, question, confusion, relief, eating, dizzy, tap
}

public enum SoundName: String, Codable, Sendable, CaseIterable {
    case surprise, anger, joy, question, confusion, yawn, relief, chomp, dizzy
}

/// reducer が返す副作用。実行は呼び出し側（AliveEngine）が行う。
public enum AliveEffect: Equatable, Sendable {
    case haptic(HapticPattern)
    case sound(SoundName)
    case sleepStart(at: Ms)
    case sleepEnd(at: Ms)
    case wokenUp(at: Ms)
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
    public var focus: FocusMode = .off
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
    public var isFocusing: Bool { focus == .study || focus == .rest }
}

/// 経過時間しきい値（ms）。設定・デバッグで短縮できる
public struct AliveTimings: Equatable, Sendable {
    public var stillToDrowsyMs: Ms
    public var drowsyToLightMs: Ms
    public var lightToDeepMs: Ms
    /// 起こされた後、置き直して眠り直すまで（短め）
    public var resleepMs: Ms
    /// 自発的な眠気の間隔
    public var spontaneousDrowsyMs: Ms
    /// 集中セッション中の寝かしつけ（短め）
    public var focusStillToSleepMs: Ms

    public init(stillToDrowsyMs: Ms, drowsyToLightMs: Ms, lightToDeepMs: Ms, resleepMs: Ms, spontaneousDrowsyMs: Ms, focusStillToSleepMs: Ms) {
        self.stillToDrowsyMs = stillToDrowsyMs
        self.drowsyToLightMs = drowsyToLightMs
        self.lightToDeepMs = lightToDeepMs
        self.resleepMs = resleepMs
        self.spontaneousDrowsyMs = spontaneousDrowsyMs
        self.focusStillToSleepMs = focusStillToSleepMs
    }
}

public enum ForceTarget: String, Sendable {
    case drowsy, sleep, deep, wake
}

public enum SessionKind: String, Codable, Sendable {
    case study, rest
}

/// AL!VE に届くすべての出来事。センサー・タップ・声・デバッグ画面・集中画面から同じ経路で入る。
public enum AliveEvent: Equatable, Sendable {
    case tick
    case motion(MotionEvent)
    case touch
    /// 声で呼ばれた（眠っていれば優しく起きる。怒らない）
    case voiceCall
    case force(ForceTarget)
    case express(Emotion)
    case fed
    case reward(amount: Int)
    case sessionStart(SessionKind)
    case sessionPause
    case sessionResume(SessionKind)
    case sessionEnd(completed: Bool)
    case appBackground
    case appForeground
    case orient(FaceOrientation)
}

// MARK: - 育成

public struct PetState: Codable, Equatable, Sendable {
    /// 満腹度 0...100
    public var satiety: Double
    /// 機嫌 0...100
    public var mood: Double
    /// 愛着度 0...100
    public var affection: Double
    /// 累計で食べた「!」
    public var totalEaten: Int
    /// 最後に満腹度の自然減少を計算した時刻
    public var lastDecayAt: Ms

    public init(now: Ms) {
        satiety = 60
        mood = 60
        affection = 10
        totalEaten = 0
        lastDecayAt = now
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PetState(now: nowMs())
        satiety = c.value(.satiety, default: d.satiety)
        mood = c.value(.mood, default: d.mood)
        affection = c.value(.affection, default: d.affection)
        totalEaten = c.value(.totalEaten, default: d.totalEaten)
        lastDecayAt = c.value(.lastDecayAt, default: d.lastDecayAt)
    }
}

// MARK: - 生命エネルギー「!」

public enum RewardReason: String, Codable, Sendable {
    case studyBlock, sessionGoal, taskFirstComplete, dailyAllTasks, debug
}

public struct RewardEntry: Codable, Equatable, Sendable, Identifiable {
    /// 一意ID。同じIDは二度と付与されない
    public var id: String
    public var amount: Int
    public var reason: RewardReason
    public var at: Ms

    public init(id: String, amount: Int, reason: RewardReason, at: Ms) {
        self.id = id
        self.amount = amount
        self.reason = reason
        self.at = at
    }
}

public struct EnergyState: Codable, Equatable, Sendable {
    public var balance: Int = 0
    public var totalEarned: Int = 0
    public var ledger: [RewardEntry] = []
    public var grantedIds: Set<String> = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        balance = c.value(.balance, default: 0)
        totalEarned = c.value(.totalEarned, default: 0)
        ledger = c.value(.ledger, default: [])
        grantedIds = c.value(.grantedIds, default: [])
    }
}

// MARK: - タスク
// Swift の並行処理の `Task` と名前がぶつからないよう TaskItem にしている。

public struct TaskItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var done: Bool
    public var createdAt: Ms
    public var completedAt: Ms?
    /// 初めて完了した時刻（取り消しても残る）
    public var firstCompletedAt: Ms?

    public init(id: String, title: String, done: Bool, createdAt: Ms, completedAt: Ms?, firstCompletedAt: Ms?) {
        self.id = id
        self.title = title
        self.done = done
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.firstCompletedAt = firstCompletedAt
    }
}

// MARK: - 集中セッション

public struct ActiveSession: Codable, Equatable, Sendable {
    public var id: String
    public var kind: SessionKind
    public var plannedMs: Ms
    public var startAt: Ms
    /// 一時停止中ならその開始時刻
    public var pausedAt: Ms?
    public var pausedTotalMs: Ms
    public var taskId: String?
    /// セッション中に AL!VE が起こされた回数
    public var wakeUps: Int
}

public struct SessionRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: SessionKind
    public var plannedMs: Ms
    public var startAt: Ms
    public var endAt: Ms
    public var effectiveMs: Ms
    public var completed: Bool
    public var taskId: String?
    public var wakeUps: Int
}

// MARK: - 記録

public struct DailyAliveRecord: Codable, Equatable, Sendable {
    public var sleepMs: Ms = 0
    public var wakeUps: Int = 0
    public init(sleepMs: Ms = 0, wakeUps: Int = 0) {
        self.sleepMs = sleepMs
        self.wakeUps = wakeUps
    }
}

// MARK: - 設定

public enum Sensitivity: String, Codable, Sendable, CaseIterable {
    case low, medium, high

    /// しきい値倍率（小さいほど敏感）
    public var factor: Double {
        switch self {
        case .low: return 1.5
        case .medium: return 1
        case .high: return 0.7
        }
    }

    public var label: String {
        switch self {
        case .low: return "鈍感"
        case .medium: return "ふつう"
        case .high: return "敏感"
        }
    }
}

public struct Settings: Codable, Equatable, Sendable {
    public var soundEnabled = true
    /// 0...1
    public var volume: Double = 0.7
    public var hapticsEnabled = true
    public var sensitivity: Sensitivity = .medium
    /// 自発的な眠気の間隔（分）
    public var drowsyIntervalMin: Int = 25
    /// 集中時間の初期値（分）
    public var defaultFocusMin: Int = 25
    /// ホーム画面でも自動ロックを抑止する（机の上で眠らせる体験のため）
    public var keepAwakeOnHome = true
    /// 眠っている間だけマイクで呼びかけを待つ（初期値 OFF。ユーザが明示的に ON にする）
    public var voiceWakeEnabled = false
    /// デバッグ用：時間経過を何倍速にするか（DEBUG ビルドのみ有効）
    public var debugTimeScale: Double = 1

    public init() {}

    /// 欠けた・型の違うフィールドは初期値で補う（旧版データ・破損対策）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        soundEnabled = c.value(.soundEnabled, default: d.soundEnabled)
        volume = c.value(.volume, default: d.volume)
        hapticsEnabled = c.value(.hapticsEnabled, default: d.hapticsEnabled)
        sensitivity = c.value(.sensitivity, default: d.sensitivity)
        drowsyIntervalMin = c.value(.drowsyIntervalMin, default: d.drowsyIntervalMin)
        defaultFocusMin = c.value(.defaultFocusMin, default: d.defaultFocusMin)
        keepAwakeOnHome = c.value(.keepAwakeOnHome, default: d.keepAwakeOnHome)
        voiceWakeEnabled = c.value(.voiceWakeEnabled, default: d.voiceWakeEnabled)
        debugTimeScale = c.value(.debugTimeScale, default: d.debugTimeScale)
    }
}

extension KeyedDecodingContainer {
    /// 値が無い・壊れている場合は既定値を返す
    public func value<T: Decodable>(_ key: Key, default fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}
