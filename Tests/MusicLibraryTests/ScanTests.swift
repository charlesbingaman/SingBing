import Foundation
import Testing
@testable import MusicLibrary

@Suite struct ScanTests {
    /// They once waited for each other forever, at full speed.
    @Test(.timeLimit(.minutes(1))) func threeScansAtOnceFinish() async throws {
        let place = try await Place()
        for number in 1...6 { try place.wav("Album/\(number).wav") }
        let library = place.library
        async let one = library.scan()
        async let two = library.scan()
        async let three = library.scan(folders: ["Album"])
        let added = try await [one.added, two.added, three.added]
        // Each song is read once, by whichever came first.
        #expect(added.sorted() == [0, 0, 6])
        #expect(try await library.tracks().count == 6)
        // And none is left waiting: the next one starts at once.
        #expect(try await library.scan().added == 0)
    }
}
