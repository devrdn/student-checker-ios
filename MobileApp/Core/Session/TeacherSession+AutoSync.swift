import Foundation

/// The sync loop's bookkeeping; none of it is for the UI.
struct SyncLoop {
    /// The running loop, from the request that started it until it stops; also while it waits to retry.
    var task: Task<Void, Never>?
    /// The loop is waiting to retry, not syncing.
    var isWaiting = false
    /// A sync was asked for while the loop was syncing: it syncs once more, at once, after the current attempt.
    var syncsAgain = false
    /// The next sync pulls every Subject (`requestSync()`), not only those whose pull is due (`PullPolicy`).
    var pullsEverySubject = false
    /// A push failed with a retryable error while the loop was syncing: the loop waits before its next sync.
    var retriesAfterWait = false
    /// The next wait before a retry.
    var delay = TeacherSession.firstRetryDelay
    /// Retries wait and run only in the foreground.
    var isInForeground = true
}

/// Syncing in the background of the UI: at once when asked, and again after a failure that may go away by itself
/// (spec, *Energy and network*): 5 s after it, then twice as long each time up to 5 minutes, in the foreground only.
/// All of it only while the "Sync Automatically" switch is on; off, the app syncs only on the teacher's demand
/// (`syncNow()`, `refreshSubject(_:)`), and a change stays pending on the phone (`commitAndPush`, Push.swift).
extension TeacherSession {
    static let firstRetryDelay = Duration.seconds(5)
    static let longestRetryDelay = Duration.seconds(300)

    /// The "Sync Automatically" switch, on by default and kept in the working copy.
    var syncsAutomatically: Bool { copy.syncsAutomatically }

    /// Off: stops the sync loop, syncing or waiting to retry. On: syncs once. Does nothing when the switch is already
    /// so.
    func setSyncsAutomatically(_ isOn: Bool) {
        guard isOn != copy.syncsAutomatically else { return }
        commit { $0.syncsAutomatically = isOn }
        if isOn {
            requestSync()
        } else {
            stopSyncing()
        }
    }

    /// Syncs every Subject now, pulling each over any network, Low Data Mode included: the teacher has just signed in
    /// or turned the switch on, and waits for the data (`PullPolicy.onDemand`). After a retryable failure
    /// keeps retrying after 5, 10, 20 … 300 s while in the foreground. While a sync runs, the loop syncs once more after
    /// it while the app is in the foreground; a loop waiting to retry syncs at once instead. Does nothing while
    /// automatic sync is off.
    func requestSync() {
        guard syncsAutomatically else { return }
        if syncLoop.task == nil {
            startSyncLoop(waitingFirst: false, pullsEverySubject: true)
        } else if syncLoop.isWaiting {
            // The waiting loop does nothing after its cancelled wait; this one carries on with its delay.
            syncLoop.task?.cancel()
            startSyncLoop(waitingFirst: false, pullsEverySubject: true)
        } else {
            syncLoop.syncsAgain = true
            syncLoop.pullsEverySubject = true
        }
    }

    /// Pushes what is pending and pulls only the Subjects whose pull is due (`PullPolicy.automaticWhenDue`), unless
    /// automatic sync is off; the foreground is recorded either way. Joins a sync already running.
    func appBecameActive() {
        syncLoop.isInForeground = true
        syncWhenDue()
    }

    /// Saves the changes whose save was put off (`commit(savingLater:)`) and cancels a waiting retry. A sync already
    /// running finishes, then the loop stops instead of waiting.
    func appWentToBackground() {
        saveDeferredChanges()
        syncLoop.isInForeground = false
        guard syncLoop.isWaiting else { return }
        syncLoop.task?.cancel()
        syncLoop = SyncLoop(isInForeground: false)
    }

    /// Cancels the sync loop, syncing or waiting, and forgets its bookkeeping; a later request starts a new loop. A sync
    /// it cancels stops at its next request and leaves each Subject's `syncError` and `lastSyncError` as they were.
    func stopSyncing() {
        syncLoop.task?.cancel()
        syncLoop = SyncLoop(isInForeground: syncLoop.isInForeground)
    }

    /// Syncs as `appBecameActive()` does, and the failure before may have been the missing network: the next wait is
    /// the first one again. Joins a sync already running. Does nothing in the background or while automatic sync is
    /// off.
    func networkBecameAvailable() {
        guard syncsAutomatically, syncLoop.isInForeground else { return }
        syncLoop.delay = Self.firstRetryDelay
        syncWhenDue()
    }

    /// Syncs now, pulling only the Subjects whose pull is due. A foreground or a network return brings no work of its
    /// own, so a sync already running serves it and no second one is asked for; a loop waiting to retry syncs at once.
    private func syncWhenDue() {
        guard syncsAutomatically, syncLoop.isInForeground else { return }
        if syncLoop.task == nil {
            startSyncLoop(waitingFirst: false, pullsEverySubject: false)
        } else if syncLoop.isWaiting {
            syncLoop.task?.cancel()
            startSyncLoop(waitingFirst: false, pullsEverySubject: false)
        }
    }

