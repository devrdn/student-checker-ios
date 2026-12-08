# Plan 3 design: the teacher's screens, Liquid Glass with a fallback

**Status:** approved ("Начинай", 2026-12-08) · **Date:** 2026-12-08
**Calls made after the builder check, not asked:** sync errors per Subject; one pair at a time with a confirmation before replacing it; the sheet prefix is not editable; a new Asked Question starts unmarked (the teacher was offered this and "default to Answered" and answered "start").
**Builds on:** `docs/specs/0001-defense-recording.md` (the spec; its *UI* module and user stories 1–61), `GLOSSARY.md`, `docs/superpowers/plans/plan-3-carry-over.md`.

## Intent

Plans 1 and 2 built everything under the screens: the working copy, sync, the Google Sheets adapter and sign-in. The app still opens on a temporary "Google Sheets Check" screen. Plan 3 gives the teacher the real app the spec describes: pick a **Subject**, start a pair, record **Defenses** one after another standing next to a student, and manage **Students** and **Works**.

The teacher asked for a modern look with Apple's Liquid Glass. They chose: **glass on iOS 26 and later, the ordinary iOS look on iOS 18–25** ("ios26 и откат на обычные"). The mockup they saw is `.superpowers/brainstorm/plan3/design-ios18-vs-ios26.html` (the pair screen and the Defense editor, both looks side by side).

## Goals

- Every screen the spec's *UI* module lists: Subjects, Subject connection, pair setup (Group, Subgroup, Work), the pair's Defense list, the Defense editor (student search, questions, results, grade, note), and Students / Works management.
- Recording a Defense is fast with one hand: the main actions sit at the bottom, within thumb reach; saving returns to the pair's list at once (spec budget: under 100 ms, with the push afterwards).
- On iOS 26+ the app looks like a current Apple app: system bars, toolbars and sheets in Liquid Glass, plus a few custom floating glass controls. On iOS 18–25 the same screens in the standard look, with nothing missing.
- The carry-over items that touch the screens (listed under *Carry-over* below) are done.
- The spec's UI smoke tests exist: launch, set up a pair, record one Defense, against the fake gateway.

## Non-goals

- iPad-specific layouts (sidebar, split view). The iPhone layout runs on iPad as is; iPad comes later.
- Languages other than English (strings go through the String Catalog, as the spec says).
- Sync-engine and adapter hardening that the screens do not need; it goes to Plan 4 (see *Carry-over*).
- Removing the "Google Sheets Check" screen: it stays for the manual checks, in Debug builds only.

## Anti-goals (failure even if it works)

- Glass on content: lists, rows, question cards, search results. Glass is only for controls and navigation floating above the content.
- Two different screen trees per iOS version. One screen, one layout; only the look of a few controls differs.
- Any screen that waits on the network or freezes while syncing.
- Text on glass that is hard to read in a bright classroom.

## Constraints

- Deployment target stays **iOS 18.0**; build with the current SDK (Xcode 27). Swift 6, `MainActor` default isolation, SwiftUI only.
- Built with the iOS 26+ SDK, system components (navigation bars, toolbars, tab bars, sheets, search, menus, alerts) already render Liquid Glass on iOS 26+ and the classic look below. They get no extra styling.
- Glass-only APIs (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `.glassProminent`) require `if #available(iOS 26.0, *)`. iOS 27-only APIs are not used.
- The UI talks only to `TeacherSession` and `GoogleAccount` (through `AppModel`), never to the working copy, the outbox or the gateway.
- English UI; every user-facing string in `Localizable.xcstrings`. Dynamic Type, dark mode, VoiceOver labels, 44 pt touch targets.

## Approaches considered

1. **Raise the deployment target to iOS 26.** Glass everywhere without availability checks; simplest code. Rejected by the teacher: the app should keep working on iOS 18–25.
2. **Stay on iOS 18, no custom glass at all.** System chrome turns glass on iOS 26 for free, everything custom stays plain. Cheapest, but the floating actions (New Defense, + Question) would look out of place next to glass bars.
3. **Stay on iOS 18, custom glass behind one small adapter (chosen).** A handful of view modifiers own every `#available(iOS 26.0, *)` check and pick glass on 26+ or the classic equivalent below. Screens call only the modifiers, so the dual look lives in one file and screens stay single-path.

## Design

