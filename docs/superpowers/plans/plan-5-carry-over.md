# Carry-over into Plan 5

Items Plan 4 (engine and adapter hardening) did not finish and moved here.

## Lab Total: shape check and explicit Lab cells

Plan 4 Task 3 shipped the Summary caching only. Its Steps 6-10 (the Lab Total change) waited for a person to run a hand check on a real spreadsheet, and nobody supplied the results, so they were skipped.

Task 3 named the new SummaryModel caches `idsByRow` / `keysByColumn`; the existing `rowIDs` / `columnKeys` stayed. The Plan 5 work uses those names.

The problem: `SummaryLayout.isAppLabTotalFormula` accepts any `=IFERROR(AVERAGE(...),"")`, so a teacher's tweaked formula is overwritten (spec line 138 calls it an override), and the formula's range also counts the teacher's own numeric columns between Labs.

### Step 6 (a person, gate): record how Sheets rewrites a cell-list formula

In a scratch Google spreadsheet, type `=IFERROR(AVERAGE(D3,F3),"")` in H3; then insert a column at E, delete the column holding the original F3, move the column holding D3 two places right, and type a range formula `=IFERROR(AVERAGE(D4:F4),"")` and insert a column inside it. After each step write the exact formula text Sheets shows into a new "M6 results" block under M6 in `docs/manual-checks/google-sheets.md`. (M6 there says the formula text is the evidence for this item, used by Plan 5.) Without these results, do not do the steps below.

### Steps 7-10, the intent

- `SummaryLayout.labTotalFormula(row: Int, labColumns: [Int]) -> String`: `=IFERROR(AVERAGE(D3,E3,G3),"")` over exactly the Lab columns in sheet order; no Labs gives `=IFERROR(AVERAGE(""),"")` (unchanged).
- `SummaryLayout.isAppLabTotalFormula(_:) -> Bool`: true only for `=IFERROR(AVERAGE(<args>),"")` where `<args>` is `""`, one same-row range `X<n>:Y<n>` (the old shape, so existing sheets are rewritten to the new one), or a comma list of same-row single cells (`$` allowed) and `#REF!`; anything else is the teacher's. Adjust spacing or quoting to what the Step 6 results show Sheets writes.
- Use both in `SummaryModel.labTotalFormula`; the Lab columns are worked out once after the column steps and passed to every formula of the run.
- Tests in `SummaryLayoutTests` (`labTotal(_:)` takes the argument list; existing expectations such as `labTotal("D3:E3")` become cell lists, e.g. `labTotal("D3,E3")`):
  - `tweakedLabTotalFormulaStays`: the teacher sets the Lab Total to `=IFERROR(AVERAGE(D3,E3)*2,"")` and to `=IFERROR(AVERAGE(D3:E3,Z3),"")` (two rows); after adding a Lab both are unchanged.
  - `teachersColumnBetweenLabsIsNotAveraged`: the teacher inserts a column between Lab 1 and Lab 2 and types a number in it; after a sync the formula lists only the two Lab cells.
  - `oldRangeFormulaIsRewrittenAsCells`: the teacher sets the Lab Total back to `=IFERROR(AVERAGE(D3:E3),"")`; after a sync it is `=IFERROR(AVERAGE(D3,E3),"")`.
  - `formulaWithARefIsTheAppsAndIsRewritten`: `=IFERROR(AVERAGE(D3,#REF!),"")` is replaced by the current Lab cells.
- Commit message used by the plan: "Build the Lab Total over the Lab cells only and leave a tweaked formula alone".

Cost if the check is skipped: the narrowed check could reject the formulas Sheets rewrites, and the app would stop maintaining every Lab Total.
