# Google Sheets: checking by hand

Use a scratch Google account or a spreadsheet you can throw away. Every step names what you do and what you should see. The app's "Google Sheets Check" screen has the buttons. In Debug builds it opens from the account menu (the person icon at the top left of the Subjects list), as "Google Sheets Check", in a sheet. The section "Screens" at the end checks the real screens.

- **M1: Sign in.** Tap "Sign In with Google". The consent screen asks for access to Google Sheets. After you accept, the screen shows "Signed in as" and your email.
- **M2: Run Check.** Tap "Run Check". The new spreadsheet has exactly Students, Works, Questions, Journal and Summary, and no "Sheet1". Column A is hidden in every sheet, column C too in the Journal, and row 1 in the Summary.
- **M3: Text stays text.** `21-1` and `1/3` show as typed, left-aligned (text), not as dates.
  - Type `21-1` by hand into the Group of a row the app added, and of a row you added in Sheets: both stay text.
  - Type a grade by hand into a Summary Work column the app added: it is a number and Lab Total counts it.
  - A row the app appends carries the previous row's data validation (for example a dropdown), as rows Sheets inserts do.
- **M4: Summary values.**
  - Ivanova on Lab 1 shows `1.5/2`; Petrov on Lab 1 shows `8`; both cells are white.
  - Ivanova's note has one block with "Questions:" and "Comments:" bullets.
  - The Lab Total is a formula.
- **M5: Hand colours survive.** Colour Petrov's Summary row red by hand, then tap "Add Student". Aaronson's new row (sorted first) is not red, and Petrov's row is still red.
- **M6: Add Lab.** Tap "Add Lab". A "Lab 3" column appears before Lab Total, and every Lab Total formula is now `=IFERROR(AVERAGE(<Lab 1>:<Lab 3>),"")`.
  - Write down the formula text the sheet shows; it is the evidence for the Lab Total item of Plan 5 (see `docs/superpowers/plans/plan-5-carry-over.md`, Step 6). Record it in one line starting `- **M6 results.**`, followed by one formula text per action of Step 6, in order (after the formula typed in H3, after inserting the column at E, after deleting the column of the original F3, after moving the column of D3 two places right, and after inserting a column inside the range formula). Task 13 of Plan 5 checks for that line and stops without it. No one has run this check yet, so the line does not exist.
  - Experiments with the Decision 12 sheet rules (Plan 5, Task 7), same line or a line `- **Decision 12 results.**`: shrink a range to one column (delete a column inside `C3:D3`) and move a range end (move the column holding the end of a range), and write down the range text Sheets shows each time. Also try adding a sheet whose title differs from an existing one only in case, and write down whether Sheets' rejection message echoes the new title's own casing (unverified).
  - Type a number over one Lab Total, tap "Add Lab" again, and check that the typed number stays.
- **M7: Order is restored.** Move Ivanova's Summary row to the bottom by hand, then tap "Sync Now". The rows are back in surname order.
- **M8: Offline.** Turn the Mac's Wi-Fi off, then tap "Record Defense for Ivanova". "Pending changes" is 2 or more. Turn Wi-Fi on: within about 5-10 s pending drops to 0 and the Journal has the retake as Attempt 2.
- **M9: Missing sheet.** Rename the Journal sheet by hand, then tap "Sync Now". The error reads as a missing sheet and pending stays. Rename it back and tap "Sync Now": pending is 0.
- **M10: Signed out.** Tap "Sign Out", then "Sync Now". The error says the teacher is not signed in.
- **M11: White wins over the teacher's colour.** Colour Ivanova's Lab 1 Summary cell green by hand, then tap "Record Defense for Ivanova" and "Sync Now". The cell is white again, and its note has one more block.

## Screens

Run these on a phone or a simulator on iOS 26 or later (the glass look), with a scratch Google account. Then run the same steps on an iOS 18 simulator or phone (S6).

