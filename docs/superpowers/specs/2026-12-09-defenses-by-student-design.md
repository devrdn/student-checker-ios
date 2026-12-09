# Defenses by Student: design (Plan 5)

Amends `docs/specs/0001-defense-recording.md` (user stories 21–23 and the UI module). Everything else in that spec still holds.

## Intent

The teacher found the pair concept confusing. "Start Pair" asks for one Group and one Work, the pair's list shows only the Defenses recorded since it started, so starting a new pair makes earlier Defenses "vanish" from the app (they are still in the Journal and Summary), and "End Pair" is a ritual with no purpose for them.

How a class really goes, in the teacher's words: in one class a student may defend Lab 2, then Lab 3, then Lab 6, and then someone comes back to retake Lab 1. Order is arbitrary; any number of Labs per class. So the Work is chosen per Defense, not per class.

What the teacher wants: Defenses for every Lab, visible at any time, per Student; one tap to record the next one; the ability to remove Students and questions in the app; and the app must be comfortable to use.

## Goals

- No pair: no Start Pair, no End Pair, no "since the pair started" filter.
- The Subject screen is the Group roster: every Student of the chosen Group with their state on every Work at a glance.
- One tap from the roster opens a new Defense of that Student on that Work.
- A Student screen shows all their Works, every attempt (date, Attempt Number, value, questions, grade, note), and lets the teacher open, edit or delete any of them.
- Remove a Student from the app.
- Remove a Prepared Question through a visible Edit mode, not only a hidden swipe.
- Fix the UX review's flow problems that fall inside these screens (see "UX review" below).
- Let the teacher turn automatic sync off (see "Automatic sync switch").
- Everything in `docs/superpowers/plans/plan-5-carry-over.md` (the teacher: "Все сделай в plan 5"): the Plan 4 review items (sync, sync tests, fake fidelity, Summary, adapter, screens, editor, docs) and the Lab Total change. The Lab Total change stays gated on the M6 hand check, as that file says: it runs only once the teacher has supplied the M6 results; without them it is the one item left over.

## Closing reviews (the teacher's request)

When every task is done, before the branch is finished, two whole-branch reviews run on the Fable model, and their Critical/Important findings are fixed in the final fix wave:

1. **UX review**: the finished app against iOS UX practice and "comfortable to use during a class": roster, Student screen, editor, deleting, sync states, dark mode, largest Dynamic Type, iOS 18 and iOS 26+ looks, with simulator screenshots.
2. **Performance and battery review**: main-thread work, re-renders of the roster, file saves, timers and retry loops, network use while idle or in the background, network-path watching, and anything that keeps the phone awake or drains the battery; measured where possible (Instruments or the existing performance tests).

## Automatic sync switch

The teacher asked to be able to turn sync off and confirmed this design ("Yes, include it"): a "Sync Automatically" switch in the account menu, on by default, remembered on the phone. Off: the app never pushes or pulls on its own (no sync after a change, at launch, on returning to the foreground or when the network comes back); changes wait in the outbox with the pending count visible, and the Sync button still syncs on demand. Turning it back on syncs once.

## Non-goals

- Removing or renaming Works in the app (still done in the spreadsheet).
- Editing a Student's name or Group in the app (still done in the spreadsheet, story 14).
- Any change to the spreadsheet layout, the Journal row, the Summary cell rules or the sync engine beyond the Student removal.

## Anti-goals

- A roster that is slow or cramped: tap targets under 44 pt, horizontal scrolling inside rows, or a screen that needs zooming to read a value.
- Losing history: removing a Student never deletes their Journal rows; nothing the teacher recorded becomes invisible in the app while the Student is listed.

## Approaches considered

1. **Group roster with a chip per Work (chosen).** Subject screen lists the Group's Students; each row shows one chip per Work with the latest value. Tap a chip → new Defense on that Work; tap the name → Student screen. Matches "Lab 2, 3, 6, then 1 again": each is one tap in the same row. Costs a denser row.
2. **Student-first without chips.** Roster shows names only; the Student screen lists Works with a "New Defense" per Work. Two taps per Defense, and the teacher cannot see the group's progress at a glance.
3. **Work-first (pick a Lab at the top, see who passed it).** Close to the old pair; breaks as soon as students defend different Labs in one class, which is the normal case. Rejected by the teacher's description.

