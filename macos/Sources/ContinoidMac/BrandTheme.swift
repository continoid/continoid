import AppKit
import CoreText
import SwiftUI

/// Semantic colors resolve in the hosting window, including inactive and increased-contrast appearances.
struct BrandPalette: Equatable {
    let isDark: Bool
    var reduceTransparency = false
    var increasedContrast = false

    let bg = Color(nsColor: .windowBackgroundColor)
    let panel = Color(nsColor: .controlBackgroundColor)
    let panelBorder = Color(nsColor: .separatorColor)
    // Use the system's fill hierarchy for group boxes, rows and small controls.
    var s1: Color {
        if reduceTransparency { return panel }
        if #available(macOS 14, *) { return Color(nsColor: .secondarySystemFill) }
        return Color(nsColor: .quaternaryLabelColor)
    }
    var s2: Color {
        if reduceTransparency { return Color(nsColor: .unemphasizedSelectedContentBackgroundColor) }
        if #available(macOS 14, *) { return Color(nsColor: .tertiarySystemFill) }
        return Color(nsColor: .quaternaryLabelColor)
    }
    var s3: Color {
        if reduceTransparency { return Color(nsColor: .unemphasizedSelectedContentBackgroundColor) }
        if #available(macOS 14, *) { return Color(nsColor: .systemFill) }
        return Color(nsColor: .quaternaryLabelColor)
    }
    let s4 = Color(nsColor: .tertiaryLabelColor)
    let on = Color(nsColor: .labelColor)
    let on2 = Color(nsColor: .secondaryLabelColor)
    let ol = Color(nsColor: .separatorColor)
    var olv: Color { increasedContrast ? on2 : ol }
    let pri = Color.accentColor
    let onpri = Color(nsColor: .alternateSelectedControlTextColor)
    let good = Color(nsColor: .systemGreen)
    let warn = Color(nsColor: .systemRed)
    var tpi: Color { ink(.purple) }
    var tbi: Color { ink(.blue) }
    var tgi: Color { ink(good) }
    var tp: Color { tint(.purple) }
    var tb: Color { tint(.blue) }
    var tg: Color { tint(good) }
    var warningBackground: Color { tint(warn) }
    var selection: Color { tint(pri) }

    // Photos may be light or dark regardless of the window's appearance.
    var mediaOverlay: Color {
        // Keep white glyphs legible even over a pure white photo.
        reduceTransparency || increasedContrast ? .black : .black.opacity(0.65)
    }

    // Retain the system hue while giving small badge text more contrast against its tint.
    private func ink(_ color: Color) -> Color {
        if increasedContrast { return on }
        if #available(macOS 15, *) { return color.mix(with: .primary, by: isDark ? 0.35 : 0.5) }
        return isDark ? color : on
    }

    private func tint(_ color: Color) -> Color {
        let amount = isDark ? 0.18 : 0.12
        if reduceTransparency {
            if #available(macOS 15, *) { return panel.mix(with: color, by: amount) }
            return s3
        }
        return color.opacity(amount)
    }

    var switchOn: Color { pri }
    var switchThumb: Color { .white }
    var switchOff: Color { s4 }

    static let light = BrandPalette(isDark: false)
    static let dark = BrandPalette(isDark: true)
    static func forScheme(_ scheme: ColorScheme) -> BrandPalette { scheme == .dark ? .dark : .light }

    static let auroraBlue = Color(hex: 0x54C7F5)
    static let auroraPurple = Color(hex: 0x9B7CFF)
    static let auroraGreen = Color(hex: 0x5EF2B2)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

private struct BrandPaletteKey: EnvironmentKey {
    static let defaultValue = BrandPalette.dark
}

private struct BrandReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

private struct SnapshotRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var brand: BrandPalette {
        get { self[BrandPaletteKey.self] }
        set { self[BrandPaletteKey.self] = newValue }
    }

    /// The system's Reduce motion or Continoid's own Settings > General > Reduce motion.
    var brandReduceMotion: Bool {
        get { self[BrandReduceMotionKey.self] }
        set { self[BrandReduceMotionKey.self] = newValue }
    }

