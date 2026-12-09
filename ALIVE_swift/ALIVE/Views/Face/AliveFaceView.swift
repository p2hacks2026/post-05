import SwiftUI
import AliveCore

/// 画面いっぱいの AL!VE の顔。
///
/// 3つの層で動かす（外側から）：
///   1. 仮想的な身体（BodyPhysics）… 重力・慣性・ひねり・ゼリー感。画面座標
///   2. 起き直り … 端末を横にすると、顔だけが重力に合わせて回る
///      （その内側で、設定画面・今日の睡眠画面に押されてずれる。FacePeek）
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
    /// cueSeq が変わるたびに、cue の動きを一度だけする（AliveState.cue）
    var cue: FaceCue?
    var cueSeq = 0
    /// 目・口をタップした（nil なら目・口は触れない。目・口以外のタップは親が受ける）
    var onTouchPart: ((TouchPart) -> Void)?
    /// 顔をなでている（指が一定の距離動くたびに呼ぶ）
    var onStroke: (() -> Void)?

    @Environment(AliveEngine.self) private var engine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.facePeek) private var peek
    /// 表示する向き（RootView が決める。画面を開いている間は変わらない）
    @Environment(\.faceOrientation) private var faceOrientation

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
    /// 待機中にときどき首をかしげる角度
    @State private var idleTilt: Double = 0
    /// 寝たまま片目（左）がうっすら開きかけている
    @State private var peekLeft = false
    /// 表示した時点の cueSeq（表示し直したときに、前の動きをもう一度しないように）
    @State private var shownCueSeq: Int?
    /// なでている指の、前回の位置と、まだ数えていない動いた距離
    @State private var strokeLast: CGPoint?
    @State private var strokeTravel: CGFloat = 0

    private var eyeSize: CGFloat { width * 0.2 }
    private var physicsOn: Bool { physicsEnabled && !reduceMotion && onScreen }

    var body: some View {
        let color = spec.asleep ? Palette.faceSleep : Palette.face
        let o = physics.offsets
        let th = orientDeg * Double.pi / 180
        // 横向きのときは画面に収まるよう少し小さく
        let sideScale = 1 - 0.13 * abs(sin(th))
        // 設定画面・今日の睡眠画面に押されて、空いている場所へ縮みながらずれる
        // （上下から押されるなら高さ、左右からなら幅を、空いている場所に収める）
        let pushed = min(1, abs(peek.amount))
        let pd = peek.direction
        let extent = (abs(pd.dy) * width * 1.15 + abs(pd.dx) * width) * sideScale
        // 視線の動きと感情記号のぶん、空いている場所の8割に収める
        let fitScale = min(1, peek.room * 0.8 / extent)
        let peekScale = 1 - (1 - fitScale) * pushed
        // 起きていれば、出てきた画面のほうを見る（ランダムな視線より優先）。横は大きめに動かす
        let lookX: CGFloat = spec.asleep ? 0 : -peek.amount * pd.dx * eyeSize * 0.22
        let lookY: CGFloat = spec.asleep ? 0 : -peek.amount * pd.dy * eyeSize * 0.16
        // 目玉の慣性は画面座標で計算しているので、顔の向きの座標に直す
        let eyeX = gaze.width * (1 - pushed) + lookX + CGFloat(o.eyeX * cos(th) + o.eyeY * sin(th))
        let eyeY = gaze.height * (1 - pushed) + lookY + CGFloat(-o.eyeX * sin(th) + o.eyeY * cos(th))

        ZStack {
            // 3. 表情の動き（顔自身の座標。ジャンプは顔にとっての「上」へ）
            VStack(spacing: width * 0.04) {
                HStack(spacing: width * 0.14) {
                    EyeView(shape: peekLeft ? .half : spec.eyes, side: .left, size: eyeSize, color: color, bg: bg)
                    EyeView(shape: spec.eyes, side: .right, size: eyeSize, color: color, bg: bg)
                }
                // 目を触る（指で押しやすいよう、少し広めに受ける）
                .contentShape(Rectangle().inset(by: -width * 0.04))
                .onTapGesture { onTouchPart?(.eyes) }
                .allowsHitTesting(onTouchPart != nil)
                .scaleEffect(x: 1, y: blink)
                .offset(x: eyeX, y: eyeY)

                MouthView(shape: spec.mouth, width: width * 0.42, color: color, bg: bg)
                    // 口を触る
                    .contentShape(Rectangle().inset(by: -width * 0.03))
                    .onTapGesture { onTouchPart?(.mouth) }
                    .allowsHitTesting(onTouchPart != nil)
            }
            .scaleEffect(breathe * pop)
            .rotationEffect(.degrees(tilt + idleTilt))
            .offset(x: shakeX, y: jumpY)
        }
        .frame(width: width, height: width * 1.15)
        .overlay(alignment: .topTrailing) {
            EmotionSymbolView(symbol: spec.symbol, tone: spec.tone, size: width * 0.26, mood: spec.mood)
                .padding(.trailing, width * 0.08)
                .offset(y: -width * 0.06)
        }
        // 2. 起き直り（横向きの縮小）
        .scaleEffect(sideScale)
        // 2. 押されてずれる（顔の座標。少し遅れてばねでついてくる）
        //    縮小の外側でずらすので、ずれる量は縮小の影響を受けない
        .animation(.spring(response: 0.32, dampingFraction: 0.62)) {
            $0.scaleEffect(peekScale)
                .offset(x: peek.amount * peek.shift * pd.dx, y: peek.amount * peek.shift * pd.dy)
        }
        // 2. 起き直り（回転）
        .rotationEffect(.degrees(orientDeg))
        // 1. 仮想的な身体
        .scaleEffect(x: o.sx, y: o.sy)
        .rotationEffect(.degrees(o.rot))
        .offset(x: o.x, y: o.y)
        // なでる：顔の上で指を動かす（どの向きでもよい）
        .contentShape(Rectangle())
        .simultaneousGesture(strokeGesture, isEnabled: onStroke != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AL!VE: \(spec.label)")
        // ---- ライフサイクル ----
        .onAppear {
            shownCueSeq = cueSeq
            onScreen = true
            orientDeg = faceOrientation.degrees
            updatePhysics()
        }
        .onDisappear {
            onScreen = false
            updatePhysics()
        }
        .onChange(of: reduceMotion) { updatePhysics() }
        .onChange(of: spec.asleep) { physics.asleep = spec.asleep }
        // 寝起きは弾むが控えめ（インタラクション 3）
        .onChange(of: pokeKey) { physics.poke(strength: spec.mood == .groggy ? 0.45 : 1) }
        .task(id: cueSeq) {
            guard let shown = shownCueSeq, cueSeq != shown, let cue else { return }
            await play(cue)
        }
        .onChange(of: faceOrientation) { _, next in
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

    // MARK: なでる

    /// 顔の幅の 1/4 動くごとに 1回「なでた」と数える
    private var strokeGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .local)
            .onChanged { v in
                if let last = strokeLast {
                    strokeTravel += hypot(v.location.x - last.x, v.location.y - last.y)
                }
                strokeLast = v.location
                let step = width * 0.25
                while strokeTravel >= step {
                    strokeTravel -= step
                    onStroke?()
                }
            }
            .onEnded { _ in
                strokeLast = nil
                strokeTravel = 0
            }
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
            // ときどき首をかしげる（インタラクション 23）
            if spec.mood == .normal, Double.random(in: 0..<1) < 0.15 {
                let deg = Double.random(in: 0..<1) < 0.5 ? -7.0 : 7.0
                withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { idleTilt = deg }
                if !(await pause(ms: Double.random(in: 900...1600))) { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { idleTilt = 0 }
            }
        }
        withAnimation(.easeOut(duration: 0.3)) { idleTilt = 0 }
    }

    // MARK: 一度だけの動き（AliveState.cue）

    private func play(_ cue: FaceCue) async {
        peekLeft = false
        switch cue {
        case .blink:
            // 目をぱちくり
            await blinkOnce()
            if !(await pause(ms: 110)) { return }
            await blinkOnce()
        case .lookAround:
            // きょろきょろと声の主を探す
            let e = eyeSize
            for (x, ms) in [(-0.26, 260.0), (0.26, 300), (0, 200)] {
                withAnimation(.easeInOut(duration: ms / 1000 * 0.7)) { gaze = CGSize(width: x * e, height: -0.04 * e) }
                if !(await pause(ms: ms)) { return }
            }
        case .slowWake:
            // 閉じた目がゆっくり開く
            blink = 0.08
            withAnimation(.easeOut(duration: 1.4)) { blink = 1 }
        case .peekEye:
            // 片目がうっすら開きかけて、また閉じる
            if !(await pause(ms: 250)) { return }
            withAnimation(.easeInOut(duration: 0.3)) { peekLeft = true }
            if !(await pause(ms: 900)) { return }
            withAnimation(.easeInOut(duration: 0.4)) { peekLeft = false }
        case .wiggle:
            // もぞもぞと体を動かす
            for (x, deg, ms) in [(-4.0, -3.0, 220.0), (4, 3, 260), (-2, -1, 200), (0, 0, 240)] {
                withAnimation(.easeInOut(duration: ms / 1000)) {
                    shakeX = x
                    idleTilt = deg
                }
                if !(await pause(ms: ms)) { return }
            }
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
