import AppKit
import SwiftUI

enum PhoneGlanceTab: String {
    case photos, notifications

    var title: String {
        switch self {
        case .photos: L10n.text("phonefiles.recentPhotos", fallback: "Recent photos")
        case .notifications: L10n.text("glance.notifications", fallback: "Active notifications")
        }
    }
}

/// The preview can be opened from a pinned button or a menu. Only fetch while it is open.
struct PhoneGlancePanel<Controls: View>: View {
    @ObservedObject var pairing: PairingCoordinator
    let deviceID: String?
    let photosAvailable: Bool
    let notificationsAvailable: Bool
    @ViewBuilder let controls: (PhoneGlanceTab?, @escaping (PhoneGlanceTab) -> Void) -> Controls
    @AppStorage("settings.phoneGlance.tab") private var rememberedTab = ""
    @State private var tab: PhoneGlanceTab?
    @State private var activeDeviceID: String?
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            controls(activeDeviceID == deviceID ? tab : nil, toggle)
            if let deviceID, activeDeviceID == deviceID, let tab {
                HStack {
                    Text(tab.title).font(BrandFont.body(12, .semibold)).foregroundStyle(c.on2)
                    Spacer()
                    if tab == .notifications {
                        Button(L10n.text("glance.notifications.all", fallback: "See All")) {
                            MenuBarHost.closePanel()
                            PhoneNotificationsWindowController.show(pairing: pairing, deviceID: deviceID,
                                name: pairing.connectedPhones.first { $0.id == deviceID }?.name)
                        }
                        .buttonStyle(PillButtonStyle(kind: .outline, height: 24))
                    }
                    Button { toggle(tab) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(c.on2).frame(width: 24, height: 24)
                    }
                    .buttonStyle(MacActionStyle(radius: 100))
                    .accessibilityLabel(L10n.text("action.close", fallback: "Close"))
                }
                PhoneGlanceContent(pairing: pairing, deviceID: deviceID, tab: tab)
                    .id(GlanceContentID(deviceID: deviceID, tab: tab))
            }
        }
        .onAppear { selectDevice(deviceID) }
        .onChange(of: deviceID) { selectDevice($0) }
        .onDisappear { selectDevice(nil) }
        .onChange(of: photosAvailable) { _ in refreshTab() }
        .onChange(of: notificationsAvailable) { _ in refreshTab() }
    }

    private func selectDevice(_ id: String?) {
        activeDeviceID = id
        tab = nil
        refreshTab()
    }

    private func toggle(_ value: PhoneGlanceTab) {
        guard let deviceID else { return }
        if tab == value { rememberedTab = ""; tab = nil; return }
        RevealAuth.shared.require(value.title) {
            guard activeDeviceID == deviceID else { return }
            rememberedTab = value.rawValue
            tab = value
        }
    }

    private func refreshTab() {
        if tab == .photos && !photosAvailable || tab == .notifications && !notificationsAvailable { tab = nil }
        guard activeDeviceID != nil, tab == nil, RevealAuth.shared.policy == .never,
              let value = PhoneGlanceTab(rawValue: rememberedTab) else { return }
        if value == .photos && photosAvailable || value == .notifications && notificationsAvailable {
            tab = value
        }
    }
}

private struct GlanceContentID: Hashable {
    let deviceID: String
    let tab: PhoneGlanceTab
}

