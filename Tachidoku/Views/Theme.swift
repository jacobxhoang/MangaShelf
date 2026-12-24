//
//  Theme.swift
//  Tachidoku
//
//  The app's visual language: warm paper, deep ink and the saffron of the
//  app icon, with serif headings like a printed manga volume.
//

import SwiftUI
import UIKit

// MARK: - Palette

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    static func tachidokuSerif(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.serif) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}

extension Color {
    init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(uiColor: UIColor(hex: hex, alpha: alpha))
    }

    static func adaptive(light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light, alpha: alpha)
        })
    }
}

enum Palette {
    // Paper and ink
    static let paper = Color.adaptive(light: 0xF4EFE3, dark: 0x0D1D26)
    static let paperShade = Color.adaptive(light: 0xEAE2D1, dark: 0x09151C)
    static let surface = Color.adaptive(light: 0xFCF8EF, dark: 0x122731)
    static let surfaceRaised = Color.adaptive(light: 0xFFFFFF, dark: 0x19333F)
    static let ink = Color.adaptive(light: 0x102B39, dark: 0xF3EDDF)
    static let muted = Color.adaptive(light: 0x526670, dark: 0xA8BBC1)
    static let subtle = Color.adaptive(light: 0x7B898D, dark: 0x75909A)
    static let hairline = Color.adaptive(light: 0xDCD1BA, dark: 0x294652)

    // The icon's saffron and the deep ink it sits on
    static let accent = Color.adaptive(light: 0x9A6208, dark: 0xF5BE4A)
    static let amber = Color.adaptive(light: 0xF2B21C, dark: 0xF5C04D)
    static let onAmber = Color(hex: 0x0D2531)
    static let amberWash = Color.adaptive(light: 0xF2B21C, dark: 0xF5C04D).opacity(0.16)

    // Status
    static let positive = Color.adaptive(light: 0x1F7A55, dark: 0x6CD3A3)
    static let warning = Color.adaptive(light: 0xA65B16, dark: 0xF2AE68)
    static let danger = Color.adaptive(light: 0xAE3A33, dark: 0xF28C84)
}

enum TypeScale {
    static let display = Font.system(size: 30, weight: .bold, design: .serif)
    static let screen = Font.system(size: 26, weight: .bold, design: .serif)
    static let section = Font.system(size: 20, weight: .bold, design: .serif)
    static let cardTitle = Font.system(.headline, design: .serif, weight: .bold)
    static let rowTitle = Font.system(.body, design: .serif, weight: .semibold)
    static let eyebrow = Font.caption2.weight(.bold)
}

// MARK: - Surfaces

/// A warm paper background that fills the screen.
struct ScreenBackground: View {
    var body: some View {
        Palette.paper.ignoresSafeArea()
    }
}

extension View {
    func screenBackground() -> some View {
        background(ScreenBackground())
    }

    /// A raised paper card with a hairline edge and a low, soft shadow.
    func panelCard(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.8)
            }
            .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
    }

    /// A paper-backed list or form with clear rows; rows carry their own cards or insets.
    func paperListBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
    }

    /// A transparent row inset from the screen edges, for cards and custom rows in a List.
    func cardRowInsets(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: Space.edge, bottom: bottom, trailing: Space.edge))
    }

    /// A row on the warm paper card surface with a quiet separator.
    func paperRow() -> some View {
        self
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.hairline)
    }
}

/// A card container for related content.
struct Panel<Content: View>: View {
    var padding: CGFloat
    var radius: CGFloat
    private let content: Content

    init(padding: CGFloat = 16, radius: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.radius = radius
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.8)
            }
            .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
    }
}

// MARK: - Headings and marks

/// The 立 mark from the app icon, drawn as a small saffron seal.
struct SealMark: View {
    var size: CGFloat = 54

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Palette.amber)
            Text("立")
                .font(.system(size: size * 0.50, weight: .black, design: .serif))
                .foregroundStyle(Palette.onAmber)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Image(systemName: "sparkle")
                .font(.system(size: size * 0.16, weight: .bold))
                .foregroundStyle(Palette.onAmber)
                .offset(x: -size * 0.13, y: size * 0.12)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A small tracked label above a heading or a group.
