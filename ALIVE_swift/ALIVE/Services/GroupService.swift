import Foundation
import MultipeerConnectivity
import NearbyInteraction
import Observation
import AliveCore

/// みんなで作業する機能の通信（仕様書にない。チームに確認する）。
///
///   1. 設定画面の「近くの AL!VE を探す」を ON にした端末どうしが見つけ合い、つながる（MultipeerConnectivity）。
///      この時点では名前は送らず、距離を測るための鍵（UWB）だけを交換する
///   2. UWB（Nearby Interaction）で距離を測り、1m 以内に入った相手にだけ、ニックネームと AL!VE の名前を送る
///   3. 受け取った名前は顔のまわりに浮かぶ。お互いが相手の名前をタップしたら「仲間」になる（PairingBook）
///   4. 仲間の仲間も仲間になる（3人目は、グループの誰か1人の名前をタップし、その人がタップし返せば全員の仲間）
///   5. グループは自分を含めて4人まで。いっぱいになったら、ほかの人には名前を送らない
///
/// 人が多い場所でも全員とはつながらないよう、仲間でない相手とは同時に少しだけつなぎ、
/// しばらく近くに来ない相手とは切って、ほかの相手と入れ替える。
/// ON にしていない端末からは見えない。トグルはアプリを開き直すと OFF に戻る（保存しない）。
/// 時計のずれもここで測り（ClockSync）、受け取った時刻を自分の時計に直せるようにする。
/// 仲間との間で何をするか（そろって眠る・飛び起きる）は AliveEngine が決める。
@MainActor
@Observable
final class GroupService: NSObject {
    /// Bonjour のサービス名（Info.plist の NSBonjourServices と同じ）
    static let serviceType = "alive-group"
    /// 仲間でない相手と同時につなぐ数
    static let maxStrangers = 6
    /// 仲間でない相手が、この時間たっても 1m 以内に来なければ切って、ほかの相手と入れ替える
    static let strangerTimeoutMs: Ms = 20_000
    /// 入れ替えで切った相手と、つなぎ直さない時間
    static let cooldownMs: Ms = 60_000

    /// 何が起きて仲間が減ったか
    enum Removal {
        /// 相手が抜けると知らせてきた（トグルを OFF にした・アプリを裏に回した）
        case left
        /// 知らせなしに切れた（離れすぎた・アプリが止まった）
        case lost
        /// 自分がやめた
        case selfStopped
    }

    /// 「近くの AL!VE を探す」が ON か
    private(set) var searching = false
    /// 仲間の ID（自分は含まない）
    private(set) var members: [String] = []
    /// 仲間・近くの人の AL!VE の名前（知らせに出す）
    private(set) var names: [String: String] = [:]
    /// 仲間・近くの人のニックネーム（知らせで、誰の AL!VE かを示す）
    private(set) var nicknames: [String: String] = [:]
    /// 近くの人（浮かべる名前とタップ）
    private(set) var book = PairingBook()
    /// いまつながった相手の名前（浮かんでいた名前が、その場で光って消える）。seq はつながるたびに増える
    private(set) var farewell: (bubble: PairingBubble, seq: Int)?
    /// 浮かべる名前を決め直すための時刻（タップの時間切れを画面に伝える）
    private(set) var clock: Ms = nowMs()
    /// 開発中だけ：距離を確かめずに、つながった相手をすぐ 1m 以内とみなす（UWB が動かないシミュレータで試すため）
    var skipDistance = false {
        didSet { if skipDistance { for id in peers.keys where !members.contains(id) { measured(id, 0) } } }
    }

    /// この端末の ID（アプリを起動するたびに作り直す）
    let myID: String
    /// 自分の AL!VE の名前（相手の知らせ・浮かぶ名前に出る）
    @ObservationIgnored private(set) var myName = CallName.standard.display
    /// 自分のニックネーム（浮かぶ名前に出る）
    @ObservationIgnored private(set) var myNickname = ""

    @ObservationIgnored var onMemberAdded: (@MainActor (_ id: String) -> Void)?
    @ObservationIgnored var onMemberRemoved: (@MainActor (_ id: String, _ removal: Removal) -> Void)?
    /// 仲間から届いたメッセージ（様子・予定・起こされた など）
    @ObservationIgnored var onMessage: (@MainActor (_ id: String, _ message: FlockMessage) -> Void)?

    /// この端末で距離を測れるか（UWB があるか。iPhone 11 以降、SE と 16e を除く）
    static var canMeasureDistance: Bool {
        NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
    }

