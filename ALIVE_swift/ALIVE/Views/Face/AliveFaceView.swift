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
    /// 寝ているときの寝息・いびきの周期（音と同じ周期で、呼吸・いびきの口・Zzz を動かす）
    var sleepRhythm: SleepRhythm?
    /// 仲間を探している（顔の右上で輪が回り、きょろきょろする）
    var searching = false

    @Environment(AliveEngine.self) private var engine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.facePeek) private var peek
    /// 表示する向き（RootView が決める。画面を開いている間は変わらない）
    @Environment(\.faceOrientation) private var faceOrientation
    /// ユーザ固有の見た目（目・眉・鼻・口の種類）
    @Environment(\.faceLook) private var look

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
    /// 待機中のしぐさ（跳ねる・揺れる・体ごと見る・背伸び）の、ずれ・傾き・縦の伸び
    @State private var idleX: CGFloat = 0
    @State private var idleY: CGFloat = 0
    @State private var idleRot: Double = 0
    @State private var stretch: CGFloat = 1
    /// 寝たまま片目（画面の右側の目）がうっすら開きかけている
    /// 表示した時点の cueSeq（表示し直したときに、前の動きをもう一度しないように）
    @State private var shownCueSeq: Int?
    /// 最新の寝息・いびきの周期（動いているループが読む）
    @State private var liveRhythm: SleepRhythm?
    /// いびきの強さ 0...1（口が開き、Zzz が膨らむ）
    @State private var snore: CGFloat = 0
    /// 寝返り：-1 左へ・0 まっすぐ・1 右へ
    @State private var sleepLean: Double = 0
    /// なでている指の、前回の位置と、まだ数えていない動いた距離
    /// 仲間を探しているときの視線（設定画面に押されていても動かす）
    @State private var searchGaze: CGSize = .zero
    /// 仲間とつながった時刻（顔の後ろの大きな波）
    @State private var linkedAt: Date?
    @State private var strokeLast: CGPoint?
    @State private var strokeTravel: CGFloat = 0
    /// この指の動きが、なでるかどうか（nil: まだ決めていない / false: 画面を開閉する向きなので数えない）
    @State private var strokeAcross: Bool?
    /// なでられている間、指の動きについていく量（顔の座標。顔の幅に対する割合）
    @State private var strokeLean: CGSize = .zero

    private var eyeSize: CGFloat { width * 0.2 }

    /// 設定画面・今日の睡眠画面が出ていて、AL!VE が起きている（ほかの感情を出していない）。
    /// このときは目を見開いて瞳を画面へ寄せ、口を O の字に開き、眉を上げ、顔のパーツごと画面のほうへ寄せて見つめる
    private var interested: Bool { canStare && abs(peek.amount) > 0.35 }
    /// 起きていて、ほかの感情を出していない（画面が出てきたら見つめる）
    private var canStare: Bool { !spec.asleep && !searching && [.normal, .drowsy].contains(spec.mood) }
    /// 輪の記号を出すか（探している間と、つながって喜んでいる間）
    private var showLink: Bool { searching || spec.mood == .linked }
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
        // 起きていれば、出てきた画面のほうを見る（ランダムな視線より優先）。横は大きめに動かす。
        // 見つめているとき（interested）は大げさに：目・眉・鼻・口をまとめて画面の側へ大きく寄せ、
        // 目はさらにその先へ。画面の向きに少しつぶして、顔がそちらへ傾いたように見せる
        let st = stare(pushed: pushed, peekScale: peekScale)
        let lookX: CGFloat = spec.asleep ? 0 : (interested ? st.lookX : -peek.amount * pd.dx * eyeSize * 0.22)
        let lookY: CGFloat = spec.asleep ? 0 : (interested ? st.lookY : -peek.amount * pd.dy * eyeSize * 0.16)
        let squashX: CGFloat = interested ? 1 - 0.1 * abs(pd.dx) : 1
        let squashY: CGFloat = interested ? 1 - 0.1 * abs(pd.dy) : 1
        // 見つめるときは目を見開き、瞳を画面のほうへ寄せる（眠そうなときは半目のまま）
        let eyeShape: EyeShape = interested && spec.mood == .normal ? .wide : spec.eyes
        let pupil: CGSize = st.pupil
        // 起きているときの呼吸は、縦に伸びて上に少し浮く（寝ているときは全体がふくらむ）
        let b = breathe - 1
        let breatheX = spec.asleep ? breathe : 1 + b * 0.5
        let breatheLift: CGFloat = spec.asleep ? 0 : -b * width * 0.6
        // 目玉の慣性は画面座標で計算しているので、顔の向きの座標に直す
        let inertiaX = CGFloat(o.eyeX * cos(th) + o.eyeY * sin(th))
        let inertiaY = CGFloat(-o.eyeX * sin(th) + o.eyeY * cos(th))
        let eyeX: CGFloat = gaze.width * (1 - pushed) + searchGaze.width + lookX + inertiaX
        let eyeY: CGFloat = gaze.height * (1 - pushed) + searchGaze.height + lookY + inertiaY
        // 押されてずれる量（見つめるときは、さらに横へずれて少し離れる）
        let shiftX: CGFloat = peek.amount * peek.shift * pd.dx + st.sideX
        let shiftY: CGFloat = peek.amount * peek.shift * pd.dy + st.sideY

        ZStack {
            // 3. 表情の動き（顔自身の座標。ジャンプは顔にとっての「上」へ）
            // 目と口の配置は白銀比: 目と目の間隔（中心どうし 0.40）: 目から口まで（縦）＝ √2 : 1。
            // チームの Figma の顔の見本と同じ比。すき間 0.027 で、実際に描かれた目と口の中心が 1.40〜1.41 になる
            VStack(spacing: width * 0.027) {
                HStack(spacing: width * 0.14) {
                    EyeView(shape: eyeShape, side: .left, size: eyeSize, color: color, bg: bg, style: look.leftEye, pupilShift: pupil, staring: interested)
                    EyeView(shape: eyeShape, side: .right, size: eyeSize, color: color, bg: bg, style: look.rightEye, pupilShift: pupil, staring: interested)
                }
                // 目を触る（指で押しやすいよう、少し広めに受ける）
                .contentShape(Rectangle().inset(by: -width * 0.04))
                .onTapGesture { onTouchPart?(.eyes) }
                .allowsHitTesting(onTouchPart != nil)
                .scaleEffect(x: 1, y: blink)
                .offset(x: eyeX, y: eyeY)
                // 眉（ある見た目のときだけ）。まばたきでは縮まず、視線には少しだけついていく
                .overlay(alignment: .top) {
                    if let brow = look.brow {
                        HStack(spacing: width * 0.14) {
                            BrowView(style: brow, side: .left, pose: browPose, size: eyeSize, color: color)
                            BrowView(style: brow, side: .right, pose: browPose, size: eyeSize, color: color)
                        }
                        .offset(x: eyeX * 0.3, y: -eyeSize * 0.32 + eyeY * 0.3)
                        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: browPose)
                        .allowsHitTesting(false)
                    }
                }

                MouthView(shape: interested ? .o : spec.mouth, width: width * 0.42, color: color, bg: bg, open: snore, style: look.mouth)
                    .scaleEffect(interested ? 0.8 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: interested)
                    // 口を触る
                    .contentShape(Rectangle().inset(by: -width * 0.03))
                    .onTapGesture { onTouchPart?(.mouth) }
                    .allowsHitTesting(onTouchPart != nil)
                    // 鼻（ある見た目のときだけ）。目と口のあいだ
                    .overlay(alignment: .top) {
                        if let nose = look.nose {
                            NoseView(style: nose, width: width, color: color)
                                .offset(y: -width * 0.035)
                                .allowsHitTesting(false)
                        }
                    }
            }
            // テンプレ顔の飾り（耳・模様など）とアクセサリー。目・口の後ろと前に置き、呼吸・跳ねる動きには一緒についていく。
            // 目のまわりの飾り（メガネ・目のまわりの模様・骸骨の目の穴）は、目と同じだけずらす（まばたきでは縮めない）
            .background {
                ZStack {
                    if FaceDecorView.has(look, .under) {
                        FaceDecorView(look: look, layer: .under, width: width, asleep: spec.asleep)
                    }
                    if FaceDecorView.has(look, .eyesUnder) {
                        FaceDecorView(look: look, layer: .eyesUnder, width: width, asleep: spec.asleep)
                            .offset(x: eyeX, y: eyeY)
                    }
                }
            }
            .overlay {
                ZStack {
                    if FaceDecorView.has(look, .over) {
                        FaceDecorView(look: look, layer: .over, width: width, asleep: spec.asleep)
                    }
                    if FaceDecorView.has(look, .eyesOver) {
                        FaceDecorView(look: look, layer: .eyesOver, width: width, asleep: spec.asleep)
                            .offset(x: eyeX, y: eyeY)
                    }
                }
            }
            .scaleEffect(x: breatheX * pop * (1 - (stretch - 1) * 0.5), y: breathe * pop * stretch, anchor: .bottom)
            .rotationEffect(.degrees(tilt + idleTilt + idleRot + st.tilt + sleepLean * 10 + Double(strokeLean.width) * 120))
            .offset(x: shakeX + idleX + CGFloat(sleepLean) * width * 0.05 + strokeLean.width * width,
                    y: jumpY + idleY + breatheLift + strokeLean.height * width)
            .scaleEffect(x: squashX, y: squashY)
            .offset(x: st.leanX, y: st.leanY)
            .animation(.spring(response: 0.45, dampingFraction: 0.62), value: interested)
        }
        .frame(width: width, height: width * 1.15)
        .overlay(alignment: .topTrailing) {
            EmotionSymbolView(symbol: spec.symbol, tone: spec.tone, size: width * 0.26, mood: spec.mood)
                // いびきに合わせて Zzz が膨らんだり縮んだりする
                .scaleEffect(1 + 0.3 * snore, anchor: .bottomLeading)
                .padding(.trailing, width * 0.08)
                .offset(y: -width * 0.06)
        }
        .overlay(alignment: .topTrailing) {
            // 仲間を探している間は輪が回り、つながったら輪が絡み合って鎖になる（「!」と同じ場所）
            ZStack {
                if showLink {
                    LinkRingsView(linked: spec.mood == .linked, size: width * 0.26, bg: bg)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .offset(x: width * 0.02, y: -width * 0.13)
            .animation(.easeOut(duration: 0.45), value: showLink)
        }
        // 仲間を探している間の波紋と、つながったときの大きな波。顔の後ろに置き、
        // 画面に押されて顔がずれたり縮んだりしても、顔の中心から広がるようにする
        .background {
            if searching || linkedAt != nil {
                SearchEchoView(searching: searching, linkedAt: linkedAt, faceWidth: width, reach: width * 1.5)
                    .frame(width: width * 3, height: width * 3)
            }
        }
        // 2. 起き直り（横向きの縮小）
        .scaleEffect(sideScale)
        // 2. 押されてずれる（顔の座標。少し遅れてばねでついてくる）
        //    縮小の外側でずらすので、ずれる量は縮小の影響を受けない
        .animation(.spring(response: 0.32, dampingFraction: 0.62)) {
            $0.scaleEffect(peekScale)
                .offset(x: shiftX, y: shiftY)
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
        .onChange(of: spec.asleep) { _, asleep in
            physics.asleep = asleep
            // 起きたら、寝返りの傾きといびきの口を戻す
            if !asleep {
                withAnimation(.easeOut(duration: 0.5)) {
                    sleepLean = 0
                    snore = 0
                }
            }
        }
        .onChange(of: spec.mood == .linked) { _, linked in
            if linked { linkedAt = Date() }
        }
        .task(id: linkedAt) {
            // 大きな波が広がり終わったら、片付ける
            guard linkedAt != nil else { return }
            try? await Task.sleep(for: .seconds(SearchEchoView.burstSeconds + 0.3))
            if !Task.isCancelled { linkedAt = nil }
        }
        .onChange(of: pokeKey) { physics.poke(strength: 1) }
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
        .task(id: "\(spec.lively)|\(reduceMotion)|\(interested)|\(searching)") { await gazeLoop() }
        .task(id: "\(spec.lively)|\(spec.mood == .normal)|\(reduceMotion)|\(interested)|\(searching)") { await idleLoop() }
        .task(id: searching) { await searchLoop() }
        // 寝息・いびき。いびきが止まったときだけやり直す（寝息 → いびきは、ループの中で切り替える）
        .onChange(of: sleepRhythm, initial: true) { _, r in liveRhythm = r }
        .task(id: "\(spec.asleep)|\(reduceMotion)|\(sleepRhythm == nil)|\(sleepRhythm?.quietUntil ?? 0)") {
            if spec.asleep, sleepRhythm != nil {
                await sleepRhythmLoop()
            } else {
                await breatheLoop()
            }
        }
        .task(id: spec.mood) { await moodMotion() }
    }

    /// 画面を見つめるときの、顔の置き場所と向き
    private struct Stare {
        var lookX: CGFloat = 0, lookY: CGFloat = 0
        var leanX: CGFloat = 0, leanY: CGFloat = 0
        var tilt: Double = 0
        var sideX: CGFloat = 0, sideY: CGFloat = 0
        var pupil: CGSize = .zero
    }

    /// 見つめるときは、空いている場所の右寄りで画面から少し離れ、そこから画面の中心を斜めに見る。
    /// 目・眉・鼻・口をまとめてその向きへ寄せ、目はさらに先へ、瞳も寄せ、首も少し傾ける
    private func stare(pushed: CGFloat, peekScale: CGFloat) -> Stare {
        let pd = peek.direction
        let a = peek.amount
        // 開閉の向きと直角で、縦向きなら右
        let px = pd.dy, py = -pd.dx
        // 顔から画面の中心への向き（単位ベクトル × 画面の出ている割合）
        let rx = -a * pd.dx - px * 0.6 * pushed
        let ry = -a * pd.dy - py * 0.6 * pushed
        let len = max(0.001, hypot(rx, ry))
        let tx = rx / len * pushed, ty = ry / len * pushed
        var s = Stare()
        if interested {
            s.lookX = tx * eyeSize * 0.44
            s.lookY = ty * eyeSize * 0.32
            s.leanX = tx * width * 0.10
            s.leanY = ty * width * 0.10
            s.tilt = Double(tx) * 10
            s.pupil = CGSize(width: tx * 0.24, height: ty * 0.24)
        }
        // 横にずれる・少し離れる（画面の開き具合に合わせて動く）
        let side: CGFloat = canStare ? pushed * peekScale : 0
        s.sideX = (px * width * 0.3 + a * pd.dx * width * 0.05) * side
        s.sideY = (py * width * 0.3 + a * pd.dy * width * 0.05) * side
        return s
    }

    // MARK: なでる

    /// 顔の幅の 1/4 動くごとに 1回「なでた」と数える。
    /// 設定画面・今日の睡眠画面を開閉する向きの動きはスワイプ（RootView）なので数えず、それと直角の向きだけ数える。
    /// 向きは RootView と同じく、動き始めて 12pt で決める
    private var strokeGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { v in
                if strokeAcross == nil {
                    let m = RootView.split(v.translation, faceOrientation)
                    guard hypot(m.along, m.across) >= RootView.axisDecisionDistance else { return }
                    strokeAcross = abs(m.across) >= abs(m.along)
                }
                guard strokeAcross == true else { return }
                if let last = strokeLast {
                    strokeTravel += hypot(v.location.x - last.x, v.location.y - last.y)
                }
                strokeLast = v.location
                // 指の動きに顔がついていく（なでた向きに少し寄って傾く。寝ていても）
                let t = RootView.toFace(v.translation, faceOrientation)
                let limit: CGFloat = 0.06
                let lean = CGSize(width: max(-limit, min(limit, t.width / width * 0.12)),
                                  height: max(-limit / 2, min(limit / 2, t.height / width * 0.06)))
                withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) { strokeLean = lean }
                let step = width * 0.25
                while strokeTravel >= step {
                    strokeTravel -= step
                    onStroke?()
                }
            }
            .onEnded { _ in
                strokeLast = nil
                strokeTravel = 0
                strokeAcross = nil
                withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { strokeLean = .zero }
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
        guard spec.lively, !reduceMotion, !interested, !searching else {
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

    /// 眉の形。見つめているときは、高く上げて興味深そうにする
    private var browPose: BrowPose { interested ? .high : spec.brow }

    // MARK: 待機中のしぐさ（4〜10秒に1回。インタラクション 23 の待機の動きを広げたもの）

    private func idleLoop() async {
        guard spec.lively, spec.mood == .normal, !reduceMotion, !interested, !searching else {
            withAnimation(.easeOut(duration: 0.3)) {
                idleX = 0
                idleY = 0
                idleRot = 0
                stretch = 1
            }
            return
        }
        while !Task.isCancelled {
            if !(await pause(ms: Double.random(in: 4000...10000))) { return }
            switch Int.random(in: 0..<5) {
            case 0:
                // その場で小さく跳ねる（2回）
                for h in [0.045, 0.03] {
                    withAnimation(.easeOut(duration: 0.12)) { idleY = -width * h }
                    if !(await pause(ms: 120)) { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.5)) { idleY = 0 }
                    if !(await pause(ms: 260)) { return }
                }
            case 1:
                // 体を左右にゆらゆら揺らす
                for d in [1.0, -1, 1, -1, 0] {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        idleRot = d * 5
                        idleX = CGFloat(d) * width * 0.02
                    }
                    if !(await pause(ms: 450)) { return }
                }
            case 2:
                // どこかを見て、体もそちらへ少し寄る
                let d: CGFloat = Bool.random() ? 1 : -1
                withAnimation(.easeOut(duration: 0.18)) { gaze = CGSize(width: d * eyeSize * 0.26, height: -eyeSize * 0.03) }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.08)) {
                    idleX = d * width * 0.05
                    idleRot = Double(d) * 4
                }
                if !(await pause(ms: Double.random(in: 1200...2000))) { return }
                withAnimation(.easeInOut(duration: 0.3)) { gaze = .zero }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
                    idleX = 0
                    idleRot = 0
                }
            case 3:
                // 背伸び（縦に伸びて、少し止まってから戻る）
                withAnimation(.easeInOut(duration: 0.6)) { stretch = 1.08 }
                if !(await pause(ms: 900)) { return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.45)) { stretch = 1 }
            default:
                // まばたきを2回
                await blinkOnce()
                if !(await pause(ms: 110)) { return }
                await blinkOnce()
            }
        }
    }

    // MARK: 仲間を探す（大きめにきょろきょろ：左を見て止まり、右を見て止まる。体ごとずれて傾く）

    private func searchLoop() async {
        guard searching else {
            withAnimation(.easeOut(duration: 0.4)) {
                searchGaze = .zero
                idleX = 0
                idleRot = 0
            }
            return
        }
        // 目を覚ますのを待ってから探し始める
        if !(await pause(ms: 600)) { return }
        while !Task.isCancelled {
            for d in [-1.0, 1.0] {
                withAnimation(.easeInOut(duration: 0.45)) {
                    searchGaze = CGSize(width: d * eyeSize * 0.32, height: -eyeSize * 0.03)
                }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.7).delay(0.06)) {
                    idleX = CGFloat(d) * width * 0.085
                    idleRot = d * 8
                }
                if !(await pause(ms: 1600)) { return }
            }
        }
    }

    // MARK: 一度だけの動き（AliveState.cue）

    private func play(_ cue: FaceCue) async {
        switch cue {
        case .blink:
            // 目をぱちくり
            await blinkOnce()
            if !(await pause(ms: 110)) { return }
            await blinkOnce()
        case .lookAround:
            // きょろきょろと声の主を探す。体ごと左・右・左と見回し（目が先、体が少し遅れてついていく）、
            // 正面に戻って小さく跳ねる。合わせて AliveConfig.lookAroundMs（1.3秒）に収める
            let e = eyeSize
            for (d, ms) in [(-1.0, 300.0), (1, 360), (-0.7, 280), (0, 240)] {
                withAnimation(.easeInOut(duration: ms / 1000 * 0.75)) { gaze = CGSize(width: d * 0.3 * e, height: -0.04 * e) }
                withAnimation(.spring(response: ms / 1000 * 1.1, dampingFraction: 0.7).delay(0.06)) {
                    shakeX = CGFloat(d) * width * 0.08
                    idleTilt = d * 8
                }
                if !(await pause(ms: ms)) { return }
            }
            withAnimation(.easeOut(duration: 0.1)) { jumpY = -width * 0.025 }
            if !(await pause(ms: 100)) { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { jumpY = 0 }
        case .slowWake:
            // 閉じた目が開く（開ききったところで喜ぶ）
            blink = 0.08
            withAnimation(.easeOut(duration: AliveConfig.slowWakeMs / 1000)) { blink = 1 }
        case .rollOver:
            // ゆっくり寝返りを打つ（まっすぐ → 左右どちらか → まっすぐ …）
            let next: Double = sleepLean != 0 ? 0 : (Bool.random() ? 1 : -1)
            withAnimation(.easeInOut(duration: 2.4)) { sleepLean = next }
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

    // MARK: 寝息・いびき（音と同じ周期。深い眠りでは呼吸がさらに遅くなる）

    private func sleepRhythmLoop() async {
        guard !reduceMotion, var r = liveRhythm ?? sleepRhythm else {
            breathe = 1
            snore = 0
            return
        }
        // いびきが止まっている間は、静かに待つ
        let quiet = r.quietUntil - nowMs()
        if quiet > 0 {
            withAnimation(.easeOut(duration: 0.4)) {
                breathe = 1
                snore = 0
            }
            if !(await pause(ms: quiet)) { return }
        }
        while !Task.isCancelled {
            // 寝息 → いびきの切り替え（deepAt）は、止めずにここで受け取る
            r = liveRhythm ?? r
            let now = nowMs()
            var epoch = r.epoch
            var deep = r.deep
            if !deep, r.deepAt != 0, now >= r.deepAt {
                epoch = r.deepAt
                deep = true
            }
            var t = Self.rhythmTiming(deep: deep)
            var untilInhale = t.inhaleStart - Self.phase(now, epoch, t.cycle)
            if untilInhale < 0 { untilInhale += t.cycle }
            if !deep, r.deepAt != 0, now + untilInhale >= r.deepAt {
                // 次の寝息を吸う前にいびきに変わるので、いびきの周期で待つ
                epoch = r.deepAt
                deep = true
                t = Self.rhythmTiming(deep: true)
                untilInhale = t.inhaleStart - Self.phase(now, epoch, t.cycle)
                if untilInhale < 0 { untilInhale += t.cycle }
            }
            if !(await pause(ms: untilInhale)) { return }
            withAnimation(.easeInOut(duration: (t.inhaleEnd - t.inhaleStart) / 1000)) {
                breathe = 1 + t.amp
                if deep { snore = 1 }
            }
            if !(await pause(ms: t.inhaleEnd - t.inhaleStart)) { return }
            withAnimation(.easeInOut(duration: (t.exhaleEnd - t.inhaleEnd) / 1000)) {
                breathe = 1
                snore = 0
            }
            if !(await pause(ms: t.exhaleEnd - t.inhaleEnd)) { return }
        }
    }

    /// 音のファイルと同じ区切り（ms）：吸う inhaleStart〜inhaleEnd、吐く 〜exhaleEnd
    private static func rhythmTiming(deep: Bool) -> (cycle: Double, inhaleStart: Double, inhaleEnd: Double, exhaleEnd: Double, amp: CGFloat) {
        deep ? (AliveConfig.snoreCycleMs, 200, 2400, 4800, 0.03)
             : (AliveConfig.breathCycleMs, 200, 2000, 4300, 0.025)
    }

    /// 周期の中の位置（epoch より前でも 0..<cycle に収める）
    private static func phase(_ now: Ms, _ epoch: Ms, _ cycle: Double) -> Double {
        let x = (now - epoch).truncatingRemainder(dividingBy: cycle)
        return x < 0 ? x + cycle : x
    }

    // MARK: 呼吸（眠っている時はゆっくり深く）

    private func breatheLoop() async {
        guard !reduceMotion else {
            breathe = 1
            return
        }
        let half = spec.asleep ? 2.4 : 1.6
        let amp: CGFloat = spec.asleep ? 0.025 : 0.03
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

/// 寝息・いびきの周期（AliveState から）
struct SleepRhythm: Equatable {
    /// 周期の始まり（sleepRhythmEpoch）
    var epoch: Ms
    var deep: Bool
    /// 寝息からいびきに切り替わる時刻（0 なら予定なし）
    var deepAt: Ms = 0
    /// この時刻まではいびきが止まっている
    var quietUntil: Ms = 0

    init(_ s: AliveState) {
        epoch = s.sleepRhythmEpoch
        deep = s.sleep == .deep
        deepAt = s.deepAt
        quietUntil = s.snoreQuietUntil
    }
}
