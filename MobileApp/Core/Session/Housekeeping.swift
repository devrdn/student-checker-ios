import Foundation

/// The automatic cleanup at app launch, at most once every 24 hours: leftover temporary and cached files, and local
/// data that belongs to no Subject. Defenses of existing Subjects are never removed: they are the source of Summary
/// notes and Attempt Numbers.
extension TeacherSession {
    /// Empties the two directories (keeping the directories themselves) and drops a pair whose Subject is gone, unless
    /// the last cleanup was less than 24 hours ago. A last cleanup in the future (the clock was set back) counts as due.
    func performHousekeepingIfDue(temporaryDirectory: URL, cachesDirectory: URL) async {
        let startedAt = now()
        if let last = copy.lastHousekeeping, (0..<24 * 60 * 60).contains(startedAt.timeIntervalSince(last)) { return }
        await Self.removeContents(of: [temporaryDirectory, cachesDirectory])
        commit { copy in
            if let pair = copy.pair, !copy.subjects.contains(where: { $0.subject.id == pair.subjectID }) {
                copy.pair = nil
            }
            copy.lastHousekeeping = startedAt
        }
    }

    /// Deletes every item inside the directories, off the main thread. An item that cannot be deleted is left for
    /// the next cleanup.
    @concurrent
    private nonisolated static func removeContents(of directories: [URL]) async {
        let fileManager = FileManager.default
        for directory in directories {
            let items = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
