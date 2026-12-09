import SwiftUI
import AliveCore

/// 今日の睡眠画面。基本画面で、睡眠画面の出る側からスワイプすると開く（RootView）。
///
/// 過去12時間の過ごし方を、時計の文字盤と同じ配置のドーナツで見せる（12時が真上、12時間で一周）。
///   - 起きている（眠そうなときも含む）: オレンジ
///   - 寝ている: 水色
///   - アプリを閉じている・記録が始まる前: グレー
/// スマホを持ち上げて起こしてしまった時刻には、輪の上にアイコンを付ける。
/// 中心（2つの丸い矢印のマーク）をタップすると、グレーの部分が縮んで消え、
/// 閉じている時間を省いた表示に切り替わる（もう一度で戻る）。
/// 色の意味は凡例で示す（縦長の画面ではドーナツの下、横長の画面ではドーナツの横）。
struct SleepTodayView: View {
    @Environment(AppStore.self) private var app
    @State private var collapsed = false

    private static let window: Ms = 12 * 60 * 60 * 1000

    var body: some View {
        // 1分ごとに描き直す（記録が変わったときも描き直される）
        TimelineView(.everyMinute) { _ in
            let now = Date()
            let to = now.timeIntervalSince1970 * 1000
            let from = to - Self.window
            let chart = SleepDonutChart(
                segments: app.sleepLog.timeline(from: from, to: to),
                wakes: app.sleepLog.wakes(from: from, to: to),
                startAngle: Self.clockAngle(now),
                collapse: collapsed ? 1 : 0,
                toggle: {
                    withAnimation(.easeInOut(duration: 0.9)) { collapsed.toggle() }
                }
            )
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.3 {
                    HStack(spacing: 24) {
                        chart
                        SleepLegend(axis: .vertical, collapsed: collapsed)
                    }
                } else {
                    VStack(spacing: 16) {
                        chart
                        SleepLegend(axis: .horizontal, collapsed: collapsed)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 時刻の、12時間の文字盤での角度（ラジアン。真上が 12時、時計回り）。
    /// 12時間前も同じ角度になるので、輪はここから始まってここで終わる
    static func clockAngle(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let sec = Double((c.hour ?? 0) % 12) * 3600 + Double(c.minute ?? 0) * 60 + Double(c.second ?? 0)
            + Double(c.nanosecond ?? 0) / 1e9
        return sec / 43_200 * 2 * .pi - .pi / 2
    }
}

/// ドーナツ本体。collapse（0: 時間どおり / 1: 閉じている時間を省く）をアニメーションさせると、
/// 途中の値でも描き直されて、グレーの部分が少しずつ縮んでいく
private struct SleepDonutChart: View, Animatable {
    let segments: [ActivitySegment]
    let wakes: [WakeMark]
    /// 輪の始まり（= 今の時刻の角度）
    let startAngle: Double
    var collapse: Double
    let toggle: () -> Void

    var animatableData: Double {
        get { collapse }
        set { collapse = newValue }
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let line = side * 0.13
            // 外側に文字盤の目盛りを描く余白を残す
            let radius = (side - line) / 2 - side * 0.05
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let arcs = SleepDonut.arcs(segments, collapse: collapse)

            ZStack {
                Canvas { ctx, _ in
                    draw(in: &ctx, center: center, radius: radius, line: line, side: side, arcs: arcs)
                }

                // 起こされた時刻のアイコン
                ForEach(Array(wakes.enumerated()), id: \.offset) { _, mark in
                    if let p = iconPoint(mark, center: center, radius: radius) {
                        WakeIcon(cause: mark.cause, size: line * 0.8).position(p)
                    }
                }

                // 中心：2つの丸い矢印のマーク。タップで表示を切り替える（切り替えるたびに半回転する）
                Button(action: toggle) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: side * 0.11, weight: .semibold))
                        .foregroundStyle(Palette.textDim)
                        .rotationEffect(.degrees(collapse * 180))
                        .frame(width: (radius - line / 2) * 2, height: (radius - line / 2) * 2)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .position(center)
                .accessibilityLabel(accessibilitySummary)
                .accessibilityHint(collapse > 0.5 ? "タップすると12時間の表示に戻す" : "タップすると閉じていた時間を除いた表示にする")
            }
        }
    }

    /// 輪・文字盤の目盛り・今の時刻の線を描く
    private func draw(in ctx: inout GraphicsContext, center: CGPoint, radius: CGFloat, line: CGFloat,
                      side: CGFloat, arcs: [DonutArc]) {
        // 下地の輪（描くものが無いときにも形が分かるように）
        let ring = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.stroke(Path(ellipseIn: ring), with: .color(Palette.sleepClosed.opacity(0.35)), lineWidth: line)

        for arc in arcs where arc.sweep > 0.0005 {
            let a0 = startAngle + arc.start * 2 * .pi
            let a1 = startAngle + (arc.start + arc.sweep) * 2 * .pi
            var p = Path()
            // SwiftUI の座標（y が下向き）では clockwise: false が見た目の時計回り
            p.addArc(center: center, radius: radius, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
            ctx.stroke(p, with: .color(Self.color(arc.activity)), style: StrokeStyle(lineWidth: line))
        }

        // 文字盤の目盛り（時間どおりの表示のときだけ。省いた表示では時刻と角度が合わないので消していく）
        let tickOpacity = 1 - collapse
        if tickOpacity > 0.01 {
            let r = radius + line / 2 + side * 0.03
            for h in 0..<12 {
                let a = Double(h) / 12 * 2 * .pi - .pi / 2
                let size: CGFloat = h % 3 == 0 ? 5 : 3
                let x = center.x + r * CGFloat(cos(a))
                let y = center.y + r * CGFloat(sin(a))
                let dot = Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
                ctx.fill(dot, with: .color(Palette.textFaint.opacity(tickOpacity)))
            }
        }

        // 今の時刻（輪の始まりと終わり）
        let inner = radius - line / 2 - 4
        let outer = radius + line / 2 + 4
        let c = CGFloat(cos(startAngle)), s = CGFloat(sin(startAngle))
        var now = Path()
        now.move(to: CGPoint(x: center.x + inner * c, y: center.y + inner * s))
        now.addLine(to: CGPoint(x: center.x + outer * c, y: center.y + outer * s))
        ctx.stroke(now, with: .color(Palette.text), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    /// 起こされた時刻のアイコンを置く場所（輪の太さの真ん中）
    private func iconPoint(_ mark: WakeMark, center: CGPoint, radius: CGFloat) -> CGPoint? {
        guard let f = SleepDonut.position(of: mark.at, in: segments, collapse: collapse) else { return nil }
        let a = startAngle + f * 2 * .pi
        return CGPoint(x: center.x + radius * CGFloat(cos(a)), y: center.y + radius * CGFloat(sin(a)))
    }

    static func color(_ a: SleepActivity) -> Color { SleepColors.color(a) }

    /// 読み上げ用：過去12時間の合計
    private var accessibilitySummary: String {
        func total(_ a: SleepActivity) -> String {
            let ms = segments.filter { $0.activity == a }.reduce(0) { $0 + $1.duration }
            let m = Int(ms / 60_000)
            return m >= 60 ? "\(m / 60)時間\(m % 60)分" : "\(m)分"
        }
        return "過去12時間。起きていた時間 \(total(.awake))、寝ていた時間 \(total(.asleep))、閉じていた時間 \(total(.closed))。"
            + (wakes.isEmpty ? "" : "持ち上げて起こした回数 \(wakes.filter { $0.cause == .lifted }.count)回。")
    }
}

/// 起こされ方のアイコン（輪の上に置く）
private struct WakeIcon: View {
    let cause: WakeCause
    let size: CGFloat

    var body: some View {
        Image(systemName: cause == .lifted ? "iphone.gen3" : "waveform")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(Palette.bgAwake)
            .frame(width: size, height: size)
            .background(Circle().fill(Palette.text))
            .accessibilityHidden(true)
    }
}

/// 色の意味（凡例）。閉じた時間を除く表示では、グレーを薄くする
private struct SleepLegend: View {
    let axis: Axis
    let collapsed: Bool

    var body: some View {
        Group {
            if axis == .horizontal {
                HStack(spacing: 16) { items }
            } else {
                VStack(alignment: .leading, spacing: 14) { items }
            }
        }
        .animation(.easeInOut(duration: 0.9), value: collapsed)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var items: some View {
        item(.awake, symbol: "sun.max.fill", label: "起きている")
        item(.asleep, symbol: "moon.fill", label: "寝ている")
        item(.closed, symbol: "power", label: "閉じている")
            .opacity(collapsed ? 0.35 : 1)
    }

    private func item(_ a: SleepActivity, symbol: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.bgAwake)
                .frame(width: 22, height: 22)
                .background(Circle().fill(SleepColors.color(a)))
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Palette.textDim)
        }
    }
}

/// ドーナツと凡例で使う色
enum SleepColors {
    static func color(_ a: SleepActivity) -> Color {
        switch a {
        case .awake: return Palette.sleepAwake
        case .asleep: return Palette.sleepAsleep
        case .closed: return Palette.sleepClosed
        }
    }
}
