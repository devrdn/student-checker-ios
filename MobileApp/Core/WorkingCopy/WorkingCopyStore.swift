import Foundation

protocol WorkingCopyStore: AnyObject {
    /// `nil` when nothing has been saved yet.
    func load() throws -> WorkingCopy?
    /// Returns at once; never blocks the main thread on encoding or disk.
    func save(_ copy: WorkingCopy)
    /// Waits until the latest save has been written; rethrows the error of the last write, if it failed.
    func flush() async throws
}

final class InMemoryWorkingCopyStore: WorkingCopyStore {
    private var copy: WorkingCopy?

    func load() throws -> WorkingCopy? { copy }
    func save(_ copy: WorkingCopy) { self.copy = copy }
    func flush() async throws {}
}

/// Keeps the working copy in one JSON file. Saving encodes and writes the file atomically off the main thread, one
/// write at a time; saves made while a write runs are coalesced into one write of the latest copy.
final class FileWorkingCopyStore: WorkingCopyStore {
    private let url: URL
    /// The latest save not yet handed to a write.
    private var queued: WorkingCopy?
    /// Writes the queued copies until none is left; nil when idle.
    private var writer: Task<Void, Never>?
    private var lastWriteError: (any Error)?

    init(url: URL) {
        self.url = url
    }

    func load() throws -> WorkingCopy? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let copy = try JSONDecoder().decode(WorkingCopy.self, from: Data(contentsOf: url))
        guard copy.version <= WorkingCopy.currentVersion else { throw WorkingCopyError.savedByNewerVersion(copy.version) }
        return copy
    }

    func save(_ copy: WorkingCopy) {
        queued = copy
        guard writer == nil else { return }
        writer = Task { await writeQueued() }
    }

    func flush() async throws {
        while let writer {
            await writer.value
        }
        if let lastWriteError { throw lastWriteError }
    }

    private func writeQueued() async {
        while let copy = queued {
            queued = nil
            do {
                try await Self.write(copy, to: url)
                lastWriteError = nil
            } catch {
                lastWriteError = error
            }
        }
        writer = nil
    }

    @concurrent
    private nonisolated static func write(_ copy: WorkingCopy, to url: URL) async throws {
        let data = try JSONEncoder().encode(copy)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
