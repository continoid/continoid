import Foundation
import UserNotifications

/*
 * Phone battery alerts on the Mac: low battery, full/target charge, optional plug/unplug alerts,
 * and optional slow-charger alerts (sustained charging below the chosen wattage for 3 minutes
 * while below 90%). Per phone thresholds in Settings > Devices. Each alert shows once per charge
 * cycle: low again only after charging (or climbing 5 points above the threshold), full again
 * only after dropping 5 points below the threshold, and slow again only after unplugging.
 */

enum BatteryAlertKind: String, Equatable { case low, full, plugged, unplugged, slow }

struct BatteryAlertThresholds: Equatable {
    static let lowChoices = [0, 10, 15, 20, 30]
    static let fullChoices = [0, 80, 90, 100]
    static let slowChargerChoices = [0, 5, 10, 15]
    static let `default` = BatteryAlertThresholds(low: 20, full: 100, plugAlerts: false, slowChargerWatts: 0)

    /// 0 is off.
    var low: Int
    var full: Int
    var plugAlerts: Bool
    /// 0 is off. Alerts after charging below this wattage for 3 minutes while under 90%.
    var slowChargerWatts: Int

    init(low: Int, full: Int, plugAlerts: Bool = false, slowChargerWatts: Int = 0) {
        self.low = low
        self.full = full
        self.plugAlerts = plugAlerts
        self.slowChargerWatts = slowChargerWatts
    }
}

/// One phone's alert memory. In memory only: a restart may alert once more, which is harmless.
struct BatteryAlertTracker: Equatable {
    private(set) var lowShown = false
    private(set) var fullShown = false
    private(set) var slowShown = false
    private(set) var lastPlugged: Bool?
    private(set) var slowSince: TimeInterval?
    static let hysteresis = 5
    static let slowDurationSeconds: TimeInterval = 180

    /// The alert a new reading calls for, if any (legacy two-argument entrypoint kept for callers/tests).
    mutating func update(level: Int, charging: Bool, thresholds: BatteryAlertThresholds) -> BatteryAlertKind? {
        update(
            status: RemoteBatteryStatus(level: level, isCharging: charging),
            thresholds: thresholds,
            now: 0
        )
    }

    /// Evaluates low, full, plug/unplug, and sustained slow-charger alerts for one reading.
    mutating func update(status: RemoteBatteryStatus, thresholds: BatteryAlertThresholds, now: TimeInterval) -> BatteryAlertKind? {
        let level = status.level
        let charging = status.isCharging
        let plugged = status.plugged ?? charging

        if charging || (thresholds.low > 0 && level > thresholds.low + Self.hysteresis) { lowShown = false }
        if thresholds.full > 0 && level < thresholds.full - Self.hysteresis { fullShown = false }

        let previousPlugged = lastPlugged
        lastPlugged = plugged

        if !plugged {
            slowSince = nil
            slowShown = false
        }

        if let previousPlugged, previousPlugged != plugged, thresholds.plugAlerts {
            return plugged ? .plugged : .unplugged
        }
        if thresholds.low > 0, !charging, level <= thresholds.low, !lowShown {
            lowShown = true
            return .low
        }
        if thresholds.full > 0, charging || level >= 100, level >= thresholds.full, !fullShown {
            fullShown = true
            return .full
        }
        if thresholds.slowChargerWatts > 0, plugged, charging, level < 90,
           let powerMw = status.powerMw, powerMw > 0 {
            let thresholdMw = thresholds.slowChargerWatts * 1_000
            if powerMw < thresholdMw {
                if let started = slowSince {
                    if !slowShown && now - started >= Self.slowDurationSeconds {
                        slowShown = true
                        return .slow
                    }
                } else {
                    slowSince = now
                }
            } else {
                slowSince = nil
            }
        } else {
            slowSince = nil
        }
        return nil
    }
}

/// Formats battery minutes (e.g. `42m` or `1h 15m`).
func formatBatteryDuration(minutes: Int) -> String {
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60
    let rem = minutes % 60
    return rem == 0 ? "\(hours)h" : "\(hours)h \(rem)m"
}