- **S1: Sign in from the account menu.** Open the account menu on the Subjects list and tap "Sign In". Google's consent screen opens; after you accept, the menu shows your email and "Sign Out". While the sign-in runs, the menu shows progress.
- **S2: Create and connect a Subject.** Tap "+", name the Subject, and add it. Open it and tap "Create New Spreadsheet" (or "Use Existing Spreadsheet…" with a spreadsheet's URL). The Subject shows its sheets and "Open in Google Sheets" opens the spreadsheet. While connecting, the connect buttons are disabled.
- **S3: The roster.** Add a Student with a Group and a Lab (Students, Works), then open the Subject. Pick the Group: its Students show with a chip per Work in Summary order (Labs, then the Individual Work), and "—" on a Work the Student has not defended. Quit and relaunch the app: the Subject opens on the same Group. Tap a chip: the editor opens for that Student and Work, with the Work's name as its title.
- **S4: Record from a chip offline, then sync.** Turn Wi-Fi off. Tap a Work chip, add a question with "+ Question" (or just give a grade), mark it, tap Save. The editor closes at once and the roster shows "Offline · 1 change saved on iPhone" in one quiet grey line, with no red badge on the Sync button (a neutral count is fine). Turn Wi-Fi on: within about 10 s the line goes away, the chip shows the value and the Journal has the row.
- **S5: Break a sheet name.** Rename the Journal sheet in Google Sheets, then tap Sync. The Subject screen shows a banner that the sheet is missing, with "Open Spreadsheet". Rename it back and sync: the banner goes away. Break it again, then rename it back and pull to refresh on the Subject screen instead: the banner goes away there too. Disconnect a Subject that shows a banner: the banner goes away.
- **S6: The classic look (iOS 18).** Repeat S1-S5 on an iOS 18 simulator or phone. There is no glass: the bars are the ordinary iOS bars, the New Defense buttons are filled blue buttons, the "+ Question" bar floats over the list as a plain capsule, and every control is present (Sync, More, Cancel, Save).
- **S7: The Student screen.** On the roster tap a Student's name. The screen shows every attempt on every Work, each with its value (a grade as a filled badge, a share such as "1.5/2" plain). Tap an attempt, change its grade and save: the value changes. Open another attempt and tap Delete Defense: it goes, the later attempts renumber, and the roster chip follows.
- **S8: Remove Student.** On a Student screen tap "Remove Student" and confirm. The Student leaves the roster and Students, and after a sync their Students and Summary rows are gone, while the Journal rows stay. Record a Defense for another Student with Wi-Fi off, then try to remove that Student: the app refuses with "Sync this Student's Defenses first" until the Defense has synced. A removed Student's name stays under "Removed from the spreadsheet" in Lists, Students, while their Defenses remain, and their attempts open read-only.
- **S9: Sync Automatically.** In the account menu (the person icon on the Subjects list) turn Sync Automatically off. Record a Defense: nothing syncs. Quit and relaunch, switch the app to the background and back, and turn Wi-Fi off and on: still nothing syncs and the change stays on the phone. Tap Sync (and, separately, pull to refresh): it syncs. Record another, then turn Sync Automatically on: it syncs once, and later changes sync on their own again.

### Also check

- **Signed-in paths of the account.**
  - An expired access token: leave the app signed in for more than an hour, then tap Sync. The sync succeeds without asking you to sign in again. This exercises Google Sign-In's ordinary refresh of an expired token, not the forced refresh after a 401.
  - Revoked access: remove the app's access to your Google account (Google Account settings, third-party connections), then tap Sync. The refresh fails because the grant is dead: the app signs you out and the Subject's banner offers "Sign In".
  - The forced refresh after a 401 (Sheets refuses a token that has not expired yet) cannot be provoked by hand. Unit tests cover it: `unauthorizedRetriesOnceWithARefreshedToken`, `failedRefreshAfterUnauthorizedPassesItsErrorOn` and `secondUnauthorizedReportsTheRejectedToken` in `GoogleSheetsGatewayTests`.
  - Sign Out while a restore is running: launch the app and sign out at once. The account stays signed out; the restore does not sign you back in.
  - A refused grant: sign in from the account menu and, on Google's consent screen, untick the Sheets access. The app ends up signed out and an alert says to allow access to Google Sheets, with "Sign In" to try again.
  - Sign In from a banner: tap a banner's "Sign In". While Google's sign-in runs the button shows progress and cannot be tapped again; after you sign in, Google's page does not open a second time.
- **Three Subjects with an old token.** Connect three Subjects, leave the app signed in for more than an hour, then tap Sync once. All three sync without a sign-out. If you can, cancel the sync (for example start it and sign out at once): the cancelled caller's queued token work is skipped, and when several Subjects get a 401 together they share one forced refresh instead of one each. These two cannot be unit-tested (`GoogleAccount`); say what you saw.
- **Largest text size on the roster and the editor.** Set the text size to the largest accessibility size: the chips wrap, the labels do not hyphenate mid-word, nothing floats over content, and the editor's score chips, Answered / Half / No icons and grade chips stay readable and tappable.
- **Prepared Questions Edit mode.** Open a Work's Prepared Questions and the editor's question bank and tap Edit: each row shows a delete control; deleting asks "Remove this question from the Work?" first. Swipe still works.
- **Pull to refresh and sign out.** Pull to refresh on the Subject screen and let go at once, and sign out during a sync: no "Google Sheets is busy" banner appears.
- **Sign in during a 401.** Sign in again while a sync that gets a 401 is running: you stay signed in.
- **Launch restore.** At launch the account menu shows the person icon, not progress, while the sign-in is restored.
- **After updating Google Sign-In.** Sign in once on a Debug build: it must not trap at sign-in (the check in `adopt(_:)`).
- **Sheets Check sheet.** In a Debug build the account menu has "Google Sheets Check"; it opens the check screen in a sheet and the sheet closes again.
- **Add Student sheet and swipe to delete.** On Students tap "+", add a Student with a Group and a Subgroup; it appears in its Group. Adding or importing with an empty Group is refused. On a Lab's Prepared Questions, add a question, then swipe it and tap "Remove": the app asks "Remove this question from the Work?" first, and after you confirm the question disappears and the Questions sheet no longer has it.
- **Defense editor.**
  - Error banner: no dependable step provokes it, so it is covered by reading `DefenseEditor.messages` (the banner sits under the title, outside the scrolling form). Saving fails only when a sync changed the lists while the editor was open. If you want to try: in a new Defense pick a Student, delete that Student's row in Google Sheets, turn the Mac's Wi-Fi off and on (the app syncs when the network is back), then tap Save. The banner says the change refers to a Student that's no longer in the spreadsheet and stays on screen while the form is scrolled down. If the sync does not run in time, say so in the check's notes.
  - Tap Save with an unmarked question: "Mark 1 question" shows under the title and the question is flagged.
  - Dark mode: switch the phone to dark; the roster, the Student screen, the editor and the question bank stay readable (no white boxes, no low-contrast text on the floating bars).
  - Large Dynamic Type: set the text size to the largest accessibility size; the roster chips, the Student screen, the editor, the Answered / Half / No / 1-10 control and the grade chips stay readable and tappable, and Save and the floating bars are not cut off.
