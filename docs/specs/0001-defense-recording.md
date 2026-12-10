---
title: Record Defenses on the phone and keep the Subject Spreadsheet up to date
status: ready-for-agent
---

## Problem Statement

A teacher examines students orally on their **Works** (**Labs** and an **Individual Work**). During a pair they walk between desks, ask each **Student** several questions, and keep track of who answered what. Today this lives in their head, on paper, or is typed straight into a Google spreadsheet on a laptop: slow, easy to lose, and hard to do while standing next to a student. Afterwards they want one place where every **Student**'s state on every **Work** is visible, with the history of each **Defense**, so they can set **Final Grades** calmly at the computer.

## Solution

An iPhone/iPad app (English UI) in which the teacher opens a **Subject**, picks a **Group** (remembered between launches) and sees its **Students** with their state on every **Work**. One tap on a **Work** of a **Student** starts a **Defense**; the **Work** is chosen per **Defense**, not per pair. In the editor the teacher picks **Prepared Questions** or writes new ones, marks each **Answer Result**, and optionally gives a **Defense Grade** 1–10 and a **Defense Note**; a **Grade** alone is enough to save. A **Student** screen lists every attempt on every **Work**. The teacher can also remove a **Student** in the app. The app works without a network and syncs when it can.

Each **Subject** is connected to a **Subject Spreadsheet** in the teacher's own Google account, which is the master copy (see ADR 0001). The app creates the sheets it needs, reads the lists of **Students**, **Works** and **Prepared Questions** from it, writes every **Defense** to the **Journal**, and keeps one sheet per **Group** up to date: each **Work** cell shows the latest **Defense**, the cell note holds the full history, and a new **Defense** turns the cell white so the teacher knows to review it and set the **Final Grade** and colour by hand.

## User Stories

### Connecting a Subject to Google

1. As a teacher, I want to sign in with my Google account in the app, so that the app can read and write my spreadsheets.
1a. As a teacher, I want the app to say my sign-in worked, so that I know syncing can start.
2. As a teacher, I want to create a **Subject** in the app by name, so that I can start recording **Defenses** for it.
3. As a teacher, I want to connect a **Subject** to a new Google spreadsheet the app creates for me, so that I don't have to prepare anything by hand.
4. As a teacher, I want to connect a **Subject** to an existing spreadsheet of mine, using its own sheets inside it, so that several **Subjects** can live in one spreadsheet.
5. As a teacher, I want the app to create the **Students**, **Works**, **Questions** and **Journal** sheets, hidden, and a visible sheet per **Group** with the right columns, so that I never have to set up the layout myself and see only the **Group** sheets. A new spreadsheet opens on `<Subject>-No Group`.
6. As a teacher sharing one spreadsheet between **Subjects**, I want every sheet of a **Subject** titled with the **Subject** name (`<Subject>-Students`, `<Subject>-Works`, `<Subject>-Questions`, `<Subject>-Journal`, `<Subject>-<Group>`), so that they don't clash. A **Subject** connected before keeps the titles its sheets have, and they stay visible (hiding them is left to the teacher).
7. As a teacher, I want to open the connected spreadsheet from the app, so that I can jump to it quickly.
8. As a teacher, I want to disconnect a **Subject** from its spreadsheet without deleting the spreadsheet, so that I can reconnect or switch later.

### Lists: Students, Groups, Works, Prepared Questions

