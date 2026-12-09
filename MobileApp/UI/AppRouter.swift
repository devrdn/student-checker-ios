import Foundation
import Observation

/// A screen on the navigation stack, below the Subjects list at its root.
enum Route: Hashable {
    /// The Subject's Group roster.
    case subject(UUID)
    /// One Student of the Subject, with their Defenses on every Work.
    case student(subjectID: UUID, studentID: UUID)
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
}