    /// グループがいっぱいか
    var isFull: Bool { members.count + 1 >= Flock.maxGroup }

    /// 顔のまわりに浮かべる名前
    var bubbles: [PairingBubble] {
        guard searching else { return [] }
        return book.bubbles(inGroup: !members.isEmpty, full: isFull, now: clock)
    }

    @ObservationIgnored private let peerID: MCPeerID
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    /// 見つかった端末（まだつないでいないものも含む）
    @ObservationIgnored private var found: [String: MCPeerID] = [:]
    /// 相手ごとのセッション（つないでいる途中のものも含む）。同じセッションに入れると8台までしか入らないため、相手ごとに分ける
    @ObservationIgnored private var sessions: [String: MCSession] = [:]
    /// つながっている端末（仲間とは限らない）と、つながった時刻
    @ObservationIgnored private var peers: [String: Ms] = [:]
    /// 距離を測るセッション（まだ仲間でない相手ごと）
    @ObservationIgnored private var distance: [String: NISession] = [:]
    @ObservationIgnored private var peerTokens: [String: NIDiscoveryToken] = [:]
    /// こちらから名前を送った相手（1m 以内と測れた）
    @ObservationIgnored private var introduced: Set<String> = []
    /// 入れ替えで切った相手と、つなぎ直してよい時刻
    @ObservationIgnored private var cooldown: [String: Ms] = [:]
    /// 仲間の誰かが「仲間だ」と言った相手（まだつながっていなければ、つながった時点で仲間にする）
    @ObservationIgnored private var vouched: Set<String> = []
    /// 抜けると知らせてきた相手（その後に切れても lost にしない）
    @ObservationIgnored private var leftIDs: Set<String> = []
    @ObservationIgnored private var clocks: [String: ClockSync] = [:]
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var houseTask: Task<Void, Never>?

    override init() {
        myID = String(UUID().uuidString.prefix(8)).lowercased()
        peerID = MCPeerID(displayName: myID)
        super.init()
    }

    // MARK: 外から呼ぶもの

    /// 設定画面のトグル
    func setSearching(_ on: Bool) {
        guard on != searching else { return }
        searching = on
        if on { start() } else { stop() }
    }

    /// アプリが裏に回る：仲間に知らせてから、通信を止める（トグルは ON のまま）
    func suspend() {
        guard searching, advertiser != nil else { return }
        stop()
    }

    /// アプリが前面に戻る：トグルが ON なら、また探し始める（仲間になるには、またタップし合う）
    func resume() {
        guard searching, advertiser == nil else { return }
        start()
    }

    /// ニックネーム・AL!VE の名前が変わった：名前を送ってある相手に送り直す
    func setProfile(nickname: String, name: String) {
        guard nickname != myNickname || name != myName else { return }
        myNickname = nickname
        myName = name
        let to = Array(introduced.union(members))
        if !to.isEmpty { send(.intro(nickname: nickname, name: name), to: to, mode: .reliable) }
    }

    /// 浮かんでいる名前をタップした
    func tap(_ id: String) {
        let now = nowMs()
        clock = now
        switch book.tap(id, now: now) {
        case .request:
            send(.request, to: [id], mode: .reliable)
        case .cancel:
            send(.cancelRequest, to: [id], mode: .reliable)
        case .accept:
            // 相手と自分で、上限を超えないか（相手はひとりのはず）
            guard !isFull else { return }
            // 相手が仲間の一覧を受け取れるよう、accept を先に送る
            send(.accept, to: [id], mode: .reliable)
            pair(id)
        case .ignored:
            break
        }
    }

    /// 仲間に送る（to を省くと仲間全員）
    func send(_ message: FlockMessage, to ids: [String]? = nil) {
        send(message, to: ids ?? members, mode: .reliable)
    }

    /// 相手の時計の時刻を、自分の時計に直す
    func toLocal(_ remote: Ms, from id: String) -> Ms {
        clocks[id]?.toLocal(remote) ?? remote
    }

    // MARK: 開始・停止

    private func start() {
        let adv = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: Self.serviceType)
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv
        let br = MCNearbyServiceBrowser(peer: peerID, serviceType: Self.serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br
        startPinging()
        startHousekeeping()
    }

