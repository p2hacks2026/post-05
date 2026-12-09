import SwiftUI
import AliveCore

/// 基本画面：画面中央に AL!VE の顔
struct HomeView: View {
    @Environment(AliveEngine.self) private var engine

    @State private var pokeKey = 0

    private static let keepAwakeTag = "home"

    var body: some View {
        let alive = engine.alive
        let face = FaceDeriver.derive(emotion: alive.emotion, sleep: alive.sleep)
        let bg = face.asleep ? Palette.bgSleep : Palette.bgAwake

        // 顔は画面全体のちょうど真ん中に置く（ノッチ・ホームバーの余白で上下にずれると、
        // 横向きにしたときに左右のずれとして目立つため）
        GeometryReader { geo in
            let faceWidth = min((geo.size.width - 32) * 0.92, geo.size.height * 0.5, 520)
            AliveFaceView(spec: face, width: faceWidth, bg: bg, pokeKey: pokeKey, cue: alive.cue, cueSeq: alive.cueSeq,
                          onTouchPart: { engine.dispatch(.touch($0)) },
                          onStroke: { engine.dispatch(.stroke) },
                          sleepRhythm: alive.isAsleep ? SleepRhythm(alive) : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                // 目と口以外（顔の外も含む）のタップ。目・口のタップは AliveFaceView が受ける
                .onTapGesture { touchFace() }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("タップすると喜ぶ。顔をなでることもできる")
                // 顔がある場所。横向きでも収まるよう、顔の高さ（幅の1.15倍）の正方形にする
                .preference(key: FaceRectKey.self, value: {
                    let f = geo.frame(in: .global)
                    let side = faceWidth * 1.15
                    return CGRect(x: f.midX - side / 2, y: f.midY - side / 2, width: side, height: side)
                }())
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
