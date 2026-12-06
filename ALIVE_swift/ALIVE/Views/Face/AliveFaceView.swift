import SwiftUI
import AliveCore

/// 画面いっぱいの AL!VE の顔。
///
/// 3つの層で動かす（外側から）：
///   1. 仮想的な身体（BodyPhysics）… 重力・慣性・ひねり・ゼリー感。画面座標
///   2. 起き直り … 端末を横にすると、顔だけが重力に合わせて回る
///   3. 表情の動き … まばたき・呼吸・視線・首かしげ・驚きのジャンプ・怒りの震え
struct AliveFaceView: View {
    let spec: FaceSpec
    let width: CGFloat
    /// 背景色（まぶた・瞳の表現に使う）
    let bg: Color
    /// 仮想的な身体（物理）を有効にするか
    var physicsEnabled = true
    /// 変わるたびに顔をつつく（タップの反動）
    var pokeKey = 0

    @Environment(AliveEngine.self) private var engine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var physics = BodyPhysics()
    @State private var blink: CGFloat = 1
    @State private var gaze: CGSize = .zero
    @State private var breathe: CGFloat = 1
    @State private var jumpY: CGFloat = 0
    @State private var shakeX: CGFloat = 0
    @State private var tilt: Double = 0
    @State private var pop: CGFloat = 1
    @State private var orientDeg: Double = 0
    @State private var onScreen = false

    private var eyeSize: CGFloat { width * 0.2 }
    private var physicsOn: Bool { physicsEnabled && !reduceMotion && onScreen }

