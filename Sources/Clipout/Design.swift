import SwiftUI

/// Shared look of every Clipout window: motion, shapes, surfaces and controls.
/// Views use these instead of ad-hoc paddings and springs, so the app moves
/// and looks the same everywhere.
enum Motion {
    /// Taps, toggles, hover: fast, barely any overshoot.
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.82)
    /// Content that appears, moves or changes size.
    static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.86)
    /// Large changes such as switching tabs.
    static let gentle = Animation.spring(response: 0.6, dampingFraction: 0.9)
}

enum Radius {
    static let control: CGFloat = 8
    static let field: CGFloat = 10
    static let card: CGFloat = 14
}

enum Palette {
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let field = Color(nsColor: .textBackgroundColor)
    static let hairline = Color.primary.opacity(0.08)
    static let hover = Color.primary.opacity(0.05)
}

// MARK: - Surfaces

extension View {
    /// A raised card: soft fill, hairline border, faint shadow.
    func surface(_ radius: CGFloat = Radius.card, padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
    }

    /// Background of a text editor or field that sits inside a card.
    func fieldSurface() -> some View {
        self.background(Palette.field, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(Palette.hairline))
    }

    /// Fades, lifts and sharpens the view in when it first appears.
    /// `delay` staggers lists: pass a small multiple of the index.
    func appearAnimation(delay: Double = 0) -> some View {
        modifier(AppearModifier(delay: delay))
    }

    /// A faint highlight under the pointer.
    func hoverHighlight(_ radius: CGFloat = Radius.field) -> some View {
        modifier(HoverHighlight(radius: radius))
    }
}

private struct AppearModifier: ViewModifier {
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .blur(radius: shown ? 0 : 4)
            .onAppear {
                withAnimation(Motion.smooth.delay(min(delay, 0.4))) { shown = true }
            }
    }
}

private struct HoverHighlight: ViewModifier {
    let radius: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(hovering ? Palette.hover : .clear))
            .onHover { on in withAnimation(Motion.snappy) { hovering = on } }
    }
}

/// Blur in and out, combined with opacity and a little scale: used when
/// whole panels are swapped.
struct BlurTransition: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 6 : 0)
            .opacity(active ? 0 : 1)
            .scaleEffect(active ? 0.985 : 1)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurTransition(active: true), identity: BlurTransition(active: false))
    }
}

// MARK: - Buttons

/// The main action of a window: filled with the accent colour.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: .primary(tint))
    }
}

/// Secondary actions: a soft tinted fill.
struct SoftButtonStyle: ButtonStyle {
    var tint: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: .soft(tint))
    }
}

/// Icon-only buttons: no fill until the pointer is over them.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 26

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: .icon(size))
    }
}

private struct StyledButton: View {
    enum Kind {
        case primary(Color), soft(Color), icon(CGFloat)
    }

    let configuration: ButtonStyleConfiguration
    let kind: Kind
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        label
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(Motion.snappy, value: configuration.isPressed)
            .animation(Motion.snappy, value: hovering)
            .onHover { hovering = $0 && enabled }
    }

    private var small: Bool { controlSize == .small || controlSize == .mini }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: small ? 7 : Radius.control, style: .continuous)
    }

    @ViewBuilder private var label: some View {
        switch kind {
        case .primary(let tint):
            configuration.label
                .font(.system(size: small ? 12 : 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, small ? 10 : 14)
                .padding(.vertical, small ? 4 : 7)
                .background(shape.fill(tint.gradient))
                .overlay(shape.fill(.white.opacity(hovering ? 0.12 : 0)))
                .overlay(shape.strokeBorder(.white.opacity(0.18)))
                .shadow(color: tint.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 8 : 4, y: 2)
        case .soft(let tint):
            configuration.label
                .font(.system(size: small ? 12 : 13, weight: .medium))
                .foregroundStyle(tint == .primary ? AnyShapeStyle(.primary) : AnyShapeStyle(tint))
                .padding(.horizontal, small ? 9 : 12)
                .padding(.vertical, small ? 4 : 6)
                .background(shape.fill((tint == .primary ? Color.primary : tint)
                    .opacity(hovering ? 0.14 : 0.08)))
        case .icon(let size):
            configuration.label
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: size, height: size)
                .background(Circle().fill(Palette.hover.opacity(hovering ? 2 : 0)))
        }
    }
}

// MARK: - Small pieces

/// Small, spaced caps above a group of controls.
struct SectionLabel: View {
    let text: String
    var icon: String?

    init(_ text: String, icon: String? = nil) {
        self.text = text
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
            Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
        }
        .foregroundStyle(.secondary)
    }
}

/// Coloured dot with a ring that keeps breathing out while `live` is on.
struct PulseDot: View {
    let color: Color
    var live = true

    var body: some View {
        TimelineView(.animation(paused: !live)) { context in
            let phase = live ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2 : 1
            ZStack {
                Circle().fill(color.opacity(0.35 * (1 - phase))).frame(width: 8 + 10 * phase, height: 8 + 10 * phase)
                Circle().fill(color.gradient).frame(width: 8, height: 8)
                    .shadow(color: color.opacity(0.6), radius: 3)
            }
            .frame(width: 18, height: 18)
        }
    }
}

/// Large symbol, title and a line of text for an empty list.
struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.breathe, options: .repeat(.continuous))
                .frame(width: 72, height: 72)
                .background(Circle().fill(Color.accentColor.opacity(0.1)))
            Text(title).font(.headline)
            Text(message)
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .padding(24)
        .appearAnimation()
    }
}

/// A hint bar with an action: missing permission, missing language pack.
struct Banner: View {
    let text: String
    let button: String
    var symbol = "exclamationmark.triangle.fill"
    var tint: Color = .orange
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(button, action: action).buttonStyle(SoftButtonStyle(tint: tint)).controlSize(.small)
        }
        .padding(10)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(tint.opacity(0.2)))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
