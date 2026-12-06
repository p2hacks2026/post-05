import SwiftUI
import AliveCore

/// デバッグ画面（DEBUG ビルドのみ）。
/// 疑似イベントは実機センサーと同じ AliveEngine.dispatch → AliveMachine.reduce を通る。
struct DebugView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine
    @Environment(Router.self) private var router

    private static let motions: [(MotionEvent, String)] = [
        (.lightShake, "軽い揺れ"), (.strongShake, "強い揺れ"), (.lift, "持ち上げ"),
        (.still, "静止"), (.placed, "机に設置"), (.tilt, "傾き"), (.spin, "回す（目が回る）"),
    ]
    private static let orientations: [(FaceOrientation, String)] = [
        (.portrait, "縦"), (.left, "左に倒す"), (.right, "右に倒す"), (.upsideDown, "逆さま"),
    ]
    private static let emotions: [(Emotion, String)] = [
        (.surprise, "驚き !"), (.anger, "怒り !!"), (.joy, "喜び !"),
        (.question, "疑問 ?"), (.confusion, "混乱 !?"), (.relief, "安心"),
    ]

    var body: some View {
        #if DEBUG
        content
        #else
        Color.clear.onAppear { router.goHome() }
        #endif
    }

    private var content: some View {
        let alive = engine.alive
        let face = FaceDeriver.derive(emotion: alive.emotion, sleep: alive.sleep, satiety: app.pet.satiety)
        let bg = face.asleep ? Palette.bgSleep : Palette.bgAwake

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                AliveFaceView(spec: face, width: 260, bg: bg)
                    .frame(maxWidth: .infinity)

                SectionTitle("動き（センサーと同じ経路）")
                FlowRow {
                    ForEach(Self.motions.indices, id: \.self) { i in
                        let m = Self.motions[i]
                        Chip(label: m.1, selected: false) { engine.dispatch(.motion(m.0)) }
                    }
                }

                SectionTitle("声")
                FlowRow {
                    Chip(label: "呼びかけ（起きて）", selected: false) { engine.dispatch(.voiceCall) }
                }

                SectionTitle("端末の向き")
                FlowRow {
                    ForEach(Self.orientations.indices, id: \.self) { i in
                        let o = Self.orientations[i]
                        Chip(label: o.1, selected: alive.orientTarget == o.0) { engine.dispatch(.orient(o.0)) }
                    }
                }

                SectionTitle("睡眠")
                FlowRow {
                    Chip(label: "眠気", selected: alive.sleep == .drowsy) { engine.dispatch(.force(.drowsy)) }
                    Chip(label: "浅い睡眠", selected: alive.sleep == .light) { engine.dispatch(.force(.sleep)) }
                    Chip(label: "深い睡眠", selected: alive.sleep == .deep) { engine.dispatch(.force(.deep)) }
                    Chip(label: "覚醒", selected: alive.sleep == .awake) { engine.dispatch(.force(.wake)) }
                }

                SectionTitle("感情")
                FlowRow {
                    ForEach(Self.emotions.indices, id: \.self) { i in
                        let e = Self.emotions[i]
                        Chip(label: e.1, selected: alive.emotion == e.0) { engine.dispatch(.express(e.0)) }
                    }
                }

                SectionTitle("集中・報酬")
                FlowRow {
                    Chip(label: "10秒セッション開始", selected: false) {
                        guard app.activeSession == nil else { return }
                        app.startFocus(kind: .study, plannedMs: 10_000, taskId: nil)
                        engine.dispatch(.sessionStart(.study))
                        router.push(.session)
                    }
                    Chip(label: "セッション終了", selected: false) {
                        if let r = app.finishFocus() { engine.dispatch(.sessionEnd(completed: r.record.completed)) }
                    }
                    Chip(label: "! を獲得 (+1)", selected: false) {
                        let at = nowMs()
                        let g = app.grant([RewardEntry(id: "debug:\(at)", amount: 1, reason: .debug, at: at)])
                        if !g.isEmpty { engine.dispatch(.reward(amount: 1)) }
                    }
                }

                SectionTitle("時間の倍率")
                FlowRow {
                    ForEach([1.0, 10, 60], id: \.self) { k in
                        Chip(label: "×\(Int(k))", selected: app.settings.debugTimeScale == k) {
                            app.updateSettings { $0.debugTimeScale = k }
                        }
                    }
                }

                SectionTitle("状態")
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    Text(stateText(now: ctx.date.timeIntervalSince1970 * 1000))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Palette.textDim)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusMd))
                }
            }
            .padding(16)
            .padding(.bottom, 32)
        }
        .background(bg)
    }

    private func stateText(now: Ms) -> String {
        let a = engine.alive
        let sensor = engine.sensorAvailable.map { $0 ? "あり" : "なし" } ?? "確認中"
        let still = a.stillSince.map { "\(Int((now - $0) / 1000))s" } ?? "-"
        let session = app.activeSession.map { "\($0.kind.rawValue) 残り\(Int(($0.remainingMs(now) / 1000).rounded(.up)))s" } ?? "-"
        return [
            "sensor: \(sensor)   voice: \(engine.voiceStatus)",
            "sleep: \(a.sleep.rawValue)   emotion: \(a.emotion.rawValue)",
            "focus: \(a.focus.rawValue)   pending: \(a.pending?.emotion.rawValue ?? "-")",
            "still: \(still)",
            "grumpiness: \(String(format: "%.1f", a.grumpiness))   needsComfort: \(a.needsComfort)",
            "spontaneousDrowsy: \(a.spontaneousDrowsy)",
            "orientation: \(a.orientation.rawValue) → \(a.orientTarget.rawValue)",
            "idle: \(Int((now - a.lastActivityAt) / 1000))s",
            "session: \(session)",
        ].joined(separator: "\n")
    }
}
