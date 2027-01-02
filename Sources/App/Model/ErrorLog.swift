import AppKit
import Playback
import Shared

/// What went wrong lately. It is kept on this Mac only, and holds neither the names of songs nor where they lie.
@MainActor @Observable final class ErrorLog {
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        /// The last time, if it happened several times in a row.
        var date: Date
        let title, details: String
        var count = 1
    }
    static let most = 200
    private nonisolated static let file = "errors"
    /// The newest first.
    private(set) var entries: [Entry]
    private let storage: Storage?
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(_ storage: Storage?) {
        self.storage = storage
        entries = storage?.load([Entry].self, Self.file) ?? []
    }

    func add(_ title: String, _ details: String, at date: Date = .now) {
        let details = Self.withoutNames(details)
        if let last = entries.first, last.title == title, last.details == details, date.timeIntervalSince(last.date) < 600 {
            (entries[0].date, entries[0].count) = (date, last.count + 1)
        } else { entries = Array(([Entry(date: date, title: title, details: details)] + entries).prefix(Self.most)) }
        save()
    }
    func add(_ failure: CatalogFailure) {
        add("Apple Music, \(failure.step.rawValue)", failure.details + (failure.triesAgain ? "\nSingBing tried again by itself." : "\nSaid: \(failure.fault.words)"))
    }
    func clear() { entries = []; save() }

    /// macOS puts names of files between curly quotes, and a path goes on to the end of its line.
    static func withoutNames(_ text: String) -> String {
        text.replacing(#/“[^”\n]*”/#, with: "“…”").replacing(#/(file:/|/Users/|/Volumes/|/private/)[^\n]*/#, with: "(a file)")
    }

    /// For a message to whoever can help.
    var text: String {
        let info = Bundle.main.infoDictionary ?? [:], version = [info["CFBundleShortVersionString"], info["CFBundleVersion"]].compactMap { $0 as? String }.joined(separator: " ")
        let head = "SingBing \(version), \(ProcessInfo.processInfo.operatingSystemVersionString)"
        return ([head] + entries.map { "\($0.date.formatted(.iso8601))  \($0.title)\($0.count > 1 ? " (\($0.count) times)" : "")\n\($0.details)" }).joined(separator: "\n\n")
    }
    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func save() {
        guard let storage else { return }
        saving?.cancel()
        saving = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil, let entries = self?.entries else { return }
            try? storage.save(entries, Self.file)
        }
    }
}
