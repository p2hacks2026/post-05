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
        // 左の目・右の目・眉あり？・眉の種類・鼻あり？・鼻の種類・口 の順に使う
        var look = FaceLook.random(seq([0.0, 0.999, 0.1, 0.99, 0.2, 0.5, 0.99]))
        XCTAssertEqual(look.leftEye, .capsule)
        XCTAssertEqual(look.rightEye, .figmaHeart)
        XCTAssertEqual(look.brow, .arc)
        XCTAssertEqual(look.nose, .triangle)
        XCTAssertEqual(look.mouth, .figmaHeart)
        // 「ない」を引いたら、種類は選ばない（乱数を使わない）
        look = FaceLook.random(seq([0.53, 0.53, 0.7, 0.7, 0.0]))
        XCTAssertEqual(look.leftEye, .figmaDot)
        XCTAssertEqual(look.rightEye, .figmaDot)
        XCTAssertNil(look.brow)
        XCTAssertNil(look.nose)
        XCTAssertEqual(look.mouth, .normal)
    }

    func testAllPartsAreReachable() {
        XCTAssertEqual(EyeStyle.allCases.count, 19)
        XCTAssertEqual(EyeStyle.allCases.filter(\.isFigma).count, 9)
        XCTAssertEqual(BrowStyle.allCases.count, 3)
        XCTAssertEqual(NoseStyle.allCases.count, 3)
        XCTAssertEqual(MouthStyle.allCases.count, 14)
        XCTAssertEqual(MouthStyle.allCases.filter(\.isFigma).count, 9)
        var left = Set<EyeStyle>(), right = Set<EyeStyle>(), mouths = Set<MouthStyle>()
        var differentEyes = false
        for _ in 0..<3000 {
            let l = FaceLook.random()
            left.insert(l.leftEye)
            right.insert(l.rightEye)
            mouths.insert(l.mouth)
            if l.leftEye != l.rightEye { differentEyes = true }
        }
        XCTAssertEqual(left.count, 19)
        XCTAssertEqual(right.count, 19)
        XCTAssertEqual(mouths.count, 14)
        XCTAssertTrue(differentEyes)
    }

    func testCodableRoundTripKeepsAbsentParts() throws {
        let look = FaceLook(leftEye: .cat, rightEye: .figmaPixel, brow: nil, nose: .dot, mouth: .figmaRing)
        let back = try JSONDecoder().decode(FaceLook.self, from: JSONEncoder().encode(look))
        XCTAssertEqual(back, look)
    }

    func testDecodesOldLookWithSameEyes() throws {
        // 左右の目を別々に選ぶ前の版の保存データは、両目とも同じ目で引き継ぐ
        let json = #"{"eye":"droopy","brow":"maro","mouth":"fang"}"#
        let look = try JSONDecoder().decode(FaceLook.self, from: Data(json.utf8))
        XCTAssertEqual(look, FaceLook(eye: .droopy, brow: .maro, nose: nil, mouth: .fang))
    }

    func testCandidatesAreMixedMatchedAndTemplate() {
        XCTAssertEqual(FaceMotif.allCases.count, 23)
        XCTAssertEqual(FaceAccessory.allCases.count, 16)
        var accessories = Set<FaceAccessory>(), motifs = Set<FaceMotif>()
        var withAccessory = [0, 0], differentEyes = false
        let n = 4000
        for _ in 0..<n {
            let c = FaceLook.candidates()
            XCTAssertEqual(c.count, 3)
            // 1つ目・2つ目はテンプレ顔ではない。2つ目は左右の目がそろう
            XCTAssertNil(c[0].motif)
            XCTAssertNil(c[1].motif)
            XCTAssertEqual(c[1].leftEye, c[1].rightEye)
            if c[0].leftEye != c[0].rightEye { differentEyes = true }
            for i in 0..<2 {
                if let a = c[i].accessory { accessories.insert(a); withAccessory[i] += 1 }
                // メガネのときは眉なし
                if c[i].accessory?.hidesBrows == true { XCTAssertNil(c[i].brow) }
                if let a = c[i].accessory { XCTAssertTrue(a.fits(leftEye: c[i].leftEye, rightEye: c[i].rightEye)) }
            }
            // 3つ目はテンプレ顔で、アクセサリーは付かない。目・口などはテンプレ顔のとおり
            let t = c[2]
            XCTAssertNotNil(t.motif)
            XCTAssertNil(t.accessory)
            if let m = t.motif { motifs.insert(m); XCTAssertEqual(t, m.look) }
        }
        XCTAssertTrue(differentEyes)
        XCTAssertEqual(accessories.count, 16)
        XCTAssertEqual(motifs.count, 23)
        // アクセサリーは半々
        for k in withAccessory { XCTAssertEqual(Double(k) / Double(n), 0.5, accuracy: 0.05) }
    }

    func testTemplateLooksAreTemplates() {
        for m in FaceMotif.allCases {
            XCTAssertEqual(m.look.motif, m)
            XCTAssertNil(m.look.accessory)
        }
    }

    func testCodableKeepsMotifAndAccessory() throws {
        var look = FaceMotif.panda.look
        XCTAssertEqual(try JSONDecoder().decode(FaceLook.self, from: JSONEncoder().encode(look)), look)
        look = FaceLook(leftEye: .ring, rightEye: .cat, brow: .arc, nose: nil, mouth: .fang, accessory: .crown)
        XCTAssertEqual(try JSONDecoder().decode(FaceLook.self, from: JSONEncoder().encode(look)), look)
        // 前の版の保存データ（テンプレ顔・アクセサリーがない）はそのまま読める。知らない種類はなしにする
        let json = #"{"leftEye":"cat","rightEye":"ring","mouth":"fang","motif":"dragon","accessory":"cape"}"#
        let old = try JSONDecoder().decode(FaceLook.self, from: Data(json.utf8))
        XCTAssertNil(old.motif)
        XCTAssertNil(old.accessory)
        XCTAssertEqual(old.leftEye, .cat)
    }

    func testBrowFollowsExpression() {
        XCTAssertEqual(FaceDeriver.derive(emotion: .anger, sleep: .awake).brow, .angry)
        XCTAssertEqual(FaceDeriver.derive(emotion: .surprise, sleep: .awake).brow, .high)
        XCTAssertEqual(FaceDeriver.derive(emotion: .neutral, sleep: .deep).brow, .relaxed)
        XCTAssertEqual(FaceDeriver.derive(emotion: .neutral, sleep: .awake).brow, .neutral)
    }
}