    /// A sync loop runs: syncing, or waiting to retry.
    var isSyncLoopRunning: Bool { syncLoop.task != nil }

    /// After a push that failed with a retryable error: starts the loop with a wait, since the push has just failed.
    /// A loop that is waiting already retries after its wait; one that is syncing waits after its sync, then retries.
    /// Does nothing in the background or while automatic sync is off.
    func startRetrying() {
        guard syncsAutomatically, syncLoop.isInForeground else { return }
        if syncLoop.task == nil {
            startSyncLoop(waitingFirst: true, pullsEverySubject: false)
        } else if !syncLoop.isWaiting {
            syncLoop.retriesAfterWait = true
        }
    }

    static func isRetryable(_ error: any Error) -> Bool {
        (error as? GatewayError)?.isRetryable == true
    }

    /// The failure a sync or push that failed with `error` stores and shows: nil once the current task is cancelled,
    /// whatever the error (its requests may fail in other ways then), since a cancelled sync stores no error. A
    /// `CancellationError` of a task nobody cancelled (a stray `URLError.cancelled`) may go away by itself, so it
    /// counts as `GatewayError.temporarilyUnavailable`. Any other error is itself.
    static func syncFailure(_ error: any Error) -> (any Error)? {
        if Task.isCancelled { return nil }
        if error is CancellationError { return GatewayError.temporarilyUnavailable }
        return error
    }

    /// What `lastSyncError` shows after syncing every Subject: a failure the teacher must fix before one that may go
    /// away by itself, or nil when every Subject synced.
    static func shownFailure(of failures: [any Error]) -> (any Error)? {
        failures.first { !isRetryable($0) } ?? failures.first
    }

    /// Replaces the bookkeeping of any loop before it; a loop started from none starts from the first delay.
    /// A loop that starts with a wait counts as waiting at once, before its task runs, so a request or a move to the
    /// background in the meantime cancels the wait.
    private func startSyncLoop(waitingFirst: Bool, pullsEverySubject: Bool) {
        let delay = syncLoop.task == nil ? Self.firstRetryDelay : syncLoop.delay
        syncLoop = SyncLoop(isWaiting: waitingFirst, pullsEverySubject: pullsEverySubject, isInForeground: syncLoop.isInForeground)
        syncLoop.delay = delay
        syncLoop.task = Task {
            await runSyncLoop(waitingFirst: waitingFirst)
            // A cancelled loop was replaced or stopped by whoever cancelled it, who has reset the bookkeeping.
            guard !Task.isCancelled else { return }
            syncLoop.task = nil
            syncLoop.isWaiting = false
        }
    }

    /// Syncs every Subject, then waits and syncs again while any Subject's failure, or a push that failed during the
    /// sync, is retryable and the app is in the foreground. A request during the sync makes it sync again at once, in
    /// the foreground only. A sync pulls every Subject after `requestSync()`, otherwise only those whose pull is due
    /// (a retry after a wait among them). Ends quietly when cancelled, waiting or syncing.
    private func runSyncLoop(waitingFirst: Bool) async {
        var waits = waitingFirst
        while true {
            if waits {
                // Cancelled before its first wait began: the bookkeeping now belongs to whoever cancelled it.
                guard !Task.isCancelled else { return }
                let delay = syncLoop.delay
                syncLoop.delay = min(delay * 2, Self.longestRetryDelay)
                syncLoop.isWaiting = true
                do {
                    try await sleep(delay)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                syncLoop.isWaiting = false
            }
            syncLoop.syncsAgain = false
            syncLoop.retriesAfterWait = false
            let pulls: PullPolicy = syncLoop.pullsEverySubject ? .onDemand : .automaticWhenDue
            syncLoop.pullsEverySubject = false
            // Stopped while syncing: the bookkeeping now belongs to whoever stopped it, or to a loop started since.
            guard let pass = try? await syncEverySubject(pulling: pulls), !Task.isCancelled else { return }
            lastSyncError = Self.shownFailure(of: pass.standingFailures)
            if pass.failures.isEmpty { syncLoop.delay = Self.firstRetryDelay }
            // One Subject's permanent failure does not stop the retries for another's retryable one. A failure kept by
            // a pull that waited out Low Data Mode is no reason to retry: the retry would only wait it out again.
            let retries = pass.failures.contains(where: Self.isRetryable) || syncLoop.retriesAfterWait
            waits = retries && syncLoop.isInForeground
            if syncLoop.syncsAgain && syncLoop.isInForeground {
                waits = false
            } else if !waits {
                return
            }
        }
    }
}
