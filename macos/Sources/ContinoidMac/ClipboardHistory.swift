import AppKit
import Foundation
import SwiftUI

/*
 * Clipboard history (Nearside: "a searchable history", with "put it back on both").
 *
 * Continoid already moves the clipboard between a Mac and a phone. This keeps a short, local list
 * of what was copied so a clip can be found again and put back on the Mac and the phone together.
 *
 * Privacy: the list is this Mac's own, off until turned on, kept in the app's Application Support
 * folder with owner-only permissions, and never synced. Concealed, transient and generated clips
 * (password managers and the like) are never read or stored, and a clip that arrived from the
 * phone is recorded once, not again when it is written to the pasteboard.
 */

struct ClipboardHistoryItem: Codable, Equatable, Identifiable {
    let id: UUID
    let text: String
    let date: Date
    /// nil for a clip copied on this Mac; the phone's name for one that arrived from it.
    let source: String?

    init(id: UUID = UUID(), text: String, date: Date = Date(), source: String? = nil) {
        self.id = id
        self.text = text
        self.date = date
        self.source = source
    }
}

/// The row title, which Settings search finds the switch by.
enum ClipboardHistoryText {
    static var row: String { L10n.text("clipboardHistory.row", fallback: "Keep clipboard history") }
}

enum ClipboardHistoryRules {
    static let maximumItems = 200
    static let retention: TimeInterval = 7 * 24 * 60 * 60
    /// One clip is kept whole up to this size; longer text is cut, so the file cannot grow without bound.
    static let maximumTextBytes = 64 * 1024

    /// Newest first, within the retention window, at most `maximumItems`.
    static func pruned(_ items: [ClipboardHistoryItem], now: Date) -> [ClipboardHistoryItem] {
        let cutoff = now.addingTimeInterval(-retention)
        return Array(items.filter { $0.date >= cutoff }.sorted { $0.date > $1.date }.prefix(maximumItems))
    }

    static func matches(_ item: ClipboardHistoryItem, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return item.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The one-line row preview, with line breaks and runs of whitespace flattened.
    static func preview(_ text: String, limit: Int = 140) -> String {
        let flattened = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return flattened.count > limit ? String(flattened.prefix(limit)) + "\u{2026}" : flattened
    }

    /// Cuts a clip to the stored size without splitting a UTF-8 scalar.
    static func bounded(_ text: String) -> String {
        guard text.utf8.count > maximumTextBytes else { return text }
        var bytes = 0
        var end = text.startIndex
        for index in text.indices {
            let next = text.index(after: index)
            bytes += String(text[index..<next]).utf8.count
            if bytes > maximumTextBytes { break }
            end = next
        }
        return String(text[..<end])
    }
}

/// The stored list and the pasteboard watcher. `@MainActor` because the pasteboard and the timer are.
@MainActor
final class ClipboardHistory: ObservableObject {
    static let defaultsKey = "settings.clipboard.history"
    nonisolated static let fileName = "clipboard-history.json"
    static let shared = ClipboardHistory()

    @Published private(set) var items: [ClipboardHistoryItem] = []
    @Published private(set) var enabled: Bool

