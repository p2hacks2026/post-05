import SwiftUI
import AliveCore

/// 目のかたち。まばたき・視線・慣性の揺れは親（AliveFaceView）が担当する。
/// style（ユーザ固有の目の種類）の形のまま、shape（表情）で変化する。
/// Figma の部品の目は、表情ごとに Figma に描かれた形をそのまま描く（FigmaParts）
struct EyeView: View {
    enum Side { case left, right }

    let shape: EyeShape
    let side: Side
    /// 目の基準サイズ（顔の幅 × 0.2）
    let size: CGFloat
    let color: Color
    /// 背景色（まぶた・瞳の表現に使う）
    let bg: Color
    var style: EyeStyle = .capsule
    /// 見開いた目の瞳をずらす量（目の基準サイズに対する割合）。画面を見つめるときに、瞳をそちらへ寄せる
    var pupilShift: CGSize = .zero
    /// 寝たまま片目がうっすら開きかけている（開くのは画面の右側の目）
    var peeking = false
    /// 設定画面・今日の睡眠画面を見つめている
    var staring = false

    var body: some View {
        let w = size
        let stroke = max(4, w * 0.16)
        Group {
            if style.isFigma {
                figma(w: w)
            } else {
                content(w: w, stroke: stroke)
            }
        }
        .frame(width: w * 1.3, height: w * 1.5)
    }

    /// コードで描く目の表情（うっすら開きかけるのは右側の目。半目にする）
    private var drawnShape: EyeShape { peeking && side == .right ? .half : shape }

