import Foundation

/// How a phone and a Mac get to know each other. The phone first sends a sealed promise of its random value, and opens
/// it only when it has the Mac's. Both then work out six digits from both values and the Mac's certificate. Somebody in
/// between has another certificate, so the two screens differ, and the promise keeps them from trying until they don't.
public enum Pairing {
    public struct Begin: Codable, Sendable { public var phone: String; public var promise: Data }
    public struct Begun: Codable, Sendable { public var attempt: Data; public var random: Data; public var mac: String }
    public struct Open: Codable, Sendable { public var attempt: Data; public var random: Data }
    public struct Confirm: Codable, Sendable { public var attempt: Data; public var matches: Bool }
    public enum State: String, Codable, Sendable { case waiting, allowed, refused }
    public struct Result: Codable, Sendable { public var state: State; public var token: Data? }

    public static func promise(_ random: Data, certificate: Data) -> Data { Secret.hash(Data("SingBing promise".utf8), random, certificate) }
    /// - Parameter certificate: the fingerprint that this side knows: the Mac its own, the phone the one it was shown.
    public static func digits(phone: Data, mac: Data, certificate: Data) -> String {
        let hash = Secret.hash(Data("SingBing digits".utf8), phone, mac, certificate)
        let number = hash.prefix(8).reduce(0 as UInt64) { $0 << 8 | UInt64($1) } % 1_000_000
        return String(format: "%06d", Int(number))
    }
}

/// A phone that may ask. The Mac keeps only a hash of its key.
public struct KnownPhone: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var key: Data
    public var since: Date
}

/// The Mac's side of pairing. One attempt at a time, 60 seconds for each, and only a few before it takes a rest.
public actor PairingDesk {
    public struct Request: Sendable, Equatable { public let phone: String, digits: String; public init(phone: String, digits: String) { (self.phone, self.digits) = (phone, digits) } }
    enum Fault: Error { case busy, tooMany, unknown }
    private struct Attempt {
        let id: Data, phone: String, promise: Data, mac: Data, ends: Date
        var digits: String?
        var phoneSays = false, macSays: Bool?
    }
    private let certificate: Data
    private let now: @Sendable () -> Date
    private let save: @Sendable ([KnownPhone]) -> Void
    private var attempt: Attempt?
    private var starts: [Date] = []
    public private(set) var phones: [KnownPhone]
    private var listeners: [UUID: AsyncStream<Request?>.Continuation] = [:]
    public static let lasts = 60.0
    static let most = 5, within = 600.0

    public init(certificate: Data, phones: [KnownPhone], now: @escaping @Sendable () -> Date = { Date() }, save: @escaping @Sendable ([KnownPhone]) -> Void) {
        (self.certificate, self.phones, self.now, self.save) = (certificate, phones, now, save)
    }

    /// What the Mac should show: a phone with its digits, or nil to close the sheet.
    public func requests() -> AsyncStream<Request?> {
        let id = UUID(), (stream, listener) = AsyncStream<Request?>.makeStream()
        listeners[id] = listener
        // Whoever asks late still hears of a phone that is waiting.
        if let shown { listener.yield(shown) }
        listener.onTermination = { [weak self] _ in Task { await self?.drop(id) } }
        return stream
    }
    private func drop(_ id: UUID) { listeners[id] = nil }
    private var shown: Request? { attempt.flatMap { one in one.digits.map { Request(phone: one.phone, digits: $0) } } }
    private func tell() {
        for listener in listeners.values { listener.yield(shown) }
    }

    private func current(_ id: Data) throws -> Attempt {
        guard let attempt, attempt.ends > now(), Secret.equal(attempt.id, id) else { throw Fault.unknown }
        return attempt
    }

    func begin(_ message: Pairing.Begin, mac name: String) throws -> Pairing.Begun {
        let time = now()
        starts.removeAll { time.timeIntervalSince($0) > Self.within }
        if let attempt, attempt.ends > time { throw Fault.busy }
        guard starts.count < Self.most else { throw Fault.tooMany }
        guard message.promise.count == 32 else { throw Fault.unknown }
        starts.append(time)
        let new = Attempt(id: Secret.random(16), phone: Self.plain(message.phone), promise: message.promise, mac: Secret.random(), ends: time.addingTimeInterval(Self.lasts))
        attempt = new
        // The Mac's sheet closes by itself when the time is over.
        Task { [weak self] in try? await Task.sleep(for: .seconds(Self.lasts)); await self?.expire(new.id) }
        return .init(attempt: new.id, random: new.mac, mac: name)
    }

    private func expire(_ id: Data) { if attempt?.id == id { attempt = nil; tell() } }

    func open(_ message: Pairing.Open) throws {
        var one = try current(message.attempt)
        // Only once, and only what was promised. Anything else ends the attempt.
        guard one.digits == nil, message.random.count == 32, Secret.equal(Pairing.promise(message.random, certificate: certificate), one.promise) else { attempt = nil; tell(); throw Fault.unknown }
        one.digits = Pairing.digits(phone: message.random, mac: one.mac, certificate: certificate)
        attempt = one
        tell()
    }

    func confirm(_ message: Pairing.Confirm) throws {
        guard try current(message.attempt).digits != nil else { throw Fault.unknown }
        if message.matches { attempt?.phoneSays = true } else { attempt = nil; tell() }
    }

    /// Somebody tapped "Allow this iPhone" or "Don't allow" on the Mac.
    public func answer(_ allows: Bool) {
        guard let one = attempt, one.digits != nil, one.ends > now() else { attempt = nil; return tell() }
        attempt?.macSays = allows
    }

    /// The phone asks until both have tapped. The key is given out once.
    func result(_ id: Data) throws -> Pairing.Result {
        let one = try current(id)
        if one.macSays == false { attempt = nil; tell(); return .init(state: .refused, token: nil) }
        guard one.phoneSays, one.macSays == true else { return .init(state: .waiting, token: nil) }
        let token = Secret.random()
        phones.append(KnownPhone(id: UUID(), name: one.phone, key: Secret.hash(token), since: now()))
        save(phones)
        attempt = nil
        starts = []
        tell()
        return .init(state: .allowed, token: token)
    }

    public func remove(_ id: UUID) { phones.removeAll { $0.id == id }; save(phones) }

    func knows(_ token: Data) -> Bool {
        let key = Secret.hash(token)
        return phones.reduce(false) { Secret.equal($1.key, key) || $0 }
    }

    /// The name is shown on the Mac, so it is one short line.
    private static func plain(_ name: String) -> String {
        let line = String(String.UnicodeScalarView(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) && $0.properties.generalCategory != .format })).trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "iPhone" : String(line.prefix(40))
    }
}
