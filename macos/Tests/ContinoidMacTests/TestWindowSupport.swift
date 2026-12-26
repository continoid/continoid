import AppKit

/// Off-screen virtual screen rect for borderless and non-activating panels under test so they
/// keep real frames, `isVisible == true`, and `alphaValue == 1` without flashing on display.
let testOffscreenVisibleFrame = NSRect(x: -10_000, y: -10_000, width: 1440, height: 900)

/// Keeps a titled or AppKit-clamped test window invisible, shadowless, and click-through while
/// preserving `isVisible == true`, subview `alphaValue`, `hitTest`, `sendEvent`, and `cacheDisplay`.
@MainActor
func prepareInvisibleTestWindow(_ window: NSWindow) {
    window.animationBehavior = .none
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.alphaValue = 0
}