struct Eyebrow: View {
    let text: String
    var tint: Color = Palette.accent

    init(_ text: String, tint: Color = Palette.accent) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text.uppercased())
            .font(TypeScale.eyebrow)
            .tracking(1.3)
            .foregroundStyle(tint)
    }
}

/// A screen heading in serif with an optional eyebrow and subtitle.
struct EditorialHeader: View {
    let title: String
    var eyebrow: String? = nil
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let eyebrow {
                Eyebrow(eyebrow)
            }
            Text(title)
                .font(TypeScale.screen)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The uppercase label that opens a section of content.
struct SectionTitle: View {
    let title: String
    var detail: String? = nil

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(TypeScale.eyebrow)
                .tracking(1.25)
                .foregroundStyle(Palette.muted)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(Palette.subtle)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Controls

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.onAmber)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(
                Palette.amber.opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.ink.opacity(isEnabled ? 1 : 0.4))
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(
                Palette.surfaceRaised.opacity(configuration.isPressed ? 0.75 : 1),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.8)
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct PillButtonStyle: ButtonStyle {
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .foregroundStyle(filled ? Palette.onAmber : Palette.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                Capsule().fill(filled ? Palette.amber.opacity(configuration.isPressed ? 0.82 : 1) : Palette.accent.opacity(0.13))
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A pill switch between two or three views: the chosen one sits on saffron.
struct EditorialSegment<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var icon: String? = nil

    var id: Value { value }
}

struct EditorialSegmentedControl<Value: Hashable>: View {
    let segments: [EditorialSegment<Value>]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(segments) { segment in
                let isSelected = selection == segment.value
                Button {
                    selection = segment.value
                } label: {
                    HStack(spacing: 6) {
                        if let icon = segment.icon {
                            Image(systemName: icon)
                                .font(.caption.weight(.semibold))
                        }
                        Text(segment.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Palette.onAmber : Palette.ink.opacity(0.72))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 8)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Palette.amber)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressedButtonStyle())
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 0.8)
        }
    }
}

/// An icon on a softly tinted tile, for rows and headers.
struct IconBadge: View {
    let systemName: String
    var tint: Color = Palette.accent
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The chevron a tappable row ends with.
struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Palette.subtle)
            .accessibilityHidden(true)
    }
}

/// A hairline sized for a list of rows inside one card.
struct RowDivider: View {
    var inset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(Palette.hairline.opacity(0.75))
            .frame(height: 0.7)
            .padding(.leading, inset)
    }
}

/// One row of a settings card: a badge, a title and subtitle, and whatever sits at the end.
struct SettingsRow<Trailing: View>: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var tint: Color = Palette.accent
    var titleColor: Color = Palette.ink
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: icon, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold, design: .serif))
                    .foregroundStyle(titleColor)
                    .multilineTextAlignment(.leading)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(icon: String, title: String, subtitle: String? = nil, tint: Color = Palette.accent, titleColor: Color = Palette.ink) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.titleColor = titleColor
        self.trailing = { EmptyView() }
    }
}

/// A number shown on a small raised paper tile.
struct StatTile: View {
    let value: String
    let label: String
    var symbol: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accent)
            }
            Text(value)
                .font(.system(.title2, design: .serif, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Palette.hairline.opacity(0.8), lineWidth: 0.7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }
}

/// A friendly empty state with a mark, a title, a line of guidance and optional actions.
struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Palette.amber.opacity(0.20))
                    .frame(width: 78, height: 78)
                Image(systemName: icon)
                    .font(.system(size: 29, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            .accessibilityHidden(true)

            Text(title)
                .font(TypeScale.section)
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if actionTitle != nil || secondaryTitle != nil {
                VStack(spacing: 10) {
                    if let actionTitle, let action {
                        Button(actionTitle, action: action)
                            .buttonStyle(PrimaryButtonStyle())
                    }
                    if let secondaryTitle, let secondaryAction {
                        Button(secondaryTitle, action: secondaryAction)
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 34)
        .frame(maxWidth: .infinity)
    }
}
