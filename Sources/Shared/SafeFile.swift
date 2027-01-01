import Foundation

public enum SafeFileError: Error, Equatable { case cannotOpen(Int32), notARegularFile, outsideFolder, tooLarge, cannotRead(Int32) }

/// Reads files that somebody else made. Never writes.
public enum SafeFile {
    /// Opens a regular file for reading. Links, pipes and devices are refused, and so is a file
    /// whose real place is outside `folder`. The handle closes itself.
    public static func open(_ url: URL, within folder: URL? = nil) throws -> FileHandle {
        // NONBLOCK: opening a pipe would otherwise wait forever.
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw SafeFileError.cannotOpen(errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw SafeFileError.notARegularFile }
        if let folder {
            var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { throw SafeFileError.outsideFolder }
            let real = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
            guard let root = realPath(folder), contains(real, in: root) else { throw SafeFileError.outsideFolder }
        }
        return handle
    }

    /// The whole file, if it is no larger than `limit`.
    public static func read(_ url: URL, limit: Int, within folder: URL? = nil) throws -> Data {
        let handle = try open(url, within: folder)
        let limit = min(max(limit, 0), 1 << 32)
        var data = Data()
        // Counted while reading: a file can grow after its size was asked for.
        while let part = try handle.read(upToCount: min(1 << 20, limit + 1 - data.count)), !part.isEmpty {
            data.append(part)
            if data.count > limit { throw SafeFileError.tooLarge }
        }
        return data
    }

    /// Whether `url` is `folder` or inside it, after following links.
    public static func isInside(_ url: URL, _ folder: URL) -> Bool {
        guard let root = realPath(folder) else { return false }
        // The file itself may not exist yet, its nearest existing folder decides.
        var parent = url.standardizedFileURL
        var missing: [String] = []
        while realPath(parent) == nil, parent.path != "/" {
            missing.insert(parent.lastPathComponent, at: 0)
            parent.deleteLastPathComponent()
        }
        guard let real = realPath(parent) else { return false }
        return contains(([real == "/" ? "" : real] + missing).joined(separator: "/"), in: root)
    }

    private static func contains(_ path: String, in root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }

    private static func realPath(_ url: URL) -> String? {
        guard let pointer = Darwin.realpath(url.path, nil) else { return nil }
        defer { free(pointer) }
        return String(cString: pointer)
    }
}
