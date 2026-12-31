import AVKit
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The live media grid keeps its AppKit interaction layer for file promises, clicks and menus.
struct PhoneFilesWindowView: View {
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    var quickLook: ([PhoneFileEntry]) -> Void = { _ in }
    var showInFinder: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var openDevices: () -> Void = {}
    static let size = CGSize(width: 1000, height: 660)

    var body: some View {
        MacSplitView(width: 220, minimum: 182, maximum: 300) {
            PhoneFilesSidebar(model: model)
        } detail: {
            VStack(spacing: 0) {
                PhoneFilesToolbar(model: model, quickLook: quickLook, showInFinder: showInFinder)
                if #unavailable(macOS 26) { Divider() }
                PhoneFilesContent(model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder, openDevices: openDevices)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                PhoneFilesStatusStrip(model: model)
            }
            .frame(minWidth: 530)
            .modifier(PhoneFilesTitle(model: model))
        }
        .fileWindowAppearance()
        .overlay {
            if model.preview != nil {
                PhonePreviewOverlay(model: model, quickLook: quickLook, showInFinder: showInFinder)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
    }
}

/// Keep the window title in sync for the Window menu and accessibility, even
/// when a device menu takes the title's place in the toolbar.
private struct PhoneFilesTitle: ViewModifier {
    @ObservedObject var model: PhoneFilesModel

    func body(content: Content) -> some View {
        let title = PhoneFilesText.windowTitle(model.phone)
        let multiple = model.phones.count > 1
        if #available(macOS 15, *) {
            content
                .navigationTitle(title)
                .toolbar(removing: multiple ? .title : nil)
                .toolbar {
                    if multiple {
                        ToolbarItem(placement: .navigation) {
                            Menu { phones } label: {
                                Text(title).font(.headline).lineLimit(1)
                            }
                            .menuIndicator(.visible)
                        }
                    }
                }
        } else {
            content
                .navigationTitle(title)
                .toolbar {
                    if multiple { ToolbarTitleMenu { phones } }
                }
        }
    }

    private var phones: some View {
        ForEach(model.phones, id: \.id) { phone in
            Button { model.select(phone: phone.id) } label: {
                if phone.id == model.phoneID {
                    Label(phone.name, systemImage: "checkmark")
                } else {
                    Text(phone.name)
                }
            }
        }
    }
}

// MARK: - Sidebar

private struct PhoneFilesSidebar: View {
    @ObservedObject var model: PhoneFilesModel
    @Environment(\.snapshotRendering) private var snapshot

    private enum Destination: Hashable {
        case section(PhoneFilesSection)
        case place(String)
    }

