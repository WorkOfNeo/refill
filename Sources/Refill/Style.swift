import SwiftUI

extension Color {
    /// The level that rises in a filled slot.
    static let refill = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.35, green: 0.80, blue: 0.66, alpha: 1)
            : NSColor(srgbRed: 0.07, green: 0.45, blue: 0.36, alpha: 1)
    })
    /// Text on top of `refill`.
    static let onRefill = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.02, green: 0.17, blue: 0.13, alpha: 1) : .white
    })
}

struct Surface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Glass can't be drawn offscreen, so test pictures turn it off.
    @MainActor static var isFlat = false
    private var solid: Bool { reduceTransparency || Self.isFlat }
    let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    func body(content: Content) -> some View {
        if solid {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape).overlay(shape.strokeBorder(.separator))
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.55)), in: shape)
        } else {
            content.background(.regularMaterial, in: shape).overlay(shape.strokeBorder(.white.opacity(0.15)))
        }
    }
}

struct FilledButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var isMain = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .foregroundStyle(isMain ? Color.onRefill : .primary)
            .background(isMain ? AnyShapeStyle(Color.refill) : AnyShapeStyle(.primary.opacity(0.08)), in: Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct KeyCaps: View {
    var caps: [String]
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: size * 0.3) {
            ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                Text(cap)
                    .font(.system(size: size, weight: .medium, design: .rounded))
                    .frame(minWidth: size * 1.9, minHeight: size * 1.9)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: size * 0.45, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.45, style: .continuous).strokeBorder(.primary.opacity(0.12)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caps.joined(separator: " "))
    }
}
