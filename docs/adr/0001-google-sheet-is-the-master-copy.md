# The teacher's Google spreadsheet is the master copy, with no server of our own

Each teacher installs the app and connects it to their own Google spreadsheets; the Subject Spreadsheet holds the master lists of Students, Works and Prepared Questions, and receives every Defense in its Journal and Summary. The phone keeps a working copy so Defenses can be recorded offline and synced later. We chose this so the teacher can edit lists and read results on a computer in a tool they already use, data never lives only on one phone, and nobody has to run or pay for a backend.

## Considered Options

- **The app is the master, the spreadsheet only receives results**: rejected, because lists would have to be maintained on the phone and would be lost with it.
- **Our own backend with a database**: deferred, not rejected; it can be added later in front of the same spreadsheet if sharing between teachers or a web view is needed.

## Consequences

- Students, Works and Prepared Questions carry a hidden ID column in the spreadsheet so that renames and moves made on a computer don't break Defenses recorded on the phone.
- Publishing to the App Store will require Google to verify the app's access to users' spreadsheets.