### Look-and-feel adapter (one file, `MobileApp/UI/Style/Glass.swift`)

The only place with `#available(iOS 26.0, *)`. Each modifier has a glass branch and a classic branch:

| Modifier | iOS 26+ | iOS 18–25 |
|---|---|---|
| `.primaryActionStyle()` (the one main button of a screen) | `.buttonStyle(.glassProminent)`, capsule | `.buttonStyle(.borderedProminent)`, `.controlSize(.large)` |
| `.secondaryActionStyle()` | `.buttonStyle(.glass)` | `.buttonStyle(.bordered)` |
| `.floatingBar()` (a custom control floating over content) | `.glassEffect(.regular.interactive(), in: .capsule)`, several neighbours in one `GlassEffectContainer` | `.background(.bar, in: .capsule)` plus a hairline |

Rules: at most one tinted (prominent) control per screen; nothing glass sits on glass; text on glass is `.primary`; cards and rows use the system grouped background, never glass or a material.

### Navigation

`NavigationStack` rooted at **Subjects**. At launch, when a pair is in progress (`session.pair != nil`), the stack opens straight on that pair's screen, with the pair's Subject one step back and Subjects behind it.

1. **Subjects** (root). List of Subjects, each showing its spreadsheet state (connected / not connected) and pending-change count. Toolbar: account menu (Sign In / signed-in email and Sign Out; "Google Sheets Check" in Debug builds) and Add Subject. Empty state invites creating the first Subject.
2. **Subject.** Sections: Spreadsheet (connect to a new spreadsheet; connect to an existing one by pasted URL or ID; open in Google Sheets; disconnect). The sheet-name prefix is not editable: the facade already picks the Subject name or none, and the screen shows which sheets the Subject uses, Lists (Students, Works rows with counts), Danger zone (remove from phone; refused with pending changes unless the teacher confirms losing them). Primary action at the bottom: **Start Pair**. Pull to refresh pulls the lists (`syncSubject`). Problems that block the Subject (Summary layout damaged, a renamed sheet, an operation that can never succeed, not signed in) show as a row at the top with a readable message and, where it helps, an action (Sign In, Open Spreadsheet).
3. **Pair setup** (sheet with medium/large detents). Group picker (blank Groups hidden), optional Subgroup picker (only Subgroups of the chosen Group), Work picker (Labs then the Individual Work). Primary action: **Start**.
4. **Pair** (the screen in the mockup). Large title = Work name, subtitle "Subject · Group · Subgroup". List of this pair's Defenses, newest first: student name, Attempt Number, time, and the Summary-style value (grade, or `answered/asked`, or the score average). Tap opens the Defense in the editor; swipe to delete (with confirmation). Toolbar: Sync button with a badge for pending changes (tapping it runs `syncNow`; while syncing it shows progress; an error shows as a banner under the title), menu with End Pair and Open Spreadsheet. Bottom, floating: **New Defense** (primary) and a Search button that opens the editor with the search field focused. Empty state: "Record the first Defense".
5. **Defense editor** (sheet, large detent; full-screen cover is not used so the pair stays visible behind it). Toolbar: Close (glass circle on 26+, "Cancel" below) and Save (prominent). Sections:
   - **Student.** A search field (`.searchable` in the sheet's navigation) with results from the pair's Group or Subgroup first, then the rest of the Subject (`searchStudents`). After picking: name, Group/Subgroup, and previous Defenses of this Work with their Attempt Numbers and values.
   - **Questions.** One row per Asked Question: its text and a segmented control Answered / Half / No / 1–10; choosing 1–10 shows a 1–10 picker for the score. Swipe to remove a question from this Defense.
   - **Grade.** Optional Defense Grade 1–10 as a row of ten tappable chips plus "None".
   - **Note.** Multi-line text field; the hint says each line becomes a bullet.
   - Bottom, floating: **+ Question** bar opening a picker sheet with the Work's Prepared Questions (search, tap to add, swipe to remove a Prepared Question from the bank) and a field to type a new one (saved to the bank on Save, as the spec says).
   - Editing a saved Defense uses the same sheet with Save and a Delete Defense button at the bottom.
   - **A new Asked Question starts unmarked**: none of the segments is selected. Save is allowed with no grade and no note, but needs a Student, at least one Asked Question, and a result on every Asked Question; while something is missing, Save stays tappable and says what is missing (for example "Mark 1 question"), so a forgotten mark never reaches the Journal or the Summary. The unmarked state lives only in the editor's draft; the core's `AnswerResult` is unchanged.
6. **Students** (from Subject). Grouped by Group, then Subgroup, sorted by surname. Add Student (name, Group, optional Subgroup) and Import (paste one name per line, Group, optional Subgroup). Editing names and removing Students stays in the spreadsheet, as the spec says.
7. **Works** (from Subject). Labs in order, then the Individual Work. Add Work (name, kind; the app refuses a second Individual Work with a readable message). Tapping a Work shows its Prepared Questions with add and swipe-to-remove.

### One pair at a time

The core keeps one pair for the whole app, and so does the UI. While a pair runs, the teacher can still open other Subjects and the Students and Works screens. Start Pair on any Subject while a pair runs asks first: "End the pair for <Work> and start a new one?". At launch with a pair in progress the stack is Subjects → that pair's Subject → Pair, so End Pair and Back both land on the pair's Subject.

### Sync and status in the UI

- Pending changes: the Subject's outbox size, shown as the Sync badge (Pair) and in the Subjects list. Zero shows nothing.
- **Sync errors are kept per Subject.** Today `lastSyncError` is one error for the whole app, and any Subject's successful push clears it. Plan 3 adds a per-Subject error to the facade (set when that Subject's push or pull fails, cleared when that Subject syncs cleanly), with facade tests. `lastSyncError` stays for the app-wide state (not signed in, offline). The Subject and Pair screens show their own Subject's error in a banner with a readable message (below). An operation that can never succeed (a Defense whose Student or Work is gone, Plan 2 ruling 6) shows as that Subject's error too.
- Saving, editing or deleting a Defense returns as soon as the change is saved on the phone; the push runs afterwards (carry-over item "facade returns before the push").