    /// True while ImageRenderer draws a screenshot: scroll views become plain clipped stacks.
    var snapshotRendering: Bool {
        get { self[SnapshotRenderingKey.self] }
        set { self[SnapshotRenderingKey.self] = newValue }
    }
}

/// Sets the palette for the current appearance and combines the two reduce-motion sources.
struct BrandRoot<Content: View>: View {
    let reduceMotion: Bool
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        content
            .environment(\.brand, BrandPalette(isDark: scheme == .dark, reduceTransparency: reduceTransparency,
                                              increasedContrast: contrast == .increased))
            .environment(\.brandReduceMotion, reduceMotion || systemReduceMotion)
            .font(.body)
    }
}

// MARK: - Fonts

/// Native macOS SF Pro system typography across all windows and panels. Bundled font files
/// are still probed for `isAvailable` so existing design checks continue to pass.
enum BrandFont {
    enum Weight: String {
        case regular = "inter_regular"
        case medium = "inter_medium"
        case semibold = "inter_semibold"
    }

    static func heading(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .default) }

    static func body(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        .system(size: size, weight: weight.systemWeight)
    }

    static func font(_ name: String, size: CGFloat) -> Font? {
        let weight: Font.Weight = name.contains("semibold") ? .semibold : name.contains("medium") ? .medium : .regular
        return .system(size: size, weight: weight)
    }

    static var isAvailable: Bool { !graphicsFonts.isEmpty }

    /// Native AppKit system font for NSView-backed lists and grids.
    static func nsBody(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont {
        let system: NSFont.Weight = weight == .semibold ? .semibold : weight == .medium ? .medium : .regular
        return NSFont.systemFont(ofSize: size, weight: system)
    }

    private static let graphicsFonts: [String: CGFont] = {
        var fonts: [String: CGFont] = [:]
        for directory in candidateDirectories {
            for name in ["inter_regular", "inter_medium", "inter_semibold", "space_grotesk_semibold"] where fonts[name] == nil {
                let url = directory.appendingPathComponent("\(name).ttf")
                guard let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) else { continue }
                fonts[name] = font
            }
        }
        return fonts
    }()

    private static var candidateDirectories: [URL] {
        var directories: [URL] = []
        if let resources = Bundle.main.resourceURL {
            directories.append(resources.appendingPathComponent("Fonts", isDirectory: true))
        }
        // Tests and `swift run`: the package's own Resources folder.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Fonts", isDirectory: true)
        directories.append(source)
        return directories
    }
}

private extension BrandFont.Weight {
    var systemWeight: Font.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }
    }
}

// MARK: - Motion

enum BrandMotion {
    static let pop = Animation.spring(response: 0.28, dampingFraction: 0.78)
    static let small = Animation.spring(response: 0.24, dampingFraction: 0.86)
    static let effects = Animation.easeOut(duration: 0.12)
    static let page = Animation.easeInOut(duration: 0.2)
    static let fade = Animation.linear(duration: 0.12)

    static func animation(_ animation: Animation, reduce: Bool) -> Animation { reduce ? fade : animation }
    static func arrival(reduce: Bool) -> AnyTransition { .opacity }
}

// MARK: - App mark

/// Continoid app mark loaded from ContinoidMark.png (matching Logo.png).
struct AuroraMark: View {
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let image = Self.markImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Canvas { context, canvas in
                    let scale = canvas.width / 108
                    let tileRect = CGRect(origin: .zero, size: canvas)
                    let tile = Path(roundedRect: tileRect, cornerRadius: 24 * scale, style: .continuous)
                    context.fill(
                        tile,
                        with: .linearGradient(
                            Gradient(colors: [Color(hex: 0x4E82B8), Color(hex: 0x155E9C), Color(hex: 0x061858)]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: 0, y: canvas.height)
                        )
                    )
                    let laptop = Path(roundedRect: CGRect(x: 24 * scale, y: 31 * scale, width: 60 * scale, height: 37 * scale),
                                      cornerRadius: 3 * scale, style: .continuous)
                    context.stroke(laptop, with: .color(.white), lineWidth: max(1, 2.2 * scale))
                    let phone = Path(roundedRect: CGRect(x: 45 * scale, y: 42 * scale, width: 18 * scale, height: 36 * scale),
                                     cornerRadius: 3 * scale, style: .continuous)
                    context.fill(phone, with: .color(Color(hex: 0x104E8B)))
                    context.stroke(phone, with: .color(.white), lineWidth: max(1, 2 * scale))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let markImage: NSImage? = {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("ContinoidMark.png"))
        }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/ContinoidMark.png")
        candidates.append(source)
        for url in candidates {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }()
}

