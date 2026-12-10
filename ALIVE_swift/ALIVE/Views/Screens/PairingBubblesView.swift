import SwiftUI
import AliveCore

/// みんなで作業：顔のまわりに浮かぶ、近くの人のニックネームと AL!VE の名前（仕様書にない。チームに確認する）。
///
/// - 探している間は、1m 以内で探している人の名前を、近い順に4人まで浮かべる
/// - タップすると光って相手を待つ（もう一度タップで取り消す。30秒で元に戻る）
/// - 相手がこちらの名前をタップしていると、ふわっと光る。タップし返すとつながる
/// - 仲間がいるときは、加わりたい人（こちらの名前をタップした人）だけを薄く浮かべる
///
/// 名前は顔の上下の4か所に置く。一度置いた名前は、近い順が入れ替わっても場所を変えない（ちらつかないように）。
struct PairingBubblesView: View {
    let bubbles: [PairingBubble]
    /// いまつながった相手の名前（その場で光って消える）
    var farewell: (bubble: PairingBubble, seq: Int)?
    let onTap: (String) -> Void

    /// 名前の ID → 置く場所（0...3）
    @State private var slots: [String: Int] = [:]
    /// 消えた名前が置かれていた場所（つながった相手の名前を、同じ場所で光らせるため）
    @State private var lastSlots: [String: Int] = [:]
    /// 光って消えている名前と、その場所・始めた時刻
    @State private var leaving: (bubble: PairingBubble, slot: Int, start: Date)?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                ForEach(bubbles) { b in
                    let slot = slots[b.id] ?? 0
                    BubbleView(bubble: b, phase: Double(slot) * 0.9)
                        .onTapGesture { onTap(b.id) }
                        .position(Self.position(slot, in: size))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Self.label(b))
                        .accessibilityAddTraits(.isButton)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay {
                if let leaving {
                    FarewellBubbleView(bubble: leaving.bubble, start: leaving.start)
                        .position(Self.position(leaving.slot, in: size))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: bubbles)
        .onAppear { assignSlots() }
        .onChange(of: bubbles.map(\.id)) { _, _ in assignSlots() }
        .onChange(of: farewell?.seq) { _, seq in
            guard let f = farewell, seq != nil else { return }
            let slot = slots[f.bubble.id] ?? lastSlots[f.bubble.id] ?? 0
            leaving = (f.bubble, slot, Date())
        }
        .task(id: leaving?.start) {
            guard leaving != nil else { return }
            try? await Task.sleep(for: .seconds(FarewellBubbleView.seconds + 0.1))
            if !Task.isCancelled { leaving = nil }
        }
    }

    /// 今いる名前は同じ場所のまま、新しい名前を空いている場所に置く
    private func assignSlots() {
        let ids = bubbles.map(\.id)
        for (id, slot) in slots where !ids.contains(id) { lastSlots[id] = slot }
        var next = slots.filter { ids.contains($0.key) }
        for id in ids where next[id] == nil {
            let used = Set(next.values)
            next[id] = (0..<Flock.maxBubbles).first { !used.contains($0) } ?? 0
        }
        slots = next
    }

    /// 置く場所（顔の座標）。縦長なら顔の上と下に2つずつ、横長なら顔の左右の上下に
    private static func position(_ slot: Int, in size: CGSize) -> CGPoint {
        let tall = size.height >= size.width
        let dx = size.width * (tall ? 0.24 : 0.33)
        let dy = size.height * (tall ? 0.31 : 0.25)
        let sx: CGFloat = slot % 2 == 0 ? -1 : 1
        let sy: CGFloat = slot < 2 ? -1 : 1
        return CGPoint(x: size.width / 2 + sx * dx, y: size.height / 2 + sy * dy)
    }

    private static func label(_ b: PairingBubble) -> String {
        let who = "\(b.nickname)（\(b.name)）"
        if b.mine { return "\(who)。タップし返されるのを待っています。もう一度タップで取り消す" }
        if b.theirs { return "\(who)があなたを選んでいます。タップするとつながる" }
        return "\(who)。タップしてつながる"
    }
}

/// 浮かぶ名前1つ。ゆっくり上下に揺れる
private struct BubbleView: View {
    let bubble: PairingBubble
    let phase: Double

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let bob = sin(t * 2 * .pi / 3.2 + phase) * 4
            // 光っている名前は、ゆっくり明るくなったり暗くなったりする
            let pulse = (sin(t * 2 * .pi / 1.6) + 1) / 2
            // 枠は付けず、文字の後ろに緑の丸いにじみを置く（ユーザが5案から「B」を選んだ）。
            //   ふつう：うっすら / 待っている：濃く、明るくなったり暗くなったり / 選ばれている：喜びの緑で脈打つ
            let glowColor = bubble.mine ? Palette.linkSearching : (bubble.theirs ? Palette.joy : Palette.linkSearching)
            let glowAlpha = bubble.mine ? 0.75 * (0.55 + 0.45 * pulse)
                : bubble.theirs ? 0.55 * (0.6 + 0.4 * pulse)
                : 0.30
            let glowScale = bubble.theirs && !bubble.mine ? 0.92 + 0.16 * pulse : 1

            VStack(spacing: 2) {
                Text(bubble.nickname)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(bubble.mine ? Color.white : Palette.text)
                Text(bubble.name)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textDim)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Ellipse()
                    .fill(EllipticalGradient(colors: [glowColor.opacity(glowAlpha), glowColor.opacity(0)],
                                             center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                    .padding(.horizontal, -14)
                    .padding(.vertical, -10)
                    .blur(radius: 4)
                    .scaleEffect(glowScale)
            )
            .opacity(bubble.faint ? 0.6 : 1)
            .contentShape(Capsule())
            .offset(y: bob)
        }
    }
}

/// つながった相手の名前：喜びの緑で大きく光り、きらきらしながら、その場でふわっと消える
private struct FarewellBubbleView: View {
    let bubble: PairingBubble
    let start: Date

    static let seconds = 1.2

    var body: some View {
        TimelineView(.animation) { tl in
            let L = tl.date.timeIntervalSince(start)
            let k = min(1, max(0, L / Self.seconds))
            let grow = 1 - pow(1 - k, 3)
            let fadeK = min(1, max(0, (L - 0.4) / 0.8))
            let fade = 1 - (1 - pow(1 - fadeK, 3))

            ZStack {
                // きらきら（まわりに広がって消える）
                ForEach(0..<8, id: \.self) { i in
                    let a = Double(i) / 8 * 2 * .pi + 0.3
                    let r = 30 + 50 * grow
                    Circle()
                        .fill(Palette.joy.opacity(0.9 * (1 - k)))
                        .frame(width: 5 * (1 - k) + 1, height: 5 * (1 - k) + 1)
                        .offset(x: cos(a) * r * 1.4, y: sin(a) * r * 0.8)
                }
                VStack(spacing: 2) {
                    Text(bubble.nickname)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text(bubble.name)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.textDim)
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    Ellipse()
                        .fill(EllipticalGradient(colors: [Palette.joy.opacity(0.9), Palette.joy.opacity(0)],
                                                 center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                        .padding(.horizontal, -14)
                        .padding(.vertical, -10)
                        .blur(radius: 4)
                )
                .scaleEffect(1 + 0.35 * grow)
                .opacity(fade)
            }
        }
    }
}