    /// Figma の部品の目。Figma の座標 100 を目の基準サイズにする
    /// （Figma の顔は、目の部品の幅＝左右の目の間隔。アプリの目の間隔は目の基準サイズの約2倍なので、同じ割合になる）
    @ViewBuilder
    private func figma(w: CGFloat) -> some View {
        // プラスの目は、見開き（大きな十字と点）で見つめると崩れて見えるので、通常の十字のまま目ごと寄せる（ユーザが決定）
        let plainStare = staring && shape == .wide && style == .figmaCross
        let (key, mirrored) = plainStare ? ("E1", false) : FigmaParts.eyeKey(shape, side: side, peeking: peeking)
        let layers = FigmaParts.eye(style, key)
        let unit = w / 100
        if plainStare {
            FigmaPartView(layers: layers, box: FigmaParts.eyeBox, unit: unit, color: color, bg: bg)
                .offset(x: pupilShift.width * w, y: pupilShift.height * w)
        } else if key == "E10" {
            // うず巻き目は、くるくる回す（コードで描く目と同じ速さ・向き）
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let deg = (t.truncatingRemainder(dividingBy: 0.9) / 0.9) * 360 * (side == .right ? -1 : 1)
                FigmaPartView(layers: layers, box: FigmaParts.eyeBox, unit: unit, color: color, bg: bg, spin: .degrees(deg))
            }
        } else {
            FigmaPartView(layers: layers, box: FigmaParts.eyeBox, unit: unit, color: color, bg: bg,
                          pupilShift: CGSize(width: pupilShift.width * 100, height: pupilShift.height * 100))
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        }
    }

    /// ロボットの目は、閉じた目・笑った目も角ばった線にする
    private var angular: Bool { style == .robot || style == .led }

    @ViewBuilder
    private func content(w: CGFloat, stroke: CGFloat) -> some View {
        let line = StrokeStyle(lineWidth: stroke, lineCap: angular ? .square : .round, lineJoin: angular ? .miter : .round)
        switch drawnShape {
        case .dizzy:
            DizzyEye(color: color, lineWidth: stroke * 0.58, reverse: side == .right)
                .frame(width: w * 1.3, height: w * 1.3)
        case .closed:
            EyeArc(kind: angular ? .closedFlat : .closed).stroke(color, style: line)
        case .happy:
            EyeArc(kind: angular ? .happyAngle : .happy).stroke(color, style: line)
        case .soft:
            EyeArc(kind: angular ? .softAngle : .soft).stroke(color, style: StrokeStyle(lineWidth: stroke * 0.85, lineCap: line.lineCap, lineJoin: line.lineJoin))
        case .squeeze:
            // ＞＜（鼻の側がとがる）
            EyeArc(kind: side == .left ? .squeezeLeft : .squeezeRight)
                .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        case .half:
            // 上半分をまぶたで隠す
            base(w: w)
                .mask(alignment: .bottom) {
                    Rectangle().frame(width: w * 1.3, height: w * 0.68)
                }
                .offset(y: w * 0.06)
        case .wide:
            ZStack {
                base(w: w)
                if style.hasPlainBody {
                    pupil(w: w)
                        .offset(x: pupilShift.width * w, y: pupilShift.height * w)
                }
            }
            .scaleEffect(1.2)
        case .angry:
            ZStack(alignment: .topLeading) {
                base(w: w)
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
            base(w: w).scaleEffect(side == .left ? 0.78 : 1.05)
        case .open:
            base(w: w)
        }
    }

    /// 見開いた目の瞳（背景色の穴）
    @ViewBuilder
    private func pupil(w: CGFloat) -> some View {
        if angular {
            RoundedRectangle(cornerRadius: w * 0.04).fill(bg).frame(width: w * 0.3, height: w * 0.3)
        } else {
            Circle().fill(bg).frame(width: w * 0.32, height: w * 0.32)
        }
    }

    /// 開いた目の形（目の種類ごと）
    @ViewBuilder
    private func base(w: CGFloat) -> some View {
        switch style {
        case .capsule:
            Capsule().fill(color).frame(width: w, height: w * 1.18)
        case .round:
            Circle().fill(color).frame(width: w * 1.05, height: w * 1.05)
        case .oval:
            Ellipse().fill(color).frame(width: w * 1.25, height: w * 0.8)
        case .bead:
            Circle().fill(color).frame(width: w * 0.62, height: w * 0.62)
        case .cat:
            // アーモンド形に、縦長の瞳。目尻が少し上がる
            ZStack {
                AlmondShape().fill(color).frame(width: w * 1.25, height: w * 0.92)
                Capsule().fill(bg).frame(width: w * 0.17, height: w * 0.74)
            }
            .rotationEffect(.degrees(side == .left ? -10 : 10))
        case .robot:
            RoundedRectangle(cornerRadius: w * 0.14).fill(color).frame(width: w, height: w)
        case .led:
            RoundedRectangle(cornerRadius: w * 0.08).fill(color).frame(width: w * 1.25, height: w * 0.38)
        case .sparkle:
            // まるに、光の粒（背景色）が2つ
            ZStack {
                Circle().fill(color).frame(width: w * 1.08, height: w * 1.08)
                Circle().fill(bg).frame(width: w * 0.3, height: w * 0.3).offset(x: -w * 0.2, y: -w * 0.22)
                Circle().fill(bg).frame(width: w * 0.13, height: w * 0.13).offset(x: w * 0.2, y: w * 0.2)
            }
        case .droopy:
            // 目尻が下がる
            Ellipse().fill(color).frame(width: w * 1.12, height: w * 0.78)
                .rotationEffect(.degrees(side == .left ? -16 : 16))
        case .ring:
            Circle().strokeBorder(color, lineWidth: w * 0.24).frame(width: w * 1.05, height: w * 1.05)
        default:
            EmptyView()   // Figma の部品は figma(w:) で描く
        }
    }
}

extension EyeStyle {
    /// 中に模様がなく、見開いたときに瞳を描き足す種類
    var hasPlainBody: Bool {
        switch self {
        case .capsule, .round, .oval, .bead, .robot, .droopy: return true
        case .cat, .led, .sparkle, .ring: return false
        default: return false   // Figma の部品は、見開いた目の瞳も Figma に描かれている
        }
    }
}

/// 猫の目のアーモンド形（左右がとがる）
struct AlmondShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.midY), control: CGPoint(x: r.midX, y: r.minY - r.height * 0.5))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.midY), control: CGPoint(x: r.midX, y: r.maxY + r.height * 0.5))
        p.closeSubpath()
        return p
    }
}

/// 閉じた目・笑った目などの弧（viewBox 130×150 で設計した座標を拡大して描く）
struct EyeArc: Shape {
    enum Kind { case closed, happy, soft, squeezeLeft, squeezeRight, closedFlat, happyAngle, softAngle }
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
        case .closedFlat:
            path.move(to: p(25, 88))
            path.addLine(to: p(105, 88))
        case .happyAngle:
            path.move(to: p(25, 98))
            path.addLine(to: p(65, 62))
            path.addLine(to: p(105, 98))
        case .softAngle:
            path.move(to: p(28, 88))
            path.addLine(to: p(65, 72))
            path.addLine(to: p(102, 88))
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