/// A plain system symbol. The adjacent status text describes the connection.
struct MacDeviceIcon: View {
    var platform: String? = nil
    let size: CGFloat

    var body: some View {
        Image(systemName: platform == "macos" ? "laptopcomputer" : "iphone")
            .font(.system(size: size * 0.78, weight: .regular))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Controls

/// The toggle switch: native macOS NSSwitch in the live app, pure SwiftUI track for ImageRenderer snapshots.
struct BrandSwitchStyle: ToggleStyle {
    var compact = false
    @Environment(\.brand) private var c
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.brandReduceMotion) private var reduce
    @Environment(\.snapshotRendering) private var snapshot

    func makeBody(configuration: Configuration) -> some View {
        if !snapshot {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch).macClickPointer()
                .controlSize(compact ? .mini : .small)
        } else {
            let toggle = {
                guard isEnabled else { return }
                withAnimation(BrandMotion.animation(BrandMotion.small, reduce: reduce)) { configuration.isOn.toggle() }
            }
            // A button, not a tap gesture: Tab reaches it with Keyboard navigation on and Space turns it on or off.
            Button(action: toggle) {
                HStack(spacing: 12) {
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                    track(isOn: configuration.isOn)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.45)
            .accessibilityElement(children: .combine)
            .switchAccessibility(isOn: configuration.isOn)
        }
    }

    private func track(isOn: Bool) -> some View {
        // The system switch uses a wide sliding thumb. Match its proportions in ImageRenderer.
        let height: CGFloat = compact ? 16 : 20
        let width = height * 2.15
        return Capsule()
            .fill(isOn ? c.switchOn : c.switchOff)
            .frame(width: width, height: height)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(c.switchThumb)
                    .frame(width: height * 1.32, height: height - 4)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                    .padding(.horizontal, 2)
            }
    }
}

extension View {
    /// What VoiceOver says for the app's drawn switches and chips: a toggle (a button before macOS 14) and its state
    /// in the app's language.
    func switchAccessibility(isOn: Bool) -> some View {
        modifier(SwitchAccessibility(isOn: isOn))
    }
}

private struct SwitchAccessibility: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        let value = content.accessibilityValue(isOn ? L10n.text("action.on", fallback: "On") : L10n.text("action.off", fallback: "Off"))
        if #available(macOS 14, *) {
            value.accessibilityAddTraits(.isToggle)
        } else {
            value.accessibilityAddTraits(.isButton)
        }
    }
}

enum PillKind {
    case gradient, tonal, accent, outline, neutral, danger, good
}

