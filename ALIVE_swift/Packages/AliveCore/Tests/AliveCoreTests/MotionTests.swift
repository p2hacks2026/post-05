import XCTest
@testable import AliveCore

private let DT = MotionConfig.standard.updateIntervalMs
private let FLAT_G = Vec3(0, 0, -9.81)
private let UPRIGHT_G = Vec3(0, -9.81, 0)

private func sample(_ t: Ms, acc: Vec3 = .zero, accG: Vec3 = FLAT_G, rot: Vec3 = .zero, gravity: Vec3? = nil) -> MotionSample {
    MotionSample(t: t, acc: acc, accG: accG, rot: rot, gravity: gravity)
}

/// fn(t) で生成したサンプルを duration 分流し込む
private func feed(_ c: MotionClassifier, from t0: Ms, for duration: Ms, muted: Bool = false,
                  _ fn: (Ms) -> MotionSample) -> (events: [MotionEvent], t: Ms) {
    var out: [MotionEvent] = []
    var t = t0
    while t < t0 + duration {
        out += c.process(fn(t), muted: muted)
        t += DT
    }
    return (out, t)
}

private func rested() -> (c: MotionClassifier, t: Ms, events: [MotionEvent]) {
    let c = MotionClassifier()
    let r = feed(c, from: 0, for: 2000) { sample($0) }
    return (c, r.t, r.events)
}

final class MotionClassifierTests: XCTestCase {
    func testFlatStillnessFiresPlacedOnce() {
        let (c, t, events) = rested()
        XCTAssertEqual(events, [.placed])
        XCTAssertTrue(c.resting)
        XCTAssertEqual(feed(c, from: t, for: 3000) { sample($0) }.events, [])
    }

    func testUprightStillnessIsStill() {
        let c = MotionClassifier()
        XCTAssertEqual(feed(c, from: 0, for: 2000) { sample($0, accG: UPRIGHT_G) }.events, [.still])
    }

    func testTiltWhileRestingIsLift() {
        let (c, t, _) = rested()
        let tilted = Vec3(0, -5, -8.4) // 約30度
        let r = feed(c, from: t, for: 500) { sample($0, accG: tilted) }
        XCTAssertTrue(r.events.contains(.lift))
        XCTAssertFalse(c.resting)
        XCTAssertTrue(c.lastLiftReason?.hasPrefix("tilt") == true)
    }

    func testSmallTiltThatStaysIsLift() {
        let (c, t, _) = rested()
        let tilted = Vec3(0, -2.2, -9.56) // 約13度
        XCTAssertEqual(feed(c, from: t, for: 500) { sample($0, accG: tilted) }.events, [.lift])
    }

    func testBriefTiltThatComesBackIsIgnored() {
        let (c, t, _) = rested()
        let tilted = Vec3(0, -5, -8.4)
        let a = feed(c, from: t, for: 200) { sample($0, accG: tilted) }
        let b = feed(c, from: a.t, for: 1000) { sample($0) }
        XCTAssertEqual(a.events + b.events, [])
        XCTAssertTrue(c.resting)
    }

    func testKnocksWhileRestingAreIgnored() {
        let (c, t, _) = rested()
        // 上下の一瞬の加速・強い一瞬の揺れ（机を叩いた）では、何も返さず、置いたまま
        let a = feed(c, from: t, for: 150) { sample($0, acc: Vec3(0, 0, 1.8)) }
        let b = feed(c, from: a.t, for: 100) { sample($0, acc: Vec3(12, 3, 0), accG: Vec3(12, 3, -9.81)) }
        let d = feed(c, from: b.t, for: 2000) { sample($0) }
        XCTAssertEqual(a.events + b.events + d.events, [])
        XCTAssertTrue(c.resting)
    }

    func testSmoothedGravityIgnoresJoltsInRawAcceleration() {
        let (c, t, _) = rested()
        // 揺れで重力込みの加速度は傾いて見えても、ならした重力が変わらなければ持ち上げではない
        let r = feed(c, from: t, for: 600) { sample($0, acc: Vec3(0, -5, 0), accG: Vec3(0, -5, -9.81), gravity: FLAT_G) }
        XCTAssertEqual(r.events, [])
        XCTAssertTrue(c.resting)
    }

