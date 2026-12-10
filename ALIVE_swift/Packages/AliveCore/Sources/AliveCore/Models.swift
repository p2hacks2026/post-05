import Foundation

/// ミリ秒（UNIX 時刻 or 経過時間）。Expo 版と同じ単位で移植している。
public typealias Ms = Double

public func nowMs() -> Ms { Date().timeIntervalSince1970 * 1000 }

// MARK: - AL!VE 生命・感情

/// 睡眠の深さ（OS のスリープとは無関係なアプリ内状態）。
/// groggy は「寝起き」：起こされた直後のぼんやりした状態（起きている側に数える）
public enum SleepStage: String, Codable, Sendable {
    case awake, groggy, drowsy, light, deep
}

/// 一時的に表に出る感情
public enum Emotion: String, Codable, Sendable, CaseIterable {
    case neutral, joy, question, surprise, anger, confusion, sleepy, relief, dizzy
    /// なでられて、目を細めて嬉しそう
    case content
    /// 目を触られて、目と口をぎゅっと閉じる
    case squeeze
    /// 口を触られて、口を閉じて目を開く
    case mouthShut
    /// 仲間とつながって喜ぶ（顔は喜びと同じ。記号は「!」の代わりに、輪が絡み合った鎖）
    case linked
}

/// 画面のどこを触ったか（顔の部位）
public enum TouchPart: String, Codable, Sendable, CaseIterable {
    /// 目と口以外（顔の外も含む）
    case body
    case eyes
    case mouth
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
    /// 寝起きの、小さな声のぼんやりした返事
    case mumble
}

/// 表情（感情）とは別に、顔に一度だけさせる動き。状態は変えず、見た目だけ。
public enum FaceCue: String, Codable, Sendable, CaseIterable {
    /// 目をぱちくりさせる（持ち上げられた・眠気が覚めた）
    case blink
    /// きょろきょろと声の主を探す
    case lookAround
    /// 閉じた目がゆっくり開く（名前を呼ばれて起きる）
    case slowWake
    /// 寝たまま、片目がうっすら開きかけて閉じる
    case peekEye
    /// 寝たまま、もぞもぞと体を動かす
    case wiggle
    /// 寝返りを打つ（寝ている間、一定の間隔で）
    case rollOver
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
    /// 最後に寝ている状態から起きた（寝起きになった）時刻
    public var wokeAt: Ms = -.infinity
    /// 最後に持ち上げるなどして無理に起こされた時刻（何度も起こされたら怒る）
    public var lastRudeWakeAt: Ms = -.infinity
    /// 深い眠りのときに、最後に名前を呼ばれた（まだ起きていない）時刻。続けてもう一度呼ばれたら起きる
    public var lastDeepCallAt: Ms = -.infinity
    /// 寝息・いびきの周期が始まった時刻（呼吸の動き・音・Zzz をこれにそろえる）
    public var sleepRhythmEpoch: Ms = 0
    /// この時刻まではいびきが止まっている（強く揺らされた・名前を呼ばれた）。0 なら止まっていない
    public var snoreQuietUntil: Ms = 0
    /// 浅い眠りから深い眠りに移る時刻（寝息の1回分が終わる切れ目）。0 なら予定なし。
    /// 音と顔は、この時刻ちょうどに寝息からいびきへ切り替える
    public var deepAt: Ms = 0
    /// 次に寝返りを打つ時刻。0 なら予定なし
    public var nextRollAt: Ms = 0
    /// 眠そうなときに揺られた・なでられた・目を触られたあと、眠りに落ちる時刻。0 なら予定なし
    public var cradleSleepAt: Ms = 0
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
    /// 直近のタップの時刻（連続タップで怒る判定）
    public var recentTaps: [Ms] = []
    /// 顔に一度だけさせる動き。cueSeq が変わったら、顔は cue の動きをする
    public var cue: FaceCue?
    public var cueSeq = 0
    /// みんなで作業している（近くの AL!VE とつながっている）。
    /// この間は、ひとりで眠くなる・眠る流れを止め、みんなで決めた時刻にそろって眠る（GroupSignal）
    public var inGroup = false
    /// 仲間を探している（「近くの AL!VE を探す」が ON で、まだ仲間がいない）。
    /// この間は起きたまま、何にも反応せず、眠くもならない
    public var searching = false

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
    /// 画面をタップした（どの部位か）
    case touch(TouchPart)
    /// 顔をなでている（指を動かしている間、一定の距離ごとに届く）
    case stroke
    case appBackground
    case appForeground
    case orient(FaceOrientation)
    /// 登録した名前で呼ばれた（音声認識。判定はアプリ側で NameMatcher を使う）
    case calledByName
    /// みんなで作業しているときの合図（つながった・そろって眠る・誰かが起こされた など）
    case group(GroupSignal)
}

/// みんなで作業しているときに、ほかの AL!VE とのやりとりから届く合図。
/// 時刻はすべてこの端末の時計に直してある
public enum GroupSignal: Equatable, Sendable {
    /// 近くの AL!VE とつながって、みんなで作業し始めた（最初の1台とつながったとき）
    case joined
    /// 最後の1台とのつながりが切れて、ひとりに戻った
    case left
    /// 仲間を探し始めた・やめた（true で、寝ていれば起きる）
    case searching(Bool)
    /// 新しい仲間とつながった（起きていれば、鎖を出して喜ぶ）
    case met
    /// みんなでそろって、あくびをして眠そうになる
    case drowse
    /// みんなでそろって眠る。epoch は寝息の周期の始まり、deepAt は深い眠りに移る時刻（全員で同じ）
    case sleep(epoch: Ms, deepAt: Ms)
    /// 仲間の誰かが起こされた・抜けた：飛び起きて、きょろきょろする
    case alarm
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
