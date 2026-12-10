# Plan 6 carry-over

What Plan 5 (Defenses by Student) leaves for Plan 6: the items parked by the final fix wave, every Minor from the
closing reviews that the fix wave did not fix, and what nobody could verify. One line each; paths are under the
repository root, line numbers as of the residual fixes after the fix wave's re-review.

Sources: `final-review.md` (F), `closing-ux-review.md` (U), `closing-perf-review.md` (P), `fix-wave-rereview.md` (R)
and the "minor (deferred)" lines of `progress.md` (T<n> = Task n), all in
`.superpowers/sdd/2026-12-09-defenses-by-student/`.

## Fixed after the fix wave's re-review (not carried over)

Details in `residual-report.md`. A Low-Data-Mode deferral keeps a failure the teacher must fix and clears one that goes away by itself (R1); a sign-in or turning
sync on pulls over Low Data Mode too (O1); score cells are two lines of five, each at least 44 × 44 pt (R2, was the
"score cell width" line here); the editor offers the new attempt again after an earlier one was opened (M5); the spec
says when a network return during a running sync retries (M3); the None grade chip keeps to the 60 pt cap at AX XXXL
(M6c); a misplaced brace and the AttemptRow placeholder below (M6a, M6b).

## Left by the re-review (R)

- R-M4: the sync line still changes height at accessibility sizes ("All changes synced" 2 lines, "Offline · 2 changes saved on iPhone" 3–4 at AX XXXL), so the roster header moves when the state changes there; below them the longest "Waiting for Google Sheets · N changes saved on iPhone" may be cut on a 375 pt phone. `MobileApp/UI/Common/SyncStatus.swift:61`.
- R (out of scope): turning Low Data Mode off does not start a sync; the watcher reports only unsatisfied → satisfied. `MobileApp/App/NetworkWatcher.swift:19`.

## Parked by ruling

- P-I1 (rest): a saved Defense reads the whole Summary and the ID columns of Students/Journal; read only `Summary!A:A`, `Summary!1:1` and `Journal!A:A` instead (~3 requests and ~20k cells per Defense today). Needs its own design (what the Summary layout knows about the sheet) and manual checks. `MobileApp/Core/Sync/SummarySheet.swift:61`, `MobileApp/Core/Sync/Push.swift:128`.
- U (taps): show the Work's Prepared Questions inline in the editor (the first few as "+" rows under Questions, the bank for the rest): one Prepared Question becomes 4 taps instead of 6. `MobileApp/UI/Defense/DefenseEditor.swift:161`.

## Not verified

- The iOS 18 look (no iOS 18 runtime installed): the classic branches of `MobileApp/UI/Style/Glass.swift:13-80` were read, not seen; manual check S6.
- VoiceOver output (labels read in code only), including the new Answered / Half / No buttons at accessibility sizes: `MobileApp/UI/Defense/QuestionRow.swift:121`.
- A real problem banner on the roster (not signed in, missing sheet, refused access): the fake gateway cannot fail that way from a launch argument. `MobileApp/UI/Subject/SubjectView.swift:106`, `MobileApp/UI/Common/ErrorBanner.swift:1`.
- A small iPhone (SE, 375 pt): no 375 pt simulator is installed. The editor was run on the 390 pt iPhone 17e (score cells 64 × 44 pt there, about 61 pt wide expected at 375 pt); the roster chip grid still needs a look at 375 pt. `MobileApp/UI/Subject/WorkChip.swift:1`.
- At the largest text sizes the delete dialog on the Student screen is a narrow popover that hyphenates its title and button ("At-tempt", "De-fense") and cuts the message: the system draws it; a sheet-style confirmation may read better there. `MobileApp/UI/Student/StudentView.swift:145`.
- Energy, network and SwiftUI cost on a device (Instruments: Energy Log, Network, SwiftUI) after the Part A changes; P's suggested order ends with it.

## Closing UX review (U) Minors not fixed