9. As a teacher, I want to type or paste **Students** into the **Students** sheet on my computer and have the app pick them up, so that I can manage lists where it's comfortable.
10. As a teacher, I want to add a single **Student** in the app with full name, **Group** and optional **Subgroup**, so that I can add a newcomer during a pair.
11. As a teacher, I want to paste a list of full names (one per line) into the app for a chosen **Group** and optional **Subgroup**, so that I can import a whole group at once.
12. As a teacher, I want **Groups** and **Subgroups** to come from the **Students** list itself, so that I don't maintain a separate list of them.
13. As a teacher, I want **Students** sorted by surname (the first word of the full name), so that lists match my paper journal.
14. As a teacher, I want to fix a typo in a **Student**'s name or move them to another **Group** in the spreadsheet without breaking their recorded **Defenses**, so that I can keep the list tidy.
15. As a teacher, I want a **Student** I removed from the **Students** sheet to disappear from search and from the **Student**'s **Group** sheet while their **Defenses** stay in the **Journal**, so that history is never lost.
15a. As a teacher, I want to remove a **Student** in the app, so that their row leaves the **Students** sheet and the **Student**'s **Group** sheet while their **Defenses** stay in the **Journal**.
16. As a teacher, I want to add **Works** in the spreadsheet or in the app with a name and a kind (**Lab** or **Individual Work**), so that I can define what students defend.
17. As a teacher, I want the order of **Labs** in the **Group** sheets to follow the order in the **Works** sheet, so that I control the column order.
18. As a teacher, I want the app to refuse a second **Individual Work** in a **Subject**, so that the **Group** sheet layout stays as I expect.
19. As a teacher, I want to write **Prepared Questions** for a **Work** in the spreadsheet or in the app, so that I can pick them quickly during a **Defense**.
20. As a teacher, I want rows I add by hand in the spreadsheet (without an ID) to be recognised and given IDs by the app, so that I don't have to invent IDs.
20a. As a teacher, I want questions I typed in the spreadsheet that the app cannot use listed on the Prepared Questions screen with their row and the reason, and a way to load the spreadsheet at once.

### Group roster and the Student screen

21. As a teacher, I want to pick a **Group** (and have it remembered) and see its **Students** with their state on every **Work**, so that I see at a glance who has defended what.
22. As a teacher, I want one tap on a **Work** of a **Student** to start a **Defense** of that **Student** on that **Work**, so that I can go to the next student immediately.
23. As a teacher, I want a **Student** screen with every attempt on every **Work**, so that I can review, fix or delete any earlier **Defense**.

### Recording a Defense

24. As a teacher, I want to find a **Student** by typing any part of their full name, so that I can pick them in seconds.
25. As a teacher, I want search results from the **Group** chosen on the roster first and then the rest of the **Subject**, so that a student who came with another group can still be found.
26. As a teacher, I want to see, next to the chosen **Student**, their previous **Defenses** of this **Work** with their **Attempt Numbers**, so that I know it's a retake and what happened before.
27. As a teacher, I want to add an **Asked Question** by picking a **Prepared Question** of the **Work**, so that I don't retype common questions.
28. As a teacher, I want to add an **Asked Question** by typing my own text, so that I can ask anything.
29. As a teacher, I want a question I typed myself to be saved to the **Work**'s **Prepared Questions** automatically, so that my bank grows without extra effort.
30. As a teacher, I want to remove a **Prepared Question** I don't need any more, through an Edit mode as well as a swipe, so that the bank stays clean.
31. As a teacher, I want to mark each **Asked Question** as answered, half answered or not answered with one tap, so that marking is fast.
32. As a teacher, I want to give an **Asked Question** a score from 1 to 10 instead of a status when I need more precision, so that I can grade nuance.
33. As a teacher, I want to ask as many questions as I like (four, five or more) in one **Defense**, so that I'm not limited.
34. As a teacher, I want to optionally give a **Defense Grade** from 1 to 10 for the whole **Defense**, so that I can record my overall judgement.
35. As a teacher, I want to write an optional **Defense Note** where each line becomes a bullet, so that I can jot several short remarks.
36. As a teacher, I want to save a **Defense** with a **Defense Grade** alone, without any **Asked Question**, and even without a **Defense Note**, so that I'm never forced to fill everything.
37. As a teacher, I want every **Defense** of the same **Student** on the same **Work** kept separately with an **Attempt Number**, so that retakes don't erase history.
38. As a teacher, I want to open a saved **Defense** and change its results, grade or note, so that I can fix mistakes.
39. As a teacher, I want to delete a **Defense** recorded by mistake, so that it disappears from the **Journal** and the **Student**'s **Group** sheet.

