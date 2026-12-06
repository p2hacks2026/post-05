import SwiftUI
import AliveCore

/// 感情記号「!」「!!」「?」「!?」「Zzz」。
/// 同じ「!」でも色・大きさ・動きで感情を区別する（色だけに頼らない）。
struct EmotionSymbolView: View {
    let symbol: SymbolKind?
    let tone: FaceTone
    let size: CGFloat
    /// 同じ記号でも動きを変えるため
    let mood: FaceMood

    @State private var scale: CGFloat = 0
    @State private var rot: Double = 0
    @State private var tx: CGFloat = 0
    @State private var ty: CGFloat = 0
    @State private var opacity: Double = 0
    /// 消えていく途中も直前の記号を表示し続ける
    @State private var shown: SymbolKind?

    var body: some View {
        Text(shown?.rawValue ?? "")
            .font(.system(size: size, weight: .black, design: .rounded))
            .foregroundStyle(Palette.tone(tone))
            .fixedSize()
            .scaleEffect(scale)
            .rotationEffect(.degrees(rot))
            .offset(x: tx, y: ty)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: "\(symbol?.rawValue ?? "-")|\(mood.rawValue)") {
                await animate()
            }
    }

    private func animate() async {
        rot = 0
        tx = 0
        ty = 0
        guard let symbol else {
            withAnimation(.easeOut(duration: 0.2)) {
                opacity = 0
                scale = 0.6
            }
            return
        }
        shown = symbol
        withAnimation(.easeOut(duration: 0.09)) { opacity = 1 }

        switch mood {
        case .surprise:
            // 瞬間的に大きく飛び出す
            withAnimation(.easeOut(duration: 0.09)) {
                scale = 1.45
                ty = -size * 0.25
            }
            await pause(ms: 90)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) {
                scale = 1.1
                ty = 0
            }
        case .anger:
            // 小刻みに震える
            withAnimation(.spring(response: 0.3, dampingFraction: 0.4)) { scale = 1.15 }
            while !Task.isCancelled {
                withAnimation(.linear(duration: 0.045)) { tx = -6 }
                if !(await pause(ms: 45)) { return }
                withAnimation(.linear(duration: 0.045)) { tx = 6 }
                if !(await pause(ms: 45)) { return }
            }
        case .joy:
            // 弾む
            withAnimation(.spring(response: 0.4, dampingFraction: 0.35)) { scale = 1 }
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.26)) { ty = -size * 0.12 }
                if !(await pause(ms: 260)) { return }
                withAnimation(.easeInOut(duration: 0.26)) { ty = 0 }
                if !(await pause(ms: 260)) { return }
            }
        case .question, .sleepTalk:
            // 首をかしげるように揺れる
            withAnimation(.spring()) { scale = mood == .sleepTalk ? 0.6 : 0.95 }
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.5)) { rot = -14 }
                if !(await pause(ms: 500)) { return }
                withAnimation(.easeInOut(duration: 0.5)) { rot = 14 }
                if !(await pause(ms: 500)) { return }
            }
        case .confusion:
            // 不規則に揺れる
            withAnimation(.spring()) { scale = 1 }
            while !Task.isCancelled {
                withAnimation(.linear(duration: 0.12)) { rot = -20 }
                if !(await pause(ms: 120)) { return }
                withAnimation(.linear(duration: 0.2)) { rot = 12 }
                if !(await pause(ms: 200)) { return }
                withAnimation(.linear(duration: 0.09)) { rot = -6 }
                if !(await pause(ms: 90)) { return }
            }
        default:
            // Zzz：ゆっくり浮かんで消える
            withAnimation(.easeInOut(duration: 0.6)) { scale = symbol == .z ? 0.5 : 0.7 }
            while !Task.isCancelled {
                ty = 0
                withAnimation(.easeInOut(duration: 1.4)) { opacity = 0.85 }
                withAnimation(.easeInOut(duration: 2.8)) { ty = -size * 0.3 }
                if !(await pause(ms: 1400)) { return }
                withAnimation(.easeInOut(duration: 1.4)) { opacity = 0.15 }
                if !(await pause(ms: 1400)) { return }
            }
        }
    }
}
