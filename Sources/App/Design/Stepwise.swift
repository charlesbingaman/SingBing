import Observation
import SwiftUI

/// A tile or a row of a long list, in two steps. First only what is seen of it, which takes a third of the work. Then all that answers the
/// pointer, a finger and the keyboard, one tile with each frame and only while no new ones come. A page with forty covers
/// opens without holding up what moves at that moment, and a list that flies past never builds what nobody can reach.
struct Stepwise<Look: View, Whole: View>: View {
    /// Nothing to wait for: the arrow keys are on it.
    var isUrgent = false
    /// What a click does that comes before the second step.
    let press: () -> Void
    @ViewBuilder let look: () -> Look
    @ViewBuilder let whole: () -> Whole
    @State private var step = Steps.Step()
    var body: some View {
        if isUrgent || step.isWhole { whole() } else {
            look().contentShape(Rectangle()).onTapGesture(perform: press).onAppear { Steps.shared.add(step) }
        }
    }
}

/// Gives the tiles their second step, those that came last first, because they are the ones in view.
@MainActor final class Steps {
    static let shared = Steps()
    @MainActor @Observable final class Step { fileprivate(set) var isWhole = false }
    private struct Waiting { weak var step: Step? }
    private var waiting: [Waiting] = []
    private var last = ContinuousClock.now
    private var work: Task<Void, Never>?

    fileprivate func add(_ step: Step) {
        guard !step.isWhole else { return }
        waiting.append(Waiting(step: step))
        last = .now
        guard work == nil else { return }
        work = Task {
            while !waiting.isEmpty {
                let calm = last + .milliseconds(40)
                if ContinuousClock.now < calm { try? await Task.sleep(until: calm, clock: .continuous); continue }
                while let one = waiting.popLast() { if let step = one.step { step.isWhole = true; break } }
                try? await Task.sleep(for: .milliseconds(8))
            }
            work = nil
        }
    }
}
