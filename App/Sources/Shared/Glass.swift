import SwiftUI

extension View {
    /// A Liquid Glass panel on iOS 26 and later; frosted material on earlier versions.
    @ViewBuilder
    func glassPanel(cornerRadius: CGFloat = 24, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(
                tint.map { Glass.regular.tint($0) } ?? .regular,
                in: .rect(cornerRadius: cornerRadius)
            )
        } else {
            materialPanel(cornerRadius: cornerRadius, tint: tint)
        }
        #else
        materialPanel(cornerRadius: cornerRadius, tint: tint)
        #endif
    }

    /// A glass capsule for floating buttons and chips.
    @ViewBuilder
    func glassCapsule(tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? .regular.interactive(), in: .capsule)
        } else {
            self.background(tint ?? Color.clear, in: Capsule())
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
        }
        #else
        self.background(tint ?? Color.clear, in: Capsule())
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
        #endif
    }

    private func materialPanel(cornerRadius: CGFloat, tint: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background((tint ?? .clear).opacity(0.85), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.10), radius: 16, y: 8)
    }
}

/// A soft, blurred colour field that gives glass panels something to refract.
struct GlassBackdrop: View {
    var colors: [Color] = [Color(hex: 0x9DC3EF), Color(hex: 0xCDE6BF), Color(hex: 0xF6C9A4), Color(hex: 0xD7CCF4)]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Color(.systemGroupedBackground)
                Circle().fill(colors[0]).frame(width: 260).position(x: size.width * 0.1, y: size.height * 0.15)
                Circle().fill(colors[1]).frame(width: 300).position(x: size.width * 0.95, y: size.height * 0.5)
                Circle().fill(colors[2]).frame(width: 240).position(x: size.width * 0.15, y: size.height * 0.9)
                Circle().fill(colors[3 % colors.count]).frame(width: 180).position(x: size.width * 0.85, y: size.height * 0.08)
            }
            .blur(radius: 50)
            .opacity(0.7)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