    private var selection: Binding<Destination?> {
        Binding(get: {
            if model.section == .folders, let id = model.placeID { return .place(id) }
            return .section(model.section)
        }, set: { destination in
            guard model.phone?.browsable == true else { return }
            switch destination {
            case .section(.folders): model.open(place: nil)
            case let .section(section): model.section = section
            case let .place(id):
                guard model.info?.places.contains(where: { $0.id == id && $0.available }) == true else { return }
                model.open(place: id)
            case nil: break
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if snapshot {
                destinations.padding(.horizontal, 12)
                Spacer()
            } else {
                List(selection: selection) { destinations }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .disabled(model.phone?.browsable != true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var destinations: some View {
        ForEach(PhoneFilesSection.allCases) { section in
            Label(PhoneFilesText.sectionTitle(section), systemImage: PhoneFilesText.sectionSymbol(section))
                .lineLimit(1)
                .macSelectableRow()
                .tag(Destination.section(section))
            if section == .folders, let places = model.info?.places {
                ForEach(places) { place in
                    Label(place.label, systemImage: place.available ? "folder" : "folder.badge.questionmark")
                        .lineLimit(1)
                        .padding(.leading, 16)
                        .opacity(place.available ? 1 : 0.6)
                        .macSelectableRow()
                        .disabled(!place.available)
                        .tag(Destination.place(place.id))
                }
            }
        }
    }
}

// MARK: - Toolbar

private struct PhoneFilesToolbar: View {
    @State private var searching = false
    @ObservedObject var model: PhoneFilesModel
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                controls.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        title.fixedSize()
                    }
                    .onChange(of: model.path) { _ in proxy.scrollTo(model.path.count - 1, anchor: .trailing) }
                }
                controls
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .toolbar {
            if #available(macOS 26, *), !snapshot {
                ToolbarItemGroup(placement: .primaryAction) {
                    fileActions
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if model.canSearchFiles {
                MacSearchField(prompt: L10n.text("phonefiles.search.name", fallback: "Find by name"),
                               text: $model.fileQuery, focused: $searching)
                    .background {
                        Button("") { searching = true }
                            .keyboardShortcut("f", modifiers: .command)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                    .frame(minWidth: 120, idealWidth: 158, maxWidth: 200)
                    .help(model.section == .folders
                          ? L10n.text("phonefiles.search.folder", fallback: "Search this folder")
                          : L10n.text("phonefiles.search.shared", fallback: "Search the shared documents index"))
            }
            if model.section == .folders, model.placeID != nil {
                Menu {
                    ForEach(PhoneFileSort.allCases, id: \.self) { sort in
                        Button { model.setSort(sort) } label: {
                            if model.sort == sort {
                                Label(PhoneFilesText.sortTitle(sort), systemImage: model.descending ? "arrow.down" : "arrow.up")
                            } else {
                                Text(PhoneFilesText.sortTitle(sort))
                            }
                        }
                    }
                } label: {
                    Label(L10n.text("phonefiles.sort.help", fallback: "Sort"), systemImage: "arrow.up.arrow.down")
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                .macClickPointer()
                .help(PhoneFilesText.sortTitle(model.sort))
            }
            if #unavailable(macOS 26) {
                fileActions
            } else if snapshot {
                fileActions
            }
        }
    }

    @ViewBuilder private var fileActions: some View {
        Button {
            model.togglePreview()
        } label: { Image(systemName: "eye") }
            .macClickPointer()
            .disabled(!model.selectedEntries.contains(where: { !$0.isDirectory }))
            .help(L10n.text("phonefiles.preview.help", fallback: "Preview (Space)"))
            .accessibilityLabel(L10n.text("phonefiles.preview", fallback: "Preview"))
        if let url = model.selectedEntries.count == 1 ? model.savedURL(model.selectedEntries[0]) : nil {
            Button { showInFinder(url) } label: { Image(systemName: "folder.badge.magnifyingglass") }
                .macClickPointer()
                .accessibilityLabel(L10n.text("phonefiles.showInFinder", fallback: "Show in Finder"))
                .help(L10n.text("phonefiles.showInFinder", fallback: "Show in Finder"))
        }
        PhoneDownloadButton(model: model) { model.downloadSelection($0) }
            .labelStyle(.titleOnly)
            .disabled(model.selection.isEmpty)
        Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
            .macClickPointer()
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.phone?.browsable != true)
            .help(L10n.text("phonefiles.refresh", fallback: "Refresh"))
            .accessibilityLabel(L10n.text("phonefiles.refresh", fallback: "Refresh"))
    }

    @ViewBuilder private var title: some View {
        if model.section == .folders, let place = model.place {
            HStack(spacing: 4) {
                crumb(place.label, depth: -1, last: model.path.isEmpty)
                ForEach(Array(model.path.enumerated()), id: \.offset) { index, name in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(c.on2)
                    crumb(name, depth: index, last: index == model.path.count - 1).id(index)
                }
            }
            .lineLimit(1)
        } else {
            Text(PhoneFilesText.sectionTitle(model.section))
                .font(.headline)
                .foregroundStyle(c.on)
        }
    }

    @ViewBuilder private func crumb(_ title: String, depth: Int, last: Bool) -> some View {
        if last {
            Text(title).font(.headline)
        } else {
            Button(title) { model.goTo(depth: depth) }
                .buttonStyle(MacLinkStyle())
        }
    }
}

// MARK: - Content

private struct PhoneFilesContent: View {
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    let openDevices: () -> Void
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if model.phone == nil {
            PhoneFilesMessage(symbol: "smartphone", title: L10n.text("phonefiles.noPhone", fallback: "No Android device connected"),
                              detail: L10n.text("phonefiles.noPhone.detail", fallback: "Connect your device to see its photos, documents and folders here."),
                              button: L10n.text("devices.openSettings", fallback: "Open Device Settings"), action: openDevices)
        } else if model.phone?.browsable != true {
            PhoneFilesMessage(symbol: "lock", title: L10n.text("phonefiles.browseOff.title", fallback: "Browsing is off on this device"),
                              detail: PhoneFilesText.notBrowsable(model.phoneName))
        } else {
            VStack(spacing: 0) {
                banners
                main
            }
        }
    }

    @ViewBuilder private var banners: some View {
        let listing = model.currentListing
        if model.section == .folders, model.placeID != nil, listing.loaded, !listing.writable {
            if model.placeID == sharedStoragePlaceID {
                PhoneFilesBanner(symbol: "lock", text: L10n.text("phonefiles.internalStorage.readOnly", fallback: "Internal storage is read-only. You can browse and download files."))
            } else {
                PhoneFilesBanner(symbol: "lock", text: String(format: L10n.text("phonefiles.readOnly", fallback: "Turn on Allow other devices to change files here on %@ to add files."), model.phoneName))
            }
        }
        if model.section == .media || model.section == .recent, listing.loaded, listing.access == .partial {
            PhoneFilesBanner(symbol: "photo.badge.checkmark", text: String(format: L10n.text("phonefiles.media.partial", fallback: "Showing the photos you chose on %@. Allow all photos there to see everything."), model.phoneName))
        }
        if model.section == .files || model.section == .recent, listing.indexing {
            PhoneFilesBanner(symbol: "arrow.triangle.2.circlepath", text: String(format: L10n.text("phonefiles.indexing", fallback: "%@ is updating its list of documents."), model.phoneName))
        }
    }

    @ViewBuilder private var main: some View {
        let listing = model.currentListing
        if model.section == .folders, model.placeID == nil {
            PlacesGrid(model: model)
        } else if let error = listing.error, model.currentEntries.isEmpty {
            PhoneFilesMessage(symbol: "exclamationmark.triangle", title: L10n.text("phonefiles.error.title", fallback: "Couldn't load this"),
                              detail: PhoneFilesText.error(error, phone: model.phoneName),
                              button: L10n.text("action.retry", fallback: "Retry"), action: model.refresh)
        } else if listing.entries.isEmpty, !listing.loaded {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.isSearchingFiles, model.currentEntries.isEmpty {
            if model.hasMoreSearchPages {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text("phonefiles.search.loading", fallback: "Searching filenames…"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PhoneFilesMessage(symbol: "magnifyingglass",
                                  title: L10n.text("phonefiles.search.empty", fallback: "No matching filenames"), detail: nil)
            }
        } else if listing.entries.isEmpty {
            emptyState
        } else {
            switch model.section {
            case .media:
                if snapshot {
                    PhoneMediaGrid(model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder, now: model.displayNow ?? Date())
                } else {
                    PhoneMediaCollection(model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder)
                }
            case .files, .recent, .folders:
                PhoneFileList(model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder, now: model.displayNow ?? Date())
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch model.section {
        case .media:
            if model.currentListing.access == .none {
                PhoneFilesMessage(symbol: "photo.on.rectangle", title: L10n.text("phonefiles.media.none.title", fallback: "Photos are not shared yet"),
                                  detail: String(format: L10n.text("phonefiles.media.none", fallback: "Open Continoid on %@ and allow Photos and videos to see them here."), model.phoneName))
            } else {
                PhoneFilesMessage(symbol: "photo.on.rectangle", title: L10n.text("phonefiles.media.empty", fallback: "No photos or videos"), detail: nil)
            }
        case .files:
            if model.info?.documents == false {
                PhoneFilesMessage(symbol: "doc.text", title: L10n.text("phonefiles.files.none.title", fallback: "No document folders yet"),
                                  detail: String(format: L10n.text("phonefiles.files.none", fallback: "On %@, open Continoid and let it see your documents (Settings, Files, Places)."), model.phoneName))
            } else {
                PhoneFilesMessage(symbol: "doc.text", title: L10n.text("phonefiles.files.empty", fallback: "No recent documents"), detail: nil)
            }
        case .folders:
            PhoneFilesMessage(symbol: "folder", title: L10n.text("phonefiles.folder.empty", fallback: "This folder is empty"),
                              detail: model.writable ? L10n.text("phonefiles.folder.empty.drop", fallback: "Drop files here to add them.") : nil)
        case .recent:
            PhoneFilesMessage(symbol: "clock", title: L10n.text("phonefiles.recent.empty", fallback: "Nothing recent"), detail: nil)
        }
    }
}

private struct PhoneFilesBanner: View {
    let symbol: String
    let text: String
    @Environment(\.brand) private var c

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(c.tbi)
            Text(text)
                .font(BrandFont.body(12))
                .foregroundStyle(c.on)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.tb))
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }
}

struct PhoneFilesMessage: View {
    let symbol: String
    let title: String
    let detail: String?
    var button: String?
    var action: () -> Void = {}
    @Environment(\.brand) private var c

    var body: some View {
        VStack(spacing: 10) {
            IconTile(symbol: symbol, tint: .blue, size: 44, corner: 12)
            Text(title)
                .font(BrandFont.heading(16))
                .foregroundStyle(c.on)
            if let detail {
                Text(detail)
                    .font(BrandFont.body(13))
                    .foregroundStyle(c.on2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let button {
                Button(button, action: action).buttonStyle(PillButtonStyle(kind: .tonal, height: 30))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A vertical scroller that becomes a clipped stack in screenshots (ImageRenderer cannot draw scroll views).
private struct PhoneScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if snapshot {
            VStack(spacing: 0) { content }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
        } else {
            ScrollView(.vertical) { content }
        }
    }
}

// MARK: - Places

private struct PlacesGrid: View {
    @ObservedObject var model: PhoneFilesModel
    @Environment(\.brand) private var c

    var body: some View {
        if let places = model.info?.places, !places.isEmpty {
            PhoneScroll {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 12)], spacing: 12) {
                    ForEach(places) { place in
                        Button { model.open(place: place.id) } label: { PlaceCard(place: place) }
                            .buttonStyle(MacActionStyle())
                            .disabled(!place.available)
                    }
                }
                .padding(16)
            }
        } else if model.infoError != nil {
            PhoneFilesMessage(symbol: "exclamationmark.triangle", title: L10n.text("phonefiles.error.title", fallback: "Couldn't load this"),
                              detail: model.infoError.map { PhoneFilesText.error($0, phone: model.phoneName) },
                              button: L10n.text("action.retry", fallback: "Retry"), action: model.refresh)
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct PlaceCard: View {
    let place: PhonePlace
    @Environment(\.brand) private var c

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: place.available ? "folder.fill" : "folder.badge.questionmark", tint: place.available ? .blue : .neutral, size: 40, corner: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.label)
                    .font(BrandFont.body(13, .semibold))
                    .foregroundStyle(c.on)
                    .lineLimit(1)
                Text(detail)
                    .font(BrandFont.body(11))
                    .foregroundStyle(place.available ? c.on2 : c.warn)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.s2))
        .opacity(place.available ? 1 : 0.6)
    }

    private var detail: String {
        guard place.available else { return L10n.text("phonefiles.place.unavailable", fallback: "Not available") }
        guard let free = place.freeBytes else { return L10n.text("phonefiles.place.available", fallback: "On the device") }
        return String(format: L10n.text("phonefiles.place.free", fallback: "%@ free"), PhoneFilesText.size(free))
    }
}

// MARK: - Media grid

struct PhoneMediaGrid: View {
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    var now = Date()
    static let cell: CGFloat = 118

    var body: some View {
        let entries = model.currentEntries
        let groups = Self.groups(entries, now: now)
        PhoneScroll {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell, maximum: Self.cell + 24), spacing: 4)], spacing: 4, pinnedViews: []) {
                ForEach(groups, id: \.title) { group in
                    Section {
                        ForEach(group.entries) { entry in
                            MediaCell(entry: entry, model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder,
                                      isLast: entry.id == entries.last?.id)
                        }
                    } header: {
                        DayHeader(title: group.title)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    struct Group {
        let title: String
        let entries: [PhoneFileEntry]
    }

    /// Consecutive entries of the same day share a header (entries arrive newest first).
    static func groups(_ entries: [PhoneFileEntry], now: Date) -> [Group] {
        var groups: [Group] = []
        var current: [PhoneFileEntry] = []
        var title: String?
        var seen = Set<String>()
        for entry in entries {
            let day = entry.dayDate.map { PhoneFilesText.day($0, now: now) } ?? L10n.text("phonefiles.day.unknown", fallback: "Earlier")
            if day != title, let title, !current.isEmpty {
                groups.append(Group(title: seen.contains(title) ? title + " " : title, entries: current))
                seen.insert(title)
                current = []
            }
            title = day
            current.append(entry)
        }
        if let title, !current.isEmpty { groups.append(Group(title: seen.contains(title) ? title + " " : title, entries: current)) }
        return groups
    }
}

private struct DayHeader: View {
    let title: String
    @Environment(\.brand) private var c

    var body: some View {
        Text(title.trimmingCharacters(in: .whitespaces))
            .font(BrandFont.body(13, .semibold))
            .foregroundStyle(c.on)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 6)
    }
}

private struct MediaCell: View {
    let entry: PhoneFileEntry
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    let isLast: Bool
    @State private var hovering = false
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        let selected = model.selection.contains(entry.id)
        // A square as wide as the column; the thumbnail is cropped into it whatever its shape.
        PhoneThumbnailView(box: model.thumbnails.box(for: entry), symbol: PhoneFilesText.symbol(entry), corner: 6)
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if let duration = PhoneFilesText.duration(entry.durationMs) {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 8, weight: .bold))
                        Text(duration).font(BrandFont.body(11, .semibold).monospacedDigit())
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Capsule().fill(c.mediaOverlay))
                    .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(c.onpri, c.pri)
                        .padding(5)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(selected ? c.pri : (hovering ? c.ol : Color.clear), lineWidth: selected ? 3 : 1))
            .overlay { if !snapshot { interaction } }
            .onAppear {
                model.thumbnails.appeared(entry)
                if isLast { model.loadMore() }
            }
            .onDisappear { model.thumbnails.disappeared(entry) }
            .accessibilityElement()
            .accessibilityLabel(entry.name)
            .accessibilityAddTraits(selected ? [.isSelected, .isImage] : .isImage)
    }

