import XCTest
@testable import AliveCore

final class PairingTests: XCTestCase {
    private func book(_ ids: [String], distances: [Float]? = nil) -> PairingBook {
        var b = PairingBook()
        for (i, id) in ids.enumerated() {
            if let d = distances?[i] { b.setDistance(id, d) }
            b.introduce(id, nickname: "n-\(id)", name: "a-\(id)")
        }
        return b
    }

    /// 名前が届くまでは浮かべない（距離が測れただけでは出ない）
    func testOnlyIntroducedAreShown() {
        var b = PairingBook()
        b.setDistance("x", 0.5)
        XCTAssertTrue(b.bubbles(inGroup: false, full: false, now: 0).isEmpty)
        b.introduce("x", nickname: "わた", name: "ポチ")
        XCTAssertEqual(b.bubbles(inGroup: false, full: false, now: 0).map(\.nickname), ["わた"])
        b.away("x")
        XCTAssertTrue(b.bubbles(inGroup: false, full: false, now: 0).isEmpty)
    }

    /// 近い順に 4 人まで
    func testNearestFourFirst() {
        let b = book(["a", "b", "c", "d", "e"], distances: [0.9, 0.2, 0.5, 0.7, 0.1])
        XCTAssertEqual(b.bubbles(inGroup: false, full: false, now: 0).map(\.id), ["e", "b", "c", "d"])
    }

    /// お互いにタップしたらつながる。片方だけなら待つ
    func testMutualTap() {
        var me = book(["you"])
        var you = book(["me"])
        XCTAssertEqual(me.tap("you", now: 0), .request)
        XCTAssertTrue(me.bubbles(inGroup: false, full: false, now: 1).first!.mine)
        // 相手の画面では、こちらの名前がふわっと光る
        you.receiveRequest("me", now: 10)
        XCTAssertTrue(you.bubbles(inGroup: false, full: false, now: 11).first!.theirs)
        XCTAssertEqual(you.tap("me", now: 5000), .accept)
    }

    /// もう一度タップすると待つのをやめる
    func testTapAgainCancels() {
        var b = book(["x"])
        XCTAssertEqual(b.tap("x", now: 0), .request)
        XCTAssertEqual(b.tap("x", now: 100), .cancel)
        XCTAssertFalse(b.isWaiting(for: "x", now: 200))
    }

    /// 30 秒で待つのをやめる。相手からのタップも 30 秒で消える
    func testRequestsExpire() {
        var b = book(["x", "y"])
        _ = b.tap("x", now: 0)
        b.receiveRequest("y", now: 0)
        XCTAssertEqual(b.expire(now: 29_000), [])
        XCTAssertEqual(b.expire(now: 30_000), ["x"])
        let bubbles = b.bubbles(inGroup: false, full: false, now: 30_000)
        XCTAssertFalse(bubbles.contains { $0.mine || $0.theirs })
        // 時間切れの後にタップしても、つながらずに待ち直す
        XCTAssertEqual(b.tap("y", now: 31_000), .request)
    }

    /// 仲間がいるときは、タップしてきた人だけを薄く浮かべる。いっぱいなら何も出さない
    func testInGroupShowsOnlyRequesters() {
        var b = book(["x", "y"])
        XCTAssertTrue(b.bubbles(inGroup: true, full: false, now: 0).isEmpty)
        b.receiveRequest("y", now: 0)
        let shown = b.bubbles(inGroup: true, full: false, now: 1)
        XCTAssertEqual(shown.map(\.id), ["y"])
        XCTAssertTrue(shown[0].faint)
        XCTAssertTrue(b.bubbles(inGroup: true, full: true, now: 1).isEmpty)
        // タップし返せばつながる
        XCTAssertEqual(b.tap("y", now: 2), .accept)
    }

    /// 名前を送ってきていない相手のタップは受けない（1m より遠い・知らない相手）
    func testRequestFromUnintroducedIgnored() {
        var b = PairingBook()
        b.setDistance("x", 5)
        b.receiveRequest("x", now: 0)
        XCTAssertEqual(b.tap("x", now: 1), .ignored)
    }

    func testCancelAllMine() {
        var b = book(["x", "y", "z"])
        _ = b.tap("x", now: 0)
        _ = b.tap("z", now: 0)
        XCTAssertEqual(b.cancelAllMine(), ["x", "z"])
        XCTAssertFalse(b.isWaiting(for: "x", now: 1))
    }

    /// 上限より長い名前は「…」で省く
    func testLongNamesShortened() {
        XCTAssertEqual(Flock.short("あいうえおかきく"), "あいうえおかきく")
        XCTAssertEqual(Flock.short("あいうえおかきくけこ"), "あいうえおかきく…")
    }
}