    private let fileURL: URL
    private let defaults: UserDefaults
    private let pasteboard: NSPasteboard
    private var timer: Timer?
    private var lastChangeCount: Int
    private var ownChangeCount: Int?
    private var started = false

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard, pasteboard: NSPasteboard = AppPasteboard.current) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.enabled = defaults.object(forKey: Self.defaultsKey) as? Bool ?? false
        self.lastChangeCount = pasteboard.changeCount
        load()
    }

    var hasEntries: Bool { !items.isEmpty }

    func start() {
        guard !started else { return }
        started = true
        syncWatcher()
    }

    func requestEnabled(_ value: Bool, confirmDeletion: (@MainActor () -> Bool)? = nil) {
        guard value || items.isEmpty || (confirmDeletion ?? Self.confirmDisable)() else { return }
        setEnabled(value)
    }

    private static func confirmDisable() -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.text("clipboardHistory.disable.title", fallback: "Turn off and delete clipboard history?")
        alert.informativeText = L10n.text("clipboardHistory.disable.detail", fallback: "This permanently deletes the clips saved on this Mac.")
        let cancel = alert.addButton(withTitle: L10n.text("action.cancel", fallback: "Cancel"))
        cancel.keyEquivalent = "\r"
        alert.addButton(withTitle: L10n.text("clipboardHistory.disable.action", fallback: "Turn Off and Delete")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        defaults.set(value, forKey: Self.defaultsKey)
        syncWatcher()
        if !value { clear() }
    }

    /// A clip copied on this Mac (never concealed, transient or generated).
    func record(text: String, source: String? = nil, at date: Date = Date()) {
        guard enabled else { return }
        let bounded = ClipboardHistoryRules.bounded(text)
        guard !bounded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // The same text copied twice in quick succession is one entry.
        if let first = items.first, first.text == bounded, date.timeIntervalSince(first.date) < 2 { return }
        items.removeAll { $0.text == bounded }
        items.insert(ClipboardHistoryItem(text: bounded, date: date, source: source), at: 0)
        items = ClipboardHistoryRules.pruned(items, now: date)
        save()
    }

    /// A clip that arrived from the phone, recorded once before it is written to the pasteboard.
    /// Callers must call `noteOwnWrite(changeCount:)` immediately after writing to the pasteboard.
    func recordPhone(text: String, source: String, at date: Date = Date()) {
        record(text: text, source: source, at: date)
    }

    /// Continoid wrote the pasteboard itself (a clip put back, or a phone clip): do not record it again.
    func noteOwnWrite(changeCount: Int) {
        ownChangeCount = changeCount
        lastChangeCount = changeCount
    }

    func clear() {
        items = []
        save()
    }

    func copyToPasteboard(_ item: ClipboardHistoryItem) {
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        noteOwnWrite(changeCount: pasteboard.changeCount)
    }

    private func syncWatcher() {
        if enabled {
            guard timer == nil, started else { return }
            lastChangeCount = pasteboard.changeCount
            let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.poll() }
            }
            timer.tolerance = 0.15
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        guard changeCount != ownChangeCount else { return }
        let types = (pasteboard.types ?? []).map(\.rawValue)
        guard !types.contains(where: skippedClipboardTypes.contains),
              !types.contains(where: universalClipboardTypes.contains) else { return }
        guard let text = pasteboard.string(forType: .string) else { return }
        record(text: text)
    }

    // MARK: Storage

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Edition.supportFolderName).appendingPathComponent(fileName)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ClipboardHistoryItem].self, from: data) else {
            items = []
            return
        }
        let pruned = ClipboardHistoryRules.pruned(decoded, now: Date())
        items = pruned
        if pruned.count != decoded.count { save() }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: fileURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            ContinoidLog.clipboard.error("clipboard history could not be saved")
        }
    }
}

// MARK: - Window

@MainActor
enum ClipboardHistoryWindowController {
    private static var controller: NSWindowController?

    static func show(pairing: PairingCoordinator) {
        RevealAuth.shared.require(L10n.text("revealAuth.reason.clipboardHistory", fallback: "Show clipboard history")) { [weak pairing] in
            guard let pairing else { return }
            if controller == nil {
                let view = ClipboardHistoryWindowView(pairing: pairing)
                let hosting = NSHostingController(rootView: BrandRoot(reduceMotion: UserDefaults.standard.bool(forKey: "settings.reduceMotion")) { view })
                let window = NSWindow(contentViewController: hosting)
                window.title = L10n.text("clipboardHistory.title", fallback: "Clipboard history")
                window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: 560, height: 520))
                window.contentMinSize = NSSize(width: 420, height: 320)
                if !window.setFrameUsingName("ContinoidClipboardHistoryWindow") { window.center() }
                window.setFrameAutosaveName("ContinoidClipboardHistoryWindow")
                controller = NSWindowController(window: window)
            }
            controller?.showWindow(nil)
            if let window = controller?.window { ContinoidWindows.activateAndShow(window) }
        }
    }
}

private struct ClipboardHistoryWindowView: View {
    @ObservedObject var pairing: PairingCoordinator
    @ObservedObject private var history = ClipboardHistory.shared
    @State private var query = ""
    @State private var searching = false
    @State private var confirmClear = false
    @State private var selection: UUID?
    @Environment(\.brand) private var c

    private var shown: [ClipboardHistoryItem] {
        history.items.filter { ClipboardHistoryRules.matches($0, query: query) }
    }

