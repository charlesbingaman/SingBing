import CoreServices
import Foundation

/// Tells which folders changed, from the file system's own events. No timer, no polling.
final class FolderWatcher: Sendable {
    private final class Box: Sendable {
        let report: @Sendable ([String]) -> Void
        let root: String
        init(root: String, report: @escaping @Sendable ([String]) -> Void) { self.root = root; self.report = report }
    }
    private nonisolated(unsafe) let stream: FSEventStreamRef

    /// - Parameter report: gets paths of folders from the root. "" stands for everything.
    init?(root: URL, latency: TimeInterval = 2, report: @escaping @Sendable ([String]) -> Void) {
        // Events name the real path, such as /private/var for /var.
        guard let real = realpath(root.path(percentEncoded: false), nil) else { return nil }
        defer { free(real) }
        let path = String(cString: real)
        let box = Box(root: path, report: report)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: { info in
            info.map { UnsafeRawPointer(Unmanaged<Box>.fromOpaque($0).retain().toOpaque()) }
        }, release: { info in info.map { Unmanaged<Box>.fromOpaque($0).release() } }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, flags, _ in
            guard let info else { return }
            let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
            let names = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            var folders: Set<String> = []
            for (i, name) in names.enumerated() {
                let flag = Int(flags[i])
                if flag & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount) != 0 {
                    folders.insert("")
                } else if let folder = FolderWatcher.folder(toRead: name, root: box.root, isFolder: flag & kFSEventStreamEventFlagItemIsDir != 0) {
                    folders.insert(folder)
                }
            }
            if !folders.isEmpty { box.report(FolderWatcher.outermost(folders)) }
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               latency, FSEventStreamCreateFlags(flags)) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "SingBing.FolderWatcher", qos: .utility))
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
            return nil
        }
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    /// The Music app writes its own database in the same place all the time. Only songs, pictures and folders count.
    static func folder(toRead path: String, root: String, isFolder: Bool) -> String? {
        guard path.hasPrefix(root + "/") else { return path == root && isFolder ? "" : nil }
        let inner = String(path.dropFirst(root.count + 1))
        let parts = inner.split(separator: "/").map(String.init)
        if let package = parts.firstIndex(where: { $0.lowercased().hasSuffix(".movpkg") }) { return parts[..<package].joined(separator: "/") }
        if parts.contains(where: { $0.hasPrefix(".") || $0.hasSuffix(".musiclibrary") || $0.hasSuffix(".bundle") }) { return nil }
        if isFolder { return inner }
        let type = (inner as NSString).pathExtension.lowercased()
        return FolderScanner.songTypes.contains(type) || FolderScanner.images.contains(type) ? FoundFile.folder(of: inner) : nil
    }

    static func outermost(_ folders: Set<String>) -> [String] {
        if folders.contains("") { return [""] }
        return folders.filter { f in !folders.contains { $0 != f && f.hasPrefix($0 + "/") } }.sorted()
    }
}