/// Use native push buttons. ImageRenderer needs a drawn stand-in for AppKit controls.
struct PillButtonStyle: PrimitiveButtonStyle {
    var kind: PillKind = .tonal
    var height: CGFloat = 32
    var horizontalPadding: CGFloat = 14
    @Environment(\.brand) private var c
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.snapshotRendering) private var snapshot

    func makeBody(configuration: Configuration) -> some View {
        if snapshot {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .font(BrandFont.body(13, .semibold))
                    .lineLimit(1)
                    .foregroundStyle(foreground)
                    .padding(.horizontal, horizontalPadding)
                    .frame(height: height)
                    .background(background)
                    .overlay(Capsule().strokeBorder(kind == .outline ? c.ol : Color.clear, lineWidth: 1))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.45)
        } else {
            nativeButton(configuration)
        }
    }

    @ViewBuilder
    private func nativeButton(_ configuration: Configuration) -> some View {
        let size: ControlSize = height <= 25 ? .small : (height >= 34 ? .large : .regular)
        let button = Button(role: kind == .danger ? .destructive : configuration.role, action: configuration.trigger) {
            configuration.label.lineLimit(1)
        }
        .controlSize(size)
        .macClickPointer()
        if #available(macOS 26, *), height >= 32 {
            switch kind {
            case .gradient, .accent: button.buttonStyle(.glassProminent)
            case .good: button.buttonStyle(.glassProminent).tint(.green)
            case .danger: button.buttonStyle(.glass).tint(.red)
            case .tonal, .neutral, .outline: button.buttonStyle(.glass)
            }
        } else {
            switch kind {
            case .gradient, .accent: button.buttonStyle(.borderedProminent)
            case .good: button.buttonStyle(.borderedProminent).tint(.green)
            case .danger: button.buttonStyle(.bordered).tint(.red)
            case .tonal, .neutral, .outline: button.buttonStyle(.bordered)
            }
        }
    }

    private var foreground: Color {
        switch kind {
        case .gradient: c.onpri
        case .tonal: c.tbi
        case .accent: Color.white
        case .outline: c.on
        case .neutral: c.on
        case .danger: c.warn
        case .good: c.tgi
        }
    }

    @ViewBuilder private var background: some View {
        switch kind {
        case .gradient: c.pri
        case .tonal: c.tb
        case .accent: Color.accentColor
        case .outline: Color.clear
        case .neutral: c.s3
        case .danger: c.warningBackground
        case .good: c.tg
        }
    }
}

// MARK: - Native macOS Vibrancy & Liquid Glass

/// Behind-window NSVisualEffectView wrapper; falls back cleanly during ImageRenderer snapshots.
struct MacVibrancyView: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var isWindowBackdrop = false
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brand) private var c

    var body: some View {
        if snapshot || opaque {
            c.bg
        } else {
            Representable(material: material, blendingMode: blendingMode, isWindowBackdrop: isWindowBackdrop)
        }
    }

    private struct Representable: NSViewRepresentable {
        let material: NSVisualEffectView.Material
        let blendingMode: NSVisualEffectView.BlendingMode
        let isWindowBackdrop: Bool

        // Only a full-window material owns its window's backing. A sidebar
        // or a clipped popover should never clear the rest of its host.
        private final class WindowMaterial: NSVisualEffectView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard let window else { return }
                // A standard title bar sits outside the material's bounds. Clearing the
                // whole window would expose the desktop behind its title and buttons.
                if window.styleMask.contains(.titled), !window.styleMask.contains(.fullSizeContentView) { return }
                if !window.isOpaque, window.backgroundColor.alphaComponent == 0 { return }
                window.isOpaque = false
                window.backgroundColor = .clear
            }
        }

        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = isWindowBackdrop ? WindowMaterial() : NSVisualEffectView()
            view.material = material
            view.blendingMode = blendingMode
            view.state = isWindowBackdrop ? .active : .followsWindowActiveState
            view.isEmphasized = false
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {
            if view.material != material { view.material = material }
            if view.blendingMode != blendingMode { view.blendingMode = blendingMode }
        }
    }
}

/// AppKit supplies the highlights and borders for glass surfaces.
private struct MacGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let material: Material
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brand) private var c

    func body(content: Content) -> some View {
        if snapshot || reduceTransparency {
            content.background(c.bg, in: shape)
                .overlay(shape.strokeBorder(c.ol).allowsHitTesting(false))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(material, in: shape)
        }
    }
}

/// Behind-window Liquid Glass (NSGlassEffectView on macOS 26+, NSVisualEffectView fallback)
/// for floating panels and popovers so the desktop blurs right behind the surface.
struct MacFloatingGlassBackdrop: View {
    var cornerRadius: CGFloat = 20
    var tint: NSColor? = nil
    var material: NSVisualEffectView.Material = .popover
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.brand) private var c

    var body: some View {
        if snapshot || reduceTransparency {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(c.panel)
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(c.panelBorder, lineWidth: 1))
        } else if #available(macOS 26.0, *) {
            GlassRepresentable(cornerRadius: cornerRadius, tint: tint)
        } else {
            MacVibrancyView(material: material)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    @available(macOS 26.0, *)
    private struct GlassRepresentable: NSViewRepresentable {
        let cornerRadius: CGFloat
        let tint: NSColor?

        func makeNSView(context: Context) -> NSGlassEffectView {
            let view = NSGlassEffectView()
            view.style = .regular
            view.cornerRadius = cornerRadius
            view.tintColor = tint
            return view
        }

        func updateNSView(_ view: NSGlassEffectView, context: Context) {
            if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
            if view.tintColor != tint { view.tintColor = tint }
        }
    }
}

