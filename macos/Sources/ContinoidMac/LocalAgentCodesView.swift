import SwiftUI

enum LocalAgentCodesText {
    static var toggle: String { L10n.text("localCodes.toggle", fallback: "Let other apps read verification codes") }
    static var detail: String {
        L10n.text("localCodes.detail", fallback: "An AI assistant can fill in a sign-in code for you. Any app running under your Mac account can read each new code, including bank codes, for up to 10 minutes.")
    }
    static var unavailable: String { L10n.text("localCodes.unavailable", fallback: "Local access couldn't start. Switch off, then on to retry.") }
}

struct LocalAgentCodesCard: View {
    let options: LocalAgentCodeOptions
    var unavailable = false
    let set: (LocalAgentCodeOptions) -> Void

    var body: some View {
        SettingsToggle(title: LocalAgentCodesText.toggle,
                       subtitle: unavailable ? LocalAgentCodesText.unavailable : LocalAgentCodesText.detail,
                       subtitleIsWarning: unavailable, divider: false, isOn: options.enabled) { on in
            var next = options
            next.enabled = on
            set(next)
        }
    }
}