The teacher approved approach 1 ("да, делай так. приложением должно быть удобно пользоваться").

## The design

### Subject screen = Group roster

- Top: a Group menu (Groups from the Students list, plus each Group's Subgroups as "ИП-21 / 1"). The choice is remembered per Subject on the phone (not synced). First open: the first Group in sort order.
- Search field: typing filters by any part of the full name across the whole Subject, the chosen Group's Students first (the existing search ranking, story 25). Clearing it returns to the roster.
- Each row: the Student's full name, then a wrapping row of chips, one per Work in Works-sheet order (Labs, then the Individual Work). A chip shows the Work's name and below it the latest Defense's value (what the Summary cell shows: grade, `answered/asked`, or score), or "—" when there is none. A chip with more than one attempt shows a small attempt count. Chips wrap onto more lines instead of scrolling sideways; each chip is at least 44×44 pt.
- A Student with changes not yet synced shows the existing "waiting to sync" marker.
- Tap a chip → the Defense editor for a new Defense of this Student on this Work (the Student and Work are fixed; the editor's previous-attempts section shows earlier attempts).
- Tap the name (or the row's chevron) → the Student screen.
- Toolbar: Sync (with the pending count), and a More menu with Students, Works, Open in Google Sheets, Disconnect, Remove from This iPhone. An unconnected Subject keeps today's connect screen.
- Empty states: no Students → "Add Students" (opens Add/Import); no Works → "Add a Lab" (opens Add Work).

### Student screen

- Title: the full name; subtitle: Group / Subgroup.
- One section per Work (same order as the chips): each attempt as a row (Attempt N, date, value, grade if any, first line of the note), newest last as in the Journal; a "New Defense" button at the end of each section.
- Tap an attempt → the editor on that saved Defense (edit, or Delete Defense as today).
- Toolbar or bottom: "Remove Student" (destructive, confirmation: the Student leaves the Students sheet and the Summary; their Defenses stay in the Journal).
- **Removed Students** (removed in the app or by hand in the sheet) leave the roster. If the phone still holds Defenses of theirs, Lists → Students ends with a "Removed from the spreadsheet" section listing them; their Student screen is read-only (attempts can be viewed and deleted, not edited or added), as today's "Removed Student" rule says.

### Removing a Student

- New session call `removeStudent(subjectID:studentID:)`. It refuses while the Subject is not connected. It removes the Student from the phone's list and queues a new outbox operation `deleteStudent(studentID)`; push deletes the Student's row from Students (by ID) and their Summary row, exactly as a pull already does for a Student the teacher deleted by hand (story 15). The Student's Defenses stay on the phone and in the Journal, like any removed Student's (existing behavior: shown as "Removed Student", deletable, not editable).
- *Designer's call:* removal is refused while the Student has changes not yet synced ("Sync this Student's Defenses first"), because push builds Journal rows from the listed Student and would otherwise stall on them; the disabled state says why (UX item 9).
- *Designer's call:* the phone keeps a removed Student's name, Group and Subgroup (whether removed in the app or by hand in the sheet and found by a pull) for as long as it holds any of their Defenses, and forgets it with their last Defense. Students removed before this version have no saved name and show as "Removed Student".
- The new outbox case and the saved removed Students change the working-copy file's shape: the file version goes from 1 to 2, so an older build refuses the file with "update the app" instead of failing to decode.

### Prepared Questions

- Prepared Questions list (Works → a Work) and the editor's question bank get an Edit button: in Edit mode each row shows a delete control; deleting still asks "Remove this question from the Work?". Swipe stays as a shortcut.

### Defense editor

- Opened only with a fixed Student and Work (from a chip, from "New Defense" on the Student screen, or on a saved Defense). The Student search inside the editor goes away.
- Title: the Work name; subtitle or header: the Student's name and Group.
- Everything else stays (questions, results, grade, note, previous attempts, Save, Delete Defense).

### Session and storage

- `Pair`, `startPair`, `endPair`, `pairDefenses`, `TeacherSessionError.noPair`, `PairView`, `PairSetupSheet` and the pair's UI tests go away. `recordDefense` takes `subjectID` and `workID` explicitly.
- New read calls for the screens: the roster (Students of a Group or Subgroup with, per Work, the latest value and attempt count) and a Student's Defenses grouped by Work. Both must meet the spec's budgets for a whole semester of Defenses (the roster renders under 50 ms for the reference data set).
- A saved file with a `pair` key still opens; the key is ignored.

### Spec amendments (applied to `0001-defense-recording.md` in the plan)

- Stories 21–23 are replaced by: pick a Group (remembered) and see its Students with their state on every Work; one tap on a Work of a Student starts a Defense; a Student screen with every attempt on every Work.
- New story: remove a Student in the app (Students and Summary row go, Journal stays).
- Story 25: search ranks the chosen Group first (the Group from the roster, not a pair).
- Module "UI": the pair setup and pair Defense list become the Group roster and the Student screen.
- Story 30: removing a Prepared Question is reachable through an Edit mode.

## UX review

A UX review of the Plan 4 build (simulator screenshots plus code; screens it could not open were judged from code) confirmed the pair as the root problem: once the teacher leaves the pair screen nothing leads back, Start Pair empties the list, there is no per-Student view, and a Defense from an earlier class cannot be opened, fixed or deleted (stories 38–39 broken in practice). The roster and Student screen above answer those. Its other findings are adopted as follows (each is a requirement of this plan):

1. **Visible delete everywhere.** Every swipe action also has a visible way: a context menu (long press) on Defense rows, Student rows and question rows; an Edit button with delete controls in Prepared Questions and the question bank; a visible remove button on each asked question in the editor.
2. **Students list rows open the Student screen** (Lists → Students), and the Students screen has "Open in Google Sheets" for edits the app does not do (rename, move Group).
3. **Save with a grade only.** A Defense needs at least one Asked Question **or** a Defense Grade (today it needs a question). The Summary value of a grade-only Defense is its grade (existing rule).
4. **Question bank stays open.** Picking a Prepared Question adds it and marks it as added; the sheet closes with Done. Typing a new question works the same way.
5. **Score 1–10 in one tap.** An Asked Question's score is a row of chips 1–10 (as in the grade picker, smaller), not segment → menu → number. At accessibility text sizes the Answered / Half / No control uses icons with VoiceOver labels so it is not cut off.
6. **Values explain themselves.** A chip's and an attempt row's value carries its meaning: VoiceOver reads "Lab 2, 1.5 of 2 answered, attempt 2" or "grade 8"; on screen a grade is shown distinctly from an `answered/asked` share (e.g. "8" in a filled badge vs "1.5/2" plain).
7. **Offline is calm.** Being offline is one quiet grey line ("Offline · 5 changes saved on iPhone", `icloud.slash`); no red badge on the Sync button (a neutral count is fine); the orange banner stays for real problems only (not signed in, missing sheet, refused access).
8. **Largest Dynamic Type works.** Roster, Student screen and editor stay usable at the largest accessibility size: chips wrap, no floating bar covers content, labels do not hyphenate mid-word (`lineLimit` + scale or icon-only at accessibility sizes).
9. **Disabled things say why.** Empty and disabled states name the missing step ("Add a Lab first", "Connect a spreadsheet first", "Add Students").
10. **Import needs a Group.** Import Students refuses an empty Group (today the Students land in "No Group").

Not adopted: a separate per-Lab screen (the roster chips already show who has not defended a Lab — "—"); editing Works or Student names in the app (non-goals above).

## Left to the builder

- The exact chip look within the Liquid Glass rules (`MobileApp/UI/Style/Glass.swift` is the only place for glass; chips are content, so no glass on them) and the classic iOS 18 look.
- Where the remembered Group is stored on the phone (UserDefaults keyed by Subject ID is fine).
- How the roster computes values without scanning every Defense per row.
