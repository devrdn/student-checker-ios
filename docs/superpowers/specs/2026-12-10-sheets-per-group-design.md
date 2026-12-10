# Sheets per Group, styled sheets, question import, sign-in confirmation — design

Amends `docs/specs/0001-defense-recording.md` and Plan 5 (`2026-12-09-defenses-by-student-design.md`). Branch `plan-6-sheets-per-group`, started from the Plan 5 tip.

## Why

The teacher tried Plan 5 against real Google Sheets and found the spreadsheet does not look or work like the journal they keep by hand (reference: `docs/superpowers/references/teacher-sheet-style.webp`, a sheet named `Cloud_Computing_I2402`):

- they keep **one sheet per Group**, named after the Subject and the Group;
- several Subjects can share one spreadsheet, so every sheet the app makes must carry the Subject's name;
- the sheets they look at are styled (dark green header with white bold text and filter arrows, monospace font, borders, alternating rows); the sheets they don't look at should not be in the way;
- questions typed into the spreadsheet were not picked up by the app;
- after signing in, nothing on screen said the sign-in had worked.

## What the teacher decided (their words, translated)

1. After sign-in the app says the sign-in succeeded.
2. Style the spreadsheet like the reference.
3. Each Group is its own sheet. One spreadsheet can hold several Subjects, so sheet names start with the Subject's name. Service sheets are hidden by default.
4. Questions added in Google Sheets were not picked up — find out why and fix it; questions typed there get their IDs from the app.

## Goals

- **Group sheets.** The Summary is no longer one sheet: each Group gets a sheet titled `<Subject>-<Group>` (e.g. `Cloud Computing-I2402`). It holds that Group's Students only, with the same columns the Summary has today minus the Group column (Full Name, one column per Lab, Lab Total, Individual Work). Everything the spec says about the Summary (cell value, note, white background on change, Lab Total formula and override, row order by surname, column order from Works, IDs in a hidden row and column) applies per Group sheet.
- **New Group → new sheet.** When a Student's Group first appears (added in the app, imported, typed in the Students sheet), the next push creates its sheet, styled, visible.
- **Group change → row moves.** When a Student's Group changes, their row leaves the old Group's sheet and is written on the new one from the phone's Defenses (values and notes). Hand-set colours and Final Grades of that row stay behind on the old sheet's deleted row — the spec already says the app owns only the value, note and white background.
- **A Group with no Students left** keeps its sheet (the teacher may have hand-written data there); the app stops writing to it. A Student with no Group goes to `<Subject>-No Group`.
- **Service sheets.** Students, Works, Questions and Journal are titled `<Subject>-Students`, `<Subject>-Works`, `<Subject>-Questions`, `<Subject>-Journal` and created hidden. The teacher can show them from Google Sheets' sheet list.
- **Style** of every Group sheet, applied when the sheet is created and kept when Lab columns are added: header row filled dark green (sample the exact colour from the reference image) with white bold text; a basic filter on the header (the filter arrows); monospace font (Roboto Mono) on the whole sheet; thin borders on the used range; alternating row banding (white / light grey); header row and Full Name column frozen. The app still sets a changed Work cell's background to white (it overrides the banding, as a teacher colour does).
- **Question import works.** Find the real cause with a test that reproduces it before fixing. Make hand-typed questions hard to get wrong: the Questions sheet's visible columns read `Work` and `Text` (not `Work ID`); a Work matches by name ignoring case and extra spaces; rows the app cannot use (unknown Work, empty text) are reported to the teacher on the Prepared Questions screen with the row number and the reason instead of being dropped silently; the Prepared Questions screen gets a "Load from Google Sheets" action that pulls that Subject at once. IDs for hand-typed rows are assigned as today.
- **Sign-in confirmation.** Right after a successful sign-in the Subjects screen shows a short confirmation "Signed in as <email>" that goes away by itself, and the account button shows the signed-in state (filled icon). A failed or cancelled sign-in shows nothing new.

## Non-goals

- Copying the teacher's own column names (`L1`, `#`, `MEC`, `MEC_R`, `LI`) or their single `Student` column format. The app keeps its column set; the look follows the reference. (Teacher can ask later.)
- Google Sheets "Table" objects (`addTable`). Tables restrict inserting columns and typed cells, which the Lab column layout needs; plain formatting + basic filter + banding gives the same look.
- Moving hand-set colours or Final Grades when a Student changes Group.
- Deleting or renaming any sheet the teacher already has.

## Anti-goals

- Never write to, delete, or restyle a sheet the app did not create (the teacher's own `Cloud_Computing_I2402` stays untouched).
- Never lose a Defense or a note: the phone's Defenses remain the source of every Group sheet's values and notes.
- No extra requests on every sync: styling happens at creation and when columns are added, not on every push.

## Existing spreadsheets (migration)

- A Subject connected before this change keeps its existing service sheet titles (the connection remembers them) and its old `Summary` sheet is left as it is; the app stops writing to it and builds the Group sheets on the next sync. Hiding the old service sheets is not done automatically.
- A Subject connected after this change gets the new titles and hidden service sheets.

## Approaches considered

1. **Group sheets alongside a shared engine (chosen).** Keep one Summary layout engine and run it once per Group sheet, with the Group as a filter on Students. Lowest risk: the cell, note and Lab Total rules are reused as they are.
2. **One Summary plus filtered views per Group** (Google Sheets filter views or `QUERY` formulas). No row moving, but filter views are not separate sheets, and formula sheets cannot hold notes or hand colours — rejected: the teacher asked for real sheets.
3. **Sheets "Table" objects per Group.** Exact look of the reference, but tables block column inserts and change how cells are typed — rejected (see non-goals).

## Left to the builder

- Exact Sheets API requests for styling (repeatCell, updateBorders, addBanding, setBasicFilter, updateSheetProperties gridProperties.frozen*), as long as they run only at creation and when columns change.
- How the connection records which titles a Subject uses (old fixed titles vs new prefixed ones) and how Group sheets are found again (by title; a renamed or deleted Group sheet is recreated on the next sync and filled from the phone, with no banner: recreating it is the fix, and the renamed sheet keeps the teacher's data — plan Decision 3).
- How skipped question rows reach the screen.

## Rulings (controller's calls — the teacher may overturn)

- Title separator `-` without spaces, as the teacher wrote `<Предмет-Группа>`; Subject name used as typed.
- All four service sheets hidden, including Questions — the teacher said "service sheets hidden"; they can show Questions from the sheet list to type questions. Cost if wrong: one unhide.
- Group column dropped from Group sheets (it would repeat the sheet's name).
- Monospace font Roboto Mono (available in Google Sheets, matches the reference closely).
- Old `Summary` left in place, not deleted or hidden.