/// File windows share one material across the content and title bar. AppKit
/// clips the outer edge to the current window shape, including in full screen.
private struct FileWindowAppearance: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotRendering) private var snapshot

    func body(content: Content) -> some View {
        if #available(macOS 26, *), !snapshot {
            content
                .buttonBorderShape(.capsule)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .background {
                    if reduceTransparency {
                        Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
                    } else {
                        MacFloatingGlassBackdrop(cornerRadius: 0)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content.macWindowBackdrop()
        }
    }
}

private struct MacWindowBackdrop: View {
    let material: NSVisualEffectView.Material
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        if opaque {
            Color(nsColor: .windowBackgroundColor)
        } else {
            MacVibrancyView(material: material, isWindowBackdrop: true)
        }
    }
}

extension View {
    func fileWindowAppearance() -> some View {
        modifier(FileWindowAppearance())
    }

    func macWindowBackdrop(_ material: NSVisualEffectView.Material = .underWindowBackground) -> some View {
        background { MacWindowBackdrop(material: material).ignoresSafeArea() }
    }

    func macGlassSurface(cornerRadius: CGFloat, material: Material) -> some View {
        modifier(MacGlassSurfaceModifier(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                                         material: material))
    }

    func macGlassCapsule(material: Material) -> some View {
        modifier(MacGlassSurfaceModifier(shape: Capsule(), material: material))
    }
}

/// An icon tile: 28 pt rounded square in a tint.
enum TileTint { case blue, green, purple, neutral }

struct IconTile: View {
    let symbol: String
    let tint: TileTint
    var size: CGFloat = 28
    var corner: CGFloat = 8
    @Environment(\.brand) private var c

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(background)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(foreground)
            )
            .accessibilityHidden(true)
    }

    private var background: Color {
        switch tint {
        case .blue: c.tb
        case .green: c.tg
        case .purple: c.tp
        case .neutral: c.s3
        }
    }

    private var foreground: Color {
        switch tint {
        case .blue: c.tbi
        case .green: c.tgi
        case .purple: c.tpi
        case .neutral: c.on2
        }
    }
}

/// Anchor pull-down menus to the control even when opened with the keyboard.
/// Context menus use the same renderer at the pointer.
@MainActor
final class MenuAnchor {
    weak var view: NSView?
}

struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    private final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView {
        let view = AnchorView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) { anchor.view = nsView }
}

struct PopUpMenuButton<Label: View>: View {
    let items: () -> [PopUpMenuItem]
    var bordered: Bool = false
    @ViewBuilder let label: Label
    @State private var anchor = MenuAnchor()
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        let button = Button {
            PopUpMenuPresenter.show(items(), from: anchor.view)
        } label: {
            label
        }
        Group {
            if bordered && !snapshot {
                button.buttonStyle(.bordered).macClickPointer()
            } else {
                button.buttonStyle(MacActionStyle())
            }
        }
        .background { if !snapshot { MenuAnchorView(anchor: anchor) } }
    }
}

struct PopUpMenuItem {
    let title: String
    var checked = false
    var enabled = true
    var isSeparator = false
    var isHeader = false
    var symbol: String? = nil
    var help: String? = nil
    var key = ""
    var modifiers: NSEvent.ModifierFlags = []
    var alternate = false
    var destructive = false
    /// A submenu ("Send to" and its devices); the item's own action is not used.
    var submenu: [PopUpMenuItem]? = nil
    let action: () -> Void

    static var separator: PopUpMenuItem { PopUpMenuItem(title: "", isSeparator: true, action: {}) }
}

