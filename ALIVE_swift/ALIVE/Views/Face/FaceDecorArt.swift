import SwiftUI
import AliveCore

// MARK: - テンプレ顔の飾りとアクセサリーの絵
//
// テンプレ顔（FaceMotif）の耳・ほっぺなどと、アクセサリー（FaceAccessory）を、線と図形で描く。
// チームの投票（2026-12-11）で選んだ下書きをそのまま移した（見本の画像 `テンプレ顔_決定_*.png` はリポジトリに入れていない）。
// 色は付けない（顔と同じ色と、背景との間の灰色だけ）。Figma で清書したら差し替える。
//
// 座標は顔の幅を 1 とした単位で、原点は左右の目の中点、y は下向き。目は x = ±0.2、口は y = my（0.28）。
// 目・口の位置は AliveFaceView の並べ方から決まる（目の段 0.3・すき間 0.027・口の段 0.21 を、顔の高さ 1.15 の真ん中に置く）。
// 飾りは顔の向き・呼吸・跳ねる動きには一緒についていく。目のまわりの飾り（メガネ、パンダ・たぬきの模様、骸骨の目の穴）は
// 視線・慣性で動く目と一緒に動く（まばたきでは縮まない）。そのほかは視線・まばたき・口の動きにはついていかない。

/// 飾りを描く層。目・口より奥か前か、目と一緒に動くか
enum DecorLayer: CaseIterable {
    /// 目・口の後ろ。顔に固定
    case under
    /// 目・口の前。顔に固定（耳・角・帽子など）
    case over
    /// 目の後ろ。目と一緒に動く（パンダ・たぬきの目のまわりの模様）
    case eyesUnder
    /// 目の前。目と一緒に動く（メガネ、骸骨の目の穴）
    case eyesOver
}

/// 飾りの絵（テンプレ顔の飾りとアクセサリー）。
/// 眠る・起きるときに顔と同じ速さで色が変わるよう、起きている色と寝ている色の2枚を重ね、起きている色の1枚を出し入れする
/// （図形をまとめて描き直すので、1枚だけだと色の変わり方が顔とそろわないことがある）
struct FaceDecorView: View {
    let look: FaceLook
    let layer: DecorLayer
    /// 顔の幅
    let width: CGFloat
    let asleep: Bool

