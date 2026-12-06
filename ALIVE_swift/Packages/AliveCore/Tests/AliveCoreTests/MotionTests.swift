import XCTest
@testable import AliveCore

private let DT = MotionConfig.standard.updateIntervalMs
private let FLAT_G = Vec3(0, 0, -9.81)
private let UPRIGHT_G = Vec3(0, -9.81, 0)

private func sample(_ t: Ms, acc: Vec3 = .zero, accG: Vec3 = FLAT_G, rot: Vec3 = .zero) -> MotionSample {
    MotionSample(t: t, acc: acc, accG: accG, rot: rot)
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
        let r = feed(c, from: t, for: 200) { sample($0, acc: Vec3(0, 0.3, 0.3), accG: tilted) }
        XCTAssertTrue(r.events.contains(.lift))
        XCTAssertFalse(c.resting)
    }

    func testVerticalAccelerationWhileRestingIsLift() {
        let (c, t, _) = rested()
        XCTAssertEqual(feed(c, from: t, for: 150) { sample($0, acc: Vec3(0, 0, 1.8)) }.events, [.lift])
    }

    func testSmallKnockIsLightShakeNotLift() {
        let (c, t, _) = rested()
        let events = feed(c, from: t, for: 100) { sample($0, acc: Vec3(0.9, 0, 0.1)) }.events
        XCTAssertTrue(events.contains(.lightShake))
        XCTAssertFalse(events.contains(.lift))
        XCTAssertTrue(c.resting)
    }

    func testRestIsReconfirmedAfterLightShake() {
        let (c, t, _) = rested()
        let a = feed(c, from: t, for: 100) { sample($0, acc: Vec3(0.9, 0, 0)) }
        XCTAssertEqual(feed(c, from: a.t, for: 2000) { sample($0) }.events, [.placed])
    }

    func testStrongShake() {
        let (c, t, _) = rested()
        XCTAssertEqual(feed(c, from: t, for: 100) { sample($0, acc: Vec3(12, 3, 0)) }.events.first, .strongShake)
    }

    func testCooldownPreventsRepeats() {
        let c = MotionClassifier()
        let events = feed(c, from: 0, for: 1000) { sample($0, acc: Vec3(12, 0, 0), accG: UPRIGHT_G) }.events
        XCTAssertEqual(events.filter { $0 == .strongShake }.count, 1)
    }

    func testMutedWhileOwnVibration() {
        let (c, t, _) = rested()
        XCTAssertEqual(feed(c, from: t, for: 500, muted: true) { sample($0, acc: Vec3(12, 0, 3)) }.events, [])
        XCTAssertTrue(c.resting)
    }

    func testLowSensitivityIgnoresSmallShake() {
        let c = MotionClassifier(sensitivityFactor: 1.5)
        let r = feed(c, from: 0, for: 2000) { sample($0) }
        XCTAssertFalse(feed(c, from: r.t, for: 100) { sample($0, acc: Vec3(0.9, 0, 0)) }.events.contains(.lightShake))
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
