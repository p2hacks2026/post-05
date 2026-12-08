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

        GeometryReader { geo in
            let faceWidth = min(geo.size.width * 0.92, geo.size.height * 0.5, 520)
            VStack(spacing: 0) {
                AliveFaceView(spec: face, width: faceWidth, bg: bg, pokeKey: pokeKey)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { touchFace() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("タップしてなでる")

                if engine.sensorAvailable == false {
                    Text("この環境では動きを感じられないみたい")
                        .font(.system(size: 15))
                        .foregroundStyle(Palette.textFaint)
                        .frame(minHeight: 64)
                }
            }
            .padding(.horizontal, 16)
        }
        .background(bg.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.6), value: face.asleep)
        // 机の上で眠らせる体験のため、基本画面の表示中は自動ロックを抑止する
        .onAppear { KeepAwake.shared.acquire(Self.keepAwakeTag) }
        .onDisappear { KeepAwake.shared.release(Self.keepAwakeTag) }
    }

    private func touchFace() {
        pokeKey += 1
        engine.dispatch(.touch)
    }
}