@MainActor
enum PopUpMenuPresenter {
    private final class Target: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func run() { action() }
    }

    static func show(_ items: [PopUpMenuItem], from anchor: NSView? = nil) {
        guard !items.isEmpty else { return }
        let menu = menu(items)
        if let anchor, anchor.window != nil, !anchor.bounds.isEmpty {
            let bottom = anchor.isFlipped ? anchor.bounds.maxY + 4 : anchor.bounds.minY - 4
            menu.popUp(positioning: nil, at: NSPoint(x: anchor.bounds.minX, y: bottom), in: anchor)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    static func image(_ symbol: String) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
    }

    static func menu(_ items: [PopUpMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.showsStateColumn = items.contains(where: \.checked)
        menu.minimumWidth = 164
        for item in items {
            if item.isHeader {
                if #available(macOS 14, *) {
                    menu.addItem(.sectionHeader(title: item.title))
                } else if menu.numberOfItems > 0 {
                    menu.addItem(.separator())
                }
                continue
            }
            if item.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: item.key)
            menuItem.keyEquivalentModifierMask = item.modifiers
            menuItem.isAlternate = item.alternate
            if let symbol = item.symbol {
                menuItem.image = image(symbol)
            }
            menuItem.toolTip = item.help
            menuItem.state = item.checked ? .on : .off
            if let children = item.submenu {
                menuItem.submenu = self.menu(children)
                menuItem.isEnabled = item.enabled && !children.isEmpty
                menu.addItem(menuItem)
                continue
            }
            let target = Target(item.action)
            menuItem.action = #selector(Target.run)
            menuItem.target = target
            menuItem.isEnabled = item.enabled
            menuItem.representedObject = target
            menu.addItem(menuItem)
        }
        return menu
    }
}

/// Share command titles, symbols and shortcuts between a toolbar menu and its context menu.
struct ContextMenuCommands: View {
    let items: [PopUpMenuItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            if item.isSeparator {
                Divider()
            } else if let children = item.submenu {
                Menu { ContextMenuCommands(items: children) } label: { label(item) }
                    .disabled(!item.enabled || children.isEmpty)
            } else {
                Button(role: item.destructive ? .destructive : nil, action: item.action) { label(item) }
                    .disabled(!item.enabled)
                    .keyboardShortcut(shortcut(item))
            }
        }
    }

    @ViewBuilder private func label(_ item: PopUpMenuItem) -> some View {
        if let symbol = item.symbol { Label(item.title, systemImage: symbol) }
        else { Text(item.title) }
    }

    private func shortcut(_ item: PopUpMenuItem) -> KeyboardShortcut? {
        guard let character = item.key.first else { return nil }
        var modifiers: EventModifiers = []
        if item.modifiers.contains(.command) { modifiers.insert(.command) }
        if item.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if item.modifiers.contains(.option) { modifiers.insert(.option) }
        if item.modifiers.contains(.control) { modifiers.insert(.control) }
        return KeyboardShortcut(character == "\u{8}" ? .delete : KeyEquivalent(character), modifiers: modifiers)
    }
}

/// A scroll view that becomes a clipped stack while ImageRenderer draws a screenshot
/// (ImageRenderer cannot draw AppKit-backed scroll views).
struct BoundedScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if snapshot {
            VStack(spacing: 0) { content }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
        } else {
            ScrollView(.vertical) {
                VStack(spacing: 0) { content }
            }
            .scrollIndicators(.automatic)
        }
    }
}

/// Give the sidebar a resizable divider and preserve the detail pane's minimum width.
/// ImageRenderer cannot draw AppKit split views.
struct MacSplitView<Sidebar: View, Detail: View>: View {
    var width: CGFloat
    var minimum: CGFloat
    var maximum: CGFloat
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let detail: Detail
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if snapshot {
            HStack(spacing: 0) {
                sidebar.frame(width: width)
                Divider()
                detail
            }
        } else if #available(macOS 26, *) {
            NavigationSplitView {
                sidebar.navigationSplitViewColumnWidth(min: minimum, ideal: width, max: maximum)
            } detail: {
                detail
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            HSplitView {
                sidebar
                    .frame(minWidth: minimum, idealWidth: width, maxWidth: maximum, maxHeight: .infinity)
                    .background { MacVibrancyView(material: .sidebar) }
                detail
            }
        }
    }
}