- U-M2: the pending count counts operations, not Defenses ("7 changes" for three Defenses). `MobileApp/UI/Common/SyncStatus.swift:11-31`, `MobileApp/UI/Subjects/SubjectsView.swift:53-59`.
- U-M4: removing a Prepared Question in Edit mode asks three times (minus, Remove, alert). `MobileApp/UI/Lists/PreparedQuestionsView.swift:42`.
- U-I5 (rest): removing a Prepared Question confirms with a centred alert, not a dialog on its row: a row's `confirmationDialog` does not present when the delete comes from Edit mode's minus button (`.onDelete`), even deferred with a Task. Try again on a later SDK. `MobileApp/UI/Lists/PreparedQuestionsView.swift:125`.
- U-M5: attempt rows on the Student screen have no chevron (the editor's Earlier Attempts rows now do). `MobileApp/UI/Student/StudentView.swift:131`.
- U-M6: "Sync this Student's Defenses first" floats as a lone footer, not tied to Remove Student. `MobileApp/UI/Student/StudentView.swift:206`.
- U-M7: the Student screen shows no sync state for that Student. `MobileApp/UI/Student/StudentView.swift:35`.
- U-M8: a removed Student's screen does not say it is read-only. `MobileApp/UI/Student/StudentView.swift:68`.
- U-M9: search results do not show the Group, so namesakes cannot be told apart. `MobileApp/UI/Subject/RosterRowView.swift:18`.
- U-M10: no haptic on Save (or on a refused Save). `MobileApp/UI/Defense/DefenseEditor.swift:414`.
- U-M11: a long question is typed in a one-line field. `MobileApp/UI/Defense/QuestionBankSheet.swift:33`, `MobileApp/UI/Lists/PreparedQuestionsView.swift:25`.
- U-M12: the bank at half height is cramped at accessibility sizes (`.large` only there). `MobileApp/UI/Defense/QuestionBankSheet.swift:104`.
- U-M13: Add Work, Add Student and Import use text Cancel / Add, the editor uses the close and confirm roles. `MobileApp/UI/Lists/AddWorkSheet.swift:36-42`.
- U-M14: Delete Defense ends 8 pt above the + Question bar; add a bottom content margin. `MobileApp/UI/Defense/DefenseEditor.swift:161`.
- U (deferred table): the Students footer sits after "Removed from the spreadsheet"; move it to the last Group section. `MobileApp/UI/Lists/StudentsView.swift:47-52`.
- U (deferred table) / T10: "Add a Lab first" may flash for one frame before an unlisted Student screen closes (gate on `student != nil`). `MobileApp/UI/Student/StudentView.swift:45`.

## Final review (F) Minors not fixed

- F-m1: the Sync button has no pending count or `accessibilityValue` (the spec says "Sync (with the pending count)"). `MobileApp/UI/Subject/SubjectView.swift:319`.
- F-m2: an attempt row of a graded Defense hides its answered share. `MobileApp/UI/Student/AttemptRow.swift:54-55`.
- F-m3: the Group is written three ways; use `GroupChoice.label` everywhere. `MobileApp/UI/Student/StudentView.swift:196`.
- F-m5 / T10: Remove Student is disabled in context menus without a reason, and not disabled when unconnected. `MobileApp/UI/Subject/RosterRowView.swift:50-52`, `MobileApp/UI/Lists/StudentsView.swift:118-119`.
- F-m6: copy drift: "Enter a Group." vs "Enter a Group first."; `.studentHasPendingChanges` says "Defenses" for a Student with none. `MobileApp/UI/Common/UserMessage.swift:69-72`, `MobileApp/UI/Lists/ImportStudentsSheet.swift:66`.
- F-m7 / P-M5: `pendingStudentIDs` walks the whole outbox per row and per render; hoist it and cache it by the outbox. `MobileApp/UI/Lists/StudentsView.swift:119`, `MobileApp/Core/Session/TeacherSession+Roster.swift:95`.
- F-m8: remembered Groups stay in UserDefaults after Remove from This iPhone. `MobileApp/UI/Subject/SubjectView.swift:398`, `MobileApp/UI/Subject/RosterGroupMemory.swift:21-27`.
- F-m10: shadowing: `index` in Pull, `state` in removeStudent. `MobileApp/Core/Sync/Pull.swift:67`, `MobileApp/Core/Sync/Pull.swift:75`, `MobileApp/Core/Session/TeacherSession+Lists.swift:78`.
- F (longer term): move `StudentWorkIndex` / `StudentWork` next to `SummarySheet` (Sync) instead of the roster file. `MobileApp/Core/Session/TeacherSession+Roster.swift:164-177`.

## Closing performance review (P) Minors not fixed

- P-M1: one observed property re-renders every screen in the stack per commit; cache the roster's latest-Defense index and make `RosterRowView` `Equatable` with IDs instead of closures. `MobileApp/Core/Session/TeacherSession.swift:46`, `MobileApp/Core/Session/TeacherSession+Roster.swift:62-90`.
- P-M2 / T9: `SubjectView.init` reads UserDefaults and builds the Group choices on every init. `MobileApp/UI/Subject/SubjectView.swift:34`.
- P-M3: `groupChoices` is recomputed on every roster render. `MobileApp/Core/Session/TeacherSession+Roster.swift:46`, `MobileApp/Core/Sync/Pull.swift:5-12`.
- P-M4: the editor asks the session the same questions many times per render (`unlisted` per question row). `MobileApp/UI/Defense/DefenseEditor.swift:201`, `MobileApp/Core/Session/TeacherSession+Defenses.swift:40-44`.
- P-M6: while offline the retry loop wakes every 5 minutes in the foreground; end it on `.offline` and wait for the network watcher. `MobileApp/Core/Session/TeacherSession+AutoSync.swift:27`.
- P-M7: a large catch-up sync does quadratic main-actor work (Journal rows search all Defenses); build lookups once per run or lower `maxRunLength`. `MobileApp/Core/Sync/Push.swift:6`, `MobileApp/Core/Session/TeacherSession+Defenses.swift:112-116`.
- P-M8: the working copy is decoded twice at launch on the main thread. `MobileApp/Core/WorkingCopy/WorkingCopyStore.swift:38-42`.
- P-M9: a `Calendar` is made for every date shown. `MobileApp/Core/Domain/DefenseRules.swift:107`, `MobileApp/UI/Student/AttemptRow.swift:78`.

## Deferred minors from the task reviews (progress.md) not fixed above

- T2: `copy()` MARK and a redundant `@MainActor`. `MobileApp/Core/Session/TeacherSession.swift:1`.
- T3: doc wording and repeated snapshot lookups in the roster reads. `MobileApp/Core/Session/TeacherSession+Roster.swift:62`.
- T4 / T5: coverage gaps listed in the Task 4 and Task 5 reviews (removal and sync-switch edge cases). `MobileAppTests/RemovingStudentTests.swift:1`, `MobileAppTests/SyncSwitchTests.swift:1`.
- T6: a forced token refresh can be joined across a sign-out (one caller may get `.notSignedIn` right after signing in). `MobileApp/Google/GoogleAccount.swift:94-96`.
- T7: the `$` swap in range rewriting is untested; whether Sheets echoes a duplicate title's own casing is unverified (manual check M6). `MobileApp/Google/GoogleSheetsGateway.swift:1`.
- T8: `update()` doc comment and the column-reset comment. `MobileApp/Core/Sync/SummarySheet.swift:1`.
- T10: `UITestSeed` comment and code disagree; New Defense keeps a fixed 44 pt minimum height; `AttemptRow.accessibilityText` defended and score branches are untested. `MobileApp/App/UITestSeed.swift:1`, `MobileApp/UI/Student/StudentView.swift:158`, `MobileApp/UI/Student/AttemptRow.swift:94`.
- T11: score and grade sizing logic is still written twice; tapping the chosen score again unmarks the question; no test that a segment and a score clear each other. `MobileApp/UI/Defense/Chips.swift:92`, `MobileApp/UI/Defense/GradePicker.swift:7-16`, `MobileApp/UI/Defense/QuestionRow.swift:49`.
- T12: the Import blank-Group check duplicates `normalizedName`; the bank's `.onDelete` has no `isAsked` guard (`.deleteDisabled` stops it in the UI); "Enter a Group first." sits under the names box. `MobileApp/UI/Lists/ImportStudentsSheet.swift:66`, `MobileApp/UI/Defense/QuestionBankSheet.swift:76`.
- T14: the manual check M6 bullet mixes the Decision 12 results line. `docs/manual-checks/google-sheets.md:17-18`.
