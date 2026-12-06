import AppKit
import SwiftUI

/// Hosting view that reacts to the first click even though its panel never
/// becomes key (the app the user is reading in keeps focus and selection).
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Small borderless panel that floats over every app and space without
/// taking focus: used for the "+ Anki" icon and short messages.
final class FloatingPanel: NSPanel {
    init<Content: View>(size: NSSize, content: Content) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = FirstClickHostingView(rootView: content)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows the panel next to a screen point, kept inside that screen,
    /// fading in so it doesn't pop up abruptly over the page.
    func show(near point: NSPoint, offset: NSPoint = NSPoint(x: 8, y: 10)) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        var origin = NSPoint(x: point.x + offset.x, y: point.y + offset.y)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - frame.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - frame.height)
        }
        let wasVisible = isVisible
        setFrameOrigin(NSPoint(x: origin.x, y: wasVisible ? origin.y : origin.y - 6))
        if !wasVisible { alphaValue = 0 }
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            animator().setFrameOrigin(origin)
        }
    }

    /// Fades out, then leaves the screen.
    func hide() {
        guard isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.alphaValue == 0 else { return }
                self.orderOut(nil)
            }
        })
    }
}

struct SelectionIcon: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .heavy))
                    .rotationEffect(.degrees(hovering ? 90 : 0))
                Text("Anki")
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(Capsule().fill(Color.accentColor.gradient))
            .overlay(Capsule().fill(.white.opacity(hovering ? 0.14 : 0)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
            .shadow(color: Color.accentColor.opacity(0.45), radius: hovering ? 8 : 4, y: 2)
            .scaleEffect(hovering ? 1.06 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .onHover { on in withAnimation(Motion.snappy) { hovering = on } }
        .help(L("Karte aus der Markierung erstellen (⌥⌘A)"))
        .padding(4)
    }
}

/// Shrinks a little while pressed.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

struct ToastView: View {
    let text: String

    /// Success messages start with "✓"; the mark becomes a green symbol.
    private var success: Bool { text.hasPrefix("✓") }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: success ? "checkmark.circle.fill" : "info.circle.fill")
                .foregroundStyle(success ? Color.green : Color.accentColor)
                .symbolEffect(.bounce, options: .nonRepeating)
            Text(success ? String(text.dropFirst()).trimmingCharacters(in: .whitespaces) : text)
                .font(.system(size: 13, weight: .medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline))
        .padding(6)
        .fixedSize()
    }
}

/// Ordinary window (with keyboard focus) for the card composer and settings.
@MainActor
func makeWindow<Content: View>(title: String, size: NSSize, content: Content) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = title
    window.isReleasedWhenClosed = false
    window.level = .floating
    // Opened on another desktop (Space), a window stayed there: clicking
    // Settings did nothing visible. It now comes to the desktop you are on.
    window.collectionBehavior.insert(.moveToActiveSpace)
    window.contentView = NSHostingView(rootView: content)
    window.center()
    return window
}

/// Panel that takes the keyboard without activating Clipout. Activating the
/// app made macOS jump to the Space of Clipout's main window (or bring that
/// window forward), so the new card opened there instead of over the page,
/// even over a full-screen app. Spotlight works the same way.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The card composer: floats over the page you are reading, on its Space.
@MainActor
func makeComposerPanel<Content: View>(title: String, size: NSSize, content: Content) -> NSPanel {
    let panel = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    panel.title = title
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = false
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.contentView = NSHostingView(rootView: content)
    panel.center()
    return panel
}
