import Foundation
import MusicKit

/// Why Apple Music can't play a song, in words that say what to do about it.
public enum CatalogFault: Error, Equatable, Sendable {
    case unknown, notFound, notAllowed, noSubscription, unreadable, offline, noAnswer
    /// Nobody is signed in to Apple Music on this Mac, or its terms wait to be read.
    case signedOut
    /// Apple's service refuses or fails.
    case busy
    /// Apple's player has the song and doesn't begin it.
    case notStarted

    init(_ error: any Error) {
        if let known = error as? CatalogFault { self = known; return }
        if let token = error as? MusicTokenRequestError {
            self = switch token {
            case .permissionDenied: .notAllowed
            case .userNotSignedIn, .userTokenRevoked, .privacyAcknowledgementRequired: .signedOut
            default: .busy
            }
            return
        }
        if let subscription = error as? MusicSubscription.Error {
            self = switch subscription { case .permissionDenied: .notAllowed; case .privacyAcknowledgementRequired: .signedOut; default: .busy }
            return
        }
        if let answer = error as? MusicDataRequest.Error { self = answer.status == 404 ? .notFound : .busy; return }
        switch CatalogTrouble(error) { case .offline: self = .offline; return; case .notAllowed: self = .notAllowed; return; case .notFound: self = .notFound; return; case .noAnswer: break }
        for one in Self.chain(error) where one.domain == "MPErrorDomain" {
            switch one.code {
            case 1: self = .notAllowed; return
            case 2: self = .noSubscription; return
            case 3: self = .offline; return
            case 4: self = .notFound; return
            case 7: self = .noAnswer; return
            default: break
            }
        }
        self = error is DecodingError ? .busy : .notStarted
    }

    /// Every other song of Apple Music would fail in the same way.
    public var isForAll: Bool { switch self { case .notAllowed, .noSubscription, .offline, .signedOut: true; case .unknown, .notFound, .unreadable, .noAnswer, .busy, .notStarted: false } }
    /// Often over after a second, so that another try is worth it.
    var isShort: Bool { switch self { case .offline, .busy, .notStarted: true; case .unknown, .notFound, .notAllowed, .noSubscription, .unreadable, .noAnswer, .signedOut: false } }
    public var words: String {
        switch self {
        case .unknown: "The song isn't in the library any more."
        case .notFound: "Apple Music doesn't have this song any more."
        case .notAllowed: "SingBing may not use Apple Music. You can allow it in System Settings, under Privacy & Security, Media & Apple Music."
        case .unreadable: "Apple Music didn't give the songs of a playlist."
        case .offline: "Apple Music needs the internet."
        case .noAnswer: "Apple Music did not answer."
        case .noSubscription: "This song needs an Apple Music subscription."
        case .signedOut: "Apple Music isn't ready on this Mac. Open Apple's Music app once and sign in."
        case .busy: "Apple Music has a problem right now. It often passes in a few minutes."
        case .notStarted: "Apple's player couldn't start it."
        }
    }

    /// An error and those inside of it, the outer one first.
    static func chain(_ error: any Error) -> [NSError] {
        var all = [error as NSError]
        while all.count < 5, let next = all.last?.userInfo[NSUnderlyingErrorKey] as? NSError { all.append(next) }
        return all
    }
}

/// One try that failed, for the error log. It never holds the name of a song.
public struct CatalogFailure: Sendable, Equatable {
    public enum Step: String, Sendable { case finding = "looking up a song", loading = "loading a song", starting = "starting a song", following = "lining up the next song" }
    public let step: Step
    public let fault: CatalogFault
    /// What the Mac and Apple said, with their numbers.
    public let details: String
    /// It tries once more by itself.
    public let triesAgain: Bool

    init(_ error: any Error, _ step: Step, triesAgain: Bool) {
        (self.step, self.fault, self.triesAgain) = (step, CatalogFault(error), triesAgain)
        if error is CatalogFault { details = fault.words; return }
        if let answer = error as? MusicDataRequest.Error { details = "Apple answered \(answer.status), code \(answer.code): \(answer.title)"; return }
        details = CatalogFault.chain(error).map { "\($0.domain) \($0.code): \($0.userInfo[NSDebugDescriptionErrorKey] as? String ?? $0.localizedDescription)" }.joined(separator: "\n")
    }
}
