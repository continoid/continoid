import AppIntents
import AppKit
import Contacts
import Foundation

/*
 * Shortcuts and Siri on the Mac (App Intents, macOS 13+). Every action can name a phone or use
 * the one selected in the panel. They call the same coordinator methods as the panel, so the
 * phone's own switches still decide. build-app.sh runs Apple's metadata processor on the
 * SwiftPM build so Shortcuts can see these (docs/automation.md, "Shortcuts and Siri").
 */

/// The running coordinator, set at launch. Intents run inside the app.
@MainActor
enum IntentHost {
    static weak var pairing: PairingCoordinator?

    /// The coordinator, after waiting up to `timeout` for the phone (or any phone) to connect: the
    /// system may have just launched Continoid to run the intent.
    static func connected(_ phone: PhoneEntity?, timeout: TimeInterval = 10) async throws -> (PairingCoordinator, String) {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let pairing, let id = pairing.intentTarget(phone?.id) { return (pairing, id) }
            if Date() >= deadline { throw IntentFailure.notConnected(phone?.name) }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case notConnected(String?)
    case featureOff(String)
    case alertUnavailable(String)
    case nothingToSend
    case failed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .notConnected(name):
            if let name { return LocalizedStringResource("intent.error.notConnectedNamed", defaultValue: "\(name) is not connected to this Mac.") }
            return LocalizedStringResource("intent.error.notConnected", defaultValue: "No device is connected to this Mac.")
        case let .alertUnavailable(feature):
            return LocalizedStringResource("intent.error.alertUnavailable", defaultValue: "\(feature) is unavailable on the other device.")
        case let .featureOff(feature):
            return LocalizedStringResource("intent.error.featureOff", defaultValue: "\(feature) is turned off on this Mac or the device.")
        case .nothingToSend:
            return LocalizedStringResource("intent.error.nothing", defaultValue: "There is nothing to send.")
        case .failed:
            return LocalizedStringResource("intent.error.failed", defaultValue: "Continoid could not do that.")
        }
    }
}

// MARK: - Phone

struct PhoneEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    static var defaultQuery = PhoneQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PhoneQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PhoneEntity] {
        await MainActor.run { IntentHost.pairing?.intentPhones().filter { identifiers.contains($0.id) } ?? [] }
    }

    func suggestedEntities() async throws -> [PhoneEntity] {
        await MainActor.run { IntentHost.pairing?.intentPhones() ?? [] }
    }
}

struct PhoneBatteryEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("intent.battery.type", defaultValue: "Device battery"))
    static var defaultQuery = PhoneBatteryQuery()

    let id: String
    @Property(title: LocalizedStringResource("intent.battery.phone", defaultValue: "Android device"))
    var phone: String
    @Property(title: LocalizedStringResource("intent.battery.level", defaultValue: "Level"))
    var level: Int
    @Property(title: LocalizedStringResource("intent.battery.charging", defaultValue: "Charging"))
    var charging: Bool

    init(id: String, phone: String, level: Int, charging: Bool) {
        self.id = id
        self.phone = phone
        self.level = level
        self.charging = charging
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(phone): \(level)%") }
}

struct PhoneBatteryQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PhoneBatteryEntity] {
        await MainActor.run { identifiers.compactMap { IntentHost.pairing?.intentBattery(for: $0) } }
    }
}

// MARK: - Call recipient

/// A number Siri or Shortcuts can call: a contact saved on this Mac, or a number someone typed.
/// `id` is the number itself, so a shortcut saved earlier still dials the same number.
struct CallRecipientEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("intent.call.type", defaultValue: "Contact or Number"))
    static var defaultQuery = CallRecipientQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        name == id ? DisplayRepresentation(title: "\(name)")
                   : DisplayRepresentation(title: "\(name)", subtitle: "\(id)")
    }
}

/// Searches Contacts.app by name, and accepts a typed number as its own recipient. Contacts are read
/// only after this Mac allowed it; nothing is sent to the phone but the number someone picks.
struct CallRecipientQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [CallRecipientEntity] {
        identifiers.map { CallRecipientEntity(id: $0, name: $0) }
    }

    func suggestedEntities() async throws -> [CallRecipientEntity] {
        let contacts = await Self.contacts()
        return MacContactsStore.recipients(contacts, query: "").map {
            CallRecipientEntity(id: $0.number, name: $0.name)
        }
    }

    func entities(matching string: String) async throws -> [CallRecipientEntity] {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try await suggestedEntities() }
        if let number = normalizedPhoneNumber(trimmed) {
            return [CallRecipientEntity(id: number, name: trimmed)]
        }
        let contacts = await Self.contacts()
        return MacContactsStore.recipients(contacts, query: trimmed).map {
            CallRecipientEntity(id: $0.number, name: $0.name)
        }
    }

    private static func contacts() async -> [MacContact] {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized:
            return await Task.detached(priority: .userInitiated) { MacContactsStore.readContacts() }.value
        case .notDetermined:
            let granted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                CNContactStore().requestAccess(for: .contacts) { ok, _ in
                    continuation.resume(returning: ok)
                }
            }
            guard granted else { return [] }
            return await Task.detached(priority: .userInitiated) { MacContactsStore.readContacts() }.value
        default:
            return []
        }
    }
}

