import SwiftUI

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Palette.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
            .padding(.bottom, 10)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusMd))
    }
}

struct Chip: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? Palette.bgAwake : Palette.text)
                .padding(.horizontal, 14)
                .frame(minHeight: Metrics.minTouch)
                .background(selected ? Palette.face : Palette.surface, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Palette.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PrimaryButton: View {
    enum Variant { case primary, ghost, danger }

    let label: String
    var variant: Variant = .primary
    var small = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: small ? 15 : 17, weight: .bold))
                .foregroundStyle(foreground)
                .padding(.horizontal, small ? 14 : 20)
                .frame(maxWidth: small ? nil : .infinity, minHeight: small ? Metrics.minTouch : 54)
                .background(background, in: RoundedRectangle(cornerRadius: Metrics.radiusMd))
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusMd).stroke(border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private var foreground: Color {
        switch variant {
        case .primary: return Palette.bgAwake
        case .ghost: return Palette.text
        case .danger: return Palette.danger
        }
    }

    private var background: Color {
        variant == .primary ? Palette.energy : Color.clear
    }

    private var border: Color {
        switch variant {
        case .primary: return Color.clear
        case .ghost: return Palette.border
        case .danger: return Palette.danger
        }
    }
}

struct EnergyBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("!")
                .font(.system(size: 22, weight: .black, design: .rounded))
                .foregroundStyle(Palette.energy)
            Text("× \(count)")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Palette.text)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: Metrics.minTouch)
        .background(Palette.surface, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("「!」\(count)個")
    }
}

/// チップを折り返して並べる
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