    func testHandTremorWhileFlatIsLift() {
        let (c, t, _) = rested()
        // 水平のままそっと持ち上げても、手の小さな回転が続く
        let r = feed(c, from: t, for: 1200) { sample($0, rot: Vec3(3, 4, 1)) }
        XCTAssertEqual(r.events, [.lift])
        XCTAssertTrue(c.lastLiftReason?.hasPrefix("turning") == true)
    }

    func testShortRotationWhileRestingIsIgnored() {
        let (c, t, _) = rested()
        let a = feed(c, from: t, for: 400) { sample($0, rot: Vec3(3, 4, 1)) }
        let b = feed(c, from: a.t, for: 1000) { sample($0) }
        XCTAssertEqual(a.events + b.events, [])
        XCTAssertTrue(c.resting)
    }

    func testStrongShakingKeptUpWhileHeld() {
        let c = MotionClassifier()
        // 強く振り続ける（行ったり来たり）と、強い揺れ
        let r = feed(c, from: 0, for: 1000) { t in
            sample(t, acc: Int(t / DT) % 2 == 0 ? Vec3(12, 3, 0) : Vec3(1, 0, 0), accG: UPRIGHT_G, rot: Vec3(60, 0, 0))
        }
        XCTAssertTrue(r.events.contains(.strongShake))
    }

    func testChopSwingWithoutDipsIsStrongShake() {
        let c = MotionClassifier()
        // チョップのように弧を描いて前後に振る：揺れの強さが 7 を下回らないまま、向きだけ入れ替わる
        let r = feed(c, from: 0, for: 900) { t in
            let fwd = Int(t / 150) % 2 == 0
            return sample(t, acc: fwd ? Vec3(0, 9, 6) : Vec3(0, -8, 7), accG: UPRIGHT_G, rot: Vec3(250, 0, 0))
        }
        XCTAssertTrue(r.events.contains(.strongShake))
        XCTAssertTrue(c.lastStrongShakeReason?.hasPrefix("sustained") == true)
    }

    func testQuickLiftJoltIsNotStrongShake() {
        let c = MotionClassifier()
        // すばやく持ち上げた瞬間の強い加速（0.2秒）では、強い揺れにしない
        let r = feed(c, from: 0, for: 1500) { t in
            sample(t, acc: t < 200 ? Vec3(0, 12, 0) : Vec3(0, 0.5, 0), accG: UPRIGHT_G, rot: Vec3(30, 0, 0))
        }
        XCTAssertFalse(r.events.contains(.strongShake))
    }

    func testClunkWhenPuttingDownIsNotShake() {
        let c = MotionClassifier()
        // 置いたときの「カタン」：強い衝撃が1回と、すぐ収まる揺れ返し
        let r = feed(c, from: 0, for: 2500) { t in
            let a: Double = t < 50 ? 15 : t < 100 ? 0.5 : t < 150 ? 8 : t < 200 ? 0.5 : t < 250 ? 3 : 0
            return sample(t, acc: Vec3(0, 0, a))
        }
        XCTAssertFalse(r.events.contains(.strongShake))
        XCTAssertFalse(r.events.contains(.lightShake))
        XCTAssertEqual(r.events, [.placed])
    }

    func testShakingBackAndForthWhileHeldIsLightShake() {
        let c = MotionClassifier()
        let r = feed(c, from: 0, for: 800) { t in
            sample(t, acc: Int(t / DT) % 2 == 0 ? Vec3(3, 0, 0) : .zero, accG: UPRIGHT_G, rot: Vec3(20, 0, 0))
        }
        XCTAssertTrue(r.events.contains(.lightShake))
    }

    func testSingleJoltWhileHeldIsNotShake() {
        let c = MotionClassifier()
        let r = feed(c, from: 0, for: 800) { t in
            sample(t, acc: t < 100 ? Vec3(3, 0, 0) : .zero, accG: UPRIGHT_G, rot: Vec3(20, 0, 0))
        }
        XCTAssertFalse(r.events.contains(.lightShake))
    }

