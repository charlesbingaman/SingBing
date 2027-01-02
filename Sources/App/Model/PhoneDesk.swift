import Foundation
import Link
import Observation
import Security
import Shared

/// Sharing the library with phones on the home network. Nothing listens before the switch in Settings is on.
@MainActor @Observable final class PhoneDesk {
    enum State: Equatable { case off, starting, on, failed }
    private(set) var state = State.off
    private(set) var phones: [KnownPhone] = []
    /// A phone that wants in, with the digits to compare.
    private(set) var request: PairingDesk.Request?
    /// Allowed here, and the phone hasn't been tapped yet.
    private(set) var hasAllowed = false

    private let storage: Storage
    private let sharing: LibrarySharing
    private let isDemo: Bool
    @ObservationIgnored private var host: LinkHost?
    @ObservationIgnored private var listener: LinkListener?
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// One change after the other, so that quick clicks end where the last one says.
    @ObservationIgnored private var work: Task<Void, Never>?
    nonisolated private static let file = "phones"

    init(storage: Storage, sharing: LibrarySharing, isDemo: Bool) {
        (self.storage, self.sharing, self.isDemo) = (storage, sharing, isDemo)
        phones = storage.load([KnownPhone].self, Self.file) ?? []
    }

    func use(_ isOn: Bool, _ choices: LinkChoices) {
        work = Task { [before = work] in
            await before?.value
            await host?.use(choices)
            if isOn, listener == nil { await start(choices) } else if !isOn { await stop() }
        }
    }

    private func start(_ choices: LinkChoices) async {
        state = .starting
        do {
            // A demo makes a new one each time and leaves the keychain alone.
            let identity = isDemo ? try LinkIdentity() : try Keychain.identity()
            let desk = PairingDesk(certificate: identity.fingerprint, phones: phones) { [storage] in try? storage.save($0, Self.file) }
            let name = Host.current().localizedName ?? "Mac", host = LinkHost(name: name, sharing: sharing, desk: desk, choices: choices), listener = LinkListener(host)
            _ = try await listener.start(identity, name: name)
            (self.host, self.listener, state) = (host, listener, .on)
            let requests = await desk.requests()
            watch = Task { [weak self] in
                for await new in requests {
                    let known = await desk.phones
                    self?.show(new, known)
                }
            }
        } catch { state = .failed }
    }
    private func show(_ new: PairingDesk.Request?, _ known: [KnownPhone]) {
        if new != request { hasAllowed = false }
        (request, phones) = (new, known)
    }

    private func stop() async {
        watch?.cancel()
        await listener?.stop()
        (host, listener, request, state) = (nil, nil, nil, .off)
    }

    func answer(_ allows: Bool) {
        hasAllowed = allows
        if !allows { request = nil }
        Task { [host] in await host?.desk.answer(allows) }
    }

    /// Its key is worth nothing from now on.
    func remove(_ phone: KnownPhone) {
        phones.removeAll { $0.id == phone.id }
        if let host { Task { await host.desk.remove(phone.id) } } else { try? storage.save(phones, Self.file) }
    }

    private enum Keychain {
        static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "SingBing.Link", kSecAttrAccount: "identity"] }
        struct Refused: Error {}
        static func identity() throws -> LinkIdentity {
            var found: CFTypeRef?
            switch SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) {
            case errSecSuccess:
                guard let data = found as? Data else { throw Refused() }
                return try JSONDecoder().decode(LinkIdentity.self, from: data)
            case errSecItemNotFound:
                let new = try LinkIdentity()
                guard SecItemAdd(query.merging([kSecValueData: try JSONEncoder().encode(new), kSecAttrLabel: "SingBing, sharing with iPhone"]) { $1 } as CFDictionary, nil) == errSecSuccess else { throw Refused() }
                return new
            // Anything else, such as a locked keychain, must not replace the Mac's identity: every phone would be a stranger.
            default: throw Refused()
            }
        }
    }
}
