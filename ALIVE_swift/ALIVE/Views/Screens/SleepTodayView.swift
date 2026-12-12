import SwiftUI
import AliveCore

/// 今日の睡眠画面。基本画面で、睡眠画面の出る側からスワイプすると開く（RootView）。
///
/// 過去12時間の過ごし方を、時計の文字盤と同じ配置のドーナツで見せる（12時が真上、12時間で一周）。
///   - 起きている（眠そうなときも含む）: オレンジ
///   - 寝ている: 水色
///   - みんなで寝ている（みんなで作業していて、仲間も全員寝ている）: 緑
///   - アプリを閉じている・記録が始まる前: グレー
/// 起こした時刻には、輪の上にアイコンを付ける（持ち上げて起こした・名前を呼んで／なでて起こした）。
/// 開いたときは、閉じている時間（グレー）を省いた表示で、中心に「『名前』が今日寝た時間」を出す。
/// 合計は輪（過去12時間）とは別に、その日の0時から今までを数える（0時で0に戻る。0時をまたいだ睡眠は0時で分ける）。
/// 中心の丸いボタン（2つの丸い矢印のマーク）をタップすると、グレーの部分が広がって
/// 12時間どおりの表示になる（寝た時間の代わりに今の時刻「23:15」が出て、文字盤の数字と目盛りも出る）。もう一度で戻る。
/// 画面を閉じたら、次に開いたときのために省いた表示へ戻しておく。
/// 色の意味は凡例で示す（縦長の画面ではドーナツの下、横長の画面ではドーナツの横）。
/// 輪にみんなで寝た時間があれば凡例に緑を加え、今日みんなで寝た時間があれば、その下に「今日みんなで集中した時間」の合計を出す
/// （無ければ出さない）。
struct SleepTodayView: View {
    /// この画面が開いているか（RootView が渡す）
    var opened = false
    @Environment(AppStore.self) private var app
    @State private var collapsed = true

    private static let window: Ms = 12 * 60 * 60 * 1000

