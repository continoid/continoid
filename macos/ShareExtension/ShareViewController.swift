import AppKit
import UniformTypeIdentifiers

// Continoid's Share extension: Share > Continoid in Finder, Photos, Safari and every other app. It shows no UI
// of its own. It copies what was shared onto a private pasteboard and asks Continoid to take it
// (`com.continoid.app.send://share`); Continoid then shows its Send to chooser (device, Tray,
// optimisation, free space). Nothing is sent from here and nothing is stored. The names below must match
// ShareHandoff in Sources/ContinoidMac/ShareAndServices.swift.

private let pasteboardName = NSPasteboard.Name("com.continoid.app.share")
private let handoffURL = URL(string: "com.continoid.app.send://share")!

final class ShareViewController: NSViewController {
    private var started = false

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        guard !started else { return }
        started = true
        collect { [weak self] files, links, images, texts in
            self?.handOff(files: files, links: links, images: images, texts: texts)
        }
    }

    private func providers() -> [NSItemProvider] {
        (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    }

    private func sharedText() -> [String] {
        (extensionContext?.inputItems as? [NSExtensionItem] ?? []).compactMap { $0.attributedContentText?.string }
            .filter { !$0.isEmpty }
    }

    private func collect(_ done: @escaping ([URL], [URL], [(Data, String)], [String]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        let list = providers()
        var files = Array<URL?>(repeating: nil, count: list.count)
        var links = Array<URL?>(repeating: nil, count: list.count)
        var images = Array<(Data, String)?>(repeating: nil, count: list.count)
        var texts = Array<String?>(repeating: nil, count: list.count)
        let prefixTexts = sharedText()
        for (index, provider) in list.enumerated() {
            group.enter()
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                loadFileURL(from: provider) { url in
                    if let url, url.isFileURL { lock.withLock { files[index] = url } }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { lock.withLock { links[index] = url } }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true } ?? UTType.png.identifier
                provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                    if let data { lock.withLock { images[index] = (data, type) } }
                    group.leave()
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    if let text, !text.isEmpty { lock.withLock { texts[index] = text } }
                    group.leave()
                }
            } else {
                group.leave()
            }
        }
        group.notify(queue: .main) {
            done(files.compactMap { $0 }, links.compactMap { $0 }, images.compactMap { $0 }, prefixTexts + texts.compactMap { $0 })
        }
    }

    private func loadFileURL(from provider: NSItemProvider, completion: @escaping (URL?) -> Void) {
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url, url.isFileURL {
                completion(url)
                return
            }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    completion(url.isFileURL ? url : nil)
                } else if let data = item as? Data {
                    let parsed = URL(dataRepresentation: data, relativeTo: nil)
                        ?? String(data: data, encoding: .utf8).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    completion(parsed?.isFileURL == true ? parsed : nil)
                } else if let text = item as? String, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    completion(url.isFileURL ? url : nil)
                } else {
                    completion(nil)
                }
            }
        }
    }

    /// One kind per hand-off, in Continoid's order: files, else a link, else an image, else text.
    private func handOff(files: [URL], links: [URL], images: [(Data, String)], texts: [String]) {
        let boardName = NSPasteboard.Name("\(pasteboardName.rawValue).\(UUID().uuidString.lowercased())")
        let board = NSPasteboard(name: boardName)
        board.clearContents()
        if !files.isEmpty {
            board.writeObjects(files as [NSURL])
        } else if let link = links.first {
            board.writeObjects([link as NSURL])
        } else if let (data, type) = images.first {
            let utType = UTType(type)
            if utType?.conforms(to: .png) == true {
                board.setData(data, forType: .png)
            } else if utType?.conforms(to: .jpeg) == true {
                board.setData(data, forType: NSPasteboard.PasteboardType("public.jpeg"))
            } else if let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                board.setData(png, forType: .png)
            } else if utType?.conforms(to: .tiff) == true {
                board.setData(data, forType: .tiff)
            } else {
                board.releaseGlobally()
                extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError))
                return
            }
        } else if let text = texts.first {
            board.setString(text, forType: .string)
        } else {
            board.releaseGlobally()
            extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }
        var components = URLComponents(url: handoffURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "board", value: boardName.rawValue)]
        let targetURL = components?.url ?? handoffURL
        NSWorkspace.shared.open(targetURL, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    board.clearContents()
                    board.releaseGlobally()
                    self?.extensionContext?.cancelRequest(withError: error)
                } else {
                    self?.extensionContext?.completeRequest(returningItems: nil)
                }
            }
        }
    }
}
