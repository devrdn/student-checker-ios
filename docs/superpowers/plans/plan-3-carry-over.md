# Carry-over into Plan 3 (the app's screens)

These come from the task reviews and the final review of Plan 2 (`2026-12-08-google-sheets-adapter-and-sign-in.md`), from that plan's Carry-over map rows marked "Plan 3", and from the "Plan 3 (UI)" section of `plan-2-carry-over.md`. Plan 3 must turn every item below into a task or a step, or record a ruling that drops it.

## Sync engine
- **A retryable failure during a sync skips the wait.** `startRetrying()` in `MobileApp/Core/Session/TeacherSession+AutoSync.swift` sets `syncsAgain` when a loop is syncing, so the loop syncs again at once instead of after the 5 s wait. Make a failed push during a running sync lead to a wait.
- **`syncsAgain` can sync once in the background.** In `runSyncLoop` (`TeacherSession+AutoSync.swift`) a request made during a sync makes the loop sync once more even after `appWentToBackground()`. Honour `syncsAgain` only while `isInForeground`.
- **The loop holds the session strongly and cannot be stopped.** The loop `Task` in `startSyncLoop` captures `self` strongly, and nothing cancels it. Add a `stopSyncing()` (for sign-out and for removing the session), or capture `self` weakly.
- **Facade returns before the push.** `recordDefense` and the other facade calls in `MobileApp/Core/Session/TeacherSession+Defenses.swift` wait for `commitAndPush`; return once the change is saved and push in the background, so the screen does not wait for the network.
- **`recordDefense` after its Subject was removed.** It throws `.unknownSubject` when the Subject was removed while its push was running (`TeacherSession+Defenses.swift`); return the recorded Defense from the state before the push, or document the error for the UI.
- **Cache the Summary layout work.** The Summary layout recomputes `appRows` and `appColumns` at every step, and refill filters every Defense for each cell (`MobileApp/Core/Sync/SummarySheet.swift`, `MobileApp/Core/Domain/SummaryLayout.swift`). Cache both: this runs on the main actor.
- **Lab Total shape check and explicit Lab cells.** `SummaryLayout.isAppLabTotalFormula` accepts any `=IFERROR(AVERAGE(…),"")`, so a teacher's tweaked formula is overwritten (spec line 138 calls it an override), and the formula's range also counts the teacher's own numeric columns between Labs. Narrow the check and build the formula over an explicit list of Lab cells, but only after manual check M6 has recorded the formula text Sheets returns after column changes.
- **Run housekeeping at launch.** `performHousekeepingIfDue` (`MobileApp/Core/Session/Housekeeping.swift`) is never called by the app; call it from `AppModel` at launch.
- **Version the working-copy schema.** Add a version to `WorkingCopy` (`MobileApp/Core/WorkingCopy/WorkingCopy.swift`) and decode new fields with `decodeIfPresent`, so an update can read the file an older version saved. (The app already refuses to save over a file it could not read.)
- **`newSheet(prefix:)` builds a dummy connection.** `SheetKind.newSheet(prefix:)` in `MobileApp/Core/Gateway/SheetLayout.swift` makes a `SpreadsheetConnection` with an empty ID only to get a title; move the title rule to a function both can call.
- **Pull's Summary sees a proposed state.** `Pull.swift` builds its `SummarySheet` with a closure that returns the state before it is committed. It is deliberate and was checked against Push's helper; keep it in mind when the pull changes, and add a comment if it moves.

## Google adapter
- **A 401 must lead to Sign In.** A Sheets 401 maps to `.notSignedIn` (`MobileApp/Google/GoogleSheetsGateway.swift`), but `GoogleAccount` still reads signed in, so the screen does not offer Sign In. On a 401, force a token refresh once, and sign out if that fails.
- **Created sheets keep Group and Subgroup as text.** Give the Group and Subgroup columns a plain-text number format when the adapter creates the sheets (`createSpreadsheet` and `addSheets` in `GoogleSheetsGateway.swift`), so a "21-1" the teacher types by hand stays text.
- **An undecodable answer is retried forever.** A 2xx the adapter cannot decode maps to `.temporarilyUnavailable` (ruled for captive portals), so a real change in Google's JSON would retry every 5 minutes for good. Map a JSON shape error from `sheets.googleapis.com` to `.rejected` instead, or cap the retries.
- **Non-URLError transport errors are unmapped.** `HTTPTransport.swift` and `GoogleSheetsGateway.swift` map only `URLError`; document or map any other error the transport may throw.
- **A non-finite number escapes as `EncodingError`.** A `.number` that is NaN or infinite fails JSON encoding in `GoogleSheetsGateway.swift` and is not a `GatewayError`; map it to `.rejected` or refuse it in the core.
- **Grid counts come from before the POST.** After a batch, `batchUpdate` in `GoogleSheetsGateway.swift` stores row and column counts worked out from the sheet map as it was before the POST, so counts a read stored while the POST was running are overwritten with older ones. Keep the counts a read stored meanwhile.
- **Make the request JSON one-way.** `SheetsJSON.CellFormat`, `SheetsJSON.ColorStyle` and `SheetsJSON.Color` (`MobileApp/Google/SheetsJSON.swift`) are `Codable` with non-optional channels only because `CellData` is also decoded; split the read and write cell types so the write types are `Encodable` only.
- **`GoogleSheetsGateway.swift` is about 500 lines.** Move the batch builders (the `SheetChange` to request translation) into their own file; they are already a seam.

