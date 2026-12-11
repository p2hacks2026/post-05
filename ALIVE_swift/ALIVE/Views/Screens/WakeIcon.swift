import SwiftUI
import AliveCore

/// 起こされ方のアイコン（今日の睡眠画面の輪の上に置く）。
/// 持ち上げて起こした = 寝ぼけてびっくりした顔（片目だけ開いて、よだれと「!」）、
/// 名前を呼んで・なでて起こした = 喜んだ顔（^ ^ の目、大きく開いた口、「!」と左右の線）。
/// 形はユーザが用意した絵（寝起き.png・寝起き喜び.png）をなぞったもの。
/// 白い丸に、持ち上げ = 赤・名前 = 緑で顔と縁を描く（輪の水色・オレンジの上でも目立つように）
struct WakeIcon: View {
    let cause: WakeCause
    let size: CGFloat

    /// 白い下地の上で薄く見えないよう、アプリの怒り・喜びの色より濃いめにしてある
    private var color: Color { cause == .lifted ? Palette.wakeLifted : Palette.wakeVoice }

    var body: some View {
        Canvas { ctx, canvas in
            WakeIconArt.draw(cause, in: &ctx, size: canvas.width, color: color)
        }
        .frame(width: size, height: size)
        .background(Circle().fill(Palette.face))
        .overlay(Circle().strokeBorder(color, lineWidth: max(1.5, size * 0.06)))
        .accessibilityHidden(true)
    }
}

/// 絵の座標（元の絵を 2212×1659 で見たときの座標）で描く
enum WakeIconArt {
    /// 丸の真ん中にくる、絵の上の点
    private static let center = CGPoint(x: 1110, y: 790)
    /// その点から、いちばん遠い部品（「!」の上の端・左の線）までの距離。縁の内側に収める
    private static let reach: CGFloat = 820

    static func draw(_ cause: WakeCause, in ctx: inout GraphicsContext, size: CGFloat, color: Color) {
        let k = size * 0.43 / reach
        ctx.translateBy(x: size / 2, y: size / 2)
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -center.x, y: -center.y)
        let shading = GraphicsContext.Shading.color(color)
        func line(_ w: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }

        switch cause {
        case .lifted:
            // 左目：閉じたまま（下向きの弧）
            var eyeL = Path()
            eyeL.move(to: CGPoint(x: 598, y: 985))
            eyeL.addQuadCurve(to: CGPoint(x: 932, y: 980), control: CGPoint(x: 765, y: 1117))
            ctx.stroke(eyeL, with: shading, style: line(76))

            // 右目：重いまぶたの線と、その下からのぞく黒目
            var lid = Path()
            lid.move(to: CGPoint(x: 1158, y: 905))
            lid.addLine(to: CGPoint(x: 1545, y: 862))
            ctx.stroke(lid, with: shading, style: line(72))
            var pupil = Path()
            pupil.move(to: CGPoint(x: 1205, y: 905))
            pupil.addCurve(to: CGPoint(x: 1300, y: 1048), control1: CGPoint(x: 1205, y: 990), control2: CGPoint(x: 1250, y: 1048))
            pupil.addCurve(to: CGPoint(x: 1400, y: 895), control1: CGPoint(x: 1352, y: 1048), control2: CGPoint(x: 1400, y: 985))
            pupil.closeSubpath()
            ctx.fill(pupil, with: shading)

            // 口：むにゃっとした波の線
            var mouth = Path()
            mouth.move(to: CGPoint(x: 922, y: 1258))
            mouth.addCurve(to: CGPoint(x: 1075, y: 1232), control1: CGPoint(x: 955, y: 1195), control2: CGPoint(x: 1015, y: 1240))
            mouth.addCurve(to: CGPoint(x: 1205, y: 1240), control1: CGPoint(x: 1130, y: 1225), control2: CGPoint(x: 1185, y: 1180))
            ctx.stroke(mouth, with: shading, style: line(72))

            // よだれ
            var drool = Path()
            drool.move(to: CGPoint(x: 1122, y: 1262))
            drool.addLine(to: CGPoint(x: 1162, y: 1262))
            drool.addCurve(to: CGPoint(x: 1142, y: 1388), control1: CGPoint(x: 1172, y: 1320), control2: CGPoint(x: 1195, y: 1388))
            drool.addCurve(to: CGPoint(x: 1122, y: 1262), control1: CGPoint(x: 1090, y: 1388), control2: CGPoint(x: 1112, y: 1320))
            ctx.fill(drool, with: shading)

            bang(in: &ctx, shading,
                 top: [CGPoint(x: 1645, y: 300), CGPoint(x: 1752, y: 335)],
                 bottom: [CGPoint(x: 1605, y: 570), CGPoint(x: 1560, y: 555)],
                 dot: CGPoint(x: 1545, y: 656), dotRadius: 46)
            spark(in: &ctx, shading, thin: CGPoint(x: 1652, y: 783), wide: CGPoint(x: 1778, y: 688), width: 62)
            spark(in: &ctx, shading, thin: CGPoint(x: 1688, y: 853), wide: CGPoint(x: 1822, y: 842), width: 68)

        case .voice:
            // 目：^ ^
            for apex in [CGPoint(x: 785, y: 935), CGPoint(x: 1402, y: 935)] {
                var eye = Path()
                eye.move(to: CGPoint(x: apex.x - 165, y: apex.y + 152))
                eye.addLine(to: apex)
                eye.addLine(to: CGPoint(x: apex.x + 158, y: apex.y + 148))
                ctx.stroke(eye, with: shading, style: line(86))
            }

            // 口：大きく開いた半円
            var mouth = Path()
            mouth.move(to: CGPoint(x: 918, y: 1182))
            mouth.addLine(to: CGPoint(x: 1248, y: 1182))
            mouth.addQuadCurve(to: CGPoint(x: 1272, y: 1210), control: CGPoint(x: 1272, y: 1182))
            mouth.addCurve(to: CGPoint(x: 1082, y: 1420), control1: CGPoint(x: 1262, y: 1330), control2: CGPoint(x: 1180, y: 1420))
            mouth.addCurve(to: CGPoint(x: 892, y: 1210), control1: CGPoint(x: 984, y: 1420), control2: CGPoint(x: 902, y: 1330))
            mouth.addQuadCurve(to: CGPoint(x: 918, y: 1182), control: CGPoint(x: 892, y: 1182))
            mouth.closeSubpath()
            ctx.fill(mouth, with: shading)

            bang(in: &ctx, shading,
                 top: [CGPoint(x: 1640, y: 250), CGPoint(x: 1752, y: 290)],
                 bottom: [CGPoint(x: 1595, y: 590), CGPoint(x: 1550, y: 578)],
                 dot: CGPoint(x: 1535, y: 680), dotRadius: 55)
            // 左右の、ぱっと弾ける線
            spark(in: &ctx, shading, thin: CGPoint(x: 1650, y: 868), wide: CGPoint(x: 1792, y: 740), width: 74)
            spark(in: &ctx, shading, thin: CGPoint(x: 1702, y: 955), wide: CGPoint(x: 1850, y: 940), width: 76)
            spark(in: &ctx, shading, thin: CGPoint(x: 512, y: 878), wide: CGPoint(x: 375, y: 752), width: 74)
            spark(in: &ctx, shading, thin: CGPoint(x: 465, y: 960), wide: CGPoint(x: 315, y: 950), width: 76)
        }
    }

    /// 「!」：上が太く下が細い棒（角は丸める）と、下の点
    private static func bang(in ctx: inout GraphicsContext, _ shading: GraphicsContext.Shading,
                             top: [CGPoint], bottom: [CGPoint], dot: CGPoint, dotRadius: CGFloat) {
        var bar = Path()
        bar.move(to: top[0])
        bar.addLine(to: top[1])
        bar.addLine(to: bottom[0])
        bar.addLine(to: bottom[1])
        bar.closeSubpath()
        ctx.fill(bar, with: shading)
        ctx.stroke(bar, with: shading, style: StrokeStyle(lineWidth: 34, lineJoin: .round))
        ctx.fill(Path(ellipseIn: CGRect(x: dot.x - dotRadius, y: dot.y - dotRadius,
                                        width: dotRadius * 2, height: dotRadius * 2)), with: shading)
    }

    /// 強調の線：細い端から太い端へ広がるくさび形（角は丸める）
    private static func spark(in ctx: inout GraphicsContext, _ shading: GraphicsContext.Shading,
                              thin: CGPoint, wide: CGPoint, width: CGFloat) {
        let dx = wide.x - thin.x, dy = wide.y - thin.y
        let len = max(1, (dx * dx + dy * dy).squareRoot())
        let nx = -dy / len * width / 2, ny = dx / len * width / 2
        var p = Path()
        p.move(to: thin)
        p.addLine(to: CGPoint(x: wide.x + nx, y: wide.y + ny))
        p.addLine(to: CGPoint(x: wide.x - nx, y: wide.y - ny))
        p.closeSubpath()
        ctx.fill(p, with: shading)
        ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: 24, lineJoin: .round))
    }
}
