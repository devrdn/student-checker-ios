# Carry-over into Plan 4 (engine and adapter hardening)

These are the items of `plan-3-carry-over.md` that Plan 3 (the screens) did not need and moved here, grouped as the Plan 3 design's *Carry-over* section groups them, plus the minor findings the Plan 3 task reviews left open. Plan 4 must turn every item below into a task or a step, or record a ruling that drops it.

## Sync engine
- **A retryable failure during a sync skips the wait.** `startRetrying()` in `MobileApp/Core/Session/TeacherSession+AutoSync.swift` sets `syncsAgain` when a loop is syncing, so the loop syncs again at once instead of after the 5 s wait. Make a failed push during a running sync lead to a wait.
- **`syncsAgain` can sync once in the background.** In `runSyncLoop` (`TeacherSession+AutoSync.swift`) a request made during a sync makes the loop sync once more even after `appWentToBackground()`. Honour `syncsAgain` only while `isInForeground`.
- **Cache the Summary layout work.** The Summary layout recomputes `appRows` and `appColumns` at every step, and refill filters every Defense for each cell (`MobileApp/Core/Sync/SummarySheet.swift`, `MobileApp/Core/Domain/SummaryLayout.swift`). Cache both: this runs on the main actor.
- **Lab Total shape check and explicit Lab cells.** `SummaryLayout.isAppLabTotalFormula` accepts any `=IFERROR(AVERAGE(…),"")`, so a teacher's tweaked formula is overwritten (spec line 138 calls it an override), and the formula's range also counts the teacher's own numeric columns between Labs. Narrow the check and build the formula over an explicit list of Lab cells, but only after manual check M6 has recorded the formula text Sheets returns after column changes.
- **Version the working-copy schema.** Add a version to `WorkingCopy` (`MobileApp/Core/WorkingCopy/WorkingCopy.swift`) and decode new fields with `decodeIfPresent`, so an update can read the file an older version saved. (The app already refuses to save over a file it could not read.)
- **`newSheet(prefix:)` builds a dummy connection.** `SheetKind.newSheet(prefix:)` in `MobileApp/Core/Gateway/SheetLayout.swift` makes a `SpreadsheetConnection` with an empty ID only to get a title; move the title rule to a function both can call.
- **Pull's Summary sees a proposed state.** `Pull.swift` builds its `SummarySheet` with a closure that returns the state before it is committed. It is deliberate and was checked against Push's helper; keep it in mind when the pull changes, and add a comment if it moves.

## Google adapter
- **Created sheets keep Group and Subgroup as text.** Give the Group and Subgroup columns a plain-text number format when the adapter creates the sheets (`createSpreadsheet` and `addSheets` in `GoogleSheetsGateway.swift`), so a "21-1" the teacher types by hand stays text.
- **An undecodable answer is retried forever.** A 2xx the adapter cannot decode maps to `.temporarilyUnavailable` (ruled for captive portals), so a real change in Google's JSON would retry every 5 minutes for good. Map a JSON shape error from `sheets.googleapis.com` to `.rejected` instead, or cap the retries.
- **Non-URLError transport errors are unmapped.** `HTTPTransport.swift` and `GoogleSheetsGateway.swift` map only `URLError`; document or map any other error the transport may throw.
- **A non-finite number escapes as `EncodingError`.** A `.number` that is NaN or infinite fails JSON encoding in `GoogleSheetsGateway.swift` and is not a `GatewayError`; map it to `.rejected` or refuse it in the core.
- **Grid counts come from before the POST.** After a batch, `batchUpdate` in `GoogleSheetsGateway.swift` stores row and column counts worked out from the sheet map as it was before the POST, so counts a read stored while the POST was running are overwritten with older ones. Keep the counts a read stored meanwhile.
- **Make the request JSON one-way.** `SheetsJSON.CellFormat`, `SheetsJSON.ColorStyle` and `SheetsJSON.Color` (`MobileApp/Google/SheetsJSON.swift`) are `Codable` with non-optional channels only because `CellData` is also decoded; split the read and write cell types so the write types are `Encodable` only.
- **`GoogleSheetsGateway.swift` is about 500 lines.** Move the batch builders (the `SheetChange` to request translation) into their own file; they are already a seam.

## Fake and tests
- **The fake's reference rewriting differs from Sheets in corner cases.** In `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift`, deleting a column inside a range gives `C3:#REF!` where Sheets shrinks the range; a move can leave an inverted range (`E3:D3`); and the pattern also rewrites `B2` inside `Sheet!A1:B2`. Fix them or document them next to the rewriting code.
- **Test the fake's move rewriting directly** in `MobileAppTests/InMemorySpreadsheetTests.swift`.
- **The fake allows deleting every row** of a sheet, which Sheets refuses; make it throw `.rejected`.
- **The fake traps on a duplicate sheet title** (`precondition` in `InMemorySubjectSpreadsheet.swift`); throw `.rejected` like Sheets.
- **Adapter tests for the ruled branches** in `MobileAppTests/GoogleSheetsGatewayTests.swift`: another 4xx maps to `.rejected(message)`, an undecodable 2xx to `.temporarilyUnavailable`, an empty sheet list sends no request, a 200 without a title, `createSpreadsheet` and `addSheets` answered with 400, a create answer without `spreadsheetId`, and hidden-row or hidden-column indexes outside the grid.
- **Core tests for errors that are not retried** in `MobileAppTests/SyncRetryTests.swift`: a `TeacherSessionError` from a push starts no retry, and a save that fails while the app is in the background starts no retry.
- **Toolchain warning in test output.** `appintentsmetadataprocessor` prints a warning during `xcodebuild test`; it comes from the toolchain, not the project. Recheck after Xcode updates.