### Readable errors

One function maps `GatewayError`, `TeacherSessionError` and `GoogleAccountError` to a short message and an optional action. Examples: offline → "You're offline. Changes will sync when you're back online."; notSignedIn → "Sign in to Google to sync." + Sign In; sheetNotFound(name) → "The sheet "name" is missing. Rename it back in Google Sheets." + Open Spreadsheet; permissionDenied → "You don't have access to this spreadsheet."; summaryLayoutDamaged → "The Summary sheet's layout was changed by hand. Restore it to sync."; hasPendingChanges → shown as the confirmation dialog for removing a Subject.

### Testing

- Screens are not unit-tested (spec). New facade calls the screens need (for example the Groups and Subgroups of a Subject, the pending-change count, the Work list in order) get facade tests in the existing style.
- The error-message mapping gets unit tests (every error case has a message).
- XCUITest smoke tests (spec): launch; set up a pair; record one Defense. They run against the in-memory fake gateway, selected by a launch argument the app reads only in Debug builds, with a seeded Subject.
- The manual checks stay in `docs/manual-checks/google-sheets.md`; a new section covers the screens on a real phone and on an iOS 18 simulator or device for the classic look.

## Carry-over

**Into Plan 3** (they touch the screens or the teacher's experience):
- Facade returns before the push; `recordDefense` after its Subject was removed.
- A 401 leads to Sign In (refresh once, sign out if that fails); sign out only on the named dead-sign-in errors; Sign In shows progress; guard Sign Out during a restore.
- Keep the background flush alive (`beginBackgroundTask`).
- Readable error text; show what blocks a Subject; disable Connect while connecting; hide a blank Group.
- Run housekeeping at launch.
- Fill `Localizable.xcstrings`.
- The UI test's double title lookup goes away with the new smoke tests.
- `stopSyncing()` for the sync loop, called when a Subject is removed or the teacher signs out.

**Into Plan 4** (engine and adapter hardening the screens don't need): the remaining sync-loop windows, the Summary layout cache, the Lab Total shape check (after manual check M6), the working-copy schema version, `newSheet(prefix:)`, the Pull comment, every *Google adapter* item except the 401, every *Fake and tests* item, and the toolchain warning. The carry-over file is updated to say which item went where.

## Left to the builder

- Exact SF Symbols, spacing, and the wording of empty states and hints, within the rules above.
- How view state is held per screen (plain `@State` and small `@Observable` view models are both fine), as long as screens call only `TeacherSession` / `GoogleAccount`.
- The seeded data for the UI tests.
