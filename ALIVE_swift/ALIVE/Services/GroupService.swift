import Foundation
import MultipeerConnectivity
import NearbyInteraction
import Observation
import AliveCore

/// みんなで作業する機能の通信（仕様書にない。チームに確認する）。
///
///   1. 設定画面の「近くの AL!VE を探す」を ON にした端末どうしが見つけ合い、つながる（MultipeerConnectivity）
///   2. つながった相手との距離を UWB で測る（Nearby Interaction）。30cm 以内に並べたら「仲間」になる
///   3. 仲間の仲間も仲間になる（3台目は、グループの誰か1台のそばに置けば加わる）
///   4. 仲間になったら距離を測るのはやめる（電池のため）。離しても切れない
///
/// ON にしていない端末からは見えない。トグルはアプリを開き直すと OFF に戻る（保存しない）。
/// 時計のずれもここで測り（ClockSync）、受け取った時刻を自分の時計に直せるようにする。
/// 仲間との間で何をするか（そろって眠る・飛び起きる）は AliveEngine が決める。
@MainActor
@Observable
final class GroupService: NSObject {
    /// Bonjour のサービス名（Info.plist の NSBonjourServices と同じ）
    static let serviceType = "alive-group"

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
    /// 仲間の AL!VE の名前（表示用）
    private(set) var names: [String: String] = [:]
    /// 開発中だけ：距離を確かめずに、見つかったらすぐ仲間にする（UWB が動かないシミュレータで試すため）
    var skipDistance = false {
        didSet { if skipDistance { for id in peers.keys { pair(id) } } }
    }

    /// この端末の ID（アプリを起動するたびに作り直す）
    let myID: String
    /// 自分の AL!VE の名前（相手の知らせに出る）
    @ObservationIgnored var myName = CallName.standard.display

    @ObservationIgnored var onMemberAdded: (@MainActor (_ id: String) -> Void)?
    @ObservationIgnored var onMemberRemoved: (@MainActor (_ id: String, _ removal: Removal) -> Void)?
    /// 仲間から届いたメッセージ（様子・予定・起こされた など）
    @ObservationIgnored var onMessage: (@MainActor (_ id: String, _ message: FlockMessage) -> Void)?

    /// この端末で距離を測れるか（UWB があるか。iPhone 11 以降、SE と 16e を除く）
    static var canMeasureDistance: Bool {
        NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
    }

