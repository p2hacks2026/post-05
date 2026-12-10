import Foundation

// MARK: - みんなで作業（近くの AL!VE 同士がつながり、そろって眠る）
//
// 仕様書にない機能（チームに確認する）。流れ：
//   1. 全員が端末を机に置いて 15 秒たつと、全員が同時にあくびをする（drowse）
//   2. さらに 15 秒で、全員が同時に眠る（sleep）。寝息の周期・深い眠りに移る時刻も全員で同じ
//   3. 誰かの AL!VE が起こされる・誰かが抜けると、ほかの全員が飛び起きる（alarm）
//
// 眠る時刻は「リーダー」（いちばん小さい ID の端末）が決めて全員に配る（FlockPlan）。
// 端末ごとに時計がずれているので、ClockSync でずれを測り、受け取った時刻を自分の時計に直してから使う。
// リーダーが抜けても、残った中でいちばん小さい ID の端末が引き継ぐ。

/// 端末どうしで送り合う、自分の AL!VE の様子（時刻は送り手の時計）
public struct FlockStatus: Codable, Equatable, Sendable {
    public var stage: SleepStage
    /// 机に置いて静かになった時刻。動いている間は nil
    public var stillSince: Ms?
    /// 寝息・いびきの周期の始まり（寝ているときだけ意味がある）
    public var epoch: Ms

    public init(stage: SleepStage, stillSince: Ms?, epoch: Ms) {
        self.stage = stage
        self.stillSince = stillSince
        self.epoch = epoch
    }

    public init(_ s: AliveState) {
        self.init(stage: s.sleep, stillSince: s.stillSince, epoch: s.sleepRhythmEpoch)
    }

    public var isAsleep: Bool { stage == .light || stage == .deep }

    /// 時刻を delta だけずらす（送り手の時計 → 自分の時計）
    public func shifted(by delta: Ms) -> FlockStatus {
        FlockStatus(stage: stage, stillSince: stillSince.map { $0 + delta }, epoch: epoch + delta)
    }
}

/// リーダーが決める「そろって眠る」予定（時刻は送り手の時計）
public struct FlockPlan: Codable, Equatable, Sendable {
    /// 同じ条件から作った予定は同じ ID になる（作り直しても、条件が変わらなければ送り直さない）
    public var id: String
    /// あくびをする時刻
    public var drowseAt: Ms
    /// 眠る時刻
    public var sleepAt: Ms
    /// 寝息の周期の始まり
    public var epoch: Ms
    /// 深い眠りに移る時刻
    public var deepAt: Ms
    /// この予定で眠る端末（まだ寝ていない全員）
    public var targets: [String]

    public init(id: String, drowseAt: Ms, sleepAt: Ms, epoch: Ms, deepAt: Ms, targets: [String]) {
        self.id = id
        self.drowseAt = drowseAt
        self.sleepAt = sleepAt
        self.epoch = epoch
        self.deepAt = deepAt
        self.targets = targets
    }

    public func shifted(by delta: Ms) -> FlockPlan {
        FlockPlan(id: id, drowseAt: drowseAt + delta, sleepAt: sleepAt + delta,
                  epoch: epoch + delta, deepAt: deepAt + delta, targets: targets)
    }
}

/// 端末どうしで送り合うメッセージ
public enum FlockMessage: Codable, Equatable, Sendable {
    /// つながった直後のあいさつ。name は AL!VE の名前（表示用）、token は距離を測るための鍵（UWB）
    case hello(name: String, token: Data?)
    /// あなたがすぐそば（30cm 以内）にいる、と測れた
    case near
    /// 自分が知っている仲間の一覧（仲間の仲間も仲間になる）
    case members([String])
    case status(FlockStatus)
    case plan(FlockPlan)
    case cancelPlan(id: String)
    /// 自分の AL!VE が起こされた
    case woke(name: String)
    /// みんなで作業するのをやめる・アプリを裏に回す
    case leaving(name: String)
    /// 時計のずれを測る（t0: 送り手の時刻、t1: 受け手の時刻）
    case ping(t0: Ms)
    case pong(t0: Ms, t1: Ms)
}

