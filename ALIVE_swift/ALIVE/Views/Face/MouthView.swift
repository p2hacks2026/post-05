import SwiftUI
import AliveCore

/// 口。viewBox 200×100 で設計した形を、幅に合わせて拡大して描く
struct MouthView: View {
    let shape: MouthShape
    let width: CGFloat
    let color: Color
    let bg: Color
    /// いびきの口の開き具合 0...1（snore のときだけ使う）
    var open: CGFloat = 0

    var body: some View {
        let lw = 11 * width / 200
        let stroke = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
        ZStack {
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
            case .snore: MouthPath(part: .snore(open)).fill(color)
            }
        }
        .frame(width: width, height: width / 2)
    }
}

struct MouthPath: Shape {
    enum Part {
        case smile, big, o, zigzag, yawnOuter, yawnInner, flat, wavy, calm, shut
        /// 少し開いた口。いびきに合わせて開く（0...1）
        case snore(CGFloat)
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
            return ellipse(100, 54, 9 + 5 * open, 4 + 9 * open)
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