## Google sign-in
- **Sign out only when Google says the sign-in is dead.** `GoogleAccount.signingOutIfRevoked` (`MobileApp/Google/GoogleAccount.swift`) treats every unclassified refresh error as `.notSignedIn` and signs out, which wipes the keychain. Sign out only on `invalid_grant`, `invalid_client`, `unauthorized_client` or no sign-in in the keychain; map the rest to a retryable error.
- **Sign In waits silently.** `signIn()` waits for a restore in flight, and `accessToken()` waits while Google's page is open (`GoogleAccount.swift`). This is by design; the screen should show progress meanwhile.
- **Sign Out during a restore can be undone.** A `signOut()` while a restore is in flight is followed by the restore's `adopt`, which signs the teacher in again (`GoogleAccount.swift`). It cannot happen from today's screen; guard it before a screen can do it.

## App and UI
- **Keep the background flush alive.** `AppModel.sceneWentToBackground()` (`MobileApp/App/AppModel.swift`) starts `store.flush()` without a background-task assertion, so iOS may suspend the app before the file is written. Wrap it in `UIApplication.beginBackgroundTask`.
- **Fill `Localizable.xcstrings`.** `MobileApp/Localizable.xcstrings` is committed empty; let Xcode extract the screens' strings into it.
- **Readable error text.** `MobileApp/App/SheetCheckView.swift` shows errors with `"\(error)"`; give `GatewayError`, `TeacherSessionError` and `GoogleAccountError` user-facing messages and show those.
- **Show what blocks a Subject.** Show `summaryLayoutDamaged`, a sheet the teacher renamed (`sheetNotFound`), and an operation that is permanently blocked (Plan 2 ruling 6).
- **Disable "connect" while a connection is in progress** on the Subject screen Plan 3 builds.
- **Hide a blank Group** in the Group picker Plan 3 builds.

## Fake and tests
- **The fake's reference rewriting differs from Sheets in corner cases.** In `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift`, deleting a column inside a range gives `C3:#REF!` where Sheets shrinks the range; a move can leave an inverted range (`E3:D3`); and the pattern also rewrites `B2` inside `Sheet!A1:B2`. Fix them or document them next to the rewriting code.
- **Test the fake's move rewriting directly** in `MobileAppTests/InMemorySpreadsheetTests.swift`.
- **The fake allows deleting every row** of a sheet, which Sheets refuses; make it throw `.rejected`.
- **The fake traps on a duplicate sheet title** (`precondition` in `InMemorySubjectSpreadsheet.swift`); throw `.rejected` like Sheets.
- **Adapter tests for the ruled branches** in `MobileAppTests/GoogleSheetsGatewayTests.swift`: another 4xx maps to `.rejected(message)`, an undecodable 2xx to `.temporarilyUnavailable`, an empty sheet list sends no request, a 200 without a title, `createSpreadsheet` and `addSheets` answered with 400, a create answer without `spreadsheetId`, and hidden-row or hidden-column indexes outside the grid.
- **Core tests for errors that are not retried** in `MobileAppTests/SyncRetryTests.swift`: a `TeacherSessionError` from a push starts no retry, and a save that fails while the app is in the background starts no retry.
- **The UI test looks for the title two ways** (the navigation bar text, then the `sheetCheckTitle` identifier) in `MobileAppUITests/MobileAppUITests.swift`; keep one.
- **Toolchain warning in test output.** `appintentsmetadataprocessor` prints a warning during `xcodebuild test`; it comes from the toolchain, not the project. Recheck after Xcode updates.
