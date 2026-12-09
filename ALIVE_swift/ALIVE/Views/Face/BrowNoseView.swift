import SwiftUI
import AliveCore

/// 眉（左右とも同じ種類）。表情に合わせて上下し、傾く
struct BrowView: View {
    let style: BrowStyle
    let side: EyeView.Side
    let pose: BrowPose
    /// 目の基準サイズ（顔の幅 × 0.2）
    let size: CGFloat
    let color: Color

    var body: some View {
        let w = size
        let m = motion
        shapeView(w: w)
            .rotationEffect(.degrees(side == .left ? m.deg : -m.deg))
            .offset(y: m.dy * w)
            .frame(width: w * 1.3, height: w * 0.5)
    }

    @ViewBuilder
    private func shapeView(w: CGFloat) -> some View {
        switch style {
        case .line:
            Capsule().fill(color).frame(width: w * 0.9, height: w * 0.15)
        case .maro:
            // 麻呂眉：小さな丸。少し内側・上に置く
            Ellipse().fill(color).frame(width: w * 0.42, height: w * 0.28)
                .offset(x: side == .left ? w * 0.12 : -w * 0.12, y: -w * 0.06)
        case .arc:
            BrowArc().stroke(color, style: StrokeStyle(lineWidth: w * 0.09, lineCap: .round))
                .frame(width: w * 0.95, height: w * 0.3)
                .offset(y: -w * 0.08)
        }
    }

    /// 上下（目の基準サイズに対する割合、上がマイナス）と傾き（左の眉の角度。右は左右反転）
    private var motion: (dy: CGFloat, deg: Double) {
        let q = side == .left
        switch pose {
        case .neutral: return (0, 0)
        case .raised: return (-0.18, 0)
        case .high: return (-0.4, 0)
        // 左の眉の内側（右端）を下げる＝時計回り
        case .angry: return (0.12, 18)
        case .worried: return (-0.1, -14)
        case .relaxed: return (0.14, -6)
        case .quizzical: return q ? (-0.32, -4) : (0.04, 0)
        case .squeezed: return (0.22, 10)
        }
    }
}

/// 細い弧の眉
struct BrowArc: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX, y: r.minY - r.height * 0.4))
        return p
    }
}

/// 鼻。表情では変化しない
struct NoseView: View {
    let style: NoseStyle
    /// 顔の幅
    let width: CGFloat
    let color: Color

    var body: some View {
        switch style {
        case .dot:
            Circle().fill(color).frame(width: width * 0.04, height: width * 0.04)
        case .triangle:
            NoseTriangle().fill(color).frame(width: width * 0.065, height: width * 0.05)
        case .oval:
            Ellipse().fill(color).frame(width: width * 0.075, height: width * 0.04)
        }
    }
}

/// 下向きの、角の丸い小さな三角
struct NoseTriangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p.strokedPath(StrokeStyle(lineWidth: r.width * 0.18, lineJoin: .round)).union(p)
    }
}