    private var interaction: some View {
        PhoneItemInteraction(actions: PhoneItemActions(
            click: { command, shift in model.click(entry, command: command, shift: shift) },
            activate: { model.activate(entry) },
            hover: { inside in
                hovering = inside
                if inside { model.prefetch.hoverBegan(entry) } else { model.prefetch.hoverEnded(entry) }
            },
            dragEntries: { model.targets(for: entry) },
            menu: { PhoneItemMenus.menu(for: entry, model: model, quickLook: quickLook, showInFinder: showInFinder) },
            isSelected: { model.selection.contains(entry.id) }
        ), promises: promises)
    }
}

/// A thumbnail: the tint (or a neutral surface) first, then the image fading in by opacity. It takes the size
/// it is offered: the image fills that frame and is cropped to it, so a tall screenshot or a wide video never
/// sizes or overflows its cell.
struct PhoneThumbnailView: View {
    @ObservedObject var box: ThumbnailBox
    let symbol: String
    var corner: CGFloat = 6
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    var body: some View {
        placeholder
            .overlay {
                if let image = box.image {
                    Image(decorative: image.image, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .animation(box.arrived && !reduce ? BrandMotion.effects : nil, value: box.image != nil)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .contentShape(Rectangle())
    }

    @ViewBuilder private var placeholder: some View {
        switch box.image == nil ? box.state : .loaded {
        case .unavailable:
            fallback(symbol: symbol, color: c.on2, text: L10n.text("phonefiles.thumb.none", fallback: "No preview"))
        case .failed:
            fallback(symbol: "exclamationmark.triangle", color: c.warn, text: L10n.text("phonefiles.thumb.failed", fallback: "Couldn't load"))
        case .waiting, .loaded:
            if let tint = box.tint {
                Color(hex: tint)
            } else {
                ZStack {
                    c.s3
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(c.on2.opacity(0.6))
                }
            }
        }
    }

    /// The phone has no picture, or it never came: a clear mark instead of a placeholder that never fills.
    /// Small cells (file list rows) show the mark alone.
    private func fallback(symbol: String, color: Color, text: String) -> some View {
        GeometryReader { proxy in
            ZStack {
                c.s2
                VStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: proxy.size.width < 60 ? 14 : 20, weight: .regular))
                        .foregroundStyle(color)
                    if proxy.size.width >= 60 {
                        Text(text)
                            .font(BrandFont.body(10, .medium))
                            .foregroundStyle(c.on2)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityLabel(text)
        }
    }
}

// MARK: - File list

struct PhoneFileList: View {
    @Environment(\.snapshotRendering) private var snapshot
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    var now = Date()
    @Environment(\.brand) private var c

    var body: some View {
        let entries = model.currentEntries
        VStack(spacing: 0) {
            ListHeader(model: model)
            ScrollViewReader { scroll in
                PhoneScroll {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            FileRow(entry: entry, model: model, promises: promises, quickLook: quickLook, showInFinder: showInFinder,
                                    showsLocation: model.section != .folders, now: now, isLast: entry.id == entries.last?.id)
                                .id(entry.id)
                        }
                        if model.isSearchingFiles, model.currentListing.error != nil {
                            Button(L10n.text("phonefiles.search.retry", fallback: "Retry loading more results"), action: model.loadMore)
                                .macClickPointer()
                                .padding(10)
                        } else if model.hasMoreSearchPages || (model.currentListing.loading && model.currentListing.loaded) {
                            ProgressView().controlSize(.small).padding(10)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .onChange(of: model.selectionFocus) { id in
                    if model.keyboardSelection, let id { scroll.scrollTo(id) }
                }
            }
        }
        .background { if !snapshot { PhoneFileListKeyboardScope() } }
        .modifier(UploadDrop(model: model))
    }
}

private struct ListHeader: View {
    @ObservedObject var model: PhoneFilesModel
    @Environment(\.brand) private var c

    var body: some View {
        HStack(spacing: 12) {
            column(.name, title: PhoneFilesText.sortTitle(.name)).frame(maxWidth: .infinity, alignment: .leading)
            column(.modified, title: PhoneFilesText.sortTitle(.modified)).frame(width: 150, alignment: .leading)
            column(.size, title: PhoneFilesText.sortTitle(.size)).frame(width: 80, alignment: .trailing)
            column(.kind, title: PhoneFilesText.sortTitle(.kind)).frame(width: 120, alignment: .leading)
        }
        .padding(.leading, 60)
        .padding(.trailing, 20)
        .frame(height: 30)
        .overlay(alignment: .bottom) { Rectangle().fill(c.olv).frame(height: 1) }
    }

    @ViewBuilder private func column(_ sort: PhoneFileSort, title: String) -> some View {
        let sortable = model.section == .folders
        Button { if sortable { model.setSort(sort) } } label: {
            HStack(spacing: 4) {
                Text(title)
                if sortable, model.sort == sort {
                    Image(systemName: model.descending ? "chevron.down" : "chevron.up").font(.system(size: 8, weight: .bold))
                }
            }
            .font(BrandFont.body(11, .semibold))
            .foregroundStyle(sortable && model.sort == sort ? c.on : c.on2)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: sort == .size ? .trailing : .leading)
        }
        .buttonStyle(MacActionStyle())
        .disabled(!sortable)
    }
}

private struct FileRow: View {
    let entry: PhoneFileEntry
    @ObservedObject var model: PhoneFilesModel
    let promises: PhoneFilePromises
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    let showsLocation: Bool
    let now: Date
    let isLast: Bool
    @State private var hovering = false
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        let selected = model.selection.contains(entry.id)
        HStack(spacing: 12) {
            Group {
                if entry.hasThumbnail {
                    PhoneThumbnailView(box: model.thumbnails.box(for: entry), symbol: PhoneFilesText.symbol(entry), corner: 6)
                } else {
                    IconTile(symbol: PhoneFilesText.symbol(entry), tint: entry.isDirectory ? .blue : .neutral, size: 36, corner: 8)
                }
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(BrandFont.body(13, .medium))
                    .foregroundStyle(c.on)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showsLocation, let location = entry.location, !location.isEmpty {
                    Text(location)
                        .font(BrandFont.body(11))
                        .foregroundStyle(c.on2)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(PhoneFilesText.date(entry.modified, now: now))
                .frame(width: 150, alignment: .leading)
            Text(entry.isDirectory ? "" : PhoneFilesText.size(entry.size))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            Text(PhoneFilesText.kind(entry))
                .frame(width: 120, alignment: .leading)
        }
        .font(BrandFont.body(12))
        .foregroundStyle(c.on2)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? c.tb : (hovering ? c.s2 : Color.clear)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(model.keyboardSelection && model.selectionFocus == entry.id ? c.pri : Color.clear, lineWidth: 2))
        .overlay { if !snapshot { interaction } }
        .onAppear {
            model.thumbnails.appeared(entry)
            if isLast && !model.isSearchingFiles { model.loadMore() }
        }
        .onDisappear { model.thumbnails.disappeared(entry) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var interaction: some View {
        PhoneItemInteraction(actions: PhoneItemActions(
            click: { command, shift in model.click(entry, command: command, shift: shift) },
            activate: { model.activate(entry) },
            hover: { inside in
                hovering = inside
                if inside { model.prefetch.hoverBegan(entry) } else { model.prefetch.hoverEnded(entry) }
            },
            dragEntries: { model.targets(for: entry) },
            menu: { PhoneItemMenus.menu(for: entry, model: model, quickLook: quickLook, showInFinder: showInFinder) },
            isSelected: { model.selection.contains(entry.id) }
        ), promises: promises)
    }
}

/// Files dropped from Finder on the open folder go to the phone (only while it allows changes).
private struct UploadDrop: ViewModifier {
    @ObservedObject var model: PhoneFilesModel
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    func body(content: Content) -> some View {
        let enabled = model.section == .folders && model.placeID != nil
        content
            .overlay {
                if model.dropTargeted {
                    PhoneDropHighlight(model: model)
                        .allowsHitTesting(false)
                }
            }
            .modifier(OptionalDrop(enabled: enabled && !snapshot, targeted: $model.dropTargeted) { urls in model.upload(urls) })
    }
}

struct PhoneDropHighlight: View {
    @ObservedObject var model: PhoneFilesModel
    @Environment(\.brand) private var c

    var body: some View {
        let folder = model.path.last ?? model.place?.label ?? ""
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(c.reduceTransparency ? .clear : c.selection)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(model.writable ? c.pri : c.warn, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            VStack(spacing: 8) {
                Image(systemName: model.writable ? "square.and.arrow.down.on.square" : "lock")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(model.writable ? c.tbi : c.warn)
                Text(model.writable
                     ? String(format: L10n.text("phonefiles.drop.add", fallback: "Drop to add to %1$@ on %2$@"), folder, model.phoneName)
                     : String(format: L10n.text("phonefiles.readOnly", fallback: "Turn on Allow other devices to change files here on %@ to add files."), model.phoneName))
                    .font(BrandFont.body(14, .semibold))
                    .foregroundStyle(c.on)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .padding(10)
    }
}

private struct OptionalDrop: ViewModifier {
    let enabled: Bool
    @Binding var targeted: Bool
    let perform: ([URL]) -> Bool

    func body(content: Content) -> some View {
        if enabled {
            content.onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                let group = DispatchGroup()
                var urls: [URL] = []
                let lock = NSLock()
                for provider in providers {
                    group.enter()
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url, url.isFileURL {
                            lock.lock(); urls.append(url); lock.unlock()
                        }
                        group.leave()
                    }
                }
                group.notify(queue: .main) { _ = perform(urls) }
                return true
            }
        } else {
            content
        }
    }
}

// MARK: - Menus

@MainActor
enum PhoneItemMenus {
    static func menu(for entry: PhoneFileEntry, model: PhoneFilesModel, quickLook: @escaping ([PhoneFileEntry]) -> Void,
                     showInFinder: @escaping (URL) -> Void) -> NSMenu {
        let targets = model.targets(for: entry)
        var items: [PopUpMenuItem] = []
        if entry.isDirectory {
            items.append(PopUpMenuItem(title: L10n.text("phonefiles.open", fallback: "Open"), symbol: "folder") { model.enter(entry) })
        } else {
            items.append(PopUpMenuItem(title: L10n.text("phonefiles.preview", fallback: "Preview"), symbol: "photo") { model.openPreview(entry) })
            items.append(PopUpMenuItem(title: L10n.text("phonefiles.quickLook.short", fallback: "Quick Look"),
                                        enabled: targets.contains(where: PhoneFilesText.quickLookable), symbol: "eye") {
                quickLook(targets.filter(PhoneFilesText.quickLookable))
            })
        }
        items.append(.separator)
        items += transfers(targets, model: model)
        if let url = model.savedURL(entry) {
            items.append(.separator)
            items.append(PopUpMenuItem(title: L10n.text("phonefiles.showInFinder", fallback: "Show in Finder"), symbol: "folder.badge.magnifyingglass") { showInFinder(url) })
        }
        return PopUpMenuPresenter.menu(items)
    }

    /// Copy and Download, the preferred quality first with Command-C on it. Holding Option swaps each pair, as
    /// Option-Command-C picks the other quality. Nothing to optimise (documents, folders): plain Copy and Download.
    static func transfers(_ targets: [PhoneFileEntry], model: PhoneFilesModel) -> [PopUpMenuItem] {
        func select() { model.selection = Set(targets.map(\.id)) }
        guard targets.contains(where: PhoneFilesOptimization.applies) else {
            return [
                PopUpMenuItem(title: L10n.text("phonefiles.copy", fallback: "Copy"), symbol: "doc.on.doc", key: "c", modifiers: .command) {
                    select(); model.copy(targets, quality: .original)
                },
                PopUpMenuItem(title: L10n.text("phonefiles.download", fallback: "Download"), symbol: "arrow.down.circle") {
                    select(); model.download(targets, quality: .original)
                },
            ]
        }
        let first = model.preferredQuality
        let second = first.other
        func copy(_ quality: PhoneFetchQuality) -> () -> Void { { select(); model.copy(targets, quality: quality) } }
        func download(_ quality: PhoneFetchQuality) -> () -> Void { { select(); model.download(targets, quality: quality) } }
        return [
            PopUpMenuItem(title: first.copyTitle, symbol: "doc.on.doc", key: "c", modifiers: .command, action: copy(first)),
            PopUpMenuItem(title: second.copyTitle, symbol: "doc.on.doc", key: "c", modifiers: [.command, .option], alternate: true, action: copy(second)),
            PopUpMenuItem(title: second.copyTitle, symbol: "doc.on.doc", action: copy(second)),
            PopUpMenuItem(title: first.copyTitle, symbol: "doc.on.doc", modifiers: .option, alternate: true, action: copy(first)),
            .separator,
            PopUpMenuItem(title: first.downloadTitle, symbol: "arrow.down.circle", action: download(first)),
            PopUpMenuItem(title: second.downloadTitle, symbol: "arrow.down.circle", modifiers: .option, alternate: true, action: download(second)),
            PopUpMenuItem(title: second.downloadTitle, symbol: "arrow.down.circle", action: download(second)),
            PopUpMenuItem(title: first.downloadTitle, symbol: "arrow.down.circle", modifiers: .option, alternate: true, action: download(first)),
        ]
    }
}

// MARK: - Status strip

private struct PhoneFilesStatusStrip: View {
    @ObservedObject var model: PhoneFilesModel
    @Environment(\.brand) private var c
    @Environment(\.brandReduceMotion) private var reduce

    /// What the strip shows, for the cross-fade: an activity, a notice or the summary.
    private var shown: String {
        model.activities.last.map { "a" + $0.id } ?? model.notice.map { "n" + $0 } ?? "s"
    }

    var body: some View {
        ZStack(alignment: .leading) {
            content
                .id(shown)
                .transition(.opacity)
        }
        .animation(BrandMotion.animation(BrandMotion.effects, reduce: reduce), value: shown)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(c.olv).frame(height: 1) }
    }

    private var content: some View {
        HStack(spacing: 12) {
            if let activity = model.activities.last {
                Image(systemName: PhoneFilesText.activitySymbol(activity))
                    .foregroundStyle(c.tbi)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(PhoneFilesText.activityTitle(activity))
                            .font(BrandFont.body(12, .medium))
                            .foregroundStyle(c.on)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(activity.stage ?? PhoneFilesText.progress(activity.progress))
                            .font(BrandFont.body(11).monospacedDigit())
                            .foregroundStyle(c.on2)
                            .lineLimit(1)
                        if model.activities.count > 1 {
                            Text(String(format: L10n.text("phonefiles.activity.more", fallback: "+%d more"), model.activities.count - 1))
                                .font(BrandFont.body(11))
                                .foregroundStyle(c.on2)
                        }
                    }
                    UpdateProgressBar(progress: activity.stage == nil && activity.progress.phase == .transferring ? activity.progress.fraction : nil)
                        .frame(maxWidth: 320)
                }
                Spacer(minLength: 0)
                Button(L10n.text("action.cancel", fallback: "Cancel")) { model.cancel(activity: activity.id) }
                    .buttonStyle(PillButtonStyle(kind: .neutral, height: 24))
            } else if let notice = model.notice {
                Text(notice)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.noticeRetry != nil {
                    Button(L10n.text("action.retry", fallback: "Retry")) { model.retryNotice() }
                        .buttonStyle(PillButtonStyle(kind: .neutral, height: 24))
                }
            } else {
                Text(summary)
                    .font(BrandFont.body(12))
                    .foregroundStyle(c.on2)
                Spacer(minLength: 0)
            }
        }
    }

    private var summary: String {
        let listing = model.currentListing
        if !model.selection.isEmpty {
            let bytes = model.selectedEntries.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
            return String(format: L10n.text("phonefiles.selected", fallback: "%1$d selected, %2$@"), model.selection.count, PhoneFilesText.size(bytes))
        }
        if model.section == .folders, model.placeID != nil, listing.loaded {
            return L10n.plural("phonefiles.counts", fallback: "%1$d folders, %2$d files", listing.folderCount, listing.fileCount)
        }
        if listing.loaded, !listing.entries.isEmpty {
            return L10n.plural("phonefiles.shown", fallback: "%d items", listing.entries.count)
        }
        return ""
    }
}

// MARK: - Preview

/// The viewer: Space or a double click on a photo or video shows it over the grid at once (the thumbnail, then
/// the 1600 px preview), arrows move through the listing, Space or Escape go back. Videos play after their
/// original downloads (with progress and Cancel); Quick Look opens the original too.
struct PhonePreviewOverlay: View {
    @ObservedObject var model: PhoneFilesModel
    let quickLook: ([PhoneFileEntry]) -> Void
    let showInFinder: (URL) -> Void
    @State private var player: AVPlayer?
    @State private var playerEntry: String?
    @Environment(\.brand) private var c
    @Environment(\.snapshotRendering) private var snapshot

    var body: some View {
        if let state = model.preview {
            VStack(spacing: 0) {
                header(state)
                ZStack {
                    content(state)
                    sideButtons(state)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let progress = state.originalProgress {
                    HStack(spacing: 10) {
                        Text(PhoneFilesText.progress(progress))
                            .font(BrandFont.body(11).monospacedDigit())
                            .foregroundStyle(c.on2)
                        UpdateProgressBar(progress: progress.phase == .transferring ? progress.fraction : nil)
                            .frame(width: 220)
                        Button(L10n.text("action.cancel", fallback: "Cancel")) { model.cancel(activity: "ql-" + state.entry.id) }
                            .buttonStyle(PillButtonStyle(kind: .neutral, height: 24))
                    }
                    .padding(.bottom, 14)
                }
            }
            .background(c.bg)
            .onChange(of: state.entry.id) { _ in stopPlayer() }
            .onDisappear { stopPlayer() }
        }
    }

    @ViewBuilder private func content(_ state: PhonePreviewState) -> some View {
        if let player, playerEntry == state.entry.id, !snapshot {
            PhoneVideoPlayer(player: player)
                .padding(24)
        } else {
            ZStack {
                if let image = model.previewImage {
                    Image(decorative: image.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(24)
                        .accessibilityLabel(state.entry.name)
                } else if let error = state.error {
                    PhoneFilesMessage(symbol: "photo", title: L10n.text("phonefiles.preview.none", fallback: "No preview"),
                                      detail: PhoneFilesText.error(error, phone: model.phoneName),
                                      button: PhoneFilesText.isTransient(error) ? L10n.text("phonefiles.retry", fallback: "Try again") : nil,
                                      action: model.retryPreview)
                } else if !state.entry.hasThumbnail {
                    PhoneFilesMessage(symbol: PhoneFilesText.symbol(state.entry), title: state.entry.name,
                                      detail: PhoneFilesText.kind(state.entry) + ", " + PhoneFilesText.size(state.entry.size))
                } else {
                    ProgressView().controlSize(.small)
                }
                if state.entry.isVideo, model.previewImage != nil, !model.isFetchingOriginal(state.entry) {
                    Button { play(state.entry) } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(c.onpri)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(c.pri))
                    }
                    .buttonStyle(MacActionStyle(radius: 100))
                    .help(L10n.text("phonefiles.play", fallback: "Play"))
                    .accessibilityLabel(L10n.text("phonefiles.play", fallback: "Play"))
                }
            }
        }
    }

    /// Previous and next, like the arrow keys.
    @ViewBuilder private func sideButtons(_ state: PhonePreviewState) -> some View {
        let entries = model.currentEntries
        let index = entries.firstIndex { $0.id == state.entry.id }
        HStack {
            if let index, entries[..<index].contains(where: { !$0.isDirectory }) {
                sideButton("chevron.left", help: L10n.text("phonefiles.previous", fallback: "Previous")) { model.showAdjacent(-1) }
            }
            Spacer(minLength: 0)
            if let index, entries[(index + 1)...].contains(where: { !$0.isDirectory }) {
                sideButton("chevron.right", help: L10n.text("phonefiles.next", fallback: "Next")) { model.showAdjacent(1) }
            }
        }
        .padding(.horizontal, 12)
    }

    private func sideButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(c.on)
                .frame(width: 36, height: 36)
                .background(Circle().fill(c.s2))
        }
        .buttonStyle(MacActionStyle(radius: 100))
        .help(help)
        .accessibilityLabel(help)
    }