### Offline and sync

40. As a teacher, I want to record **Defenses** with no network, so that bad Wi-Fi in the classroom doesn't stop me.
41. As a teacher, I want everything recorded offline to reach the spreadsheet automatically once the network is back, unless I turned automatic sync off, so that I don't have to remember to sync.
42. As a teacher, I want to see whether there are changes not yet in the spreadsheet, so that I know when it's safe to close the app or switch phones.
43. As a teacher, I want to pull the latest lists from the spreadsheet on demand, so that edits I made on my computer show up right away.
44. As a teacher, I want a failed sync to retry without duplicating rows, so that the **Journal** stays correct.

44a. As a teacher, I want to turn automatic sync off and sync only when I tap Sync, so that the app uses the network only when I say so.

### What lands in the spreadsheet

45. As a teacher, I want every **Defense** written as one row in the **Journal**, with date, **Student**, **Group**, **Work**, **Attempt Number**, **Defense Grade**, answered count, **Asked Questions** with results and **Defense Note**, so that I have the full record.
46. As a teacher, I want each **Group** sheet to list its **Students** as rows sorted by surname with **Labs** as columns, then the **Lab Total**, then the **Individual Work**, so that I see the whole picture at a glance.
47. As a teacher, I want a **Group** sheet cell to show the **Defense Grade** of the latest **Defense** when there is one, so that the cell shows my judgement.
48. As a teacher, I want a **Group** sheet cell without a **Defense Grade** to show answered over asked (half counts as 0.5, e.g. "1.5/3") when all **Answer Results** are statuses, so that I see how the student did.
49. As a teacher, I want a **Group** sheet cell without a **Defense Grade** to show the rounded average of the **Asked Questions** when any of them has a score (answered = 10, half = 5, not answered = 1), so that mixed marking still gives one number.
50. As a teacher, I want a **Group** sheet cell with no **Defense** to stay empty, so that blanks mean "not defended".
51. As a teacher, I want the note of a **Group** sheet cell to list every **Defense** of that **Student** on that **Work**, newest first, with date, attempt, grade or answered count, questions with results, and comments, so that I can review the history without opening the **Journal**.
52. As a teacher, I want the app to set a **Group** sheet cell's background to white whenever a new **Defense** changes it, so that I can see which cells need my review.
53. As a teacher, I want the app never to colour cells otherwise, so that colours I set by hand while giving **Final Grades** are mine.
54. As a teacher, I want the **Lab Total** to be the average of the **Lab** cells that hold a number, so that I get an overall lab result automatically.
55. As a teacher, I want the app to leave a **Lab Total** cell alone after I've typed my own value over it, so that my override sticks.
56. As a teacher, I want all service text in the spreadsheet (sheet names, headers, note labels) in English, so that it matches the app.

### Speed, battery and storage

57. As a teacher, I want the app to open and react instantly even with a whole semester of **Defenses** on the phone, so that it never slows me down during a pair.
58. As a teacher, I want syncing to happen quietly in the background, without freezing the screen or draining the battery, so that I can keep recording while it runs.
59. As a teacher, I want the app to take little space on my phone, so that it doesn't compete with my photos and other apps.
60. As a teacher, I want to remove a **Subject** from the phone when the course is over, while its spreadsheet stays untouched, so that old data doesn't pile up.
61. As a teacher, I want temporary data the app no longer needs to be cleaned up automatically, so that I never have to think about it.

## Implementation Decisions

