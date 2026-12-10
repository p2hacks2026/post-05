import SwiftUI
import AliveCore

/// 口。viewBox 200×100 で設計した形を、幅に合わせて拡大して描く。
/// style（ユーザ固有の口の種類）の形のまま、shape（表情）で変化する。
/// Figma の部品の口は、表情ごとに Figma に描かれた形をそのまま描く（深い眠りの口だけは全員同じ）
struct MouthView: View {
    let shape: MouthShape
    let width: CGFloat
    let color: Color
    let bg: Color
    /// いびきの口の開き具合 0...1（snore のときだけ使う）
    var open: CGFloat = 0
    var style: MouthStyle = .normal

    var body: some View {
        let lw = 11 * width / 200
        let stroke = StrokeStyle(lineWidth: lw, lineCap: style == .robot ? .square : .round,
                                 lineJoin: style == .robot ? .miter : .round)
        ZStack {
            if shape == .snore {
                // 深い眠りの口は、口の種類によらず全員同じ（だらしなく開いた口からよだれ）
                MouthPath(part: .snore(open)).fill(color)
                MouthPath(part: .drool(open)).fill(color)
            } else if style.isFigma, let key = FigmaParts.mouthKey(shape) {
                // Figma の部品の口。目と同じく、Figma の座標 100 を目の基準サイズ（口の幅 ÷ 2.1）にする
                FigmaPartView(layers: FigmaParts.mouth(style, key), box: FigmaParts.mouthBox, unit: width / 210,
                              color: color, bg: bg)
            } else {
                switch style {
                case .robot: robot(stroke)
                case .cat: cat(stroke)
                default: normal(stroke)
                }
                if style == .fang { fang }
            }
        }
        // 小さな口は、全体を縮める（枠の大きさは変えない）。深い眠りの口は縮めない
        .scaleEffect(style == .small && shape != .snore ? 0.68 : 1)
        .frame(width: width, height: width / 2)
    }

    @ViewBuilder
    private func normal(_ stroke: StrokeStyle) -> some View {
        switch shape {
        case .smile: MouthPath(part: .smile).stroke(color, style: stroke)
        case .big: MouthPath(part: .big).fill(color)
        case .o: MouthPath(part: .o).fill(color)
        case .zigzag: MouthPath(part: .zigzag).stroke(color, style: stroke)
        case .yawn:
            MouthPath(part: .yawnOuter).fill(color)
            MouthPath(part: .yawnInner).fill(bg.opacity(0.35))
        case .flat: MouthPath(part: .flat).stroke(color, style: stroke)
        case .wavy: MouthPath(part: .wavy).stroke(color, style: stroke)
        case .calm: MouthPath(part: .calm).stroke(color, style: stroke)
        case .shut: MouthPath(part: .shut).stroke(color, style: stroke)
        case .snore: EmptyView()   // body で全員同じ口を描く
        }
    }

    /// ねこ口：おだやか・微笑み・まっすぐのときは ω、それ以外はふつうの口
    @ViewBuilder
    private func cat(_ stroke: StrokeStyle) -> some View {
        switch shape {
        case .calm, .flat: MouthPath(part: .catSmall).stroke(color, style: stroke)
        case .smile: MouthPath(part: .catBig).stroke(color, style: stroke)
        default: normal(stroke)
        }
    }

    /// ロボットの口：角ばった線と四角
    @ViewBuilder
    private func robot(_ stroke: StrokeStyle) -> some View {
        switch shape {
        case .calm, .flat: MouthPath(part: .robotLine).stroke(color, style: stroke)
        case .shut: MouthPath(part: .robotShort).stroke(color, style: stroke)
        case .smile: MouthPath(part: .robotSmile).stroke(color, style: stroke)
        case .big:
            MouthPath(part: .robotBig).fill(color)
            MouthPath(part: .robotTeeth).stroke(bg, style: StrokeStyle(lineWidth: stroke.lineWidth * 0.6))
        case .o, .yawn: MouthPath(part: .robotO).fill(color)
        case .snore: EmptyView()   // body で全員同じ口を描く
        case .wavy: MouthPath(part: .robotWavy).stroke(color, style: stroke)
        case .zigzag: MouthPath(part: .zigzag).stroke(color, style: stroke)
        }
    }

    /// 八重歯：口を閉じた線の下、または開けた口の中に、小さな歯
    @ViewBuilder
    private var fang: some View {
        switch shape {
        case .calm, .smile, .flat: MouthPath(part: .fangBelow(shape == .smile ? 6 : 0)).fill(color)
        case .big: MouthPath(part: .fangInside).fill(bg)
        default: EmptyView()
        }
    }
}

struct MouthPath: Shape {
    enum Part {
        case smile, big, o, zigzag, yawnOuter, yawnInner, flat, wavy, calm, shut
        /// 深い眠りの口：ゆるい弧の右端だけがだらしなく開く。いびきに合わせて開く（0...1）
        case snore(CGFloat)
        /// 深い眠りのよだれ：開いた右端から垂れる涙形のしずく（いびきに合わせて少しふくらむ）
        case drool(CGFloat)
        // ねこ口
        case catSmall, catBig
        // ロボットの口
        case robotLine, robotShort, robotSmile, robotBig, robotTeeth, robotO, robotWavy
        // 八重歯（dy: 線が下がっている分だけ歯も下げる）
        case fangBelow(CGFloat), fangInside
    }
    let part: Part