    @ObservationIgnored private let peerID: MCPeerID
    @ObservationIgnored private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    /// つながっている端末（仲間とは限らない）
    @ObservationIgnored private var peers: [String: MCPeerID] = [:]
    /// 距離を測るセッション（まだ仲間でない相手ごと）
    @ObservationIgnored private var distance: [String: NISession] = [:]
    @ObservationIgnored private var peerTokens: [String: NIDiscoveryToken] = [:]
    /// 仲間の誰かが「仲間だ」と言った相手（まだつながっていなければ、つながった時点で仲間にする）
    @ObservationIgnored private var vouched: Set<String> = []
    /// 抜けると知らせてきた相手（その後に切れても lost にしない）
    @ObservationIgnored private var leftIDs: Set<String> = []
    @ObservationIgnored private var clocks: [String: ClockSync] = [:]
    @ObservationIgnored private var pingTask: Task<Void, Never>?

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
        guard searching else { return }
        stop()
    }

    /// アプリが前面に戻る：トグルが ON なら、また探し始める（仲間になるには、また近くに置く）
    func resume() {
        guard searching, session == nil else { return }
        start()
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
        let s = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        session = s
        let adv = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: Self.serviceType)
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv
        let br = MCNearbyServiceBrowser(peer: peerID, serviceType: Self.serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br
        startPinging()
    }

    private func stop() {
        if !members.isEmpty {
            send(.leaving(name: myName))
        }
        pingTask?.cancel()
        pingTask = nil
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser = nil
        browser = nil
        for s in distance.values { s.invalidate() }
        distance = [:]
        peerTokens = [:]
        let old = members
        members = []
        vouched = []
        leftIDs = []
        clocks = [:]
        peers = [:]
        // 抜けるという知らせが届くよう、少し待ってから切る
        let s = session
        session = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            s?.disconnect()
        }
        for id in old { onMemberRemoved?(id, .selfStopped) }
    }

    // MARK: 送る

    private func send(_ message: FlockMessage, to ids: [String], mode: MCSessionSendDataMode) {
        guard let session else { return }
        let targets = ids.compactMap { peers[$0] }
        guard !targets.isEmpty, let data = try? JSONEncoder().encode(message) else { return }
        try? session.send(data, toPeers: targets, with: mode)
    }

    // MARK: 時計のずれ

    /// つながっている相手に、時計のずれを測る ping を送り続ける（最初は速く、その後はゆっくり）
    private func startPinging() {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.send(.ping(t0: nowMs()), to: Array(self.peers.keys), mode: .unreliable)
                round += 1
                try? await Task.sleep(for: .milliseconds(round < 10 ? 300 : 4000))
            }
        }
    }

    // MARK: 仲間

    private func connected(_ id: String, _ peer: MCPeerID) {
        peers[id] = peer
        // 距離を測る準備をして、鍵をあいさつに添える
        var token: Data?
        if !skipDistance, Self.canMeasureDistance {
            let ni = NISession()
            ni.delegate = self
            distance[id] = ni
            if let t = ni.discoveryToken {
                token = try? NSKeyedArchiver.archivedData(withRootObject: t, requiringSecureCoding: true)
            }
        }
        send(.hello(name: myName, token: token), to: [id], mode: .reliable)
        // 相手のあいさつが先に届いていれば、すぐに測り始める
        runDistance(id)
        // 時計のずれをすぐに測る
        for i in 0..<5 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(80 * i))
                self?.send(.ping(t0: nowMs()), to: [id], mode: .unreliable)
            }
        }
        if skipDistance || vouched.contains(id) { pair(id) }
    }

    private func disconnected(_ id: String) {
        peers[id] = nil
        distance.removeValue(forKey: id)?.invalidate()
        peerTokens[id] = nil
        clocks[id] = nil
        vouched.remove(id)
        let left = leftIDs.remove(id) != nil
        removeMember(id, left ? .left : .lost)
    }

    /// 仲間にする（すぐそばに置かれた・仲間の仲間だった）
    private func pair(_ id: String) {
        guard peers[id] != nil, !members.contains(id) else { return }
        members.append(id)
        members.sort()
        leftIDs.remove(id)
        // 仲間になったら、距離はもう測らない（電池のため）
        distance.removeValue(forKey: id)?.invalidate()
        // 相手の UWB が測れていなくても、こちらで測れたなら相手も仲間にする
        send(.near, to: [id], mode: .reliable)
        onMemberAdded?(id)
        send(.members(members + [myID]))
    }

    private func removeMember(_ id: String, _ removal: Removal) {
        guard let i = members.firstIndex(of: id) else { return }
        members.remove(at: i)
        onMemberRemoved?(id, removal)
    }

    // MARK: 受け取る

    private func received(_ message: FlockMessage, from id: String) {
        switch message {
        case .hello(let name, let token):
            names[id] = name
            if let token, let t = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: token) {
                peerTokens[id] = t
                runDistance(id)
            }
        case .near:
            pair(id)
        case .members(let list):
            // 仲間（または自分を仲間に数えている相手）が知っている仲間は、自分の仲間でもある
            guard members.contains(id) || list.contains(myID) else { return }
            for other in list where other != myID {
                vouched.insert(other)
                pair(other)
            }
        case .ping(let t0):
            send(.pong(t0: t0, t1: nowMs()), to: [id], mode: .unreliable)
        case .pong(let t0, let t1):
            clocks[id, default: ClockSync()].add(t0: t0, t1: t1, t3: nowMs())
        case .leaving:
            leftIDs.insert(id)
            vouched.remove(id)
            removeMember(id, .left)
        case .status, .plan, .cancelPlan, .woke:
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

    private func measured(_ ni: NISession, _ objects: [NINearbyObject]) {
        guard let id = id(of: ni) else { return }
        guard let d = objects.compactMap(\.distance).min(), d <= Flock.nearDistance else { return }
        pair(id)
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
            send(.hello(name: myName, token: data), to: [id], mode: .reliable)
        }
        runDistance(id)
    }
}

// MARK: - MultipeerConnectivity

extension GroupService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let id = peerID.displayName
        Task { @MainActor in
            guard session === self.session else { return }
            switch state {
            case .connected: self.connected(id, peerID)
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
            guard session === self.session else { return }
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
            guard browser === self.browser, let session = self.session, id != self.myID, self.peers[id] == nil else { return }
            // 両方から誘い合わないよう、ID の小さいほうだけが誘う
            guard self.myID < id else { return }
            browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

extension GroupService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in
            // トグルを ON にしている端末どうしなので、誘われたら受ける（仲間になるのは、近くに置いてから）
            guard advertiser === self.advertiser, let session = self.session else {
                invitationHandler(false, nil)
                return
            }
            invitationHandler(true, session)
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
