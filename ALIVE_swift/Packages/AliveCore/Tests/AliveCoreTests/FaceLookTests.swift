import XCTest
@testable import AliveCore

final class FaceLookTests: XCTestCase {
    /// 決まった順に値を返す乱数
    private func seq(_ xs: [Double]) -> Rand {
        var i = 0
        return {
            defer { i += 1 }
            return xs[i % xs.count]
        }
    }

    func testRandomPicksEachPartAndBrowNoseMayBeAbsent() {
        // 目・眉あり？・眉の種類・鼻あり？・鼻の種類・口 の順に使う
        var look = FaceLook.random(seq([0.0, 0.1, 0.99, 0.2, 0.5, 0.99]))
        XCTAssertEqual(look.eye, .capsule)
        XCTAssertEqual(look.brow, .arc)
        XCTAssertEqual(look.nose, .triangle)
        XCTAssertEqual(look.mouth, .robot)
        // 「ない」を引いたら、種類は選ばない（乱数を使わない）
        look = FaceLook.random(seq([0.999, 0.7, 0.7, 0.0]))
        XCTAssertEqual(look.eye, .ring)
        XCTAssertNil(look.brow)
        XCTAssertNil(look.nose)
        XCTAssertEqual(look.mouth, .normal)
    }

    func testAllCombinationsAreReachable() {
        XCTAssertEqual(EyeStyle.allCases.count, 10)
        XCTAssertEqual(BrowStyle.allCases.count, 3)
        XCTAssertEqual(NoseStyle.allCases.count, 3)
        XCTAssertEqual(MouthStyle.allCases.count, 5)
        var seen = Set<String>()
        for _ in 0..<5000 {
            let l = FaceLook.random()
            seen.insert("\(l.eye)|\(l.brow.map(\.rawValue) ?? "-")|\(l.nose.map(\.rawValue) ?? "-")|\(l.mouth)")
        }
        XCTAssertGreaterThan(seen.count, 700) // 800通り
    }

    func testCodableRoundTripKeepsAbsentParts() throws {
        let look = FaceLook(eye: .cat, brow: nil, nose: .dot, mouth: .fang)
        let back = try JSONDecoder().decode(FaceLook.self, from: JSONEncoder().encode(look))
        XCTAssertEqual(back, look)
    }

    func testBrowFollowsExpression() {
        XCTAssertEqual(FaceDeriver.derive(emotion: .anger, sleep: .awake).brow, .angry)
        XCTAssertEqual(FaceDeriver.derive(emotion: .surprise, sleep: .awake).brow, .high)
        XCTAssertEqual(FaceDeriver.derive(emotion: .neutral, sleep: .deep).brow, .relaxed)
        XCTAssertEqual(FaceDeriver.derive(emotion: .neutral, sleep: .awake).brow, .neutral)
    }
}