    private func stop() {
        if !members.isEmpty {
            send(.leaving(name: myName))
        }
        // 待っていたタップは取り消す
        let waiting = book.cancelAllMine()
        if !waiting.isEmpty { send(.cancelRequest, to: waiting, mode: .reliable) }
        pingTask?.cancel()
        pingTask = nil
        houseTask?.cancel()
        houseTask = nil
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser = nil
        browser = nil
        for s in distance.values { s.invalidate() }
        distance = [:]
        peerTokens = [:]
        let old = members
        members = []
        book.removeAll()
        introduced = []
        cooldown = [:]
        vouched = []
        leftIDs = []
        clocks = [:]
        peers = [:]
        found = [:]
        // 抜けるという知らせが届くよう、少し待ってから切る
        let all = Array(sessions.values)
        sessions = [:]
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            for s in all { s.disconnect() }
        }
        for id in old { onMemberRemoved?(id, .selfStopped) }
    }

    // MARK: 送る

    private func send(_ message: FlockMessage, to ids: [String], mode: MCSessionSendDataMode) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        for id in ids {
            guard peers[id] != nil, let s = sessions[id] else { continue }
            try? s.send(data, toPeers: s.connectedPeers, with: mode)
        }
    }

    // MARK: 時計のずれ

    /// つながっている相手に、時計のずれを測る ping を送り続ける（最初は速く、その後はゆっくり）
    private func startPinging() {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                // 時刻をそろえる必要があるのは仲間だけ（仲間になりそうな相手も、つながった直後に測ってある）
                self.send(.ping(t0: nowMs()), to: self.members, mode: .unreliable)
                round += 1
                try? await Task.sleep(for: .milliseconds(round < 10 ? 300 : 4000))
            }
        }
    }

    // MARK: 見回り（タップの時間切れ・相手の入れ替え）

    private func startHousekeeping() {
        houseTask?.cancel()
        houseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.housekeep()
            }
        }
    }

    private func housekeep() {
        let now = nowMs()
        clock = now
        let expired = book.expire(now: now)
        if !expired.isEmpty { send(.cancelRequest, to: expired, mode: .reliable) }
        // しばらく近くに来ない相手とは切って、まだつないでいない相手と入れ替える
        let waiting = !isFull && found.keys.contains { id in
            sessions[id] == nil && isStranger(id) && (cooldown[id].map { now >= $0 } ?? true)
        }
        if waiting {
            for (id, since) in peers where isStranger(id) && now - since > Self.strangerTimeoutMs {
                let c = book.candidates[id]
                let near = introduced.contains(id) || c?.introduced == true
                let tapping = book.isWaiting(for: id, now: now) || c?.theirRequestAt != nil
                guard !near, !tapping else { continue }
                cooldown[id] = now + Self.cooldownMs
                drop(id)
            }
        }
        connectWaiting()
    }

    // MARK: つなぐ

    /// 仲間でも、仲間の仲間でもない相手
    private func isStranger(_ id: String) -> Bool {
        !members.contains(id) && !vouched.contains(id)
    }

    private var strangerCount: Int {
        sessions.keys.filter(isStranger).count
    }

    /// その相手とつないでよいか
    private func canConnect(_ id: String, now: Ms) -> Bool {
        guard advertiser != nil else { return false }
        if !isStranger(id) { return true }
        if isFull { return false }
        if let until = cooldown[id], now < until { return false }
        return strangerCount < Self.maxStrangers
    }

    /// 見つかっていて、まだつないでいない相手を誘う（両方から誘い合わないよう、ID の小さいほうだけが誘う）
    private func connectWaiting() {
        guard let browser else { return }
        let now = nowMs()
        // 仲間の仲間を先に
        let ids = found.keys.sorted { (!isStranger($0) ? 0 : 1, $0) < (!isStranger($1) ? 0 : 1, $1) }
        for id in ids where sessions[id] == nil && myID < id && canConnect(id, now: now) {
            guard let peer = found[id] else { continue }
            let s = makeSession(for: id)
            browser.invitePeer(peer, to: s, withContext: nil, timeout: 10)
        }
    }

    private func makeSession(for id: String) -> MCSession {
        let s = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        sessions[id] = s
        return s
    }

    /// 切る（仲間でない相手との入れ替え・グループがいっぱいになったとき）
    private func drop(_ id: String) {
        guard let s = sessions.removeValue(forKey: id) else { return }
        s.disconnect()
        cleanUp(id)
    }

    private func connected(_ id: String) {
        peers[id] = nowMs()
        // 距離を測る準備をして、鍵をあいさつに添える（名前はまだ送らない）
        var token: Data?
        if !skipDistance, Self.canMeasureDistance, !members.contains(id) {
            let ni = NISession()
            ni.delegate = self
            distance[id] = ni
            if let t = ni.discoveryToken {
                token = try? NSKeyedArchiver.archivedData(withRootObject: t, requiringSecureCoding: true)
            }
        }
        send(.hello(token: token), to: [id], mode: .reliable)
        // 相手のあいさつが先に届いていれば、すぐに測り始める
        runDistance(id)
        // 時計のずれをすぐに測る
        for i in 0..<5 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(80 * i))
                self?.send(.ping(t0: nowMs()), to: [id], mode: .unreliable)
            }
        }
        if vouched.contains(id) {
            pair(id)
        } else if skipDistance {
            measured(id, 0)
        }
    }

    private func disconnected(_ id: String) {
        sessions[id] = nil
        cleanUp(id)
        let left = leftIDs.remove(id) != nil
        removeMember(id, left ? .left : .lost)
        connectWaiting()
    }

    private func cleanUp(_ id: String) {
        peers[id] = nil
        distance.removeValue(forKey: id)?.invalidate()
        peerTokens[id] = nil
        clocks[id] = nil
        introduced.remove(id)
        book.remove(id)
    }

    // MARK: 仲間

    /// 仲間にする（お互いにタップした・仲間の仲間だった）
    private func pair(_ id: String) {
        guard peers[id] != nil, !members.contains(id) else { return }
        // 浮かんでいた名前なら、誰とつながったか分かるよう、その場で光って消える
        if let c = book.candidates[id], c.introduced {
            let b = PairingBubble(id: id, nickname: Flock.short(c.nickname), name: Flock.short(c.name),
                                  mine: false, theirs: false, faint: false)
            farewell = (b, (farewell?.seq ?? 0) + 1)
        }
        members.append(id)
        members.sort()
        leftIDs.remove(id)
        book.remove(id)
        // 仲間になったら、距離はもう測らない（電池のため）
        distance.removeValue(forKey: id)?.invalidate()
        // 仲間の仲間として加わった相手には、まだ名前を送っていない
        send(.intro(nickname: myNickname, name: myName), to: [id], mode: .reliable)
        // ほかの人を待っていたタップは取り消す（2つのグループに入らないように）
        let waiting = book.cancelAllMine()
        if !waiting.isEmpty { send(.cancelRequest, to: waiting, mode: .reliable) }
        onMemberAdded?(id)
        send(.members(members + [myID]))
        if isFull { becameFull() }
    }

    /// いっぱいになった：ほかの人に送った名前を消してもらい、仲間でない相手とは切る
    private func becameFull() {
        let others = introduced.filter(isStranger)
        if !others.isEmpty { send(.away, to: Array(others), mode: .reliable) }
        Task { @MainActor [weak self] in
            // away が届いてから切る
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.isFull else { return }
            for id in self.sessions.keys where self.isStranger(id) { self.drop(id) }
        }
    }

    private func removeMember(_ id: String, _ removal: Removal) {
        guard let i = members.firstIndex(of: id) else { return }
        members.remove(at: i)
        vouched.remove(id)
        onMemberRemoved?(id, removal)
    }

    // MARK: 受け取る

    private func received(_ message: FlockMessage, from id: String) {
        switch message {
        case .hello(let token):
            if let token, let t = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: token) {
                peerTokens[id] = t
                runDistance(id)
            }
        case .intro(let nickname, let name):
            names[id] = name
            nicknames[id] = nickname
            if !members.contains(id) { book.introduce(id, nickname: nickname, name: name) }
        case .away:
            book.away(id)
        case .request:
            guard !members.contains(id) else { return }
            book.receiveRequest(id, now: nowMs())
            clock = nowMs()
            // 同時にタップし合っていたら、そのままつながる
            if book.isWaiting(for: id, now: nowMs()) { tap(id) }
        case .cancelRequest:
            book.receiveCancel(id)
        case .accept:
            // こちらがタップして待っていた相手で、まだどこにも入っていなければ仲間になる
            if book.isWaiting(for: id, now: nowMs()), members.isEmpty {
                pair(id)
            } else if !members.contains(id) {
                send(.reject, to: [id], mode: .reliable)
            }
        case .reject:
            removeMember(id, .left)
        case .members(let list):
            // 仲間が知っている仲間は、自分の仲間でもある（仲間でない相手の一覧は信じない）
            guard members.contains(id) else { return }
            for other in list where other != myID && !members.contains(other) {
                vouched.insert(other)
                if peers[other] != nil { pair(other) }
            }
            // 相手の知らない仲間がいれば、こちらの一覧を返す（行き違いで届かなかったときのため）
            if !Set(members + [myID]).isSubset(of: Set(list)) {
                send(.members(members + [myID]), to: [id], mode: .reliable)
            }
            connectWaiting()
        case .ping(let t0):
            send(.pong(t0: t0, t1: nowMs()), to: [id], mode: .unreliable)
        case .pong(let t0, let t1):
            clocks[id, default: ClockSync()].add(t0: t0, t1: t1, t3: nowMs())
        case .leaving:
            leftIDs.insert(id)
            removeMember(id, .left)
        case .status, .plan, .cancelPlan, .woke, .finished:
            guard members.contains(id) else { return }
            onMessage?(id, message)
        }
    }

    // MARK: 距離

    private func runDistance(_ id: String) {
        guard let ni = distance[id], let token = peerTokens[id], !members.contains(id) else { return }
        ni.run(NINearbyPeerConfiguration(peerToken: token))
    }

    private func id(of ni: NISession) -> String? {
        distance.first { $0.value === ni }?.key
    }

    /// 距離が測れた：1m 以内に入ったら名前を送り、離れたら消してもらう
    private func measured(_ id: String, _ d: Float) {
        guard peers[id] != nil, !members.contains(id) else { return }
        book.setDistance(id, d)
        if d <= Flock.introDistance, !introduced.contains(id), !isFull {
            introduced.insert(id)
            send(.intro(nickname: myNickname, name: myName), to: [id], mode: .reliable)
        } else if d > Flock.awayDistance, introduced.contains(id) {
            introduced.remove(id)
            send(.away, to: [id], mode: .reliable)
        }
    }

    private func measured(_ ni: NISession, _ objects: [NINearbyObject]) {
        guard let id = id(of: ni), let d = objects.compactMap(\.distance).min() else { return }
        measured(id, d)
    }

    /// 測れなくなった：まだつながっていれば、新しい鍵で測り直す
    private func distanceInvalidated(_ ni: NISession) {
        guard let id = id(of: ni) else { return }
        distance[id] = nil
        guard peers[id] != nil, !members.contains(id) else { return }
        let fresh = NISession()
        fresh.delegate = self
        distance[id] = fresh
        if let t = fresh.discoveryToken,
           let data = try? NSKeyedArchiver.archivedData(withRootObject: t, requiringSecureCoding: true) {
            send(.hello(token: data), to: [id], mode: .reliable)
        }
        runDistance(id)
    }

    /// セッションから相手の ID を探す（相手ごとにセッションを分けているので、そのセッションの持ち主）
    private func id(of session: MCSession) -> String? {
        sessions.first { $0.value === session }?.key
    }
}

