import SwiftUI

/*
 * Phone > Calls window: choose the SIM to call from, local contacts
 * and recent-call preferences. Phone-side grants control access.
 * Drawn from `SettingsModel`, so the screenshots render it from sample state.
 */

/// The Calls window's settings this pane reads (filled by LiveSettingsView).
struct CallsWindowSettings: Equatable {
    var defaultTab: CallsTab = .recent
    var sim: CallsSimPreference = .ask
    /// Search Contacts.app on this Mac as well as the phone's contacts.
    var includeMacContacts = true
    var recentCount = 20
}

struct CallsWindowCard: View {
    let model: SettingsModel
    let actions: SettingsActions

    var body: some View {
        FeatureCard(card: .callsWindow,
                    info: L10n.text("calls.window.footnote", fallback: "Your device places each call, so call audio stays on the device or its earbuds. Android doesn’t let apps send it to a Mac. Allow this Mac in Continoid on the device.")) {
            SettingsRow(title: L10n.text("calls.window.defaultTab", fallback: "Default tab")) {
                ChoiceButton(value: model.callsWindow.defaultTab.title) {
                    CallsTab.allCases.map { tab in
                        PopUpMenuItem(title: tab.title, checked: tab == model.callsWindow.defaultTab) { actions.setCallsDefaultTab(tab) }
                    }
                }
            }
            SettingsRow(title: L10n.text("calls.window.sim", fallback: "Call from")) {
                ChoiceButton(value: callsSimTitle(model.callsWindow.sim)) {
                    CallsSimPreference.allCases.map { choice in
                        PopUpMenuItem(title: callsSimTitle(choice), checked: choice == model.callsWindow.sim) { actions.setCallsSim(choice) }
                    }
                }
            }
            SettingsToggle(title: L10n.text("calls.window.macContacts", fallback: "Include contacts from this Mac"),
                           isOn: model.callsWindow.includeMacContacts, set: actions.setCallsMacContacts)
            SettingsRow(title: L10n.text("calls.window.recents", fallback: "Recent calls"), subtitle: nil) {
                ChoiceButton(value: String(format: L10n.text("calls.window.recents.count", fallback: "Last %d"), model.callsWindow.recentCount)) {
                    ContinoidSettings.callsRecentChoices.map { count in
                        PopUpMenuItem(title: String(format: L10n.text("calls.window.recents.count", fallback: "Last %d"), count),
                                      checked: count == model.callsWindow.recentCount) { actions.setCallsRecentCount(count) }
                    }
                }
            }
        }
    }
}

func callsSimTitle(_ preference: CallsSimPreference) -> String {
    switch preference {
    case .ask: L10n.text("calls.window.sim.ask", fallback: "Ask each time")
    case .sim1: String(format: L10n.text("calls.sim", fallback: "SIM %d"), 1)
    case .sim2: String(format: L10n.text("calls.sim", fallback: "SIM %d"), 2)
    }
}
