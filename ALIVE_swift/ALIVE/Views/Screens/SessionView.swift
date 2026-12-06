import SwiftUI
import AliveCore

/// 睡眠・集中画面：暗い背景、眠る AL!VE、残り時間、一時停止・終了のみ。
struct SessionView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine
    @Environment(Router.self) private var router

    @State private var result: (record: SessionRecord, granted: [RewardEntry])?
    @State private var confirmEnd = false
    @State private var pokeKey = 0
    @State private var finishing = false

    private static let keepAwakeTag = "session"

    var body: some View {
        let alive = engine.alive
        let face = FaceDeriver.derive(emotion: alive.emotion, sleep: alive.sleep, satiety: app.pet.satiety)

        GeometryReader { geo in
            let faceWidth = min(geo.size.width * 0.8, geo.size.height * 0.42, 440)
            Group {
                if let result {
                    resultView(result, face: face, faceWidth: faceWidth)
                } else if let active = app.activeSession {
                    runningView(active, face: face, faceWidth: faceWidth)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .background((result == nil ? Palette.bgSleep : Palette.bgAwake).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .onAppear {
            KeepAwake.shared.acquire(Self.keepAwakeTag)
            syncAliveWithSession()
        }
        .onDisappear { KeepAwake.shared.release(Self.keepAwakeTag) }
        // 予定時間に達したら自動で完了（開始時刻からの計算なので再起動後も正しい）
        .task {
            while !Task.isCancelled {
                if let a = app.activeSession, !a.isPaused, a.isFinished(nowMs()) { finish() }
                if result == nil && app.activeSession == nil { router.goHome() }
                if !(await pause(ms: 500)) { return }
            }
        }
        .task(id: confirmEnd) {
            guard confirmEnd else { return }
            if await pause(ms: 3000) { confirmEnd = false }
        }
    }

    // MARK: 実行中

    private func runningView(_ active: ActiveSession, face: FaceSpec, faceWidth: CGFloat) -> some View {
        let task = active.taskId.flatMap { id in app.tasks.first { $0.id == id } }
        return VStack(spacing: 0) {
            Text("\(active.kind == .study ? "集中" : "休息")\(task.map { " ・ ? \($0.title)" } ?? "")")
                .font(.system(size: 14))
                .foregroundStyle(Palette.textFaint)
                .padding(.top, 12)

            AliveFaceView(spec: face, width: faceWidth, bg: Palette.bgSleep, pokeKey: pokeKey)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    pokeKey += 1
                    engine.dispatch(.touch)
                }
                .accessibilityHint("タップすると AL!VE が寝ぼけます")

            VStack(spacing: 6) {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let remain = active.remainingMs(ctx.date.timeIntervalSince1970 * 1000)
                    Text(TimeFormat.clock(remain))
                        .font(.system(size: 44, weight: .light).monospacedDigit())
                        .foregroundStyle(Color(hex: 0x5A5F6B))
                        .accessibilityLabel("残り \(TimeFormat.clock(remain))")
                }
                if active.isPaused {
                    Text("一時停止中").font(.system(size: 14)).foregroundStyle(Palette.textDim)
                }
                if active.wakeUps > 0 {
                    Text("起こした回数 \(active.wakeUps)").font(.system(size: 13)).foregroundStyle(Color(hex: 0x6B5550))
                }
                HStack(spacing: 12) {
                    control(active.isPaused ? "再開" : "一時停止") { togglePause(active) }
                    control(confirmEnd ? "もう一度で終了" : "終了", danger: confirmEnd) {
                        if confirmEnd { finish() } else { confirmEnd = true }
                    }
                    .accessibilityLabel(confirmEnd ? "もう一度押すと終了" : "終了")
                }
                .padding(.top, 10)
            }
            .padding(.bottom, 16)
        }
    }

    private func control(_ label: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(danger ? Palette.danger : Color(hex: 0x7A7F8B))
                .padding(.horizontal, 16)
                .frame(minWidth: 120, minHeight: Metrics.minTouch)
                .overlay(Capsule().stroke(danger ? Palette.danger : Color(hex: 0x2A2D35), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: 結果

    private func resultView(_ r: (record: SessionRecord, granted: [RewardEntry]), face: FaceSpec, faceWidth: CGFloat) -> some View {
        let rec = r.record
        let earned = r.granted.reduce(0) { $0 + $1.amount }
        let title = rec.completed ? (rec.kind == .study ? "おつかれさま!" : "すっきり!") : "またね"
        return VStack(spacing: 6) {
            Spacer()
            AliveFaceView(spec: face, width: faceWidth, bg: Palette.bgAwake)
            Text(title)
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(Palette.text)
            Text("\(rec.kind == .study ? "集中" : "休息") \(TimeFormat.duration(rec.effectiveMs))\(rec.wakeUps > 0 ? " ・ 起こした回数 \(rec.wakeUps)" : "")")
                .font(.system(size: 15))
                .foregroundStyle(Palette.textDim)
            if earned > 0 {
                (Text("!").foregroundStyle(Palette.energy) + Text(" × \(earned) を手に入れた"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .padding(.top, 4)
            } else if rec.kind == .study {
                Text("10分ごとに「!」が生まれます")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textFaint)
            }
            Spacer()
            PrimaryButton(label: "ホームへ") { router.goHome() }
                .padding(.bottom, 16)
        }
    }

    // MARK: 操作

    /// 再起動・画面復帰時に AL!VE の状態をセッションと合わせる
    private func syncAliveWithSession() {
        guard let a = app.activeSession else { return }
        if a.isPaused && engine.alive.focus != .paused {
            engine.dispatch(.sessionPause)
        } else if !a.isPaused && engine.alive.focus == .off {
            engine.dispatch(.sessionStart(a.kind))
        }
    }

    private func togglePause(_ active: ActiveSession) {
        if active.isPaused {
            app.resumeFocus()
            engine.dispatch(.sessionResume(active.kind))
        } else {
            app.pauseFocus()
            engine.dispatch(.sessionPause)
        }
    }

    private func finish() {
        guard !finishing, let r = app.finishFocus() else { return }
        finishing = true
        result = r
        // ユーザの意図した終了なので、出かかっていた怒りの反応も取り消される
        engine.dispatch(.sessionEnd(completed: r.record.completed))
    }
}