    private var selected: ClipboardHistoryItem? {
        selection.flatMap { id in shown.first { $0.id == id } }
    }

    private var targetName: String? {
        let id = pairing.selectedDeviceID ?? pairing.connectedPhones.first?.id
        guard let id else { return nil }
        return pairing.connectedPhones.first { $0.id == id }?.name
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(c.ol)
            if !history.enabled {
                disabled
            } else if shown.isEmpty {
                empty
            } else {
                list
            }
            Divider().overlay(c.ol)
            footer
        }
        .macWindowBackdrop()
        .alert(L10n.text("clipboardHistory.clear.title", fallback: "Clear clipboard history on this Mac?"), isPresented: $confirmClear) {
            Button(L10n.text("clipboardHistory.clear", fallback: "Clear history"), role: .destructive) {
                history.clear()
                selection = nil
            }
            Button(L10n.text("action.cancel", fallback: "Cancel"), role: .cancel) {}
        }
    }

    private var header: some View {
        MacSearchField(prompt: L10n.text("clipboardHistory.search", fallback: "Search clips"),
                       text: $query, focused: $searching)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                Button("") { searching = true }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
    }

    private var list: some View {
        List(shown, selection: $selection) { item in
            row(item).macSelectableRow().tag(item.id)
        }
        .listStyle(.inset)
    }

    private func row(_ item: ClipboardHistoryItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(ClipboardHistoryRules.preview(item.text))
                    .font(BrandFont.body(13))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(detail(item))
                    .font(BrandFont.body(11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func detail(_ item: ClipboardHistoryItem) -> String {
        let time = item.date.formatted(date: .abbreviated, time: .shortened)
        if let source = item.source {
            return String(format: L10n.text("clipboardHistory.fromPhone", fallback: "%1$@, from %2$@"), time, source)
        }
        return String(format: L10n.text("clipboardHistory.fromMac", fallback: "%@, from this Mac"), time)
    }

    private var disabled: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(c.on2)
            Text(L10n.text("clipboardHistory.off.title", fallback: "Clipboard history is off"))
                .font(BrandFont.heading(15))
                .foregroundStyle(c.on)
            Text(L10n.text("clipboardHistory.off.detail", fallback: "Turn it on to find a clip again and put it back on this Mac and the device together. Concealed clips from password managers are never kept."))
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button(L10n.text("clipboardHistory.enable", fallback: "Turn on clipboard history")) {
                history.setEnabled(true)
            }
            .buttonStyle(PillButtonStyle(kind: .gradient, height: 30))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(c.on2)
            Text(query.isEmpty
                ? L10n.text("clipboardHistory.empty", fallback: "Clips you copy appear here for 7 days.")
                : L10n.text("clipboardHistory.noMatch", fallback: "No clips match that search."))
                .font(BrandFont.body(12))
                .foregroundStyle(c.on2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if history.enabled {
                Button(L10n.text("clipboardHistory.copy", fallback: "Copy")) {
                    if let selected { pairing.restoreClipboardHistoryItem(selected, toPhone: false) }
                }
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .disabled(selected == nil)
                Button(targetName == nil
                    ? L10n.text("clipboardHistory.putBack", fallback: "Put back on both")
                    : String(format: L10n.text("clipboardHistory.putBack.to", fallback: "Put back on both (to %@)"), targetName ?? "")) {
                    if let selected { pairing.restoreClipboardHistoryItem(selected, toPhone: true) }
                }
                .buttonStyle(PillButtonStyle(kind: .gradient, height: 28))
                .disabled(selected == nil || targetName == nil)
                .help(L10n.text("clipboardHistory.putBack.help", fallback: "Copies it here and sends it to the selected device."))
            }
            Spacer()
            if history.enabled {
                Button(L10n.text("clipboardHistory.clear", fallback: "Clear history") + "…") {
                    confirmClear = true
                }
                .buttonStyle(PillButtonStyle(kind: .outline, height: 28))
                .disabled(history.items.isEmpty)
            }
            Toggle(ClipboardHistoryText.row, isOn: Binding(get: { history.enabled }, set: { history.requestEnabled($0) }))
                .toggleStyle(.switch).macClickPointer()
                .controlSize(.small)
                .font(BrandFont.body(11))
                .foregroundStyle(c.on2)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}
