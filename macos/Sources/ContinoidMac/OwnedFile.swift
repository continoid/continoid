import Darwin
import Foundation

/// Private files used for local decisions. Validate the opened object before reading any
/// bytes. A FIFO must not block the main thread even when the file was replaced just now.
enum OwnedFile {
    static func open(_ url: URL, limit: Int64) throws -> FileHandle {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), info.st_size <= limit else {
            Darwin.close(fd)
            throw CocoaError(.fileReadNoPermission)
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    static func read(_ url: URL, limit: Int) -> Data? {
        guard let handle = try? open(url, limit: Int64(limit)) else { return nil }
        defer { try? handle.close() }
        do {
            // An empty command is still a command.
            let data = try handle.read(upToCount: limit + 1) ?? Data()
            return data.count <= limit ? data : nil
        } catch { return nil }
    }
}
