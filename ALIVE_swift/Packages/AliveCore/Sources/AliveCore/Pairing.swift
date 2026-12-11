import Foundation

// MARK: - みんなで作業：名前を浮かべて、お互いにタップしてつながる
//
// 仕様書にない（ユーザが決定。チームに確認する）。
//   - 1m 以内にいる「探している」人のニックネームと AL!VE の名前が、顔のまわりに浮かぶ（近い順に 4 人まで）
//   - 名前をタップすると光って相手を待つ。相手も自分の名前をタップしたら仲間になる
//   - 相手が自分の名前をタップすると、自分の画面でもその人の名前がふわっと光る
//   - 30 秒たっても相手がタップし返さなければ、待つのをやめる
//   - グループができたら名前は浮かべない。あとから加わりたい人にタップされたときだけ、その人の名前を薄く浮かべる
//   - 4 人そろったら、何も浮かべない
//
// ここは通信をしない。誰が近くにいて、誰が誰をタップしたかを覚えて、何を浮かべるかを決めるだけ。

/// 近くにいる、まだ仲間でない相手
public struct PairingCandidate: Equatable, Sendable {
    public var id: String
    public var nickname = ""
    public var name = ""
    /// こちらで測った距離（m）。まだ測れていなければ nil
    public var distance: Float?
    /// 相手が名前を送ってきた（相手の側で、こちらを 1m 以内と測れた）
    public var introduced = false
    /// 相手がこちらの名前をタップした時刻
    public var theirRequestAt: Ms?
    /// こちらが相手の名前をタップした時刻
    public var myRequestAt: Ms?

    public init(id: String) { self.id = id }
}

/// 顔のまわりに浮かべる名前
public struct PairingBubble: Equatable, Sendable, Identifiable {
    public var id: String
    public var nickname: String
    public var name: String
    /// こちらがタップして、相手を待っている（光る）
    public var mine: Bool
    /// 相手がこちらの名前をタップしている（ふわっと光る）
    public var theirs: Bool
    /// 仲間がいるときに、加わりたい人として薄く浮かべる
    public var faint: Bool

    public init(id: String, nickname: String, name: String, mine: Bool, theirs: Bool, faint: Bool) {
        self.id = id
        self.nickname = nickname
        self.name = name
        self.mine = mine
        self.theirs = theirs
        self.faint = faint
    }
}

public struct PairingBook: Equatable, Sendable {
    public enum TapResult: Equatable, Sendable {
        /// 相手を待ち始める（request を送る）
        case request
        /// 待つのをやめる（cancelRequest を送る）
        case cancel
        /// 相手もこちらをタップしていたので、仲間にする（accept を送る）
        case accept
        /// 浮かんでいない名前だった
        case ignored
    }

    public private(set) var candidates: [String: PairingCandidate] = [:]

    public init() {}

    // MARK: 相手の様子

    public mutating func setDistance(_ id: String, _ d: Float) {
        candidates[id, default: PairingCandidate(id: id)].distance = d
    }

    /// 相手から名前が届いた
    public mutating func introduce(_ id: String, nickname: String, name: String) {
        var c = candidates[id, default: PairingCandidate(id: id)]
        c.nickname = nickname
        c.name = name
        c.introduced = true
        candidates[id] = c
    }

    /// 相手が離れた（名前を消す。タップも取り消す）
    public mutating func away(_ id: String) {
        guard var c = candidates[id] else { return }
        c.introduced = false
        c.theirRequestAt = nil
        candidates[id] = c
    }

    /// 切れた・仲間になった
    public mutating func remove(_ id: String) {
        candidates[id] = nil
    }

    public mutating func removeAll() {
        candidates = [:]
    }

    /// 相手がこちらの名前をタップした（名前を送ってきていない相手からのものは受けない）
    public mutating func receiveRequest(_ id: String, now: Ms) {
        guard candidates[id]?.introduced == true else { return }
        candidates[id]?.theirRequestAt = now
    }

    public mutating func receiveCancel(_ id: String) {
        candidates[id]?.theirRequestAt = nil
    }

    // MARK: タップ

    /// 浮かんでいる名前をタップした
    public mutating func tap(_ id: String, now: Ms) -> TapResult {
        guard var c = candidates[id], c.introduced else { return .ignored }
        defer { candidates[id] = c }
        if isActive(c.theirRequestAt, now) {
            c.theirRequestAt = nil
            c.myRequestAt = nil
            return .accept
        }
        if isActive(c.myRequestAt, now) {
            c.myRequestAt = nil
            return .cancel
        }
        c.myRequestAt = now
        return .request
    }

    /// こちらがタップして待っているか
    public func isWaiting(for id: String, now: Ms) -> Bool {
        isActive(candidates[id]?.myRequestAt, now)
    }

    /// 待っているのを全部やめる（ほかの人と仲間になった）。やめた相手を返す
    public mutating func cancelAllMine() -> [String] {
        var ids: [String] = []
        for (id, c) in candidates where c.myRequestAt != nil {
            candidates[id]?.myRequestAt = nil
            ids.append(id)
        }
        return ids.sorted()
    }

    /// 時間切れのタップを消す。こちらが待つのをやめた相手（cancelRequest を送る）を返す
    public mutating func expire(now: Ms) -> [String] {
        var mine: [String] = []
        for (id, c) in candidates {
            if let t = c.myRequestAt, !isActive(t, now) {
                candidates[id]?.myRequestAt = nil
                mine.append(id)
            }
            if let t = c.theirRequestAt, !isActive(t, now) {
                candidates[id]?.theirRequestAt = nil
            }
        }
        return mine.sorted()
    }

    // MARK: 浮かべる名前

    /// - inGroup: 仲間がいる（加わりたい人だけを薄く浮かべる）
    /// - full: グループがいっぱい（何も浮かべない）
    public func bubbles(inGroup: Bool, full: Bool, now: Ms) -> [PairingBubble] {
        guard !full else { return [] }
        let shown = candidates.values.filter { c in
            guard c.introduced else { return false }
            return inGroup ? isActive(c.theirRequestAt, now) : true
        }
        // 近い順（測れていない相手は後ろ）。同じなら ID 順で、並びがちらつかないようにする
        let sorted = shown.sorted { a, b in
            let da = a.distance ?? .infinity, db = b.distance ?? .infinity
            return da != db ? da < db : a.id < b.id
        }
        return sorted.prefix(Flock.maxBubbles).map { c in
            PairingBubble(id: c.id, nickname: Flock.short(c.nickname), name: Flock.short(c.name),
                          mine: isActive(c.myRequestAt, now), theirs: isActive(c.theirRequestAt, now),
                          faint: inGroup)
        }
    }

    private func isActive(_ t: Ms?, _ now: Ms) -> Bool {
        guard let t else { return false }
        return now - t < Flock.requestMs
    }
}