## Minor findings left open by the Plan 3 reviews

### Sign-in and account
- **`isBusy` covers restores, and flickers while signed out.** `GoogleAccount.isBusy` counts restores as well as sign-ins, so the account menu shows its "Signing in" progress during the launch restore. While the teacher is signed out, every Sheets request tries a restore (`accessToken()` calls `restoreSignIn()` in `GoogleAccount.swift`), so `isBusy` turns on and off with each request: the account menu briefly becomes a `ProgressView` and can eat a tap. (Signing out is synchronous and never shows it.) Count only interactive sign-ins, or only restores the teacher waits on.
- **A late `tokenWasRejected` can sign out a newer sign-in.** A 401 answered after the teacher signed in again signs out the new sign-in.
- **The forced refresh bypasses Google Sign-In's refresh queue.** `GoogleAccount.refreshedToken(of:)` goes to the AppAuth state directly, beside `GIDSignIn`'s own refresh.
- **Decide on AppAuth and GTMAppAuth as direct dependencies.** `GoogleAccount.swift` imports them though they come only with Google Sign-In (documented at `refreshedToken(of:)`). Decide whether to add them as direct dependencies or keep the documented check on every Google Sign-In update.
- **The 401 resend test checks only the URL.** In `MobileAppTests/GoogleSheetsGatewayTests.swift` it does not check the resent request's method and body.

### Sync errors
- **Removing a Subject while its push runs leaves `lastSyncError = unknownSubject`.**
- **Stopping the loop mid-sync leaves a misleading "busy" banner.** `stopSyncing()` cancels the running sync's task; its requests fail at once with `URLError.cancelled`, which `GoogleSheetsGateway.gatewayError(_:)` maps to `.temporarilyUnavailable`, and `refreshSubject(_:)` keeps that as the Subject's error ("Google Sheets is busy…"). The doc comment of `stopSyncing()` (`TeacherSession+AutoSync.swift`), "A sync already running goes on to its end", is inaccurate for the same reason. Skip `setSyncError` when the sync was cancelled, or map `.cancelled` to `CancellationError`, and fix the comment.
- **`stopSyncing()` in the middle of a sync is untested.**
- **The `BackgroundPushes` test machinery is module-internal.**

### Screens
- **Inline errors in `AddSubjectSheet` and `ConnectExistingSheet` are not cleared on edit.**
- **`AddWorkSheet` shows an "empty name" error** when Return is pressed on an empty field.
- **The Add Student and Import result and error footers are not announced to VoiceOver.**
- **`PairSetupSheet`'s `ErrorBanner` has a no-op action.**
- **The initials circle in `DefenseRow` is a fixed 40 x 40;** use `@ScaledMetric`.
- **The row time uses the device time zone** while date and attempt use the session's.
- **A full swipe-delete snaps back while the confirmation opens.**
- **`AddStudentSheet` has no in-flight guard,** and `addStudent` (`TeacherSession+Lists.swift`) does not skip a Student already in the Group, so a double tap can add the same Student twice.
- **The pair list hides Defenses whose Student a pull removed.** `pairDefenses()` (`TeacherSession+Defenses.swift`) drops them in its `compactMap`; such a Defense stays pending and blocked, and the teacher can neither open nor delete it.

### Editor
- **Delete has no in-flight guard** (a double confirm).
- **In edit mode all questions are `.typed`.** The bank does not tick questions already asked, a duplicate by text is possible, and saving an edited Defense adds back to the Work a question the teacher removed from the bank (the core adds a typed question it does not know). Since the final fix wave a Prepared Question a pull removed while the editor was open is also saved as typed, with the same effect.
- **An unsaved draft disappears when a pull ends the pair.** A pull that finds the pair's Work gone ends the pair (`Pull.swift`); `PairView` then pops its route, which tears down the editor sheet with the draft.
- **`GradePicker` hardcodes `Color.white`.**
- **`subjectID` is recomputed on every body evaluation** in `DefenseEditor`.

### Tests
- **No unit tests for `launchPath(pair:subjects:)`, `spreadsheetID(from:)` and `StudentsView.sections`.**
- **`UserMessageTests` does not assert the excluded cases.**
- **`DefenseRecord.value` needs a comment on `Int(number)`.** `summaryText(of:)` in `TeacherSession+Defenses.swift` turns the Summary number into text with `Int(number)`. That is exact because the number is always whole: a Grade, or `answeredSummary`'s rounded score average. Say so in a comment.
- **A rare out-of-order outcome can be applied in the `waitForPushes()` tests.**