    var body: some View {
        // 1分ごとに描き直す（記録が変わったときも描き直される）
        TimelineView(.everyMinute) { _ in
            let now = Date()
            let to = now.timeIntervalSince1970 * 1000
            let from = to - Self.window
            let segments = app.sleepLog.timeline(from: from, to: to)
            let ringTogether = segments.contains { $0.activity == .together }
            // 合計は今日（0時から今まで）の分
            let today = Calendar.current.startOfDay(for: now).timeIntervalSince1970 * 1000
            let together = app.sleepLog.total(.together, from: today, to: to)
            let chart = SleepDonutChart(
                segments: segments,
                wakes: app.sleepLog.wakes(from: from, to: to),
                sleptToday: app.sleepLog.sleptTotal(from: today, to: to),
                togetherToday: together,
                name: app.callName.display,
                now: now,
                clockStart: Self.clockAngle(now),
                collapse: collapsed ? 1 : 0,
                toggle: {
                    withAnimation(.easeInOut(duration: 0.9)) { collapsed.toggle() }
                }
            )
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.3 {
                    HStack(spacing: 24) {
                        chart
                        VStack(alignment: .leading, spacing: 18) {
                            SleepLegend(axis: .vertical, collapsed: collapsed, together: ringTogether)
                            TogetherTotal(ms: together)
                        }
                    }
                } else {
                    VStack(spacing: 16) {
                        chart
                        SleepLegend(axis: .horizontal, collapsed: collapsed, together: ringTogether)
                        TogetherTotal(ms: together)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: opened) { _, isOpen in
            if !isOpen { collapsed = true }
        }
    }

    /// 時刻の、12時間の文字盤での角度（ラジアン。真上が 12時、時計回り）。
    /// 12時間の表示では、12時間前も同じ角度になるので、輪はここから始まってここで終わる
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
    /// 今日（0時から今まで）寝ていた時間（みんなで寝ていた時間も含む）
    let sleptToday: Ms
    /// 今日みんなで寝ていた時間
    let togetherToday: Ms
    /// AL!VE の名前（表示用）
    let name: String
    /// 今の時刻（12時間の表示の中心に出す）
    let now: Date
    /// 12時間の表示での輪の始まり（= 今の時刻の角度）
    let clockStart: Double
    var collapse: Double
    let toggle: () -> Void

    var animatableData: Double {
        get { collapse }
        set { collapse = newValue }
    }

    /// 輪の始まりの角度。省いた表示（collapse = 1）では時計と合わないので、ふつうのゲージのように
    /// 真上から始める。12時間の表示（0）では今の時刻の位置。切り替えるときは、近いほうの向きに回る
    private var startAngle: Double {
        let top = -Double.pi / 2
        var offset = (clockStart - top).truncatingRemainder(dividingBy: 2 * .pi)
        if offset < 0 { offset += 2 * .pi }
        if offset > .pi { offset -= 2 * .pi }
        return top + offset * (1 - collapse)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let line = side * 0.047
            // 外側に文字盤の目盛り・数字を描く余白を残す（輪の上のアイコンが数字に重ならないように）
            let radius = (side - line) / 2 - side * 0.09
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let arcs = SleepDonut.arcs(segments, collapse: collapse)

            ZStack {
                Canvas { ctx, _ in
                    draw(in: &ctx, center: center, radius: radius, line: line, side: side, arcs: arcs)
                }

                // 起こされた時刻のアイコン
                ForEach(Array(wakes.enumerated()), id: \.offset) { _, mark in
                    if let p = iconPoint(mark, center: center, radius: radius) {
                        WakeIcon(cause: mark.cause, size: side * 0.09).position(p)
                    }
                }

                // 中心：省いた表示では寝た時間、12時間の表示では今の時刻。その下に表示を切り替える丸いボタン。
                // 輪の内側ならどこをタップしても切り替わる
                Button(action: toggle) {
                    ZStack {
                        sleptLabel(side: side)
                            .opacity(collapse)
                            .scaleEffect(0.9 + 0.1 * collapse)
                            .offset(y: -side * 0.035)
                        clockLabel(side: side)
                            .opacity(1 - collapse)
                            .scaleEffect(1 - 0.1 * collapse)
                            .offset(y: -side * 0.035)
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: side * 0.05, weight: .semibold))
                            .foregroundStyle(Palette.textDim)
                            .rotationEffect(.degrees(collapse * 180))
                            .frame(width: side * 0.12, height: side * 0.12)
                            .background(Circle().stroke(Palette.textFaint, lineWidth: 1.5))
                            .offset(y: side * 0.15)
                    }
                    .frame(width: (radius - line / 2) * 2, height: (radius - line / 2) * 2)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .position(center)
                .accessibilityLabel(accessibilitySummary)
                .accessibilityHint(collapse > 0.5 ? "タップすると12時間の表示にする" : "タップすると閉じていた時間を除いた表示に戻す")
            }
        }
    }

