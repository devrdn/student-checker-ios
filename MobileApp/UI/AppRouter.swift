import Foundation
import Observation

/// A screen on the navigation stack, below the Subjects list at its root.
enum Route: Hashable {
    case subject(UUID)
    /// The pair in progress (the app has at most one).
    case pair
    case students(UUID)
    case works(UUID)
    case questions(subjectID: UUID, workID: UUID)
}

/// The app's one navigation stack.
@Observable
final class AppRouter {
    var path: [Route]

    init(path: [Route] = []) {
        self.path = path
    }

    /// The stack at launch: with a pair in progress, that pair's screen, its Subject one step back and Subjects
    /// behind it; otherwise Subjects alone. A pair whose Subject is gone (housekeeping drops it) opens nothing.
    static func launchPath(pair: Pair?, subjects: [Subject]) -> [Route] {
        guard let pair, subjects.contains(where: { $0.id == pair.subjectID }) else { return [] }
        return [.subject(pair.subjectID), .pair]
    }
}
