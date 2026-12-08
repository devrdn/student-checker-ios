# Google Sheets: checking by hand

Use a scratch Google account or a spreadsheet you can throw away. Every step names what you do and what you should see. The app's "Google Sheets Check" screen has the buttons.

- **M1: Sign in.** Tap "Sign In with Google". The consent screen asks for access to Google Sheets. After you accept, the screen shows "Signed in as" and your email.
- **M2: Run Check.** Tap "Run Check". The new spreadsheet has exactly Students, Works, Questions, Journal and Summary, and no "Sheet1". Column A is hidden in every sheet, column C too in the Journal, and row 1 in the Summary.
- **M3: Text stays text.** `21-1` and `1/3` show as typed, left-aligned (text), not as dates.
- **M4: Summary values.**
  - Ivanova on Lab 1 shows `1.5/2`; Petrov on Lab 1 shows `8`; both cells are white.
  - Ivanova's note has one block with "Questions:" and "Comments:" bullets.
  - The Lab Total is a formula.
- **M5: Hand colours survive.** Colour Petrov's Summary row red by hand, then tap "Add Student". Aaronson's new row (sorted first) is not red, and Petrov's row is still red.
- **M6: Add Lab.** Tap "Add Lab". A "Lab 3" column appears before Lab Total, and every Lab Total formula is now `=IFERROR(AVERAGE(<Lab 1>:<Lab 3>),"")`.
  - Write down the formula text the sheet shows; it is the evidence for the Lab Total item deferred to Plan 3.
  - Type a number over one Lab Total, tap "Add Lab" again, and check that the typed number stays.
- **M7: Order is restored.** Move Ivanova's Summary row to the bottom by hand, then tap "Sync Now". The rows are back in surname order.
- **M8: Offline.** Turn the Mac's Wi-Fi off, then tap "Record Defense for Ivanova". "Pending changes" is 2 or more. Turn Wi-Fi on: within about 5-10 s pending drops to 0 and the Journal has the retake as Attempt 2.
- **M9: Missing sheet.** Rename the Journal sheet by hand, then tap "Sync Now". The error reads as a missing sheet and pending stays. Rename it back and tap "Sync Now": pending is 0.
- **M10: Signed out.** Tap "Sign Out", then "Sync Now". The error says the teacher is not signed in.
- **M11: White wins over the teacher's colour.** Colour Ivanova's Lab 1 Summary cell green by hand, then tap "Record Defense for Ivanova" and "Sync Now". The cell is white again, and its note has one more block.