    private func header(_ state: PhonePreviewState) -> some View {
        HStack(spacing: 10) {
            Button { model.closePreview() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28)
            }
            .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
            .help(L10n.text("action.close", fallback: "Close"))
            .accessibilityLabel(L10n.text("action.close", fallback: "Close"))
            VStack(alignment: .leading, spacing: 1) {
                Text(state.entry.name)
                    .font(BrandFont.body(14, .semibold))
                    .foregroundStyle(c.on)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([PhoneFilesText.size(state.entry.size), PhoneFilesText.date(state.entry.modified, now: model.displayNow ?? Date()), dimensions(state.entry)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(BrandFont.body(11))
                    .foregroundStyle(c.on2)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if PhoneFilesText.quickLookable(state.entry) {
                Button(L10n.text("phonefiles.quickLook.short", fallback: "Quick Look")) { quickLook([state.entry]) }
                    .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
                    .help(L10n.text("phonefiles.quickLook.help", fallback: "Open the original in Quick Look (Command Y)"))
            }
            if let url = model.savedURL(state.entry) {
                Button(L10n.text("phonefiles.showInFinder", fallback: "Show in Finder")) { showInFinder(url) }
                    .buttonStyle(PillButtonStyle(kind: .neutral, height: 28))
            }
            PhoneDownloadButton(model: model) { quality in
                model.selection = [state.entry.id]
                model.downloadSelection(quality)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 34)
        .padding(.bottom, 10)
    }

    private func dimensions(_ entry: PhoneFileEntry) -> String {
        var parts: [String] = []
        if let width = entry.width, let height = entry.height { parts.append("\(width) × \(height)") }
        if let duration = PhoneFilesText.duration(entry.durationMs) { parts.append(duration) }
        return parts.joined(separator: " · ")
    }

    private func play(_ entry: PhoneFileEntry) {
        model.loadOriginal(entry) { (result: Result<URL, PhoneFilesError>) in
            guard case let .success(url) = result, model.preview?.entry.id == entry.id else { return }
            stopPlayer()
            let next = AVPlayer(url: url)
            player = next
            playerEntry = entry.id
            next.play()
        }
    }

    private func stopPlayer() {
        player?.pause()
        player = nil
        playerEntry = nil
    }
}

/// Video playback with AppKit's AVPlayerView. SwiftUI's VideoPlayer lives in _AVKit_SwiftUI, which needs AVKit
/// loaded; nothing else in the app links AVKit, so pressing Play aborted the app on macOS 27 ("failed to demangle
/// superclass of VideoPlayerView", 2026-10-28). Using AVPlayerView here links AVKit itself.
struct PhoneVideoPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
