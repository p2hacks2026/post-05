import SwiftUI

/// 仲間を探している・つながったことを示す記号（顔の右上、「!」と同じ場所）。
///
/// - 探している間：明るめの緑の輪が2つ、同じ円の上を反対側どうしで時計回りに回る（1周 2.4 秒）
/// - つながったとき（linked が true になる）：輪が回りながら寄っていき、斜め 45° で楕円の輪になって絡み合い、
///   喜びの緑の鎖になる。カチッと一瞬大きくなって弾む
///
/// 形は動く見本（チームで決めた link-preview.html）と同じ比率。大きさは size（感情記号の文字の大きさ）に比例する。
struct LinkRingsView: View {
    let linked: Bool
    let size: CGFloat
    /// 背景色（鎖が絡み合うところで、下をくぐる輪を切るのに使う）
    let bg: Color

    /// つながった時刻と、そのときの輪の角度（そこから鎖の形へ寄っていく）
    @State private var linkedAt: Date?
    @State private var startAngle: Double = 0

    private static let period: Double = 2.4
    private static let connectSeconds: Double = 0.7
    private static let joinedSeconds: Double = 2.2

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, canvasSize in
                draw(&context, canvasSize, at: timeline.date)
            }
        }
        .frame(width: size * 1.5, height: size * 1.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { if linked { link(at: Date()) } }
        .onChange(of: linked) { _, now in
            if now { link(at: Date()) } else { linkedAt = nil }
        }
    }

    private func link(at date: Date) {
        startAngle = Self.orbitAngle(date)
        linkedAt = date
    }

    /// 探している間の輪の角度（ラジアン）。画面の座標は下向きが正なので、増えると時計回り
    private static func orbitAngle(_ date: Date) -> Double {
        (date.timeIntervalSinceReferenceDate / period).truncatingRemainder(dividingBy: 1) * 2 * .pi
    }

    private func draw(_ context: inout GraphicsContext, _ canvas: CGSize, at date: Date) {
        let s = size
        let ringR = s * 0.19 // 輪の半径
        let orbitR = s * 0.33 // 探している間に回る円の半径（輪どうしがくっつかない）
        // 鎖になったときの、輪の中心と真ん中の距離。重なりを浅くして、輪どうしが深い角度（約75°）で交わるようにする
        // （角度が浅いと、くぐる部分を切るところが長くなって、端が欠けて見える）
        let sep = s * 0.22
        let line = s * 0.11
        let waitColor = Palette.linkSearching
        let joinedColor = Palette.joy

        var a: CGPoint, b: CGPoint
        var wFac: CGFloat = 1
        var rot: Double = 0
        var color = waitColor
        var scale: CGFloat = 1
        var lift: CGFloat = 0
        var interlock = false

        if let linkedAt {
            let t = date.timeIntervalSince(linkedAt)
            let k = CGFloat(easeInOut(min(1, t / Self.connectSeconds)))
            // そのとき左にいた輪が、鎖の左の輪になる
            let p = CGPoint(x: orbitR * CGFloat(cos(startAngle)), y: orbitR * CGFloat(sin(startAngle)))
            let left = p.x <= 0 ? p : CGPoint(x: -p.x, y: -p.y)
            let right = CGPoint(x: -left.x, y: -left.y)
            a = CGPoint(x: lerp(left.x, -sep, k), y: lerp(left.y, 0, k))
            b = CGPoint(x: lerp(right.x, sep, k), y: lerp(right.y, 0, k))
            rot = -45 * Double(k)
            wFac = lerp(1, 1.55, k)
            color = k >= 1 ? joinedColor : mix(waitColor, joinedColor, Double(k))
            interlock = k > 0.9
            let j = t - Self.connectSeconds
            if j > 0 {
                // カチッ：一瞬大きくなってから戻り、弾む
                scale = j < 0.12 ? lerp(1, 1.35, CGFloat(j / 0.12)) : lerp(1.35, 1, CGFloat(easeOut(min(1, (j - 0.12) / 0.3))))
                lift = -CGFloat(abs(sin(j * .pi * 2.6))) * s * 0.12
            }
        } else {
            let th = Self.orbitAngle(date)
            a = CGPoint(x: orbitR * CGFloat(cos(th)), y: orbitR * CGFloat(sin(th)))
            b = CGPoint(x: -a.x, y: -a.y)
        }

        context.translateBy(x: canvas.width / 2, y: canvas.height / 2 + lift)
        context.rotate(by: .degrees(rot))
        context.scaleBy(x: scale, y: scale)

        let w = ringR * 2 * wFac, h = ringR * 2
        func ring(_ c: CGPoint) -> Path {
            Path(roundedRect: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), cornerRadius: h / 2)
        }
        let style = StrokeStyle(lineWidth: line)
        context.stroke(ring(a), with: .color(color), style: style)
        context.stroke(ring(b), with: .color(color), style: style)
        if interlock {
            // 2つの輪の輪郭は、真ん中（x = 0）の上下で交わる。上の交点では輪A が、下の交点では輪B が上を通る。
            // 交点のまわりの円の中だけで、下になる輪を背景の色で切ってから、上になる輪を描き直す
            let capX = a.x + w / 2 - h / 2 // 輪A の右端の半円の中心（輪B の左端の半円と、真ん中をはさんで向かい合う）
            let crossY = sqrt(max(0, ringR * ringR - capX * capX))
            let r = s * 0.16
            for (over, y) in [(a, -crossY), (b, crossY)] {
                context.drawLayer { layer in
                    layer.clip(to: Path(ellipseIn: CGRect(x: -r, y: y - r, width: r * 2, height: r * 2)))
                    layer.stroke(ring(over), with: .color(bg), style: StrokeStyle(lineWidth: line * 1.8))
                    layer.stroke(ring(over), with: .color(color), style: style)
                }
            }
        }
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
    private func easeInOut(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }

    private func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let ra = a.resolve(in: EnvironmentValues()), rb = b.resolve(in: EnvironmentValues())
        let f = Float(t)
        return Color(red: Double(ra.red + (rb.red - ra.red) * f),
                     green: Double(ra.green + (rb.green - ra.green) * f),
                     blue: Double(ra.blue + (rb.blue - ra.blue) * f))
    }
}
