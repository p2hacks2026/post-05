import SwiftUI
import AliveCore

/// チームの Figma「片目・口まとめ」の部品（目・口）を描く。
/// 形のデータは FigmaPartsData.swift（Figma から書き出した SVG をもとに自動生成）。
enum FigmaParts {
    /// 目の部品の大きさ（Figma の座標）
    static let eyeBox = CGSize(width: 200, height: 220)
    /// 口の部品の大きさ（Figma の座標）
    static let mouthBox = CGSize(width: 240, height: 140)

    /// 部品の1つの線・塗り
    struct Layer {
        enum Kind {
            case fill
            case stroke(CGFloat, CGLineCap, CGLineJoin)
        }
        /// 顔の色で描くか、背景の色で描くか（二重の線の内側を背景色で抜くときに使う）
        enum Ink { case face, background }

        let kind: Kind
        let path: Path
        let ink: Ink
        /// この形の内側だけを描く（Figma のマスク）
        let clip: Path?
        /// 見開いた目の瞳（画面を見つめるとき、そちらへ寄せる）
        let pupil: Bool
    }

    static func L(_ kind: Layer.Kind, _ d: String, ink: Layer.Ink = .face, clip: String? = nil, pupil: Bool = false) -> Layer {
        Layer(kind: kind, path: SVGPath.parse(d), ink: ink, clip: clip.map(SVGPath.parse), pupil: pupil)
    }

    /// 目の表情（EyeShape）に当たる Figma の部品のキー。side は画面の左右
    static func eyeKey(_ shape: EyeShape, side: EyeView.Side, peeking: Bool) -> (key: String, mirrored: Bool) {
        let lr = side == .left ? "L" : "R"
        if peeking { return ("E12" + lr, false) }   // 片目うっすら（寝たまま片目が開きかける）
        switch shape {
        case .open: return ("E1", false)
        case .half: return ("E2", false)
        case .closed: return ("E3", false)
        case .wide: return ("E4", false)
        case .happy: return ("E5", false)
        case .soft: return ("E6", false)
        // ぎゅっと目・つり目は、画面の左側の目の形で描かれている。右側の目は左右を反転する
        case .squeeze: return ("E7", side == .right)
        case .angry: return ("E8", side == .right)
        case .tilt: return ("E9" + lr, false)   // ちぐはぐ目（首かしげ）
        case .dizzy: return ("E10", false)
        }
    }

    /// 口の表情（MouthShape）に当たる Figma の部品のキー。深い眠りの口（snore）は Figma の部品を使わない
    static func mouthKey(_ shape: MouthShape) -> String? {
        switch shape {
        case .calm: return "M1"     // 小さな横線（通常・寝起き）
        case .big: return "M2"      // にっこり口（喜び）
        case .o: return "M3"        // 小さな「o」（驚き・画面を見つめる）
        case .yawn: return "M4"     // あくび（眠そう）
        case .zigzag: return "M5"   // ぎざぎざ口（怒り）
        case .wavy: return "M6"     // 波線の口（混乱・目が回る）
        case .flat: return "M7"     // 閉じた口（寝ている・疑問）
        case .smile: return "M8"    // ω口（安心・なでられて嬉しい）
        case .shut: return "M9"     // への字（目・口を触られた）
        case .snore: return nil
        }
    }

    static func eye(_ style: EyeStyle, _ key: String) -> [Layer] { eyes["\(style.rawValue).\(key)"] ?? [] }
    static func mouth(_ style: MouthStyle, _ key: String) -> [Layer] { mouths["\(style.rawValue).\(key)"] ?? [] }
}

/// Figma の部品を描く。unit は Figma の座標 1 あたりの大きさ（pt）
struct FigmaPartView: View {
    let layers: [FigmaParts.Layer]
    let box: CGSize
    let unit: CGFloat
    let color: Color
    let bg: Color
    /// 瞳をずらす量（Figma の座標）
    var pupilShift: CGSize = .zero
    /// 回す角度（うず巻き目）。うず巻きの中心で回す
    var spin: Angle = .zero

    var body: some View {
        Canvas { ctx, _ in
            ctx.scaleBy(x: unit, y: unit)
            if spin != .zero, let center = spinCenter {
                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: spin)
                ctx.translateBy(x: -center.x, y: -center.y)
            }
            for layer in layers {
                var c = ctx
                if let clip = layer.clip { c.clip(to: clip) }
                if layer.pupil { c.translateBy(x: pupilShift.width, y: pupilShift.height) }
                let shading = GraphicsContext.Shading.color(layer.ink == .face ? color : bg)
                switch layer.kind {
                case .fill:
                    c.fill(layer.path, with: shading)
                case .stroke(let w, let cap, let join):
                    c.stroke(layer.path, with: shading, style: StrokeStyle(lineWidth: w, lineCap: cap, lineJoin: join))
                }
            }
        }
        .frame(width: box.width * unit, height: box.height * unit)
        .allowsHitTesting(false)
    }

    private var spinCenter: CGPoint? {
        guard let first = layers.first else { return nil }
        let r = layers.dropFirst().reduce(first.path.boundingRect) { $0.union($1.path.boundingRect) }
        return CGPoint(x: r.midX, y: r.midY)
    }
}

/// SVG の path の d（Figma が書き出す M L H V C Z の絶対座標だけ）を Path にする
enum SVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var cmd: Character = "M"
        var nums: [CGFloat] = []
        var cur = CGPoint.zero

        func flush() {
            var i = 0
            func take() -> CGFloat? {
                guard i < nums.count else { return nil }
                defer { i += 1 }
                return nums[i]
            }
            switch cmd {
            case "M":
                var first = true
                while let x = take(), let y = take() {
                    cur = CGPoint(x: x, y: y)
                    // M のあとに続く座標は L として扱う（SVG の決まり）
                    if first { path.move(to: cur); first = false } else { path.addLine(to: cur) }
                }
            case "L":
                while let x = take(), let y = take() { cur = CGPoint(x: x, y: y); path.addLine(to: cur) }
            case "H":
                while let x = take() { cur = CGPoint(x: x, y: cur.y); path.addLine(to: cur) }
            case "V":
                while let y = take() { cur = CGPoint(x: cur.x, y: y); path.addLine(to: cur) }
            case "C":
                while let x1 = take(), let y1 = take(), let x2 = take(), let y2 = take(), let x = take(), let y = take() {
                    cur = CGPoint(x: x, y: y)
                    path.addCurve(to: cur, control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
                }
            case "Z":
                path.closeSubpath()
                if let p = path.currentPoint { cur = p }
            default:
                break
            }
            nums.removeAll()
        }

        var token = ""
        func endNumber() {
            if !token.isEmpty, let v = Double(token) { nums.append(CGFloat(v)) }
            token = ""
        }
        for ch in d {
            if "MLHVCZ".contains(ch) {
                endNumber()
                flush()
                cmd = ch
                // Z は座標を持たないので、すぐ閉じる（次の命令で二度閉じないよう、命令なしにする）
                if ch == "Z" { flush(); cmd = " " }
            } else if ch == "-" {
                endNumber()
                token = "-"
            } else if ch == " " || ch == "," {
                endNumber()
            } else if ch == "." && token.contains(".") {
                // 「1.5.5」のように続く数（SVG の省略した書き方）
                endNumber()
                token = "."
            } else {
                token.append(ch)
            }
        }
        endNumber()
        flush()
        return path
    }
}
