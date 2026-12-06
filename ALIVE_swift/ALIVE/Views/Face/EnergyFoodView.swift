import SwiftUI

/// 餌の「!」が口に向かって飛んでいき、吸い込まれるアニメーション。
/// feedKey が変わるたびに1回再生する。
struct EnergyFoodView: View {
    static let flightSec: Double = 0.65

    let feedKey: Int
    /// 親の座標系での出発点・到着点（y）
    let fromY: CGFloat
    let toY: CGFloat
    let size: CGFloat

    struct Frame {
        var y: CGFloat = 0
        var scale: CGFloat = 0.4
        var rot: Double = 0
        var opacity: Double = 0
    }

    var body: some View {
        let f = Self.flightSec
        let peak = min(fromY, toY) - size * 1.2
        Text("!")
            .font(.system(size: size * 0.9, weight: .black, design: .rounded))
            .foregroundStyle(Palette.energy)
            .frame(width: size, height: size)
            .keyframeAnimator(initialValue: Frame(y: fromY), trigger: feedKey) { content, v in
                content
                    .scaleEffect(v.scale)
                    .rotationEffect(.degrees(v.rot))
                    .offset(y: v.y)
                    .opacity(v.opacity)
            } keyframes: { _ in
                // 放物線っぽく：一度上に跳ねてから口へ
                KeyframeTrack(\.y) {
                    MoveKeyframe(fromY)
                    CubicKeyframe(peak, duration: f * 0.45)
                    CubicKeyframe(toY, duration: f * 0.55)
                }
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.4)
                    LinearKeyframe(1.4, duration: f * 0.4)
                    LinearKeyframe(0.2, duration: f * 0.6)
                }
                KeyframeTrack(\.rot) {
                    MoveKeyframe(0)
                    LinearKeyframe(360, duration: f)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(1)
                    LinearKeyframe(1, duration: f * 0.9)
                    LinearKeyframe(0, duration: f * 0.1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
