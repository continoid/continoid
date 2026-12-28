import SwiftUI

// Files > More options. The menu bar drop action is stored on this Mac only.

struct MenuBarDropSettingsCard: View {
    @ObservedObject private var preferences = SendPreferences.shared

    var body: some View {
        SettingsCard {
            SettingsRow(title: L10n.text("settings.drop", fallback: "Menu bar drop action"), subtitle: nil,
                        info: L10n.text("settings.drop.note", fallback: "Hold files over the menu bar icon to choose a device or the Tray. A quick drop sends immediately. Choose Add to Tray to keep files for later, or Send immediately to skip the chooser.\n\nFor automatic sends, Continoid tries the last device you sent to, then the selected device, then the first connected device. If none are connected, files go to the Tray."),
                        divider: false) {
                ChoiceButton(value: menuBarDropModeTitle(preferences.menuBarDropMode)) {
                    MenuBarDropMode.allCases.map { mode in
                        PopUpMenuItem(title: menuBarDropModeTitle(mode), checked: mode == preferences.menuBarDropMode) {
                            preferences.setMenuBarDropMode(mode)
                        }
                    }
                }
            }
        }
    }
}

func menuBarDropModeTitle(_ mode: MenuBarDropMode) -> String {
    switch mode {
    case .springOpen: L10n.text("settings.drop.spring", fallback: "Show devices and Tray")
    case .tray: L10n.text("settings.drop.tray", fallback: "Add to Tray")
    case .instant: L10n.text("settings.drop.instant", fallback: "Send immediately")
    }
}