private struct PhoneGlanceContent: View {
    @ObservedObject var pairing: PairingCoordinator
    @ObservedObject private var quiet = NotificationQuiet.shared
    let deviceID: String
    let tab: PhoneGlanceTab
    @State private var photos: [PhoneFileEntry] = []
    @State private var thumbnails: [String: Data] = [:]
    @State private var request: PhoneFilesCancellable?
    @State private var promises: PhoneFilePromises?
    @State private var loaded = false
    @State private var visible = false
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tab == .photos { photoStrip } else { notificationList }
        }
        .onAppear {
            visible = true
            if tab == .photos {
                let service = pairing.phoneFiles
                promises = PhoneFilePromises { entry, directory, completion in
                    service.download(phoneID: deviceID, refs: [entry.ref], into: directory,
                                     purpose: .dragOut, progress: { _ in }, completion: completion)
                }
            }
        }
        .onDisappear {
            visible = false
            request?.cancel()
            if tab == .notifications { pairing.clearPhoneNotifications(onlyQuiet: true) }
        }
        .onChange(of: pairing.glanceNotificationRevision) { _ in
            if tab == .notifications { pairing.requestPhoneNotifications(deviceID: deviceID, quietly: true) }
        }
        .task {
            while !Task.isCancelled {
                switch tab {
                case .photos: fetchPhotos()
                case .notifications: pairing.requestPhoneNotifications(deviceID: deviceID, quietly: true)
                }
                try? await Task.sleep(for: .seconds(tab == .photos ? 5 : 3))
            }
        }
    }

    @ViewBuilder private var photoStrip: some View {
        if photos.isEmpty {
            if loaded { Text(L10n.text("glance.photos.empty", fallback: "No recent photos available.")).foregroundStyle(c.on2) }
            else { ProgressView().controlSize(.small) }
        } else if let promises {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(photos) { entry in
                        let open = {
                            MenuBarHost.closePanel()
                            PhoneFilesWindowController.show(pairing: pairing, phoneID: deviceID, section: .media, preview: entry)
                        }
                        RoundedRectangle(cornerRadius: 6).fill(c.s2)
                            .overlay {
                                if let data = thumbnails[entry.id], let image = NSImage(data: data) {
                                    Image(nsImage: image).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "photo").foregroundStyle(c.on2)
                                }
                            }
                            .frame(width: 56, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                PhoneItemInteraction(actions: PhoneItemActions(click: { _, _ in open() }, activate: open,
                                    dragEntries: { [entry] }, menu: { photoMenu(entry, open: open) }, isSelected: { true }),
                                    promises: promises)
                            }
                            .accessibilityLabel(entry.name)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { open() }
                    }
                }
            }
            Button(L10n.text("glance.photos.all", fallback: "See all photos")) {
                MenuBarHost.closePanel()
                PhoneFilesWindowController.show(pairing: pairing, phoneID: deviceID, section: .media)
            }
            .buttonStyle(PillButtonStyle(kind: .outline, height: 26))
        }
    }

    private func photoMenu(_ entry: PhoneFileEntry, open: @escaping () -> Void) -> NSMenu {
        var items = [
            PopUpMenuItem(title: L10n.text("glance.photos.open", fallback: "Open"), symbol: "photo", action: open),
            .separator,
        ]
        let destinations = [
            (FileManager.SearchPathDirectory.downloadsDirectory, L10n.text("glance.photos.download", fallback: "Save to Downloads")),
            (.desktopDirectory, L10n.text("glance.photos.desktop", fallback: "Save to Desktop")),
        ]
        for (directory, label) in destinations {
            let symbol = directory == .downloadsDirectory ? "arrow.down.circle" : "desktopcomputer"
            items.append(PopUpMenuItem(title: label, symbol: symbol) {
                guard let url = FileManager.default.urls(for: directory, in: .userDomainMask).first else { return }
                pairing.phoneFiles.download(phoneID: deviceID, refs: [entry.ref], into: url,
                                            purpose: .save, progress: { _ in }, completion: { _ in })
            })
        }
        return PopUpMenuPresenter.menu(items)
    }

    private func fetchPhotos() {
        pairing.phoneFiles.listMedia(phoneID: deviceID, kind: .media, cursor: nil, limit: 20) { result in
            guard visible, tab == .photos else { return }
            loaded = true
            guard case let .success(page) = result else { return }
            let items = Array(page.items.filter(\.isImage).prefix(12))
            let valid = Set(items.map(\.id))
            thumbnails = thumbnails.filter { valid.contains($0.key) }
            photos = items
            let missing = items.filter { thumbnails[$0.id] == nil }
            guard !missing.isEmpty else { return }
            request = pairing.phoneFiles.thumbnails(phoneID: deviceID, entries: missing, size: 128, lane: "menu-photos",
                deliver: { entry, image in
                    if visible, tab == .photos, photos.contains(entry), imageDataFitsPixelLimit(image.data) {
                        thumbnails[entry.id] = image.data
                    }
                }, finished: { _ in })
        }
    }

    @ViewBuilder private var notificationList: some View {
        switch pairing.phoneNotificationsState {
        case let .received(snapshot):
            let current = snapshot.items.filter { item in
                !quiet.isQuiet() && !(item.packageName.map { quiet.isAppMuted($0) } ?? false)
            }
            if current.isEmpty {
                Text(L10n.text("glance.notifications.empty", fallback: "No active unmuted notifications.")).foregroundStyle(c.on2)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(current.enumerated()), id: \.offset) { _, item in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item.app).font(BrandFont.body(10, .semibold)).foregroundStyle(c.on2)
                                    Text([item.title, item.text].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(BrandFont.body(12)).lineLimit(2)
                                }
                                Spacer()
                                if let package = item.packageName {
                                    notificationMuteMenu(package: package, applicationName: item.app, quiet: quiet)
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 160)
            }
        case .waiting: ProgressView().controlSize(.small)
        case .timedOut, .unavailable:
            Text(L10n.text("phoneNotifications.unavailable", fallback: "Connect the device and allow notification access."))
                .foregroundStyle(c.on2)
        }
    }

}