    var body: some View {
        ZStack {
            DecorShapes(look: look, layer: layer, width: width, fg: Palette.faceSleep, bg: Palette.bgSleep)
            DecorShapes(look: look, layer: layer, width: width, fg: Palette.face, bg: Palette.bgAwake)
                .opacity(asleep ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 描くものがあるか
    static func has(_ look: FaceLook, _ layer: DecorLayer) -> Bool {
        if let m = look.motif, MotifArt.has(m, layer) { return true }
        if let a = look.accessory, AccessoryArt.layer(a) == layer { return true }
        return false
    }
}

/// 飾りの絵を1つの色で描く
struct DecorShapes: View {
    let look: FaceLook
    let layer: DecorLayer
    let width: CGFloat
    let fg: Color
    let bg: Color

    /// 絵が収まる大きさ（顔の幅に対して）。耳・帽子・ネクタイなどが顔の外まで出るので広めにとる
    static let extent: CGFloat = 2.4
    /// 目の中点の高さ（顔の真ん中から。顔の幅に対して）
    static let eyeY: CGFloat = -0.1185

    // Canvas では描かない。Canvas で描くと、実機で顔ごと大きくなったり動いたりするときに、飾りだけ遅れてついてきた
    // （ユーザの指摘。シミュレータでは起きない）。目・口と同じく、図形の view を重ねて描く
    var body: some View {
        let size = width * Self.extent
        let rec = DecorRecorder()
        let pen = DecorPen(rec: rec, W: width, origin: CGPoint(x: size / 2, y: size / 2 + Self.eyeY * width), fg: fg, bg: bg)
        if let m = look.motif { MotifArt.draw(m, layer, pen) }
        if let a = look.accessory, AccessoryArt.layer(a) == layer { AccessoryArt.draw(a, pen) }
        let ops = rec.ops
        return ZStack {
            ForEach(ops.indices, id: \.self) { i in
                let op = ops[i]
                if let style = op.stroke {
                    op.path.stroke(op.color, style: style)
                } else {
                    op.path.fill(op.color)
                }
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/// 描く図形を順に集める（塗る・線で描く）
final class DecorRecorder {
    struct Op {
        let path: Path
        let color: Color
        /// nil なら塗る
        let stroke: StrokeStyle?
    }
    var ops: [Op] = []
}

/// 飾りの色。下書きの灰色の濃さ（黒の背景に白 0.92 の顔で描いたときの明るさ）を、背景と顔の色の間に置き直す。
/// 寝ていて顔が暗くなると、飾りも同じように暗くなる
struct DecorInk {
    let fg: Color
    let bg: Color
    private func level(_ v: Double) -> Color { bg.mix(with: fg, by: min(1, v / 0.92)) }
    var w: Color { fg }
    var dim: Color { fg.opacity(0.5) }
    var gray: Color { level(0.33) }
    var dark: Color { level(0.12) }
    var red: Color { level(0.58) }
    var pink: Color { level(0.7) }
    var gold: Color { level(0.82) }
    var blue: Color { level(0.5) }
    var navy: Color { level(0.32) }
    var green: Color { level(0.62) }
    var brown: Color { level(0.48) }
    var orange: Color { level(0.74) }
    var purple: Color { level(0.42) }
}

/// 顔の幅を 1 とした座標で描く道具
struct DecorPen {
    let rec: DecorRecorder
    /// 顔の幅
    let W: CGFloat
    /// 左右の目の中点
    let origin: CGPoint
    let fg: Color
    let bg: Color
    var ink: DecorInk { DecorInk(fg: fg, bg: bg) }
    /// 口の高さ
    var my: CGFloat { 0.282 }

    /// 全体をずらした道具（顔の幅に対して）
    func moved(_ dx: CGFloat, _ dy: CGFloat) -> DecorPen {
        DecorPen(rec: rec, W: W, origin: CGPoint(x: origin.x + dx * W, y: origin.y + dy * W), fg: fg, bg: bg)
    }

    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * W, y: origin.y + y * W) }
    /// 線で描く
    func S(_ path: Path, _ c: Color? = nil, _ w: CGFloat = 0.022) {
        rec.ops.append(.init(path: path, color: c ?? fg, stroke: StrokeStyle(lineWidth: w * W, lineCap: .round, lineJoin: .round)))
    }
    /// 塗る
    func F(_ path: Path, _ c: Color? = nil) { rec.ops.append(.init(path: path, color: c ?? fg, stroke: nil)) }
    /// 塗ってから縁取る
    func FS(_ path: Path, _ c: Color, _ line: Color? = nil, _ w: CGFloat = 0.018) { F(path, c); S(path, line ?? fg, w) }

    private func place(_ path: Path, _ x: CGFloat, _ y: CGFloat, _ rot: Double) -> Path {
        path.applying(CGAffineTransform(rotationAngle: rot * .pi / 180)
            .concatenating(CGAffineTransform(translationX: origin.x + x * W, y: origin.y + y * W)))
    }
    /// だ円（中心・半径・回転は度）
    func e(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rot: Double = 0) -> Path {
        place(Path(ellipseIn: CGRect(x: -rx * W, y: -ry * W, width: 2 * rx * W, height: 2 * ry * W)), x, y, rot)
    }
    func c(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { e(x, y, r, r) }
    /// 角の丸い四角（中心・幅・高さ）
    func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ rot: Double = 0) -> Path {
        place(Path(roundedRect: CGRect(x: -w / 2 * W, y: -h / 2 * W, width: w * W, height: h * W), cornerRadius: r * W), x, y, rot)
    }
    /// 折れ線
    func poly(_ pts: [(CGFloat, CGFloat)], close: Bool = false) -> Path {
        var path = Path()
        for (i, q) in pts.enumerated() { i == 0 ? path.move(to: p(q.0, q.1)) : path.addLine(to: p(q.0, q.1)) }
        if close { path.closeSubpath() }
        return path
    }
    /// p0, (c1, p1), (c2, p2) … の2次曲線
    func q(_ pts: [(CGFloat, CGFloat)], close: Bool = false) -> Path {
        var path = Path()
        path.move(to: p(pts[0].0, pts[0].1))
        var i = 1
        while i + 1 < pts.count {
            path.addQuadCurve(to: p(pts[i + 1].0, pts[i + 1].1), control: p(pts[i].0, pts[i].1))
            i += 2
        }
        if close { path.closeSubpath() }
        return path
    }
    /// 円（だ円）の弧。角度は度で、0 = 右、90 = 下、270 = 上
    func arc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ a0: Double, _ a1: Double, ry: CGFloat? = nil, close: Bool = false) -> Path {
        var path = Path()
        for i in 0...48 {
            let t = (a0 + (a1 - a0) * Double(i) / 48) * .pi / 180
            let pt = p(x + r * CGFloat(cos(t)), y + (ry ?? r) * CGFloat(sin(t)))
            i == 0 ? path.move(to: pt) : path.addLine(to: pt)
        }
        if close { path.closeSubpath() }
        return path
    }
    func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> Path { poly([(x0, y0), (x1, y1)]) }

    /// リボン・蝶ネクタイ
    func bow(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ rot: Double, _ col: Color) {
        let r = rot * .pi / 180
        func t(_ u: CGFloat, _ v: CGFloat) -> (CGFloat, CGFloat) {
            (x + (u * CGFloat(cos(r)) - v * CGFloat(sin(r))) * s, y + (u * CGFloat(sin(r)) + v * CGFloat(cos(r))) * s)
        }
        FS(q([t(0, 0), t(-0.6, -0.9), t(-1, -0.5), t(-1.1, 0), t(-1, 0.5), t(-0.6, 0.9), t(0, 0)], close: true), col)
        FS(q([t(0, 0), t(0.6, -0.9), t(1, -0.5), t(1.1, 0), t(1, 0.5), t(0.6, 0.9), t(0, 0)], close: true), col)
        let k = t(0, 0)
        FS(e(k.0, k.1, 0.22 * s, 0.28 * s, rot), col)
    }
    /// 花
    func flower(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ col: Color, petals: Int = 5) {
        for i in 0..<petals {
            let t = Double(i) / Double(petals) * 2 * .pi - .pi / 2
            F(c(x + r * CGFloat(cos(t)), y + r * CGFloat(sin(t)), r * 0.75), col)
        }
        F(c(x, y, r * 0.6), ink.gold)
    }
    /// 星
    func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        var pts: [(CGFloat, CGFloat)] = []
        for i in 0..<10 {
            let t = Double(i) / 10 * 2 * .pi - .pi / 2
            let rr = i % 2 == 0 ? r : r * 0.45
            pts.append((x + rr * CGFloat(cos(t)), y + rr * CGFloat(sin(t))))
        }
        return poly(pts, close: true)
    }
    /// 左右に同じものを描く（s = -1 が画面の左、+1 が右）
    func both(_ f: (CGFloat) -> Void) { f(-1); f(1) }
}

/// テンプレ顔の飾り
enum MotifArt {
    /// その層に描くものがあるか
    static func has(_ m: FaceMotif, _ layer: DecorLayer) -> Bool {
        switch layer {
        case .under: return false
        case .over: return true
        case .eyesUnder: return m == .tanuki || m == .panda
        case .eyesOver: return m == .skull
        }
    }

    static func draw(_ m: FaceMotif, _ layer: DecorLayer, _ d: DecorPen) {
        switch layer {
        case .under: break
        case .over: over(m, d)
        case .eyesUnder: eyesUnder(m, d)
        case .eyesOver: eyesOver(m, d)
        }
    }

    /// 目の前。目と一緒に動く（骸骨の目の穴）
    private static func eyesOver(_ m: FaceMotif, _ d: DecorPen) {
        if m == .skull { d.both { s in d.S(d.e(s * 0.2, 0.0, 0.15, 0.17), d.ink.w, 0.018) } }
    }

    /// 目の後ろ。目と一緒に動く（目のまわりの模様）
    private static func eyesUnder(_ m: FaceMotif, _ d: DecorPen) {
        switch m {
        case .tanuki: d.both { s in d.F(d.e(s * 0.21, 0.03, 0.16, 0.10, Double(s) * 25), d.ink.gray) }
        case .panda: d.both { s in d.F(d.e(s * 0.2, 0.03, 0.13, 0.10, Double(s) * 30), d.ink.gray) }
        default: break
        }
    }

    /// 目・口の前（耳・角・鼻・ほっぺなど）
    private static func over(_ m: FaceMotif, _ d: DecorPen) {
        switch m {
        case .bear:
            d.both { s in
                d.S(d.arc(s * 0.30, -0.34, 0.09, 150, 390))
                d.F(d.e(s * 0.30, d.my - 0.02, 0.06, 0.04), d.ink.pink.opacity(0.75))
            }
        case .cat:
            d.both { s in
                d.S(d.poly([(s * 0.40, -0.20), (s * 0.38, -0.50), (s * 0.16, -0.32)]))
                for k: CGFloat in [-1, 0, 1] { d.S(d.line(s * 0.27, d.my - 0.03 + k * 0.035, s * 0.47, d.my - 0.06 + k * 0.07), d.ink.w, 0.012) }
            }
        case .rabbit:
            d.both { s in
                d.S(d.e(s * 0.13, -0.50, 0.075, 0.2, Double(s) * 12), d.ink.w, 0.025)
                d.S(d.e(s * 0.13, -0.50, 0.035, 0.12, Double(s) * 12), d.ink.pink, 0.016)
            }
        case .dog: d.both { s in d.S(d.rr(s * 0.42, -0.06, 0.16, 0.38, 0.08, Double(-s) * 14), d.ink.w, 0.025) }
        case .robot:
            d.S(d.line(0, -0.24, 0, -0.40)); d.F(d.c(0, -0.44, 0.04))
            d.both { s in d.S(d.rr(s * 0.46, 0.11, 0.07, 0.11, 0.015), d.ink.w, 0.02) }
        case .axolotl:
            d.both { s in
                for (ex, ey): (CGFloat, CGFloat) in [(0.50, -0.30), (0.56, -0.12), (0.52, 0.06)] {
                    d.S(d.line(s * 0.36, -0.10, s * ex, ey), d.ink.pink, 0.03)
                    d.F(d.c(s * ex, ey, 0.03), d.ink.pink)
                }
            }
        case .tanuki: d.both { s in d.S(d.arc(s * 0.34, -0.32, 0.08, 150, 390)) }
        case .panda: d.both { s in d.F(d.arc(s * 0.38, -0.32, 0.1, 160, 380, close: true)) }
        case .elephant:
            d.both { s in
                d.S(d.q([(s * 0.36, -0.20), (s * 0.66, -0.30), (s * 0.60, 0.02), (s * 0.56, 0.24), (s * 0.38, 0.12)]), d.ink.w, 0.022)
                d.S(d.q([(s * 0.12, d.my - 0.04), (s * 0.16, d.my + 0.04), (s * 0.24, d.my + 0.02)]), d.ink.w, 0.024)
            }
            d.S(d.line(0, 0.05, 0, 0.17), d.ink.w, 0.04)
        case .horse:
            d.both { s in
                d.S(d.poly([(s * 0.22, -0.24), (s * 0.30, -0.48), (s * 0.36, -0.22)], close: true))
                d.F(d.e(s * 0.08, d.my - 0.07, 0.025, 0.016))
            }
            d.S(d.e(0, d.my - 0.01, 0.21, 0.14), d.ink.w, 0.018)
            d.S(d.q([(-0.06, -0.36), (0.06, -0.30), (0.04, -0.18)]), d.ink.w, 0.02)
        case .donkey:
            d.both { s in d.S(d.e(s * 0.30, -0.42, 0.06, 0.2, Double(s) * 30)); d.F(d.e(s * 0.38, -0.56, 0.035, 0.05, Double(s) * 30), d.ink.gray) }
            d.S(d.e(0, d.my - 0.02, 0.2, 0.165), d.ink.w, 0.018)
        case .cow:
            d.both { s in
                d.S(d.q([(s * 0.20, -0.26), (s * 0.34, -0.30), (s * 0.34, -0.44)]), d.ink.w, 0.03)
                d.S(d.e(s * 0.44, -0.16, 0.1, 0.045, Double(s) * 15))
                d.F(d.e(s * 0.08, d.my - 0.06, 0.025, 0.018))
            }
            d.S(d.e(0, d.my - 0.01, 0.21, 0.13), d.ink.w, 0.018)
        case .goat:
            d.both { s in
                d.S(d.q([(s * 0.12, -0.24), (s * 0.14, -0.44), (s * 0.32, -0.46)]), d.ink.w, 0.035)
                d.S(d.e(s * 0.42, -0.08, 0.1, 0.04, Double(s) * 25))
            }
            d.S(d.poly([(-0.04, d.my + 0.12), (0, d.my + 0.26), (0.04, d.my + 0.12)]), d.ink.w, 0.018)
        case .pig:
            d.S(d.e(0, 0.12, 0.1, 0.07), d.ink.w, 0.02)
            d.both { s in
                d.F(d.e(s * 0.035, 0.12, 0.016, 0.026))
                d.S(d.q([(s * 0.18, -0.26), (s * 0.40, -0.40), (s * 0.40, -0.14), (s * 0.30, -0.18), (s * 0.18, -0.26)]))
                d.F(d.e(s * 0.30, d.my - 0.01, 0.06, 0.04), d.ink.pink.opacity(0.75))
            }
        case .deer:
            d.both { s in
                d.S(d.poly([(s * 0.16, -0.26), (s * 0.26, -0.44), (s * 0.30, -0.58)]), d.ink.w, 0.025)
                d.S(d.line(s * 0.23, -0.39, s * 0.38, -0.44), d.ink.w, 0.025)
                d.S(d.line(s * 0.27, -0.50, s * 0.18, -0.58), d.ink.w, 0.025)
                d.S(d.e(s * 0.42, -0.16, 0.1, 0.045, Double(-s) * 15))
            }
        case .squirrel:
            d.both { s in
                d.S(d.arc(s * 0.30, -0.32, 0.07, 150, 390))
                d.S(d.arc(s * 0.30, d.my - 0.02, 0.12, s > 0 ? -80 : 100, s > 0 ? 80 : 260), d.ink.w, 0.018)
                d.F(d.rr(s * 0.016, d.my + 0.13, 0.028, 0.045, 0.006))
            }
        case .hamster:
            d.both { s in
                d.F(d.arc(s * 0.34, -0.30, 0.06, 160, 380, close: true), d.ink.pink)
                d.S(d.arc(s * 0.34, -0.30, 0.1, 160, 380))
                d.S(d.arc(s * 0.30, d.my - 0.02, 0.12, s > 0 ? -70 : 110, s > 0 ? 70 : 250), d.ink.w, 0.018)
            }
        case .koala:
            d.F(d.e(0, 0.12, 0.075, 0.09))
            d.both { s in
                var pts: [(CGFloat, CGFloat)] = []
                for i in 0...16 {
                    let t = Double(i) / 16 * 2 * .pi
                    let r: CGFloat = i % 2 == 0 ? 0.17 : 0.14
                    pts.append((s * 0.46 + r * CGFloat(cos(t)), -0.16 + r * CGFloat(sin(t))))
                }
                d.S(d.poly(pts, close: true), d.ink.w, 0.018)
            }
        case .chicken:
            for (x, y, r): (CGFloat, CGFloat, CGFloat) in [(-0.08, -0.28, 0.05), (0, -0.33, 0.06), (0.08, -0.28, 0.05)] { d.F(d.c(x, y, r), d.ink.red) }
            d.FS(d.poly([(-0.05, 0.05), (0.05, 0.05), (0, 0.13)], close: true), d.ink.orange)
            d.F(d.e(0, 0.165, 0.02, 0.028), d.ink.red)
        case .alien: d.both { s in d.S(d.line(s * 0.10, -0.24, s * 0.20, -0.46)); d.F(d.c(s * 0.21, -0.48, 0.04), d.ink.green) }
        case .clown:
            d.F(d.c(0, 0.15, 0.055), d.ink.red)
            d.both { s in for (dx, dy): (CGFloat, CGFloat) in [(0.44, -0.24), (0.50, -0.14), (0.46, -0.04), (0.52, 0.04)] { d.F(d.c(s * dx, dy, 0.055), d.ink.orange) } }
            d.FS(d.poly([(-0.12, -0.26), (0.12, -0.26), (0.02, -0.52)], close: true), d.ink.blue)
            d.F(d.c(0.02, -0.54, 0.035), d.ink.w)
        case .tengu:
            d.FS(d.e(0, 0.08, 0.045, 0.11), d.ink.red)
            d.S(d.poly([(-0.06, -0.30), (0.06, -0.30), (0.08, -0.36), (0, -0.42), (-0.08, -0.36)], close: true), d.ink.w, 0.018)
        case .skull:
            // 目の穴は目と一緒に動く層（eyesOver）
            d.S(d.poly([(0, 0.12), (-0.04, 0.2), (0.04, 0.2)], close: true), d.ink.w, 0.016)
            // 歯は口の下に並べる（口を覆うと、口を開けたときに重なるため）
            for x: CGFloat in [-0.1, -0.05, 0, 0.05, 0.1] { d.F(d.rr(x, d.my + 0.13, 0.04, 0.06, 0.01)) }
        }
    }
}

/// アクセサリー（目・口の前に描く）
enum AccessoryArt {
    /// 描く層。メガネは目と一緒に動く
    static func layer(_ a: FaceAccessory) -> DecorLayer { a == .glasses ? .eyesOver : .over }

    /// 眉とぶつからないよう、下書きの位置から上（と外）へずらす量（顔の幅に対して）
    static func shift(_ a: FaceAccessory) -> (CGFloat, CGFloat) {
        switch a {
        case .crown, .silkHat, .cowboyHat, .helmet: return (0, -0.08)
        case .knitCap: return (0, -0.11)
        case .ribbon: return (0.05, -0.09)
        case .flower, .hairpin: return (0.04, -0.07)
        case .bowTie: return (0, 0.02)
        case .devilHorns: return (0, -0.07)
        default: return (0, 0)
        }
    }

    static func draw(_ a: FaceAccessory, _ pen: DecorPen) {
        let (dx, dy) = shift(a)
        let d = pen.moved(dx, dy)
        switch a {
        case .glasses:
            // 大きめの目も収まるよう、レンズは下書きより少し大きい。眉はなしにし、ドット絵の目には付けない（FaceAccessory.hidesBrows・fits）
            d.both { s in d.S(d.c(s * 0.2, 0, 0.185), d.ink.w, 0.018); d.S(d.line(s * 0.385, -0.02, s * 0.49, -0.05), d.ink.w, 0.016) }
            d.S(d.arc(0, 0.0, 0.02, 200, 340), d.ink.w, 0.016)
        case .ribbon: d.bow(0.30, -0.28, 0.09, -25, d.ink.pink)
        case .necktie:
            let y = d.my + 0.12
            d.FS(d.poly([(-0.04, y), (0.04, y), (0.03, y + 0.05), (-0.03, y + 0.05)], close: true), d.ink.red)
            d.FS(d.poly([(-0.03, y + 0.05), (0.03, y + 0.05), (0.07, y + 0.30), (0, y + 0.37), (-0.07, y + 0.30)], close: true), d.ink.red)
            for k: CGFloat in [0.1, 0.17, 0.24] { d.S(d.line(-0.05, y + k, 0.05, y + k + 0.04), d.ink.gold, 0.014) }
        case .flower: d.flower(0.30, -0.30, 0.05, d.ink.pink)
        case .crown: d.FS(d.poly([(-0.16, -0.26), (0.16, -0.26), (0.18, -0.44), (0.08, -0.34), (0, -0.48), (-0.08, -0.34), (-0.18, -0.44)], close: true), d.ink.gold)
        case .knitCap:
            d.FS(d.arc(0, -0.24, 0.34, 180, 360, ry: 0.26, close: true), d.ink.red)
            d.FS(d.rr(0, -0.24, 0.72, 0.08, 0.03), d.ink.red)
            d.F(d.c(0, -0.52, 0.06))
        case .silkHat:
            d.FS(d.rr(0, -0.42, 0.40, 0.30, 0.02), d.ink.dark)
            d.F(d.rr(0, -0.30, 0.40, 0.05, 0), d.ink.red)
            d.FS(d.e(0, -0.27, 0.32, 0.045), d.ink.dark)
        case .cowboyHat:
            d.FS(d.q([(-0.18, -0.28), (-0.2, -0.50), (0, -0.44), (0.2, -0.50), (0.18, -0.28)], close: true), d.ink.brown)
            d.FS(d.q([(-0.50, -0.38), (-0.40, -0.22), (0, -0.24), (0.40, -0.22), (0.50, -0.38), (0.30, -0.27), (0, -0.30), (-0.30, -0.27), (-0.50, -0.38)], close: true), d.ink.brown)
        case .helmet:
            d.FS(d.q([(-0.36, -0.22), (-0.34, -0.50), (0.04, -0.52), (0.40, -0.48), (0.40, -0.22)], close: true), d.ink.red)
            for x: CGFloat in [-0.18, 0, 0.18] { d.F(d.rr(x, -0.40, 0.06, 0.12, 0.03), d.bg) }
        case .hairpin: d.FS(d.star(0.30, -0.26, 0.07), d.ink.gold)
        case .earrings: d.both { s in d.S(d.line(s * 0.47, 0.1, s * 0.47, 0.18), d.ink.gold, 0.012); d.FS(d.e(s * 0.47, 0.22, 0.025, 0.04), d.ink.blue, d.ink.gold, 0.01) }
        case .necklace:
            for i in 0...12 {
                let t = Double(i) / 12 * .pi
                d.F(d.c(-0.30 * CGFloat(cos(t)), d.my + 0.08 + 0.14 * CGFloat(sin(t)), 0.02))
            }
        case .bowTie: d.bow(0, d.my + 0.15, 0.09, 0, d.ink.dark)
        case .devilHorns:
            d.both { s in d.FS(d.q([(s * 0.14, -0.26), (s * 0.16, -0.38), (s * 0.26, -0.44), (s * 0.24, -0.34), (s * 0.26, -0.24)], close: true), d.ink.dark, d.ink.red, 0.016) }
            d.S(d.q([(0.36, 0.40), (0.56, 0.40), (0.52, 0.18)]), d.ink.red, 0.018)
            d.F(d.poly([(0.52, 0.12), (0.48, 0.20), (0.57, 0.20)], close: true), d.ink.red)
        case .halo: d.S(d.e(0, -0.40, 0.22, 0.05), d.ink.gold, 0.03)
        case .catBell:
            d.S(d.arc(0, d.my + 0.02, 0.32, 20, 160, ry: 0.12), d.ink.red, 0.03)
            d.FS(d.c(0, d.my + 0.20, 0.05), d.ink.gold, d.ink.w, 0.012); d.S(d.line(0, d.my + 0.21, 0, d.my + 0.25), d.ink.dark, 0.012)
        }
    }
}