    func testCooldownPreventsRepeats() {
        let c = MotionClassifier()
        let events = feed(c, from: 0, for: 1400) { t in
            sample(t, acc: Int(t / DT) % 2 == 0 ? Vec3(12, 0, 0) : .zero, accG: UPRIGHT_G, rot: Vec3(60, 0, 0))
        }.events
        XCTAssertEqual(events.filter { $0 == .strongShake }.count, 1)
    }

    func testMutedWhileOwnVibration() {
        let (c, t, _) = rested()
        XCTAssertEqual(feed(c, from: t, for: 500, muted: true) { sample($0, acc: Vec3(12, 0, 3)) }.events, [])
        XCTAssertTrue(c.resting)
    }

}

final class OrientationTests: XCTestCase {
    private let g = 9.81

    func testClassify() {
        XCTAssertEqual(OrientationClassifier.classify(gx: 0, gy: -g, current: .portrait), .portrait)
        XCTAssertEqual(OrientationClassifier.classify(gx: 0, gy: g, current: .portrait), .upsideDown)
        XCTAssertEqual(OrientationClassifier.classify(gx: -g, gy: 0, current: .portrait), .left)
        XCTAssertEqual(OrientationClassifier.classify(gx: g, gy: 0, current: .portrait), .right)
    }

    func testFlatKeepsCurrent() {
        XCTAssertEqual(OrientationClassifier.classify(gx: 1, gy: 0.5, current: .left), .left)
    }

    func testDiagonalKeepsCurrent() {
        let v = g * 0.7
        XCTAssertEqual(OrientationClassifier.classify(gx: -v, gy: -v, current: .portrait), .portrait)
    }

    func testTrackerNeedsStability() {
        let tr = OrientationTracker()
        XCTAssertNil(tr.process(gx: -g, gy: 0, t: 0))
        XCTAssertNil(tr.process(gx: -g, gy: 0, t: 200))
        XCTAssertEqual(tr.process(gx: -g, gy: 0, t: 450), .left)
        XCTAssertNil(tr.process(gx: -g, gy: 0, t: 900))
    }
}

final class PhysicsTests: XCTestCase {
    private let cfg = PhysicsConfig.standard
    private let W = 300.0

    func testGravityShiftsBodyTowardLowSide() {
        let p = SpringParams(cfg.body, width: W)
        var s = Spring2D()
        for _ in 0..<300 {
            s = SpringBody.step(s, p, gx: 9.81, gy: 0, lx: 0, ly: 0, dt: 1.0 / 60, subStep: cfg.subStep, wallBounce: cfg.wallBounce)
        }
        XCTAssertEqual(s.x, cfg.body.gravity * W, accuracy: 1)
        XCTAssertEqual(s.y, 0, accuracy: 0.001)
    }

    func testOvershootsWhenReleased() {
        let p = SpringParams(cfg.body, width: W)
        var s = Spring2D(x: 40)
        var minX = s.x
        for _ in 0..<120 {
            s = SpringBody.step(s, p, gx: 0, gy: 0, lx: 0, ly: 0, dt: 1.0 / 60, subStep: cfg.subStep, wallBounce: cfg.wallBounce)
            minX = min(minX, s.x)
        }
        XCTAssertLessThan(minX, 0) // 揺り戻し
    }

    func testStaysWithinWall() {
        let p = SpringParams(cfg.body, width: W)
        var s = Spring2D()
        for _ in 0..<120 {
            s = SpringBody.step(s, p, gx: 0, gy: 0, lx: 200, ly: 0, dt: 1.0 / 60, subStep: cfg.subStep, wallBounce: cfg.wallBounce)
            XCTAssertLessThanOrEqual((s.x * s.x + s.y * s.y).squareRoot(), p.maxPt + 0.001)
        }
    }

    func testDizzyFiresOnceUntilReset() {
        var d = DizzyState()
        var fired = 0
        for _ in 0..<600 {
            let r = SpringBody.stepDizzy(d, gyroMag: 10, accMag: 0, dt: 1.0 / 60, params: cfg.dizzy)
            d = r.state
            if r.triggered { fired += 1 }
        }
        XCTAssertEqual(fired, 1)
        for _ in 0..<1200 {
            d = SpringBody.stepDizzy(d, gyroMag: 0, accMag: 0, dt: 1.0 / 60, params: cfg.dizzy).state
        }
        XCTAssertFalse(d.fired)
    }
}