/// 仲間の様子（時刻は自分の時計に直してある）
public struct FlockMember: Equatable, Sendable {
    public var id: String
    public var status: FlockStatus

    public init(id: String, status: FlockStatus) {
        self.id = id
        self.status = status
    }
}

public enum Flock {
    /// 予定を配ってから、あくびまでに最低限あける時間（届くまでの余裕）
    public static let leadMs: Ms = 800
    /// すぐそばとみなす距離（m）。仮の値（ユーザが決定）。実機で調整する
    public static let nearDistance: Float = 0.30

    /// リーダー（眠る時刻を決める端末）。いちばん小さい ID
    public static func leader(of ids: [String]) -> String? { ids.min() }

    /// 全員（自分を含む）の様子から、そろって眠る予定を作る。今は眠れないなら nil。
    ///
    /// - まだ寝ていない全員が机に置かれていたら、最後に置かれた時刻から 15 秒であくび、さらに 15 秒で眠る
    /// - すでに寝ている仲間がいれば（途中で加わったとき）、その寝息の周期に合わせて眠る
    public static func plan(members: [FlockMember], now: Ms, timings: AliveTimings) -> FlockPlan? {
        guard members.count >= 2 else { return nil }
        let waking = members.filter { !$0.status.isAsleep }.sorted { $0.id < $1.id }
        guard !waking.isEmpty else { return nil }
        let placed = waking.compactMap(\.status.stillSince)
        guard placed.count == waking.count, let lastPlaced = placed.max() else { return nil }

        let drowseAt = Swift.max(lastPlaced + timings.stillToDrowsyMs, now + leadMs)
        let sleepAt = drowseAt + timings.drowsyToLightMs

        // 浅い眠りの仲間がいれば、その寝息の周期の切れ目で眠る（呼吸がそろう）
        let breath = AliveConfig.breathCycleMs
        var epoch = sleepAt
        if let light = members.filter({ $0.status.stage == .light }).min(by: { $0.id < $1.id }) {
            let grid = light.status.epoch
            let cycles = ((sleepAt - grid) / breath).rounded(.up)
            epoch = grid + Swift.max(0, cycles) * breath
        }
        // 寝息の切れ目ちょうどで深い眠りに移る（全員で同じ時刻になる）
        let deepAt = epoch + (timings.lightToDeepMs / breath).rounded(.up) * breath

        let targets = waking.map(\.id)
        return FlockPlan(id: "\(Int(lastPlaced))-\(targets.joined(separator: ","))",
                         drowseAt: drowseAt, sleepAt: sleepAt, epoch: epoch, deepAt: deepAt, targets: targets)
    }
}

// MARK: - 時計のずれ

/// 相手の時計と自分の時計のずれを測る（NTP と同じ考え方）。
///
///   自分 t0 に ping を送る → 相手 t1 に受け取って pong を返す → 自分 t3 に受け取る
///   ずれ = t1 - (t0 + t3) / 2   （行きと帰りにかかる時間が同じとみなす）
///
/// 往復に時間がかかったものほど誤差が大きいので、最近の測定のうち往復がいちばん短かったものを使う。
public struct ClockSync: Equatable, Sendable {
    public struct Sample: Equatable, Sendable {
        public var offset: Ms
        public var rtt: Ms
    }

    /// 覚えておく測定の数
    public static let keep = 8
    public private(set) var samples: [Sample] = []

    public init() {}

    public mutating func add(t0: Ms, t1: Ms, t3: Ms) {
        let rtt = t3 - t0
        guard rtt >= 0 else { return }
        samples.append(Sample(offset: t1 - (t0 + t3) / 2, rtt: rtt))
        if samples.count > Self.keep { samples.removeFirst(samples.count - Self.keep) }
    }

    /// 相手の時計 - 自分の時計。まだ測れていなければ nil
    public var offset: Ms? { samples.min { $0.rtt < $1.rtt }?.offset }

    /// 相手の時計の時刻を、自分の時計の時刻に直す（測れていなければそのまま）
    public func toLocal(_ remote: Ms) -> Ms { remote - (offset ?? 0) }
}
