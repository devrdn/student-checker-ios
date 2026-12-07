import Foundation

protocol WorkingCopyStore: AnyObject {
    /// `nil` when nothing has been saved yet.
    func load() throws -> WorkingCopy?
    func save(_ copy: WorkingCopy) throws
}

final class InMemoryWorkingCopyStore: WorkingCopyStore {
    private var copy: WorkingCopy?

    func load() throws -> WorkingCopy? { copy }
    func save(_ copy: WorkingCopy) throws { self.copy = copy }
}

final class FileWorkingCopyStore: WorkingCopyStore {
    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func load() throws -> WorkingCopy? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(WorkingCopy.self, from: Data(contentsOf: url))
    }

    func save(_ copy: WorkingCopy) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(copy).write(to: url, options: .atomic)
    }
}