    /// 「『名前』が今日寝た時間」と、その合計（今日の0時から今までに寝ていた時間）。
    /// 1行に収まらない長い名前は、「『名前』が」と「今日寝た時間」の2行に分ける
    private func sleptLabel(side: CGFloat) -> some View {
        VStack(spacing: side * 0.015) {
            ViewThatFits(in: .horizontal) {
                Text("「\(name)」が今日寝た時間").lineLimit(1)
                VStack(spacing: 2) {
                    Text("「\(name)」が").lineLimit(1).minimumScaleFactor(0.7)
                    Text("今日寝た時間")
                }
            }
            .font(.system(size: max(11, side * 0.043), weight: .medium))
            .foregroundStyle(Palette.textDim)
            .multilineTextAlignment(.center)

            // みんなで寝ていた時間も、寝た時間に入る
            Text(Self.duration(sleptToday))
                .font(.system(size: side * 0.093, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.sleepAsleep)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: side * 0.6)
    }

    /// 今の時刻（24時間の書き方。12時間の文字盤では午前か午後か分からないため）
    private func clockLabel(side: CGFloat) -> some View {
        Text(now, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            .font(.system(size: side * 0.11, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Palette.text)
            .environment(\.locale, Locale(identifier: "en_GB"))
    }

    private func total(_ a: SleepActivity) -> Ms {
        segments.filter { $0.activity == a }.reduce(0) { $0 + $1.duration }
    }

    /// 「5時間48分」「35分」
    static func duration(_ ms: Ms) -> String {
        let m = Int(ms / 60_000)
        return m >= 60 ? "\(m / 60)時間\(m % 60)分" : "\(m)分"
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

        // 文字盤の目盛り（時間どおりの表示のときだけ。省いた表示では時刻と角度が合わないので消していく）。
        // 12・3・6・9 は数字、それ以外は点
        let tickOpacity = 1 - collapse
        if tickOpacity > 0.01 {
            let r = radius + line / 2 + side * 0.04
            let font = Font.system(size: max(10, side * 0.045), weight: .semibold, design: .rounded)
            for h in 0..<12 {
                let a = Double(h) / 12 * 2 * .pi - .pi / 2
                let x = center.x + r * CGFloat(cos(a))
                let y = center.y + r * CGFloat(sin(a))
                if h % 3 == 0 {
                    let label = Text(h == 0 ? "12" : "\(h)").font(font)
                        .foregroundStyle(Palette.textDim.opacity(tickOpacity))
                    ctx.draw(label, at: CGPoint(x: x, y: y), anchor: .center)
                } else {
                    let size: CGFloat = 3
                    let dot = Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
                    ctx.fill(dot, with: .color(Palette.textFaint.opacity(tickOpacity)))
                }
            }
        }

        // 今の時刻（輪の始まりと終わり。省いた表示では真上）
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

    /// 読み上げ用：今日寝た時間と、過去12時間の内訳
    private var accessibilitySummary: String {
        func text(_ a: SleepActivity) -> String { Self.duration(total(a)) }
        let together = togetherToday > 0 ? "そのうちみんなで寝ていた時間 \(Self.duration(togetherToday))。" : ""
        return "\(name)が今日寝ていた時間 \(Self.duration(sleptToday))。\(together)"
            + "過去12時間では、寝ていた時間 \(Self.duration(total(.asleep) + total(.together)))、"
            + "起きていた時間 \(text(.awake))、閉じていた時間 \(text(.closed))。"
            + (wakes.isEmpty ? "" : "持ち上げて起こした回数 \(wakes.filter { $0.cause == .lifted }.count)回。")
    }
}

/// 色の意味（凡例）。閉じた時間を除く表示では、グレーを薄くする
private struct SleepLegend: View {
    let axis: Axis
    let collapsed: Bool
    /// みんなで寝た時間があるか（無ければ緑の凡例は出さない）
    var together = false

    var body: some View {
        Group {
            if axis == .horizontal {
                // 4つ並べて入らなければ、2つずつ2行にする
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { items }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 16) {
                            item(.awake, symbol: "sun.max.fill", label: "起きている")
                            item(.asleep, symbol: "moon.fill", label: "寝ている")
                        }
                        HStack(spacing: 16) {
                            item(.together, symbol: "link", label: "みんなで寝ている")
                            closedItem
                        }
                    }
                }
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
        if together {
            item(.together, symbol: "link", label: "みんなで寝ている")
        }
        closedItem
    }

    private var closedItem: some View {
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
        case .together: return Palette.sleepTogether
        case .closed: return Palette.sleepClosed
        }
    }
}

/// 「今日みんなで集中した時間 1時間20分」（今日の0時から今までに、みんなで寝ていた時間）。0 なら出さない
private struct TogetherTotal: View {
    let ms: Ms

    var body: some View {
        if ms > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("今日みんなで集中した時間")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textDim)
                Text(SleepDonutChart.duration(ms))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Palette.sleepTogether)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
