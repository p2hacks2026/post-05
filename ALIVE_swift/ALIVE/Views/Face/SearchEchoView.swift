import SwiftUI

/// みんなで作業：仲間を探している間、顔の後ろから緑の波紋が画面の外まで広がる（エコー）。
/// つながったら波紋が止まり、喜びの緑の大きな波がひとつ、勢いよく広がる（「見つけた！」の合図）。
/// 仕様書にない（ユーザが見本 echo-preview.html で決定。チームに確認する）。
struct SearchEchoView: View {
    /// 探しているか（波紋を出す）
    let searching: Bool
    /// つながった時刻（大きな波を出す）
    let linkedAt: Date?
    /// 顔の幅（波紋は顔の後ろから始まる）
    let faceWidth: CGFloat
    /// 波紋が届く距離（顔の中心から。顔が画面に押されてずれても、画面の端まで届く長さ）
    let reach: CGFloat

    /// 波紋がひとつ広がる時間（2つの輪の1周と同じ）
    static let period = 2.4
    /// 大きな波が広がる時間
    static let burstSeconds = 1.1

    var body: some View {
        ZStack {
            echoes
                .opacity(searching ? 1 : 0)
                .animation(.easeOut(duration: searching ? 0.6 : 0.3), value: searching)
            burst
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 探している間の波紋（3つずつ、間をあけて広がる）
    private var echoes: some View {
        TimelineView(.animation(paused: !searching)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r0 = faceWidth * 0.35
                let maxR = reach
                for i in 0..<3 {
                    let k = (t / Self.period + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    let r = r0 + CGFloat(k) * (maxR - r0)
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                               with: .color(Palette.linkSearching.opacity(0.32 * (1 - k))),
                               lineWidth: 3 - 1.5 * k)
                }
            }
        }
    }

    /// つながったときの大きな波
    private var burst: some View {
        let active = linkedAt.map { Date().timeIntervalSince($0) < Self.burstSeconds + 0.2 } ?? false
        return TimelineView(.animation(paused: !active)) { tl in
            Canvas { ctx, size in
                guard let linkedAt else { return }
                let L = tl.date.timeIntervalSince(linkedAt)
                guard L >= 0, L < Self.burstSeconds else { return }
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let k = 1 - pow(1 - L / Self.burstSeconds, 3)
                let r = faceWidth * 0.4 + CGFloat(k) * (reach - faceWidth * 0.4)
                // 顔のまわりが一瞬明るくなる
                let glowR = faceWidth * 0.9
                let glowA = 0.22 * max(0, 1 - L / 0.8)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - glowR, y: c.y - glowR, width: glowR * 2, height: glowR * 2)),
                         with: .radialGradient(Gradient(colors: [Palette.joy.opacity(glowA), Palette.joy.opacity(0)]),
                                               center: c, startRadius: 0, endRadius: glowR))
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .color(Palette.joy.opacity(0.85 * (1 - k))),
                           lineWidth: 14 * (1 - k) + 2)
            }
        }
    }
}
