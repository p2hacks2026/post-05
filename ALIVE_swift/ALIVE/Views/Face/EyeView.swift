import SwiftUI
import AliveCore

/// 目のかたち。まばたき・視線・慣性の揺れは親（AliveFaceView）が担当する
struct EyeView: View {
    enum Side { case left, right }

    let shape: EyeShape
    let side: Side
    /// 目の基準サイズ（顔の幅 × 0.2）
    let size: CGFloat
    let color: Color
    /// 背景色（まぶた・瞳の表現に使う）
    let bg: Color

    var body: some View {
        let w = size
        let stroke = max(4, w * 0.16)
        content(w: w, stroke: stroke)
            .frame(width: w * 1.3, height: w * 1.5)
    }

    @ViewBuilder
    private func content(w: CGFloat, stroke: CGFloat) -> some View {
        switch shape {
        case .dizzy:
            DizzyEye(color: color, lineWidth: stroke * 0.58, reverse: side == .right)
                .frame(width: w * 1.3, height: w * 1.3)
        case .closed:
            EyeArc(kind: .closed).stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
        case .happy:
            EyeArc(kind: .happy).stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
        case .soft:
            EyeArc(kind: .soft).stroke(color, style: StrokeStyle(lineWidth: stroke * 0.85, lineCap: .round))
        case .squeeze:
            // ＞＜（鼻の側がとがる）
            EyeArc(kind: side == .left ? .squeezeLeft : .squeezeRight)
                .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        case .half:
            UnevenRoundedRectangle(topLeadingRadius: w * 0.08, bottomLeadingRadius: w / 2,
                                   bottomTrailingRadius: w / 2, topTrailingRadius: w * 0.08)
                .fill(color)
                .frame(width: w, height: w * 0.42)
                .offset(y: w * 0.15)
        case .wide:
            ZStack {
                Circle().fill(color).frame(width: w * 1.22, height: w * 1.22)
                Circle().fill(bg).frame(width: w * 0.34, height: w * 0.34)
            }
        case .angry:
            ZStack(alignment: .topLeading) {
                Capsule().fill(color)
                    .frame(width: w, height: w * 1.05)
                    .frame(width: w * 1.3, height: w * 1.5)
                    .offset(y: w * 0.125)
                // 斜めのまぶた
                Rectangle().fill(bg)
                    .frame(width: w * 1.7, height: w * 0.95)
                    .rotationEffect(.degrees(side == .left ? 22 : -22))
                    .offset(x: -w * 0.2, y: -w * 0.35)
            }
            .frame(width: w * 1.3, height: w * 1.5, alignment: .topLeading)
            .clipped()
        case .tilt:
            // 首をかしげると左右の目の大きさが変わる
            let k: CGFloat = side == .left ? 0.78 : 1.05
            Ellipse().fill(color).frame(width: w * k, height: w * 1.15 * k)
        case .open:
            Capsule().fill(color).frame(width: w, height: w * 1.18)
        }
    }
}

/// 閉じた目・笑った目などの弧（viewBox 130×150 で設計した座標を拡大して描く）
struct EyeArc: Shape {
    enum Kind { case closed, happy, soft, squeezeLeft, squeezeRight }
    let kind: Kind

    func path(in r: CGRect) -> Path {
        let sx = r.width / 130
        let sy = r.height / 150
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var path = Path()
        switch kind {
        case .closed:
            path.move(to: p(25, 85))
            path.addQuadCurve(to: p(105, 85), control: p(65, 115))
        case .happy:
            path.move(to: p(22, 95))
            path.addQuadCurve(to: p(108, 95), control: p(65, 40))
        case .soft:
            path.move(to: p(28, 85))
            path.addQuadCurve(to: p(102, 85), control: p(65, 60))
        case .squeezeLeft:
            path.move(to: p(30, 55))
            path.addLine(to: p(100, 82))
            path.addLine(to: p(30, 109))
        case .squeezeRight:
            path.move(to: p(100, 55))
            path.addLine(to: p(30, 82))
            path.addLine(to: p(100, 109))
        }
        return path
    }
}

/// 目を回した「@」のようなうず巻き（アルキメデスのうず巻き r = a + bθ、約2.6周）
struct SpiralShape: Shape {
    func path(in r: CGRect) -> Path {
        let turns = 2.6
        let steps = 120
        let s = min(r.width, r.height) / 100
        var path = Path()
        for i in 0...steps {
            let th = Double(i) / Double(steps) * turns * 2 * Double.pi
            let rad = 3 + 40 * Double(i) / Double(steps)
            let pt = CGPoint(x: r.midX + CGFloat(rad * cos(th)) * s, y: r.midY + CGFloat(rad * sin(th)) * s)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        return path
    }
}

/// くるくる回るうず巻きの目
struct DizzyEye: View {
    let color: Color
    let lineWidth: CGFloat
    let reverse: Bool

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let deg = (t.truncatingRemainder(dividingBy: 0.9) / 0.9) * 360 * (reverse ? -1 : 1)
            SpiralShape()
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(deg))
        }
    }
}