    func path(in r: CGRect) -> Path {
        let sx = r.width / 200
        let sy = r.height / 100
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: r.minX + (cx - rx) * sx, y: r.minY + (cy - ry) * sy, width: rx * 2 * sx, height: ry * 2 * sy))
        }
        var path = Path()
        switch part {
        case .smile:
            path.move(to: p(60, 40)); path.addQuadCurve(to: p(140, 40), control: p(100, 72))
        case .big:
            path.move(to: p(52, 34))
            path.addLine(to: p(148, 34))
            path.addQuadCurve(to: p(100, 90), control: p(140, 90))
            path.addQuadCurve(to: p(52, 34), control: p(60, 90))
            path.closeSubpath()
        case .o:
            return ellipse(100, 55, 20, 26)
        case .zigzag:
            path.move(to: p(52, 62))
            for (x, y) in [(72, 46), (92, 62), (112, 46), (132, 62), (148, 48)] as [(CGFloat, CGFloat)] {
                path.addLine(to: p(x, y))
            }
        case .yawnOuter:
            return ellipse(100, 55, 26, 34)
        case .yawnInner:
            return ellipse(100, 62, 16, 20)
        case .flat:
            path.move(to: p(80, 50)); path.addLine(to: p(120, 50))
        case .wavy:
            path.move(to: p(56, 52))
            path.addQuadCurve(to: p(84, 52), control: p(70, 38))
            path.addQuadCurve(to: p(112, 52), control: p(98, 66))
            path.addQuadCurve(to: p(140, 52), control: p(126, 38))
        case .calm:
            path.move(to: p(76, 46)); path.addQuadCurve(to: p(124, 46), control: p(100, 60))
        case .snore(let open):
            let o = 4 + 7 * open
            path.move(to: p(72, 46))
            path.addQuadCurve(to: p(126, 48), control: p(100, 58))
            path.addQuadCurve(to: p(108, 54 + o * 0.4), control: p(128, 56 + o))
            path.addQuadCurve(to: p(72, 46), control: p(92, 60))
            // 縁を丸い線で太らせて、ほかの口の線と同じ太さに見せる
            return path.strokedPath(StrokeStyle(lineWidth: 10 * sx, lineCap: .round, lineJoin: .round)).union(path)
        case .drool(let open):
            // 上がとがり、下がまるい。開いた右端（x≈122）から垂れる
            let o = 4 + 7 * open
            let tx: CGFloat = 122, ty = 56 + o * 0.6
            let cx: CGFloat = 126, cy = 74 + o, rr = 7.5 + 1.5 * open
            path.move(to: p(tx, ty))
            path.addCurve(to: p(cx + rr, cy), control1: p(tx + rr * 0.5, ty + (cy - ty) * 0.45), control2: p(cx + rr, cy - rr * 0.9))
            path.addArc(center: p(cx, cy), radius: rr * sx, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            path.addCurve(to: p(tx, ty), control1: p(cx - rr, cy - rr * 0.9), control2: p(tx - rr * 0.2, ty + (cy - ty) * 0.4))
            path.closeSubpath()
        case .catSmall:
            path.move(to: p(72, 44)); path.addQuadCurve(to: p(100, 46), control: p(86, 62))
            path.addQuadCurve(to: p(128, 44), control: p(114, 62))
        case .catBig:
            path.move(to: p(62, 40)); path.addQuadCurve(to: p(100, 44), control: p(81, 70))
            path.addQuadCurve(to: p(138, 40), control: p(119, 70))
        case .robotLine:
            path.move(to: p(76, 50)); path.addLine(to: p(124, 50))
        case .robotShort:
            path.move(to: p(86, 52)); path.addLine(to: p(114, 52))
        case .robotSmile:
            path.move(to: p(62, 40)); path.addLine(to: p(78, 58)); path.addLine(to: p(122, 58)); path.addLine(to: p(138, 40))
        case .robotBig:
            return Path(roundedRect: CGRect(x: r.minX + 56 * sx, y: r.minY + 34 * sy, width: 88 * sx, height: 50 * sy), cornerRadius: 6 * sx)
        case .robotTeeth:
            path.move(to: p(56, 52)); path.addLine(to: p(144, 52))
            for x in [78, 100, 122] as [CGFloat] { path.move(to: p(x, 34)); path.addLine(to: p(x, 52)) }
        case .robotO:
            return Path(roundedRect: CGRect(x: r.minX + 84 * sx, y: r.minY + 34 * sy, width: 32 * sx, height: 40 * sy), cornerRadius: 5 * sx)
        case .robotWavy:
            path.move(to: p(58, 56))
            for (x, y) in [(58, 44), (79, 44), (79, 56), (100, 56), (100, 44), (121, 44), (121, 56), (142, 56)] as [(CGFloat, CGFloat)] {
                path.addLine(to: p(x, y))
            }
        case .fangBelow(let dy):
            path.move(to: p(103, 49 + dy)); path.addLine(to: p(121, 49 + dy)); path.addLine(to: p(112, 70 + dy)); path.closeSubpath()
        case .fangInside:
            path.move(to: p(102, 34)); path.addLine(to: p(122, 34)); path.addLine(to: p(112, 54)); path.closeSubpath()
        case .shut:
            // きゅっと結ぶ：短く、口角が少し下がる
            path.move(to: p(84, 54)); path.addQuadCurve(to: p(116, 54), control: p(100, 44))
        }
        return path
    }
}

/// ms ミリ秒待つ。待っている間にタスクが取り消されたら false
@discardableResult
func pause(ms: Double) async -> Bool {
    try? await Task.sleep(nanoseconds: UInt64(max(0, ms) * 1_000_000))
    return !Task.isCancelled
}
