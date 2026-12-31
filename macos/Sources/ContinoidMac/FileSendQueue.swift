import Foundation

enum ParallelFileSends {
    static let feature = "files_parallel_draft1"
    static let capacity = 4
}

/// Starts items in queue order. An exclusive item (a folder) waits for the active files and runs alone.
struct FileSendQueue<Item> {
    private(set) var activeIDs: [String] = []
    private var exclusiveID: String?
    private var pending: [(id: String, item: Item)] = []

    var currentID: String? { activeIDs.first }
    var pendingIDs: [String] { pending.map(\.id) }
    var isEmpty: Bool { activeIDs.isEmpty && pending.isEmpty }

    mutating func enqueue(id: String, item: Item) {
        guard !activeIDs.contains(id), !pending.contains(where: { $0.id == id }) else { return }
        pending.append((id, item))
    }

    mutating func startNext(capacity: Int = 1, exclusive: (Item) -> Bool = { _ in false }) -> (id: String, item: Item)? {
        guard exclusiveID == nil, activeIDs.count < capacity, let next = pending.first else { return nil }
        if exclusive(next.item) {
            guard activeIDs.isEmpty else { return nil }
            exclusiveID = next.id
        }
        pending.removeFirst()
        activeIDs.append(next.id)
        return next
    }

    /// Marks the current file as done. Returns false when the ID is not the current file.
    @discardableResult
    mutating func finish(id: String) -> Bool {
        guard let index = activeIDs.firstIndex(of: id) else { return false }
        activeIDs.remove(at: index)
        if exclusiveID == id { exclusiveID = nil }
        return true
    }

    /// Removes a file that has not started yet.
    @discardableResult
    mutating func removePending(id: String) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return false }
        pending.remove(at: index)
        return true
    }

    /// Removes every file that has not started yet and returns their IDs in queue order.
    mutating func removeAllPending() -> [String] {
        let ids = pendingIDs
        pending.removeAll()
        return ids
    }

    /// Forgets the current and waiting files and returns their IDs, current file first.
    mutating func removeAll() -> [String] {
        let ids = activeIDs + pendingIDs
        activeIDs.removeAll()
        exclusiveID = nil
        pending.removeAll()
        return ids
    }
}

/// One item of a phone's send queue: a file, or a whole folder (owned by `FolderSender` under the same ID).
enum OutgoingQueueItem: Equatable {
    case file(URL, identity: SendFileIdentity? = nil)
    case folder
}