// MARK: - MultipeerConnectivity

extension GroupService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let id = peerID.displayName
        Task { @MainActor in
            guard self.id(of: session) == id else { return }
            switch state {
            case .connected: self.connected(id)
            case .notConnected: self.disconnected(id)
            case .connecting: break
            @unknown default: break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        let id = peerID.displayName
        guard let message = try? JSONDecoder().decode(FlockMessage.self, from: data) else { return }
        Task { @MainActor in
            guard self.id(of: session) == id else { return }
            self.received(message, from: id)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension GroupService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let id = peerID.displayName
        Task { @MainActor in
            guard browser === self.browser, id != self.myID else { return }
            self.found[id] = peerID
            self.connectWaiting()
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let id = peerID.displayName
        Task { @MainActor in
            guard browser === self.browser else { return }
            self.found[id] = nil
        }
    }
}

extension GroupService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let id = peerID.displayName
        Task { @MainActor in
            // 仲間の仲間は必ず受ける。それ以外は、いっぱいでなく、同時につなぐ数に空きがあれば受ける
            // （つないでも、1m 以内に来てお互いにタップするまでは仲間にならない）
            guard advertiser === self.advertiser, id != self.myID, self.canConnect(id, now: nowMs()) else {
                invitationHandler(false, nil)
                return
            }
            self.sessions[id]?.disconnect()
            invitationHandler(true, self.makeSession(for: id))
        }
    }
}

// MARK: - Nearby Interaction

extension GroupService: NISessionDelegate {
    nonisolated func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        Task { @MainActor in self.measured(session, nearbyObjects) }
    }

    nonisolated func session(_ session: NISession, didInvalidateWith error: Error) {
        Task { @MainActor in self.distanceInvalidated(session) }
    }

    nonisolated func sessionSuspensionEnded(_ session: NISession) {
        Task { @MainActor in
            guard let id = self.id(of: session) else { return }
            self.runDistance(id)
        }
    }
}
