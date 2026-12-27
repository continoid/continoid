import AppKit
import SwiftUI

extension View {
    /// Apply to the control, inside its .disabled modifier. Keep the view's identity
    /// stable when availability changes so focus and menu anchors survive updates.
    func macClickPointer(_ active: Bool = true) -> some View {
        modifier(ClickPointer(active: active))
    }

    /// List owns the full row, including its insets and badge. A label overlay
    /// would draw a second, smaller highlight inside the system selection.
    func macSelectableRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .macClickPointer()
    }
}

private struct ClickPointer: ViewModifier {
    let active: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.snapshotRendering) private var snapshot

    func body(content: Content) -> some View {
        let show = active && enabled && !snapshot
        if #available(macOS 15, *) {
            content.pointerStyle(show ? .link : nil)
        } else {
            content.background {
                if show { HandCursorArea().allowsHitTesting(false) }
            }
        }
    }
}

/// Use AppKit's cursor lifetime on Ventura and Sonoma. An onHover push/pop can
/// leave a hand behind when SwiftUI removes a hovered row or opens a menu.
private struct HandCursorArea: NSViewRepresentable {
    final class Area: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func resetCursorRects() { registerVisibleCursor(.pointingHand) }
    }

    func makeNSView(context: Context) -> Area {
        let area = Area()
        area.setAccessibilityElement(false)
        return area
    }

    func updateNSView(_ view: Area, context: Context) {}
}

extension NSView {
    /// SwiftUI hosts can report the entire scroll viewport as a cell's visibleRect.
    /// A disjoint intersection has an infinite origin that AppKit cannot register.
    func registerVisibleCursor(_ cursor: NSCursor, in region: NSRect? = nil) {
        let rect = bounds.intersection(visibleRect).intersection(region ?? bounds)
        guard !rect.isEmpty, rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite else { return }
        addCursorRect(rect, cursor: cursor)
    }
}

/// Borderless actions share immediate press feedback. Tint only the surface,
/// keeping the label and its hit target stationary.
struct MacActionStyle: ButtonStyle {
    var radius: CGFloat = 7
    var highlightsHover = true
    var showsPointer = true

    // Keep the highlight clear of the row dividers and give both ends breathing room.
    static let settingsRow = MacActionStyle(radius: 9, rowHighlight: true)
    var rowHighlight = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .modifier(ActionHighlight(pressed: configuration.isPressed, radius: radius, highlightsHover: highlightsHover, rowHighlight: rowHighlight))
            .macClickPointer(showsPointer)
    }
}

/// Overlays sit above text and icons. With Reduce Transparency use a contour
/// alone so an opaque fill can never obscure the control.
struct MacActionFeedback<Surface: InsettableShape>: View {
    let surface: Surface
    let active: Bool
    let pressed: Bool
    var subtle = false
    var onAccent = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    private var fill: Color {
        guard active, !opaque else { return .clear }
        if #available(macOS 14, *) {
            if pressed { return Color(nsColor: .systemFill) }
            return Color(nsColor: subtle ? .tertiarySystemFill : .secondarySystemFill)
        }
        return Color(nsColor: pressed ? .tertiaryLabelColor : .quaternaryLabelColor)
    }

    private var border: Color {
        guard active else { return .clear }
        if opaque || contrast == .increased { return onAccent ? .white : .primary }
        return subtle ? .clear : Color(nsColor: .separatorColor)
    }

    var body: some View {
        surface.fill(fill)
            .overlay(surface.strokeBorder(border, lineWidth: pressed ? 2 : 1))
            .allowsHitTesting(false)
    }
}

private struct ActionHighlight: ViewModifier {
    let pressed: Bool
    let radius: CGFloat
    let highlightsHover: Bool
    let rowHighlight: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let hot = enabled && hovered && highlightsHover
        let down = enabled && pressed
        let surface = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay {
                MacActionFeedback(surface: surface, active: hot || down, pressed: down, subtle: rowHighlight)
                    .padding(.horizontal, rowHighlight ? -9 : 0)
                    .padding(.vertical, rowHighlight ? 3 : 0)
                    .animation(reduce || reduceMotion || down ? nil : .easeOut(duration: 0.10), value: hot)
            }
            .onHover { hovered = $0 }
    }
}

extension View {
    /// The native switch remains the only keyboard and accessibility target.
    /// A background button lets its label and surrounding row toggle it too,
    /// while the switch and any foreground info button handle their own clicks.
    func macSwitchRow(isOn: Bool, enabled: Bool = true, set: @escaping (Bool) -> Void) -> some View {
        background {
            Button { set(!isOn) } label: { Color.clear }
                .buttonStyle(MacActionStyle.settingsRow)
                .disabled(!enabled)
                .focusable(false)
                .accessibilityHidden(true)
        }
    }
}

/// Only the header is actionable. Expanded content keeps its own cursor regions.
struct MacDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.brandReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduce ? nil : BrandMotion.effects) { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    configuration.label
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .buttonStyle(MacActionStyle.settingsRow)
            .accessibilityValue(configuration.isExpanded ? L10n.text("settings.more.open", fallback: "Expanded")
                                : L10n.text("settings.more.closed", fallback: "Collapsed"))
            if configuration.isExpanded { configuration.content }
        }
    }
}

/// Use the native link control in windows. ImageRenderer cannot draw its AppKit view.
struct MacLinkStyle: PrimitiveButtonStyle {
    @Environment(\.snapshotRendering) private var snapshot

    func makeBody(configuration: Configuration) -> some View {
        if snapshot {
            configuration.label.foregroundStyle(Color.accentColor)
        } else {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.link)
                .macClickPointer()
        }
    }
}