// MARK: - Actions

struct SendClipboardIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.clipboard.title", defaultValue: "Send Clipboard to Device")
    static var description = IntentDescription(LocalizedStringResource("intent.clipboard.description", defaultValue: "Sends what is on this Mac\u{2019}s clipboard to a paired device."))
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.clipboard, for: id) else { throw IntentFailure.featureOff(ContinoidFeature.clipboard.title) }
        pairing.withIntentTarget(id) { pairing.sendClipboard() }
        return .result(dialog: IntentDialog(LocalizedStringResource("intent.sent", defaultValue: "Sent to \(pairing.intentName(id)).")))
    }
}

struct SendTextIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.text.title", defaultValue: "Send Text to Device")
    static var description = IntentDescription(LocalizedStringResource("intent.text.description", defaultValue: "Puts text on a paired device\u{2019}s clipboard."))
    @Parameter(title: LocalizedStringResource("intent.text", defaultValue: "Text"))
    var text: String
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !text.isEmpty else { throw IntentFailure.nothingToSend }
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.clipboard, for: id) else { throw IntentFailure.featureOff(ContinoidFeature.clipboard.title) }
        guard pairing.sendText(text, to: id) else { throw IntentFailure.failed }
        return .result(dialog: IntentDialog(LocalizedStringResource("intent.sent", defaultValue: "Sent to \(pairing.intentName(id)).")))
    }
}

struct SendFilesIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.files.title", defaultValue: "Send Files to Device")
    static var description = IntentDescription(LocalizedStringResource("intent.files.description", defaultValue: "Sends files to a paired device, one after another."))
    @Parameter(title: LocalizedStringResource("intent.files", defaultValue: "Files"), supportedTypeIdentifiers: ["public.item"])
    var files: [IntentFile]
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !files.isEmpty else { throw IntentFailure.nothingToSend }
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.files, for: id) else { throw IntentFailure.featureOff(ContinoidFeature.files.title) }
        let urls = try IntentFileStaging.stage(files)
        guard pairing.withIntentTarget(id, { pairing.sendDroppedFiles(urls) }) else { throw IntentFailure.failed }
        return .result(dialog: IntentDialog(LocalizedStringResource("intent.files.sent", defaultValue: "Sending to \(pairing.intentName(id)).")))
    }
}

struct RingPhoneIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.ring.title", defaultValue: "Ring My Device")
    static var description = IntentDescription(LocalizedStringResource("intent.ring.description", defaultValue: "Rings a paired device until you stop it there or in Continoid."))
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.findDevice, for: id) else { throw IntentFailure.alertUnavailable(ContinoidFeature.findDevice.title) }
        pairing.withIntentTarget(id) { pairing.findAndroid() }
        return .result(dialog: IntentDialog(LocalizedStringResource("intent.ring.done", defaultValue: "Ringing \(pairing.intentName(id)).")))
    }
}

struct PingPhoneIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.ping.title", defaultValue: "Ping Device")
    static var description = IntentDescription(LocalizedStringResource("intent.ping.description", defaultValue: "Plays one short alert on a paired device."))
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.ping, for: id) else { throw IntentFailure.alertUnavailable(ContinoidFeature.ping.title) }
        pairing.withIntentTarget(id) { pairing.sendPing() }
        return .result(dialog: IntentDialog(LocalizedStringResource("intent.ping.done", defaultValue: "Pinged \(pairing.intentName(id)).")))
    }
}

