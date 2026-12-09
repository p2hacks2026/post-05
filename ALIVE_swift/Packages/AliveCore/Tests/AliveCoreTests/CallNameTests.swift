import XCTest
@testable import AliveCore

final class CallNameTests: XCTestCase {

    // MARK: 呼び名

    func testMakeTrimsAndRejectsEmpty() {
        XCTAssertEqual(CallName.make(display: " 心愛 ", spoken: "ここあ\n"), CallName(display: "心愛", spoken: "ここあ"))
        XCTAssertNil(CallName.make(display: "心愛", spoken: "  "))
        XCTAssertNil(CallName.make(display: "", spoken: "ここあ"))
    }

    func testKanaReading() {
        XCTAssertTrue(CallName.isKanaReading("ここあ"))
        XCTAssertTrue(CallName.isKanaReading("アライブ"))
        XCTAssertTrue(CallName.isKanaReading(" コーヒー "))
        XCTAssertTrue(CallName.isKanaReading("ぽっちゃん"))
        XCTAssertFalse(CallName.isKanaReading("心愛"))
        XCTAssertFalse(CallName.isKanaReading("max"))
        XCTAssertFalse(CallName.isKanaReading("まx"))
        XCTAssertFalse(CallName.isKanaReading("もか ちゃん"))
        XCTAssertFalse(CallName.isKanaReading("ポチ！"))
        XCTAssertFalse(CallName.isKanaReading(""))
    }

        func testCallNameCodableRoundTrip() throws {
        let name = CallName(display: "太郎", spoken: "太郎")
        let back = try JSONDecoder().decode(CallName.self, from: JSONEncoder().encode(name))
        XCTAssertEqual(back, name)
    }

    // MARK: 読みのそろえ方

    func testNormalizeKeepsOnlyLettersAndFoldsLongVowels() {
        XCTAssertEqual(NameMatcher.normalize("Tarō"), "taro")
        XCTAssertEqual(NameMatcher.normalize("tarou"), "taro")
        XCTAssertEqual(NameMatcher.normalize("a ra i bu!"), "araibu")
        XCTAssertEqual(NameMatcher.normalize("kōhī"), "kohi")
        XCTAssertEqual(NameMatcher.normalize("koohii"), "kohi")
    }

    // MARK: 判定

    func testMatchesNameInsideSentence() {
        let m = NameMatcher(reading: "pochi")
        XCTAssertTrue(m.matches("pochi"))
        XCTAssertTrue(m.matches("nee pochi okite"))
        XCTAssertFalse(m.matches("ohayou"))
        XCTAssertFalse(m.matches(""))
    }

    func testLongVowelSpellingDoesNotMatter() {
        // 漢字から読んだ「tarō」と、かなから読んだ「tarou」
        XCTAssertTrue(NameMatcher(reading: "tarō").matches("tarou okite"))
        XCTAssertTrue(NameMatcher(reading: "tarou").matches("tarō"))
    }

    func testToleratesSmallMishearingForLongerNames() {
        let m = NameMatcher(reading: "araibu")
        XCTAssertTrue(m.matches("araibu"))
        XCTAssertTrue(m.matches("araiba")) // 1文字違い
        XCTAssertTrue(m.matches("raibu")) // 1文字抜け
        XCTAssertFalse(m.matches("oraiba")) // 2文字違い
    }

    func testShortNamesMustMatchExactly() {
        let m = NameMatcher(reading: "mo")
        XCTAssertEqual(NameMatcher.allowedErrors(forLength: 2), 0)
        XCTAssertTrue(m.matches("mo"))
        XCTAssertFalse(m.matches("ma"))
    }

    func testEmptyNameNeverMatches() {
        XCTAssertFalse(NameMatcher(reading: "!!").matches("anything"))
    }
}