- **Platform.** One SwiftUI app for iPhone and iPad (adaptive layout, iPhone first), iOS 18+, Swift 6 with `MainActor` default isolation. English UI; all user-facing strings go through a String Catalog so another language can be added later. Installed personally via Xcode for now; App Store publishing is out of scope.
- **Architecture: master copy in Google Sheets, no backend** (ADR 0001). The phone keeps a working copy plus an outbox of pending spreadsheet changes.
- **Modules.**
  - *Domain*: plain value types for **Subject**, **Student**, **Work** (kind: Lab or Individual), **Prepared Question**, **Defense**, **Asked Question**, **Answer Result** (answered / half / notAnswered / score 1–10). Pure rules: **Attempt Number** assignment, **Summary** cell value, **Summary** cell note text, student search ranking, surname sort. No I/O.
  - *Working copy*: on-device persistence of the lists pulled from each **Subject Spreadsheet**, the **Defenses** recorded on the phone, and the outbox. Survives app restarts.
  - *Subject Spreadsheet gateway*: the only boundary to Google. One protocol with eight operations, each one request (creating a spreadsheet and adding sheets send the look of their *Group sheets* in one more request; Google refusing it leaves those sheets plain and the operation still succeeds): create a spreadsheet with its sheets; give the URL of a spreadsheet (no request); read a spreadsheet's title and sheet titles; add sheets, all or none; read the displayed rows of several sheets; read every cell of several sheets as content, formulas as formulas, a missing sheet as none; read one column of several sheets; apply a batch of changes (insert, delete or move rows and columns, write a row, write a cell with its note and background), all or none. The production implementation talks to the Google Sheets API v4 over HTTPS with the user's OAuth token; tests use an in-memory fake that can also simulate being offline.
  - *Google sign-in*: Google Sign-In for iOS, scope for Google Sheets read/write. The teacher creates their own OAuth client in Google Cloud for now (personal install, test-user mode).
  - *Sync engine*: pushes the outbox in order and pulls lists. Every outbox operation is idempotent, keyed by the stable IDs of the rows it touches, so retries never duplicate rows. While automatic sync is on (the default), push runs when the network comes back, when a **Defense** is saved, and on demand, and pull runs on app start, on entering a **Subject**, and on demand. With automatic sync turned off, push and pull run only on demand; changes wait in the outbox. A sync the app starts on its own when it returns to the foreground, when the network comes back, or as a retry pulls a **Subject** only when the **Subject** has pending changes, its last sync failed, or its last pull is at least 5 minutes old (the time of the last pull is kept in memory, per **Subject**); the Sync button, pull to refresh, connecting, signing in and turning automatic sync on always pull every **Subject**. A network return while the app is in the background does nothing, and a foreground or network return during a running sync joins it instead of starting another. A network return that joins a running sync resets the backoff: if that sync fails in a way that may go away by itself (offline, Google busy), its retry comes after the first wait (5 s), not at once.
  - *Teacher session facade*: the single API the UI uses and the tests drive: list and create **Subjects**, connect a **Subject** to a spreadsheet (new, or existing with a name prefix), read the roster of a **Group** (each **Student**'s latest value on every **Work**) and a **Student**'s **Defenses** by **Work**, search **Students**, add, import and remove **Students**, add **Works** and **Prepared Questions**, record / edit / delete a **Defense** on a given **Subject** and **Work**, report pending changes, turn automatic sync on or off, sync now, remove a **Subject** from the phone.
  - *UI*: screens for Subjects, Subject connection, the Group roster (Students with a chip per **Work**), the **Student** screen (every attempt), the Defense editor (questions, results, grade, note; **Student** and **Work** fixed), and Students / Works / Prepared Questions management.
- **Spreadsheet layout** (created by the app; every sheet title starts with the **Subject** name and `-`, so **Subjects** can share a spreadsheet):
  - *Service sheets*: `<Subject>-Students`, `<Subject>-Works`, `<Subject>-Questions` and `<Subject>-Journal`, created hidden; the teacher shows one from Google Sheets' sheet list (for example the Questions sheet, to type questions). A new spreadsheet opens on the visible, empty `<Subject>-No Group` sheet, since Google refuses a spreadsheet whose every sheet is hidden. Connecting to an existing spreadsheet reuses the **Subject**'s four `<Subject>-…` sheets when they are there and adds the missing ones, hidden. A **Subject** connected before (working copy version 2 or older) keeps its titles: `Students`, `Works`, `Questions`, `Journal` in the spreadsheet the app made for it, or `<Subject> - Students` and the rest in a shared one; the app leaves them visible. A **Group** sheet whose title would equal a service sheet's (a **Group** named `Students`) gets ` (Group)` added.
  - *Students*: hidden ID, Full Name, Group, Subgroup.
  - *Works*: hidden ID, Name, Kind (`Lab` / `Individual`). Row order is the column order of **Labs** in the *Group sheets*. At most one `Individual` row.
  - *Questions*: hidden ID, Work (the Work's name or ID; the app writes its ID), Text.
  - *Journal*: one row per **Defense**: Defense ID (hidden), Date, Student ID (hidden), Student, Group, Subgroup, Work, Attempt, Grade, Answered, Questions (each question with its result, one per line), Comments.
  - *Group sheets*: one per **Group**, titled `<Subject>-<Group>` (`<Subject>-No Group` for **Students** without one): Full Name, one column per **Lab**, **Lab Total**, **Individual Work**. Each holds that **Group**'s **Students** only, by surname from row 3, with their IDs in the hidden column A and the **Works**' IDs in the hidden row 1. **Groups** whose titles differ only in case share one sheet. Known limit: the `-` separator lets two **Subjects** of one spreadsheet name the same sheet (**Subject** `A-B` with **Group** `C`, and **Subject** `A` with **Group** `B-C`, both `A-B-C`); the app does not detect it, and each **Subject**'s sync removes the other's rows and **Work** columns there (rows come back from the phones, colours and **Final Grades** set by hand do not), so such names should be avoided. A **Subject** connected before the *Group sheets* keeps its old *Summary* sheet, which the app no longer writes, deletes or hides.
  - *Group sheet style* (sampled from the teacher's own journal): header fill `#356854`, header text white (`#FFFFFF`) bold, band colours `#FFFFFF` / `#F6F8FA`, thin solid borders `#B7B7B7`, font `Roboto Mono` on the whole sheet, basic filter from the header row, frozen 2 columns (hidden ID + Full Name) from creation and 2 rows (hidden ID row + header) while the sheet has a row below them (Google refuses to freeze every visible row: the rows are frozen with the first Student row and unfrozen before the last row below the header is deleted). Banding and filter run from the header row and are open to the right and downwards. The look goes in a request of its own, right after the sheet is made, so a look Google refuses never stops a sheet from being made or a sync from going on: the sheet stays plain but is filled as usual. Only *Group sheets* the app creates are styled: never a service sheet, the old *Summary* or a sheet of the teacher's.
  - *Group change*: when a **Student**'s **Group** changes, their row leaves the old **Group**'s sheet and is written on the new one from the phone's **Defenses** (values and notes); colours and **Final Grades** set by hand on the old row stay behind.
  - *A Group with no Students left* keeps its sheet, since the teacher may have written there by hand; the app deletes the rows of the **Students** who left and stops writing to it. A *Group sheet* that was renamed or deleted by hand is made again on the next sync and filled from the phone's **Defenses**; the renamed one is left alone. A sheet of the teacher's own that has a *Group sheet*'s title is never written: sync stops and names it.
- **IDs.** Every **Student**, **Work**, **Prepared Question** and **Defense** has a stable UUID stored in a hidden column. Rows the teacher added by hand without an ID get one assigned and written back on the next pull. Everything the phone records refers to IDs, never names, so renames and group moves in the spreadsheet are safe.
- **Removed Students.** A **Student** whose row disappeared from *Students* (removed in the app or by hand in the sheet) is dropped from search and the roster, and their row on their **Group** sheet is removed; their **Journal** rows stay. The phone keeps the removed **Student**'s name, **Group** and **Subgroup** for as long as it holds any of their **Defenses**, and forgets them with the last one; their attempts open read-only (view and delete). The app refuses to remove a **Student** who has changes not yet synced ("Sync this Student's Defenses first", or "Sync this Student first" when they have no **Defenses**).
- **Attempt Number** is the 1-based position of a **Defense** among the **Defenses** of the same **Student** and **Work**, ordered by date. Deleting a **Defense** renumbers the remaining ones.
- **Group sheet cell value** for a **Student** × **Work**, from the latest **Defense**:
  1. it has a **Defense Grade** → that grade;
  2. otherwise, every **Answer Result** is a status → `answered/asked`, with half counting 0.5 (e.g. `1.5/3`);
  3. otherwise (some score present) → round(average), mapping answered = 10, half = 5, not answered = 1;
  4. no **Defense** → empty.
- **Group sheet cell note**: one block per **Defense**, newest first, blocks separated by a line:
  ```
  Date: 2026-09-15
  Attempt: 2
  Grade: 7            (or: Answered: 1.5/3)
  Questions:
  • <question text> — answered | half | not answered | <score>
  Comments:
  • <each line of the Defense Note>
  ```
  Empty sections are omitted.
- **Cell ownership.** Whenever a **Defense** is saved, edited or deleted, the app rewrites that cell of the **Student**'s **Group** sheet (value and note) and sets its background to white. If no **Defense** remains, it clears value and note and leaves the background as is. It never touches any other formatting of a cell. A changed cell's white background shows over the banding, as a colour the teacher sets does. The app sets a *Group sheet*'s look (*Group sheet style*) when it creates the sheet, and applies its font, header fill and text, and borders again in the same request whenever it adds rows or columns to it; saving a **Defense** never restyles. **Final Grades** and colours are set by the teacher by hand.
- **Lab Total** is an average formula over the row's **Lab** cells, ignoring cells that don't hold a number. The app writes it when it creates a row on the **Student**'s **Group** sheet and doesn't write it again if the cell no longer holds the app's formula (the teacher's override).
- **Prepared Questions.** A question typed during a **Defense** is always added to that **Work**'s **Prepared Questions**.
- **Student search**: case-insensitive match on any word of the full name; results from the selected **Group** (or **Subgroup**) first, then the rest of the **Subject**; within each part, sorted by surname.
- **Dates** come from an injected clock and are written as `YYYY-MM-DD`.
- **Device footprint.** Reference data set for every budget below: one **Subject** with 500 **Students**, 30 **Works** and 3000 **Defenses**, on the oldest iPhone that runs iOS 18.
  - *Responsiveness*: the main thread never waits on the network or on file I/O. Spreadsheet calls are async; saving the working copy (encode and atomic write) runs off the main thread and is coalesced, with at most one save in flight and the latest state winning. Budgets: cold start to the first usable screen under 1 s; **Student** search results under 50 ms per keystroke; saving a **Defense** returns to the previous screen under 100 ms; the roster renders under 50 ms, with the push happening afterwards.
  - *Energy and network*: no polling, timers or background refresh. Sync runs only on the triggers listed under *Sync engine*, one at a time; those triggers and the retries below apply while automatic sync is on, and with it off sync runs only on demand. After a failed sync the app retries with exponential backoff (5 s, doubling, capped at 5 min) only while it is in the foreground, and stops retrying in the background. The production gateway batches its Sheets API writes, so saving one **Defense** costs a small fixed number of requests no matter how many **Students** the **Subject** has. Every request asks for compact JSON (`prettyPrint=false`). In Low Data Mode the pulls the app starts on its own when it returns to the foreground, when the network comes back or as a retry are not sent (the next due trigger tries again; no error is shown for it. An earlier failure the teacher must fix, such as a missing sheet, stays shown, since the pull learnt nothing about it; one that goes away by itself, such as Offline, is cleared, since iOS reported a network); pushes, the Sync button, pull to refresh, connecting, signing in and turning automatic sync on still go over any network, since the teacher has just asked for the data. The working copy is written only when a change altered it (a pull that found nothing new writes nothing), and removing pushed operations from the outbox is written with the next save or on the way to the background: if the app is killed before that, the operations are pushed again, which is harmless because pushes write by ID.
  - *Storage*: the only persistent data is the working copy (lists, **Defenses**, outbox, removed **Students**' names, the automatic-sync switch) in one file in Application Support. HTTP responses are never cached on disk (ephemeral URL session). For the reference data set the working copy stays under 2 MB.
  - *Removing a Subject from the phone* deletes its local data (lists, **Defenses**, outbox) and leaves its spreadsheet untouched. If the **Subject** has pending changes, the app refuses unless the teacher explicitly confirms losing them.
  - *Automatic cleanup* runs at app launch, at most once every 24 hours. It deletes leftover files in the app's temporary and Caches directories and drops local data that belongs to no existing **Subject**. **Defenses** of existing **Subjects** are never deleted automatically, because they are the source of **Summary** notes and **Attempt Numbers** (the **Journal** is not read back).

## Testing Decisions

- **One seam.** Tests drive the *teacher session facade* against an in-memory fake **Subject Spreadsheet** (with an "offline" switch) and a fixed clock. They assert only what the teacher could observe: what the facade returns (search results, pending-change count, a Defense's Attempt Number) and what ends up in the fake spreadsheet (Journal rows, Summary cell values, notes, backgrounds, Lab Total formula). No test reaches into the working copy, the outbox or domain helpers directly.
- **Good test** = a short teacher scenario, for example: "record a Defense with two answered and one half question while offline; nothing reaches the spreadsheet; go online and sync; the Journal has one row and the Summary cell shows `2.5/3` with a white background and a one-block note". Tests must not depend on internal type names or call order.
- **Scenarios to cover**: Summary value rules (grade, all statuses, mixed scores, empty); note history ordering and format; Attempt Numbers across retakes and after a delete; edit and delete rewriting the Summary cell; white background on change and no other formatting touched; Lab Total written once and left alone after an override; search ranking (Group first, then Subject); renaming and moving a Student in the spreadsheet; removing a Student; IDs assigned to hand-added rows; offline recording, sync, and a retried push not duplicating rows; questions typed on the spot added to Prepared Questions; shared spreadsheet with prefixed sheets; refusing a second Individual Work; removing a Subject from the phone (spreadsheet untouched, refused with pending changes unless confirmed); automatic cleanup dropping orphaned data but keeping existing Subjects' Defenses.
- **Performance tests**: a small set of measured tests on the reference data set (search per keystroke, saving a Defense, loading the working copy at start) with the budgets from *Device footprint* as limits, run on the simulator as a regression guard; the budgets themselves are confirmed by hand on a real device with Instruments.
- **Not unit-tested against Google**: the real Sheets API and sign-in are checked by hand against a scratch spreadsheet; the adapter's request translation is tested against a stub transport. Screen layout is not unit-tested either. UI gets a couple of XCUITest smoke tests: launch, record one Defense from the roster against the fake gateway, open the Student screen.
- **Prior art**: the project template's Swift Testing unit target and XCTest UI target; new tests follow the same frameworks.

## Out of Scope

- App Store / TestFlight distribution and Google's OAuth app verification.
- Any backend or sharing data between teachers; a student-facing app.
- The app colouring cells by thresholds, or computing **Final Grades**.
- Per-**Student** topics, deadlines, or more than one **Individual Work** per **Subject**.
- Adapting to arbitrary existing spreadsheet layouts; exporting to CSV/Excel (Google Sheets already exports).
- Languages other than English; Android.

## Further Notes

- The Xcode project is still named `MobileApp` with bundle ID `com.example.mobileapp`; renaming it to Student Checker fits naturally before implementation starts.
- The teacher has to create a Google Cloud project with an iOS OAuth client and add themselves as a test user before sign-in works; a guided walkthrough (e.g. the `wizard` skill) would help.
- With a free Apple ID a personal install expires after 7 days; a paid developer account lasts a year and enables TestFlight later.
- Vocabulary: see `GLOSSARY.md`. Architecture rationale: `docs/adr/0001-google-sheet-is-the-master-copy.md`.
