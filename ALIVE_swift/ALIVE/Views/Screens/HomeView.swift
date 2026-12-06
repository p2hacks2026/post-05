import SwiftUI
import AliveCore

/// ホーム：画面全体が AL!VE の顔。操作は最小限。
struct HomeView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine
    @Environment(Router.self) private var router

    @State private var feedKey = 0
    @State private var feeding = false
    @State private var pokeKey = 0
    @State private var faceMidY: CGFloat = 300
    @State private var feedMidY: CGFloat = 700

    private static let keepAwakeTag = "home"

    var body: some View {
        let alive = engine.alive
        let face = FaceDeriver.derive(emotion: alive.emotion, sleep: alive.sleep, satiety: app.pet.satiety)
        let bg = face.asleep ? Palette.bgSleep : Palette.bgAwake
        let balance = app.energy.balance

        GeometryReader { geo in
            let faceWidth = min(geo.size.width * 0.92, geo.size.height * 0.5, 520)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    topBar(balance: balance)
                        .opacity(face.asleep ? 0.22 : 1)

                    if let active = app.activeSession {
                        Button {
                            router.push(.session)
                        } label: {
                            Text("\(active.kind == .study ? "集中" : "休息")セッション中 — タップで戻る")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Palette.text)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Palette.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 10)
                    }

                    // 顔（タップでなでる）
                    AliveFaceView(spec: face, width: faceWidth, bg: bg, pokeKey: pokeKey)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { touchFace(asleep: face.asleep) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("タップしてなでる")
                        .background(GeometryReader { g in
                            Color.clear.preference(key: FaceMidKey.self, value: g.frame(in: .named("home")).midY)
                        })

                    hint(asleep: face.asleep)
                        .frame(minHeight: 64)

                    bottomBar(balance: balance)
                        .opacity(face.asleep ? 0.22 : 1)
                }
                .padding(.horizontal, 16)

                // 「!」の中心を、あげるボタン → 口 へ動かす（offset は上端基準なので半分ずらす）
                EnergyFoodView(feedKey: feedKey, fromY: feedMidY - 28, toY: faceMidY + faceWidth * 0.22 - 28, size: 56)
                    .frame(maxWidth: .infinity)
            }
            .coordinateSpace(.named("home"))
            .onPreferenceChange(FaceMidKey.self) { faceMidY = $0 }
            .onPreferenceChange(FeedMidKey.self) { feedMidY = $0 }
        }
        .background(bg.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.6), value: face.asleep)
        .toolbar(.hidden, for: .navigationBar)
        // 机の上で眠らせる体験のため、ホーム表示中は自動ロックを抑止（設定で OFF 可）
        .onAppear { updateKeepAwake(app.settings.keepAwakeOnHome) }
        .onDisappear { KeepAwake.shared.release(Self.keepAwakeTag) }
        .onChange(of: app.settings.keepAwakeOnHome) { _, v in updateKeepAwake(v) }
    }

    // MARK: 部品

    private func topBar(balance: Int) -> some View {
        HStack {
            EnergyBadge(count: balance)
            Spacer()
            #if DEBUG
            iconButton("DBG", a11y: "デバッグ") { router.push(.debug) }
            #endif
            iconButton("⚙", a11y: "設定") { router.push(.settings) }
        }
        .padding(.top, 8)
    }

    private func iconButton(_ label: String, a11y: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Palette.textDim)
                .padding(.horizontal, 10)
                .frame(minWidth: Metrics.minTouch, minHeight: Metrics.minTouch)
                .background(Palette.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11y)
    }

    @ViewBuilder
    private func hint(asleep: Bool) -> some View {
        let alive = engine.alive
        if alive.spontaneousDrowsy && alive.sleep == .drowsy && app.activeSession == nil {
            VStack(spacing: 8) {
                Text("ふぁ… ちょっと休まない？")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.textDim)
                Button("一緒に休む") { router.push(.focus(.rest)) }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 18)
                    .frame(minHeight: Metrics.minTouch)
                    .overlay(Capsule().stroke(Palette.zzz, lineWidth: 1))
            }
            .transition(.opacity)
        } else if asleep {
            HStack(spacing: 6) {
                Text("すぅ…")
                if engine.voiceStatus == .listening {
                    // マイクが開いていることを隠さない：耳をそばだてている
                    Image(systemName: "ear")
                        .accessibilityLabel("呼ぶと起きます")
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(Palette.textFaint)
        } else if engine.sensorAvailable == false {
            Text("この環境では動きを感じられないみたい")
                .font(.system(size: 15))
                .foregroundStyle(Palette.textFaint)
        }
    }

    private func bottomBar(balance: Int) -> some View {
        VStack(spacing: 12) {
            Button(action: feed) {
                HStack(spacing: 6) {
                    Text("!")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(Palette.energy)
                    Text("あげる")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Palette.text)
                }
                .padding(.horizontal, 28)
                .frame(minHeight: 56)
                .background(Palette.surfaceHigh, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(balance < 1)
            .opacity(balance < 1 ? 0.35 : 1)
            .accessibilityLabel("「!」を食べさせる（残り\(balance)個）")
            .background(GeometryReader { g in
                Color.clear.preference(key: FeedMidKey.self, value: g.frame(in: .named("home")).midY)
            })

            HStack(spacing: 10) {
                navButton("集中") { router.push(app.activeSession != nil ? .session : .focus(.study)) }
                navButton("タスク") { router.push(.tasks) }
                navButton("記録") { router.push(.records) }
            }
        }
        .padding(.bottom, 8)
    }

    private func navButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusMd))
        }
        .buttonStyle(.plain)
    }

    // MARK: 操作

    private func touchFace(asleep: Bool) {
        pokeKey += 1
        engine.dispatch(.touch)
        if !asleep { app.touchPet() }
    }

    private func feed() {
        guard !feeding else { return }
        guard app.feed() else {
            engine.dispatch(.express(.question))
            return
        }
        feeding = true
        feedKey += 1
        Task {
            await pause(ms: EnergyFoodView.flightSec * 1000)
            engine.dispatch(.fed)
            feeding = false
        }
    }

    private func updateKeepAwake(_ on: Bool) {
        if on {
            KeepAwake.shared.acquire(Self.keepAwakeTag)
        } else {
            KeepAwake.shared.release(Self.keepAwakeTag)
        }
    }
}

private struct FaceMidKey: PreferenceKey {
    static let defaultValue: CGFloat = 300
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct FeedMidKey: PreferenceKey {
    static let defaultValue: CGFloat = 700
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
