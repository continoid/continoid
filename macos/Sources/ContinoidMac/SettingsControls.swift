import SwiftUI

/// A box of rows. Inside a feature card (`settingsCardFlat`) it draws as a section of that card instead: its title
/// as a small label, its rows, its footnote, under a hairline.
struct SettingsCard<Content: View>: View {
    var title: String?
    var info: String?
    var footnote: String?
    @ViewBuilder let content: Content
    @Environment(\.brand) private var c
    @Environment(\.settingsCardFlat) private var flat

    var body: some View {
        if flat { section } else { box }
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 6) {
                    Text(title)
                        .font(BrandFont.body(12, .semibold))
                        .foregroundStyle(c.on2)
                        .accessibilityAddTraits(.isHeader)
                    if let info, !info.isEmpty {
                        SettingsInfoButton(title: title, text: info)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 2)
            }
            content
            if let footnote {
                Text(footnote)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 6) {
                    Text(title)
                        .font(BrandFont.body(13, .semibold))
                        .foregroundStyle(c.on2)
                    if let info, !info.isEmpty {
                        SettingsInfoButton(title: title, text: info)
                    }
                }
                .padding(.bottom, 6)
            }
            SettingsGroupBox {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let footnote {
                Text(footnote)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A small "i" button beside a setting or card title that shows its full explanation in a popover.
struct SettingsInfoButton: View {
    let title: String
    let text: String
    @State private var open = false
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        Button {
            open.toggle()
        } label: {
            Image(systemName: open ? "info.circle.fill" : "info.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(open ? c.pri : c.on2)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(MacActionStyle(radius: 100))
        .fixedSize()
        .environment(\.isEnabled, true)
        .accessibilityLabel(String(format: L10n.text("settings.info.label", fallback: "About %@"), title))
        .help(L10n.text("settings.info.help", fallback: "More info"))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(BrandFont.body(13, .semibold))
                    .foregroundStyle(c.on)
                Text(text)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
            .padding(14)
            .frame(width: 300, alignment: .leading)
            .environment(\.brand, c)
            .environment(\.brandReduceMotion, reduce)
        }
    }
}

/// A row: title and optional subtitle on the left, a control on the right; a hairline above
/// every row but the first.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var subtitleIsWarning = false
    var info: String?
    var divider = true
    var stackWhenNarrow = false
    @ViewBuilder let trailing: Trailing
    @Environment(\.brand) private var c

    var body: some View {
        let label = RowText(title: title, subtitle: subtitle, warning: subtitleIsWarning, info: info)
        Group {
            if stackWhenNarrow {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { label; trailing.fixedSize() }
                    VStack(alignment: .leading, spacing: 6) { label; trailing }
                }
            } else {
                HStack(spacing: 12) { label; trailing }
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .settingsSearchAnchor(title)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
    }
}

struct RowText: View {
    let title: String
    var subtitle: String?
    var warning = false
    var info: String?
    /// Pass clicks on static text through to the switch row, keeping the info button independent.
    var switchLabel = false
    @Environment(\.brand) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(BrandFont.body(13, .medium))
                    .foregroundStyle(c.on)
                    .allowsHitTesting(!switchLabel)
                if let info, !info.isEmpty {
                    SettingsInfoButton(title: title, text: info)
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(BrandFont.body(12))
                    .foregroundStyle(warning ? c.warn : c.on2)
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(!switchLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A switch row.
struct SettingsToggle: View {
    let title: String
    var subtitle: String?
    var subtitleIsWarning = false
    var info: String?
    var divider = true
    let isOn: Bool
    let set: (Bool) -> Void
    @Environment(\.brand) private var c
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            RowText(title: title, subtitle: subtitle, warning: subtitleIsWarning, info: info, switchLabel: true)
                .opacity(isEnabled ? 1 : 0.55)
            Toggle(isOn: Binding(get: { isOn }, set: set)) { EmptyView() }
                .labelsHidden()
                .toggleStyle(BrandSwitchStyle())
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityValue(isOn ? L10n.text("action.on", fallback: "On") : L10n.text("action.off", fallback: "Off"))
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .macSwitchRow(isOn: isOn, set: set)
        .settingsSearchAnchor(title)
        .overlay(alignment: .top) { if divider { Rectangle().fill(c.olv).frame(height: 1) } }
    }
}

/// A value with a chevron that opens a native menu of choices.
struct ChoiceButton: View {
    let value: String
    let items: () -> [PopUpMenuItem]
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if snapshot {
            HStack(spacing: 6) {
                Text(value).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(c.s3, in: RoundedRectangle(cornerRadius: 6))
        } else {
            Menu(value) {
                ForEach(Array(items().enumerated()), id: \.offset) { _, item in
                    if item.isSeparator {
                        Divider()
                    } else {
                        Button(action: item.action) {
                            if item.checked { Label(item.title, systemImage: "checkmark") }
                            else { Text(item.title) }
                        }
                        .disabled(!item.enabled)
                    }
                }
            }
            .macClickPointer()
            .fixedSize()
        }
    }
}