    var body: some View {
        let color = spec.asleep ? Palette.faceSleep : Palette.face
        let o = physics.offsets
        // 目玉の慣性は画面座標で計算しているので、顔の向きの座標に直す
        let th = orientDeg * Double.pi / 180
        let eyeX = gaze.width + CGFloat(o.eyeX * cos(th) + o.eyeY * sin(th))
        let eyeY = gaze.height + CGFloat(-o.eyeX * sin(th) + o.eyeY * cos(th))
        // 横向きのときは画面に収まるよう少し小さく
        let sideScale = 1 - 0.13 * abs(sin(th))

        ZStack {
            // 3. 表情の動き（顔自身の座標。ジャンプは顔にとっての「上」へ）
            VStack(spacing: width * 0.04) {
                HStack(spacing: width * 0.14) {
                    EyeView(shape: spec.eyes, side: .left, size: eyeSize, color: color, bg: bg)
                    EyeView(shape: spec.eyes, side: .right, size: eyeSize, color: color, bg: bg)
                }
                .scaleEffect(x: 1, y: blink)
                .offset(x: eyeX, y: eyeY)

                MouthView(shape: spec.mouth, width: width * 0.42, color: color, bg: bg)
            }
            .scaleEffect(breathe * pop)
            .rotationEffect(.degrees(tilt))
            .offset(x: shakeX, y: jumpY)
        }
        .frame(width: width, height: width * 1.15)
        .overlay(alignment: .topTrailing) {
            EmotionSymbolView(symbol: spec.symbol, tone: spec.tone, size: width * 0.26, mood: spec.mood)
                .padding(.trailing, width * 0.08)
                .offset(y: -width * 0.06)
        }
        // 2. 起き直り
        .scaleEffect(sideScale)
        .rotationEffect(.degrees(orientDeg))
        // 1. 仮想的な身体
        .scaleEffect(x: o.sx, y: o.sy)
        .rotationEffect(.degrees(o.rot))
        .offset(x: o.x, y: o.y)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AL!VE: \(spec.label)")
        // ---- ライフサイクル ----
        .onAppear {
            onScreen = true
            orientDeg = engine.alive.orientation.degrees
            updatePhysics()
        }
        .onDisappear {
            onScreen = false
            updatePhysics()
        }
        .onChange(of: reduceMotion) { updatePhysics() }
        .onChange(of: spec.asleep) { physics.asleep = spec.asleep }
        .onChange(of: pokeKey) { physics.poke() }
        .onChange(of: engine.alive.orientation) { _, next in
            // 近い方向に回る。ばねで少し行き過ぎてから止まる
            let cur = orientDeg
            let delta = ((next.degrees - cur).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180
            withAnimation(.interpolatingSpring(mass: 1, stiffness: 120, damping: 9)) {
                orientDeg = cur + delta
            }
        }
        .onChange(of: spec.tiltDeg, initial: true) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.55)) { tilt = spec.tiltDeg }
        }
        .task(id: spec.lively) { await blinkLoop() }
        .task(id: "\(spec.lively)|\(reduceMotion)") { await gazeLoop() }
        .task(id: "\(spec.asleep)|\(reduceMotion)") { await breatheLoop() }
        .task(id: spec.mood) { await moodMotion() }
    }

    // MARK: 物理

    private func updatePhysics() {
        if physicsOn {
            physics.asleep = spec.asleep
            physics.onDizzy = { [engine] in engine.dispatch(.motion(.spin)) }
            physics.start(motion: engine.motion, width: Double(width), eyeSize: Double(eyeSize))
        } else {
            physics.stop()
        }
    }

    // MARK: まばたき（不規則な間隔、たまに二回）

    private func blinkLoop() async {
        guard spec.lively else {
            withAnimation(.linear(duration: 0.08)) { blink = 1 }
            return
        }
        while !Task.isCancelled {
            if !(await pause(ms: Double.random(in: 2200...6400))) { return }
            await blinkOnce()
            if Double.random(in: 0..<1) < 0.2 {
                if !(await pause(ms: 90)) { return }
                await blinkOnce()
            }
        }
    }

    private func blinkOnce() async {
        withAnimation(.easeIn(duration: 0.07)) { blink = 0.08 }
        await pause(ms: 70)
        withAnimation(.easeOut(duration: 0.12)) { blink = 1 }
    }

    // MARK: 視線（ときどきキョロッと動く）

    private func gazeLoop() async {
        guard spec.lively, !reduceMotion else {
            withAnimation(.easeOut(duration: 0.3)) { gaze = .zero }
            return
        }
        while !Task.isCancelled {
            if !(await pause(ms: Double.random(in: 1800...5300))) { return }
            let e = Double(eyeSize)
            let tx: Double = Double.random(in: 0..<1) < 0.4 ? 0 : Double.random(in: -1...1) * e * 0.22
            let ty: Double = Double.random(in: -1...1) * e * 0.08
            withAnimation(.easeOut(duration: 0.16)) { gaze = CGSize(width: tx, height: ty) }
        }
    }

    // MARK: 呼吸（眠っている時はゆっくり深く）

    private func breatheLoop() async {
        guard !reduceMotion else {
            breathe = 1
            return
        }
        let half = spec.asleep ? 2.4 : 1.6
        let amp: CGFloat = spec.asleep ? 0.025 : 0.012
        while !Task.isCancelled {
            withAnimation(.easeInOut(duration: half)) { breathe = 1 + amp }
            if !(await pause(ms: half * 1000)) { return }
            withAnimation(.easeInOut(duration: half)) { breathe = 1 }
            if !(await pause(ms: half * 1000)) { return }
        }
    }

    // MARK: 感情ごとの全身の動き

    private func moodMotion() async {
        shakeX = 0
        switch spec.mood {
        case .surprise:
            // 持ち上げられた瞬間：跳ねる
            withAnimation(.easeOut(duration: 0.08)) {
                jumpY = -width * 0.06
                pop = 1.08
            }
            await pause(ms: 80)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.4)) {
                jumpY = 0
                pop = 1
            }
        case .anger:
            for _ in 0..<8 {
                withAnimation(.linear(duration: 0.04)) { shakeX = -5 }
                if !(await pause(ms: 40)) { return }
                withAnimation(.linear(duration: 0.04)) { shakeX = 5 }
                if !(await pause(ms: 40)) { return }
            }
            withAnimation(.linear(duration: 0.04)) { shakeX = 0 }
        case .confusion:
            for (x, ms) in [(-8.0, 70.0), (6, 120), (-3, 60), (0, 80)] {
                withAnimation(.linear(duration: ms / 1000)) { shakeX = x }
                if !(await pause(ms: ms)) { return }
            }
        case .joy:
            withAnimation(.easeOut(duration: 0.14)) { jumpY = -width * 0.03 }
            await pause(ms: 140)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.35)) { jumpY = 0 }
        case .yawn:
            withAnimation(.easeInOut(duration: 0.9)) { pop = 1.04 }
            await pause(ms: 900)
            withAnimation(.easeInOut(duration: 0.7)) { pop = 1 }
        default:
            break
        }
    }
}
