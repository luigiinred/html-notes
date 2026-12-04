import SwiftUI

/// Shared sizes and parts for the app's own controls, so every bar and composer lines up.
enum HN {
    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 6
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 20
        static let panel: CGFloat = 26
        /// A panel's corner when a round control sits `inset` from its edge, so the gap stays even around the curve.
        static func concentric(inset: CGFloat) -> CGFloat { inset + HN.control / 2 }
    }

    /// Every round button and pill is this tall.
    static let control: CGFloat = 32
    static let glyph = Font.system(size: 14, weight: .semibold)
    static let fill = Color.primary.opacity(0.08)
    static let stroke = Color.primary.opacity(0.1)
}

/// The circle every icon button and icon menu draws.
struct HNIconLabel: View {
    enum Style { case plain, selected, prominent, disabled }

    let systemImage: String
    var style: Style = .plain

    var body: some View {
        Image(systemName: systemImage)
            .font(HN.glyph)
            .foregroundStyle(foreground)
            .frame(width: HN.control, height: HN.control)
            .background(background, in: .circle)
            .contentShape(.circle)
    }

    private var foreground: AnyShapeStyle {
        switch style {
        case .plain: AnyShapeStyle(.primary)
        case .selected: AnyShapeStyle(.tint)
        case .prominent: AnyShapeStyle(.white)
        case .disabled: AnyShapeStyle(.secondary)
        }
    }

    private var background: AnyShapeStyle {
        switch style {
        case .plain, .disabled: AnyShapeStyle(HN.fill)
        case .selected: AnyShapeStyle(.tint.opacity(0.18))
        case .prominent: AnyShapeStyle(.tint)
        }
    }
}

struct HNIconButton: View {
    let title: String
    let systemImage: String
    var isOn = false
    var prominent = false
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, systemImage: String, isOn: Bool = false, prominent: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isOn = isOn
        self.prominent = prominent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HNIconLabel(systemImage: systemImage, style: !isEnabled ? .disabled : prominent ? .prominent : isOn ? .selected : .plain)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

struct HNIconMenu<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: () -> Content

    init(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    var body: some View {
        Menu(content: content) { HNIconLabel(systemImage: systemImage) }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(title)
            .help(title)
    }
}

/// A capsule the same height as `HNIconLabel`, for a label like the model picker.
struct HNPill<Label: View>: View {
    @ViewBuilder var label: () -> Label

    var body: some View {
        label()
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, HN.Space.m)
            .frame(height: HN.control)
            .background(HN.fill, in: .capsule)
            .contentShape(.capsule)
    }
}

extension View {
    /// The rounded, outlined surface behind the chat composer and other bottom bars.
    func hnPanel<S: Shape>(in shape: S, padding inset: CGFloat = HN.Space.m) -> some View {
        padding(inset)
            .background(.primary.opacity(0.05), in: shape)
            .overlay(shape.stroke(HN.stroke))
    }
}
