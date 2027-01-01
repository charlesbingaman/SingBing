import Foundation
import Shared

/// What in the chosen folder is not music. Editable in settings.
public struct ScanRules: Codable, Hashable, Sendable {
    /// Folder names left out wherever they are.
    public var skippedNames: Set<String> = ["Audio Music Apps", "Automatically Add to Music.localized", "Previous Libraries.localized"]
    /// Folders chosen by the user, as paths from the music folder.
    public var skippedPaths: Set<String> = []
    /// A folder that holds one of these is a recording project, so its takes and samples are not songs.
    public var projectTypes: Set<String> = ["sesx", "ses", "als", "ptx", "pts", "cpr", "flp", "rpp", "aup", "aup3", "logic"]
    public init() {}
}

struct FoundFile: Sendable {
    var path: String
    var size: Int64
    var modified: Double
    var inode: Int64
    var folder: String { Self.folder(of: path) }
    var format: String { (path as NSString).pathExtension.lowercased() }
    static func folder(of path: String) -> String { (path as NSString).deletingLastPathComponent }
}

struct Findings: Sendable {
    var songs: [FoundFile] = []
    var covers: [FoundFile] = []
    var unreadable: [String] = []
}

/// Lists the folder. Opens no file and changes nothing.
enum FolderScanner {
    static let decodable: Set<String> = ["mp3", "m4a", "m4b", "aac", "aif", "aiff", "aifc", "wav", "wave", "flac", "alac", "caf"]
    /// Apple Music downloads: single files, and packages for the lossless ones.
    static let protected: Set<String> = ["m4p", "movpkg"]
    static let undecodable: Set<String> = ["wma", "ogg", "oga", "opus", "ape", "wv"]
    static let songTypes = decodable.union(protected).union(undecodable)
    /// What `ArtworkCheck` lets through.
    static let images: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]
    private static let coverNames = ["cover", "folder", "front", "album", "albumart", "artwork"]
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]

    static func access(format: String) -> Track.Access {
        protected.contains(format) ? .protected : undecodable.contains(format) ? .unsupported : .open
    }

    /// - Parameter folders: paths from the root to look into, with everything below them. "" is the root itself.
    static func list(root: URL, folders: [String] = [""], rules: ScanRules) throws -> Findings {
        guard (try? root.checkResourceIsReachable()) == true else { throw LibraryError.folderUnavailable }
        var out = Findings()
        for folder in folders where !isSkipped(folder, root: root, rules: rules) {
            let url = folder.isEmpty ? root : root.appending(path: folder, directoryHint: .isDirectory)
            // A folder that is gone is no error: its songs are missing.
            if !folder.isEmpty, !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { continue }
            walk(url, folder, rules, &out)
        }
        if out.unreadable.contains("") { throw LibraryError.folderUnavailable }
        return out
    }

    /// For a folder that is looked at by itself: do the rules leave out one of the folders above it?
    private static func isSkipped(_ folder: String, root: URL, rules: ScanRules) -> Bool {
        var url = root, path = ""
        for name in folder.split(separator: "/").map(String.init) {
            if holdsProject(url, rules) && !path.isEmpty { return true }
            path = path.isEmpty ? name : path + "/" + name
            if skips(name: name, path: path, rules) { return true }
            url.append(path: name)
        }
        return false
    }

    private static func holdsProject(_ url: URL, _ rules: ScanRules) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? []
        return names.contains { rules.projectTypes.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    private static func skips(name: String, path: String, _ rules: ScanRules) -> Bool {
        if name.hasPrefix(".") || rules.skippedNames.contains(name) || rules.skippedPaths.contains(path) { return true }
        // Bundles such as Logic's library, GarageBand songs or a Photos library.
        return ["bundle", "logicx", "band", "app", "photoslibrary", "fcpbundle", "aplibrary", "musiclibrary", "tvlibrary"]
            .contains((name as NSString).pathExtension.lowercased())
    }

    private static func walk(_ url: URL, _ path: String, _ rules: ScanRules, _ out: inout Findings) {
        let items: [URL]
        do {
            items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: [])
        } catch {
            out.unreadable.append(path)
            return
        }
        // A stray project in the top folder must not hide the whole library.
        if !path.isEmpty, items.contains(where: { rules.projectTypes.contains($0.pathExtension.lowercased()) }) { return }
        var pictures: [FoundFile] = []
        var hasSongs = false
        for item in items {
            let name = item.lastPathComponent
            let itemPath = path.isEmpty ? name : path + "/" + name
            guard !skips(name: name, path: itemPath, rules), let values = try? item.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
            let type = item.pathExtension.lowercased()
            if values.isDirectory == true, type != "movpkg" {
                walk(item, itemPath, rules, &out)
            } else if songTypes.contains(type) || images.contains(type) {
                var info = stat()
                guard lstat(item.path(percentEncoded: false), &info) == 0 else { continue }
                let file = FoundFile(path: itemPath, size: Int64(info.st_size), modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0, inode: Int64(bitPattern: info.st_ino))
                if songTypes.contains(type) { out.songs.append(file); hasSongs = true } else { pictures.append(file) }
            }
        }
        if hasSongs, let cover = cover(among: pictures) { out.covers.append(cover) }
    }

    /// The picture with a usual cover name, or the only one there is.
    private static func cover(among pictures: [FoundFile]) -> FoundFile? {
        func rank(_ file: FoundFile) -> Int {
            let name = ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
            return coverNames.firstIndex { name == $0 } ?? coverNames.firstIndex { name.hasPrefix($0) }.map { $0 + 100 } ?? 1000
        }
        guard let best = pictures.min(by: { (rank($0), $0.path) < (rank($1), $1.path) }) else { return nil }
        return rank(best) < 1000 || pictures.count == 1 ? best : nil
    }
}