struct CallContactIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.call.title", defaultValue: "Call a Contact")
    static var description = IntentDescription(LocalizedStringResource("intent.call.description", defaultValue: "Calls a contact saved on this Mac, or a number, through a paired device."))
    @Parameter(title: LocalizedStringResource("intent.call.recipient", defaultValue: "Contact or Number"))
    var recipient: CallRecipientEntity
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Call \(\.$recipient)") {
            \.$phone
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.calls, for: id) else { throw IntentFailure.featureOff(ContinoidFeature.calls.title) }
        let outcome = await pairing.sendCallAndWait(recipient.id, phoneID: id)
        let phoneName = pairing.intentName(id)
        switch outcome {
        case .started:
            return .result(dialog: IntentDialog(LocalizedStringResource("intent.call.dialog", defaultValue: "Calling \(recipient.name) on \(phoneName).")))
        case .confirmationRequired:
            return .result(dialog: IntentDialog(LocalizedStringResource("intent.call.confirm", defaultValue: "Confirm the call to \(recipient.name) on \(phoneName).")))
        case .rejected, .timedOut:
            throw IntentFailure.failed
        }
    }
}

struct GetPhoneBatteryIntent: AppIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("intent.battery.title", defaultValue: "Get Device Battery")
    static var description = IntentDescription(LocalizedStringResource("intent.battery.description", defaultValue: "Returns a paired device\u{2019}s battery level and whether it is charging."))
    @Parameter(title: LocalizedStringResource("intent.phone", defaultValue: "Android device"))
    var phone: PhoneEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<PhoneBatteryEntity> & ProvidesDialog {
        let (pairing, id) = try await IntentHost.connected(phone)
        guard pairing.isFeatureAvailable(.battery, for: id) else { throw IntentFailure.featureOff(ContinoidFeature.battery.title) }
        // The phone reports its battery right after connecting; give it a moment.
        var battery = pairing.intentBattery(for: id)
        for _ in 0..<12 where battery == nil {
            try await Task.sleep(nanoseconds: 250_000_000)
            battery = pairing.intentBattery(for: id)
        }
        guard let battery else { throw IntentFailure.failed }
        let dialog = battery.charging
            ? LocalizedStringResource("intent.battery.dialogCharging", defaultValue: "\(battery.phone) is at \(battery.level)% and charging.")
            : LocalizedStringResource("intent.battery.dialog", defaultValue: "\(battery.phone) is at \(battery.level)%.")
        return .result(value: battery, dialog: IntentDialog(dialog))
    }
}

/// Shows the actions in Shortcuts and Spotlight without setup. Phrases are English only for now.
struct ContinoidShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendClipboardIntent(), phrases: ["Send clipboard to my phone with \(.applicationName)"])
        AppShortcut(intent: RingPhoneIntent(), phrases: ["Ring my phone with \(.applicationName)", "Find my phone with \(.applicationName)"])
        AppShortcut(intent: PingPhoneIntent(), phrases: ["Ping my phone with \(.applicationName)"])
        AppShortcut(
            intent: CallContactIntent(),
            phrases: [
                "Call \(\.$recipient) with \(.applicationName)",
                "Call \(\.$recipient) using \(.applicationName)",
                "Call \(\.$recipient) on \(.applicationName)",
                "Phone \(\.$recipient) with \(.applicationName)",
                "Dial \(\.$recipient) with \(.applicationName)",
                "Call with \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("intent.call.shortcutTitle", defaultValue: "Call with Continoid"),
            systemImageName: "phone.fill"
        )
        AppShortcut(intent: GetPhoneBatteryIntent(), phrases: ["Get my phone battery with \(.applicationName)"])
    }
}

/// Files from Shortcuts are copied to a private folder first, because Shortcuts may delete its own
/// copies once the action returns. Folders older than a day are removed on the next run.
enum IntentFileStaging {
    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(Edition.supportFolderName)/intents", isDirectory: true)
    }

    static func stage(_ files: [IntentFile], root: URL = IntentFileStaging.root, now: Date = Date()) throws -> [URL] {
        let manager = FileManager.default
        if let old = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey]) {
            for folder in old where ((try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? now) < now.addingTimeInterval(-86_400) {
                try? manager.removeItem(at: folder)
            }
        }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try files.enumerated().map { index, file in
            let itemFolder = folder.appendingPathComponent("\(index)-\(UUID().uuidString.lowercased())", isDirectory: true)
            try manager.createDirectory(at: itemFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let name = safeFileName(file.filename, fallback: "file-\(index + 1)")
            let target = itemFolder.appendingPathComponent(name)
            if let source = file.fileURL {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                try manager.copyItem(at: source, to: target)
            } else {
                try file.data.write(to: target)
            }
            return target
        }
    }

    /// A file name without path separators or a leading dot.
    static func safeFileName(_ raw: String, fallback: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = String(cleaned.drop(while: { $0 == "." }).prefix(200))
        return trimmed.isEmpty ? fallback : trimmed
    }
}
