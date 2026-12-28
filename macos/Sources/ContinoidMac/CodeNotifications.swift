import CoreGraphics
import Foundation

/// Draft, edition only: SMS notifications carry `smsDefaultApp` and `redacted`, and both sides speak
/// the `codes.*` messages (code access status and the companion link). See docs/protocol.md.
let smsCodesFeatureKey = "sms_codes_draft1"
/// Draft, edition only (docs/codes-from-email.md): mail-app notifications carry `emailApp`, `preview` and
/// `redacted` for this Mac. Needs `sms_codes_draft1` too.
let emailCodesFeatureKey = "email_codes_draft1"

let codeCopyActionIdentifier = "continoid.code.copy"
/// The notification's userInfo holds this reference, never the code.
let codeReferenceUserInfoKey = "continoidCodeRef"
/// A notification whose click opens a Settings pane (the pane's raw value).
let openSettingsPaneUserInfoKey = "continoidOpenSettingsPane"

/// A code the Mac found, kept in memory for the panel card and Copy code.
struct LiveCodeCard: Identifiable, Equatable {
    let id: String
    let code: String
    /// The SMS title (contact or sender ID) or the mail's sender, else the app's name.
    let sender: String
    let deviceName: String
    /// When this Mac got it.
    let receivedAt: Date
    var copiedAt: Date?
    var copiedAutomatically = false
    /// When the phone posted it (its clock), clamped near `receivedAt` (`CodeCards.postedAt`). Cards sort by this.
    let postedAt: Date
    /// This Mac's arrival counter: breaks ties between cards posted at the same moment.
    let arrival: Int
    /// `codeServiceKey(sender)`, for duplicates and Latest or Older. A card from an unknown sender (a phone
    /// number) takes the service of the first duplicate that names one.
    private(set) var serviceKey: String
    /// Every way the code came, first arrival first: by text, or by email from one or more mail apps.
    var sources: [CodeSource]
    var packageName: String
    var applicationIconData: Data?

    init(id: String, code: String, sender: String, deviceName: String, receivedAt: Date, postedAt: Date? = nil,
         arrival: Int = 0, sources: [CodeSource] = [CodeSource(channel: .sms, app: "")],
         packageName: String = "", applicationIconData: Data? = nil) {
        self.id = id
        self.code = code
        self.sender = sender
        self.deviceName = deviceName
        self.receivedAt = receivedAt
        self.postedAt = postedAt ?? receivedAt
        self.arrival = arrival
        serviceKey = codeServiceKey(sender)
        self.sources = sources
        self.packageName = packageName
        self.applicationIconData = applicationIconData
    }

    /// "Copied. Clears in 42 s." while the clipboard may still hold it.
    func copiedLine(now: Date) -> String? {
        guard let copiedAt else { return nil }
        let left = Int((CodeClipboard.clearAfter - now.timeIntervalSince(copiedAt)).rounded(.up))
        guard left > 0 else { return nil }
        let format = copiedAutomatically
            ? L10n.text("codes.copied.auto", fallback: "Copied automatically. Clears in %d s.")
            : L10n.text("codes.copied", fallback: "Copied. Clears in %d s.")
        return String(format: format, left)
    }

    /// Adds a way the code came (a duplicate by another channel or mail app); one already listed is kept once.
    mutating func add(_ source: CodeSource, serviceKey key: String = "") {
        if !sources.contains(source) { sources.append(source) }
        if serviceKey.isEmpty { serviceKey = key }
    }
}

/// What Settings says about code access for the selected phone.
enum CodeAccessDisplay: Equatable {
    case noPhone
    /// The phone runs a Continoid without codes support.
    case phoneTooOld
    /// Connected, no report yet.
    case waiting
    case status(CodeAccessStatus)

    var issue: String? {
        switch self {
        case .noPhone, .waiting, .status(.allowed): nil
        case .phoneTooOld: L10n.text("codes.access.tooOld", fallback: "Update Continoid on the device to use codes")
        case .status(.hidden): L10n.text("codes.access.hidden", fallback: "Hidden by Android: link this device to the Mac")
        case .status(.notLinked): L10n.text("codes.access.notLinked", fallback: "Not linked: Android may hide codes from Continoid")
        }
    }

    /// The Link button is offered while the phone can link and is not already allowed.
    var offersLink: Bool {
        switch self {
        case .status(.hidden), .status(.notLinked), .waiting: true
        default: false
        }
    }
}

func companionAdvertiseFailureText(_ failure: CompanionAdvertiseFailure) -> String {
    switch failure {
    case .bluetoothOff: L10n.text("codes.link.bluetoothOff", fallback: "Turn on Bluetooth on this Mac, then try again.")
    case .unauthorized: L10n.text("codes.link.unauthorized", fallback: "Allow Bluetooth for Continoid in System Settings > Privacy & Security > Bluetooth, then try again.")
    case .unsupported: L10n.text("codes.link.unsupported.mac", fallback: "This Mac cannot advertise over Bluetooth. Use the ADB command instead.")
    case .failed: L10n.text("codes.link.failed", fallback: "Bluetooth advertising did not start. Try again.")
    }
}

/// Undocumented but widely used session key; false when it cannot be read.
func macScreenIsLocked() -> Bool {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    return session["CGSSessionScreenIsLocked"] as? Bool ?? false
}

/// Seconds since the last keyboard, mouse or trackpad input in this session.
func macIdleSeconds() -> TimeInterval {
    guard let anyInput = CGEventType(rawValue: ~0) else { return .infinity }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
}