/// The notification text.
func batteryAlertText(
    _ kind: BatteryAlertKind,
    phone: String,
    level: Int,
    status: RemoteBatteryStatus? = nil
) -> (title: String, body: String) {
    switch kind {
    case .low:
        let body: String
        if let eta = status?.timeToEmptyMin, eta > 0 {
            body = String(
                format: L10n.text("battery.alert.low.eta", fallback: "About %@ remaining."),
                formatBatteryDuration(minutes: eta)
            )
        } else {
            body = L10n.text("battery.alert.low.body", fallback: "The device’s battery is low.")
        }
        return (String(format: L10n.text("battery.alert.low", fallback: "%@ at %d%%"), phone, level), body)
    case .full:
        if level >= 100 {
            return (String(format: L10n.text("battery.alert.full", fallback: "%@ fully charged"), phone),
                    L10n.text("battery.alert.full.body", fallback: "You can unplug it."))
        }
        return (String(format: L10n.text("battery.alert.limit", fallback: "%@ at %d%%"), phone, level),
                L10n.text("battery.alert.limit.body", fallback: "Charged to the level you chose."))
    case .plugged:
        let body: String
        if let eta = status?.timeToFullMin, eta > 0 {
            body = String(
                format: L10n.text("battery.alert.plugged.eta", fallback: "At %d%% · about %@ to full."),
                level, formatBatteryDuration(minutes: eta)
            )
        } else {
            body = String(format: L10n.text("battery.alert.plugged.body", fallback: "Charging started at %d%%."), level)
        }
        return (String(format: L10n.text("battery.alert.plugged", fallback: "%@ charger connected"), phone), body)
    case .unplugged:
        return (String(format: L10n.text("battery.alert.unplugged", fallback: "%@ charger disconnected"), phone),
                String(format: L10n.text("battery.alert.unplugged.body", fallback: "On battery at %d%%."), level))
    case .slow:
        let watts = Double(status?.powerMw ?? 0) / 1_000.0
        let body = String(
            format: L10n.text("battery.alert.slow.body", fallback: "About %.1f W at %d%%. Check the cable or adapter."),
            watts, level
        )
        return (String(format: L10n.text("battery.alert.slow", fallback: "%@ charging slowly"), phone), body)
    }
}

/// Per phone thresholds in UserDefaults.
final class BatteryAlertSettings {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func thresholds(for deviceID: String) -> BatteryAlertThresholds {
        let low = defaults.object(forKey: key(deviceID, "low")) as? Int
        let full = defaults.object(forKey: key(deviceID, "full")) as? Int
        let plug = defaults.object(forKey: key(deviceID, "plug")) as? Bool ?? false
        let slow = defaults.object(forKey: key(deviceID, "slow")) as? Int
        return BatteryAlertThresholds(
            low: low.flatMap { BatteryAlertThresholds.lowChoices.contains($0) ? $0 : nil } ?? BatteryAlertThresholds.default.low,
            full: full.flatMap { BatteryAlertThresholds.fullChoices.contains($0) ? $0 : nil } ?? BatteryAlertThresholds.default.full,
            plugAlerts: plug,
            slowChargerWatts: slow.flatMap { BatteryAlertThresholds.slowChargerChoices.contains($0) ? $0 : nil } ?? BatteryAlertThresholds.default.slowChargerWatts
        )
    }

    func set(_ thresholds: BatteryAlertThresholds, for deviceID: String) {
        defaults.set(thresholds.low, forKey: key(deviceID, "low"))
        defaults.set(thresholds.full, forKey: key(deviceID, "full"))
        defaults.set(thresholds.plugAlerts, forKey: key(deviceID, "plug"))
        defaults.set(thresholds.slowChargerWatts, forKey: key(deviceID, "slow"))
    }

    func remove(_ deviceID: String) {
        defaults.removeObject(forKey: key(deviceID, "low"))
        defaults.removeObject(forKey: key(deviceID, "full"))
        defaults.removeObject(forKey: key(deviceID, "plug"))
        defaults.removeObject(forKey: key(deviceID, "slow"))
    }

    private func key(_ deviceID: String, _ kind: String) -> String { "settings.batteryAlerts.\(deviceID).\(kind)" }
}

/// Decides and posts the alerts; the poster is replaced in tests.
@MainActor
final class BatteryAlerts: ObservableObject {
    @Published private(set) var revision = 0
    private let settings: BatteryAlertSettings
    private var trackers: [String: BatteryAlertTracker] = [:]
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var post: (_ identifier: String, _ title: String, _ body: String) -> Void = { identifier, title, body in
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    init(settings: BatteryAlertSettings = BatteryAlertSettings()) { self.settings = settings }

    func thresholds(for deviceID: String) -> BatteryAlertThresholds { settings.thresholds(for: deviceID) }

    func setThresholds(_ thresholds: BatteryAlertThresholds, for deviceID: String) {
        settings.set(thresholds, for: deviceID)
        revision += 1
    }

    func forget(_ deviceID: String) {
        settings.remove(deviceID)
        trackers.removeValue(forKey: deviceID)
        revision += 1
    }

    func received(level: Int, charging: Bool, deviceID: String, phone: String) {
        received(status: RemoteBatteryStatus(level: level, isCharging: charging), deviceID: deviceID, phone: phone)
    }

    func received(status: RemoteBatteryStatus, deviceID: String, phone: String) {
        var tracker = trackers[deviceID] ?? BatteryAlertTracker()
        let kind = tracker.update(status: status, thresholds: settings.thresholds(for: deviceID), now: now())
        trackers[deviceID] = tracker
        guard let kind else { return }
        let text = batteryAlertText(kind, phone: phone, level: status.level, status: status)
        post("continoid.battery.\(deviceID).\(kind.rawValue)", text.title, text.body)
        ContinoidLog.plugin.notice("battery alert kind=\(kind.rawValue, privacy: .public) peer=\(shortDeviceID(deviceID), privacy: .public)")
    }
}
