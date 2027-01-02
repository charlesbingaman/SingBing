import Testing
@testable import SingBing

extension OneApp {
    /// The arrow keys belong to the list that was clicked last.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct ListFocusTests {
        @Test func aClickInTheLibraryTakesTheKeys() async throws {
            let app = try await AppTests.app(), songs = Array(app.index.all.values.prefix(4)), old = app.picks.songs
            defer { app.picks.offer(old) { _ in }; ListFocus.shared.isOn = false; Keyboard.shared.isUsed = false }
            app.picks.offer(songs) { _ in }
            ListFocus.shared.isOn = true
            let taken = ListFocus.shared.taken
            app.picks.stand(on: songs[1].id)
            #expect(!ListFocus.shared.isOn && ListFocus.shared.taken == taken + 1)
            #expect(app.picks.step(1, extends: false) && app.picks.cursor == songs[1].id)
            #expect(Keyboard.shared.isUsed, "Then the ring is seen")
            Keyboard.shared.see(nil)
            #expect(!Keyboard.shared.isUsed, "A press of the mouse ends it")
        }
    }
}
