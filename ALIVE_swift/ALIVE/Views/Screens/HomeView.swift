import SwiftUI
import AliveCore

/// 基本画面：画面中央に AL!VE の顔
struct HomeView: View {
    @Environment(AliveEngine.self) private var engine

    @State private var pokeKey = 0
    /// 仲間とつながった回数（顔が弾む）
    @State private var linkedCount = 0

    private static let keepAwakeTag = "home"

    var body: some View {
        let alive = engine.alive
        let face = FaceDeriver.derive(emotion: alive.emotion, sleep: alive.sleep)
        let bg = face.asleep ? Palette.bgSleep : Palette.bgAwake

        // 顔は画面全体のちょうど真ん中に置く（ノッチ・ホームバーの余白で上下にずれると、
        // 横向きにしたときに左右のずれとして目立つため）
        GeometryReader { geo in
            let faceWidth = min((geo.size.width - 32) * 0.92, geo.size.height * 0.5, 520)
            ZStack {
                AliveFaceView(spec: face, width: faceWidth, bg: bg, pokeKey: pokeKey, cue: alive.cue, cueSeq: alive.cueSeq,
                              onTouchPart: { engine.dispatch(.touch($0)) },
                              onStroke: { engine.dispatch(.stroke) },
                              sleepRhythm: alive.isAsleep ? SleepRhythm(alive) : nil,
                              searching: alive.searching)
                    // つながったら、一瞬ふくらむ
                    .keyframeAnimator(initialValue: 1.0, trigger: linkedCount) { view, scale in
                        view.scaleEffect(scale)
                    } keyframes: { _ in
                        KeyframeTrack {
                            CubicKeyframe(1.08, duration: 0.18)
                            CubicKeyframe(1.0, duration: 0.3)
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            // 目と口以外（顔の外も含む）のタップ。目・口のタップは AliveFaceView が受ける
            .onTapGesture { touchFace() }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("タップすると喜ぶ。顔をなでることもできる")
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            if engine.sensorAvailable == false {
                Text("この環境では動きを感じられないみたい")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.textFaint)
                    .frame(minHeight: 64)
            }
        }
        .background(bg.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.6), value: face.asleep)
        .onChange(of: alive.emotion == .linked) { _, linked in
            guard linked else { return }
            linkedCount += 1
        }
        // 机の上で眠らせる体験のため、基本画面の表示中は自動ロックを抑止する
        .onAppear { KeepAwake.shared.acquire(Self.keepAwakeTag) }
        .onDisappear { KeepAwake.shared.release(Self.keepAwakeTag) }
    }

    private func touchFace() {
        // 寝ているときは押し込まれもしない（インタラクション 39・46）
        if !engine.alive.isAsleep { pokeKey += 1 }
        engine.dispatch(.touch(.body))
    }
}
