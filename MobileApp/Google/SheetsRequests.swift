/// Builds the Sheets API requests for the app's changes and new sheets. Pure: nothing here talks to Google or reads
/// the gateway's sheet map; the caller passes the grids it knows.
nonisolated enum SheetsRequests {
    typealias SheetGrid = GoogleSheetsGateway.SheetGrid
    typealias GridChange = GoogleSheetsGateway.GridChange

    /// Every `userEnteredFormat` field but `numberFormat`, as the Sheets API v4 `CellFormat` reference lists them
    /// (https://developers.google.com/sheets/api/reference/rest/v4/spreadsheets/cells#CellFormat): a field Google adds
    /// there is not reset until it is added here.
    static let formatResetFields = [
        "backgroundColor", "backgroundColorStyle", "borders", "padding", "horizontalAlignment", "verticalAlignment",
        "wrapStrategy", "textDirection", "textFormat", "hyperlinkDisplayType", "textRotation",
    ].map { "userEnteredFormat.\($0)" }.joined(separator: ",")

    private static let textFormat = SheetsJSON.CellFormat(numberFormat: SheetsJSON.NumberFormat(type: "TEXT"))

    /// The requests for `changes`, each on the sheet titled in `titles` at the same index, and each named sheet's grid
    /// as the batch found it and as the batch leaves it. Throws `.sheetNotFound` for the first title `grids` does not know.
    static func batch(_ changes: [SheetChange], titles: [String],
                      grids known: [String: SheetGrid]) throws -> (requests: [SheetsJSON.Request], grids: [GridChange]) {
        if let missing = titles.first(where: { known[$0] == nil }) {
            throw GatewayError.sheetNotFound(missing)
        }
        var grids = known
        var requests: [SheetsJSON.Request] = []
        for (change, title) in zip(changes, titles) {
            var grid = grids[title]!
            let sheetId = grid.sheetId
            switch change {
            case .insert(let dimension, let index, _):
                let appended = index == grid.count(of: dimension)
                if appended {
                    requests.append(SheetsJSON.Request(appendDimension: SheetsJSON.AppendDimension(
                        sheetId: sheetId, dimension: name(of: dimension), length: 1)))
                } else {
                    requests.append(SheetsJSON.Request(insertDimension: SheetsJSON.InsertDimension(
                        range: range(sheetId, dimension, index), inheritFromBefore: index > 0)))
                }
                // A new row or column inherits its neighbour's hidden flag and format; it starts plain instead. A new row
                // keeps the number format, so a text column stays text in rows the app adds; an appended row has no
                // neighbour to inherit from, so it copies the format of the row before first (PASTE_FORMAT also carries
                // that row's data validation, as insertDimension's inheritFromBefore already does). A column resets all
                // of it: a Work column the app adds to a Group sheet must not inherit a neighbour's text format, since
                // grades typed there must stay numbers.
                let keepsNumberFormat = if case .rows = dimension { true } else { false }
                if appended, index > 0, keepsNumberFormat {
                    requests.append(SheetsJSON.Request(copyPaste: SheetsJSON.CopyPaste(
                        source: gridRange(sheetId, dimension, index - 1), destination: gridRange(sheetId, dimension, index),
                        pasteType: "PASTE_FORMAT")))
                }
                requests.append(hiddenByUser(false, range(sheetId, dimension, index)))
                requests.append(SheetsJSON.Request(repeatCell: SheetsJSON.RepeatCell(
                    range: gridRange(sheetId, dimension, index), cell: SheetsJSON.CellData(),
                    fields: keepsNumberFormat ? formatResetFields : "userEnteredFormat")))
                grid.resize(dimension, by: 1)
            case .delete(let dimension, let index, _):
                requests.append(SheetsJSON.Request(deleteDimension: SheetsJSON.DeleteDimension(range: range(sheetId, dimension, index))))
                grid.resize(dimension, by: -1)
            case .move(let dimension, let from, let to, _):
                // Google counts the destination before the moved row or column is taken out.
                requests.append(SheetsJSON.Request(moveDimension: SheetsJSON.MoveDimension(
                    source: range(sheetId, dimension, from), destinationIndex: to > from ? to + 1 : to)))
            case .writeRow(let contents, let row, _):
                let cells = contents.map { SheetsJSON.CellData(userEnteredValue: value(of: $0)) }
                requests.append(updateCells(sheetId, row: row, column: 0, cells: cells, fields: ["userEnteredValue"]))
            case .writeCell(let content, let note, let whiteBackground, let row, let column, _):
                var cell = SheetsJSON.CellData(userEnteredValue: value(of: content))
                var fields = ["userEnteredValue"]
                switch note {
                case .keep:
                    break
                case .set(let text):
                    cell.note = text
                    fields.append("note")
                case .clear:
                    fields.append("note")
                }
                if whiteBackground {
                    // Google reads the style first, and the Sheets UI fills only the style: both are set, or a cell
                    // the teacher coloured by hand keeps its colour.
                    let white = SheetsJSON.Color(red: 1, green: 1, blue: 1)
                    cell.userEnteredFormat = SheetsJSON.CellFormat(
                        backgroundColor: white, backgroundColorStyle: SheetsJSON.ColorStyle(rgbColor: white))
                    fields += ["userEnteredFormat.backgroundColor", "userEnteredFormat.backgroundColorStyle"]
                }
                requests.append(updateCells(sheetId, row: row, column: column, cells: [cell], fields: fields))
            case .restyle:
                // Over the grid as the changes before it left it, so rows and columns inserted earlier in the batch
                // are covered.
                requests += cellFormatRequests(sheetId: sheetId, grid: (grid.rowCount, grid.columnCount))
            case .freezeRows(let count, _):
                requests.append(SheetsJSON.Request(updateSheetProperties: SheetsJSON.UpdateSheetProperties(
                    properties: SheetsJSON.SheetPropertiesUpdate(sheetId: sheetId,
                                                                 gridProperties: SheetsJSON.GridProperties(frozenRowCount: count)),
                    fields: "gridProperties.frozenRowCount")))
            }
            grids[title] = grid
        }
        var named: Set<String> = []
        let touched = titles.filter { named.insert($0).inserted }.map { GridChange(title: $0, before: known[$0]!, after: grids[$0]!) }
        return (requests, touched)
    }

    static func title(of change: SheetChange) -> String {
        switch change {
        case .insert(_, _, let sheet), .delete(_, _, let sheet), .move(_, _, _, let sheet),
             .writeRow(_, _, let sheet), .writeCell(_, _, _, _, _, let sheet), .restyle(let sheet),
             .freezeRows(_, let sheet):
            sheet
        }
    }

    // MARK: Group sheet style

    /// The look of a new Group sheet (`GroupSheetStyle`) of `grid` rows × columns: its cell formats, then the banding
    /// and the basic filter. Banding and filter start at the header row and are open to the right and downwards, so
    /// rows and columns added later are inside them without another request; the banding's header colour fills the
    /// header row. The frozen columns go in the sheet's properties (`properties(of:sheetId:)`); the rows are frozen
    /// later, by `.freezeRows`.
    static func styleRequests(sheetId: Int, grid: (rows: Int, columns: Int)) -> [SheetsJSON.Request] {
        let range = SheetsJSON.GridRange(sheetId: sheetId, startRowIndex: GroupSheetStyle.headerRow)
        let banding = SheetsJSON.BandingProperties(
            headerColorStyle: colorStyle(GroupSheetStyle.headerFill),
            firstBandColorStyle: colorStyle(GroupSheetStyle.bandColors[0]),
            secondBandColorStyle: colorStyle(GroupSheetStyle.bandColors[1]))
        return cellFormatRequests(sheetId: sheetId, grid: grid) + [
            // The sheet ID is unique in the spreadsheet, and the app adds one banded range per sheet.
            SheetsJSON.Request(addBanding: SheetsJSON.AddBanding(bandedRange: SheetsJSON.BandedRange(
                bandedRangeId: sheetId, range: range, rowProperties: banding))),
            SheetsJSON.Request(setBasicFilter: SheetsJSON.SetBasicFilter(filter: SheetsJSON.BasicFilter(range: range))),
        ]
    }

    /// The cell formats of a Group sheet over `grid` rows × columns: the font on the whole sheet, the header row filled
    /// dark green with its text bold and white, and thin borders from the header row down. The header row has a fill
    /// of its own, not only the banding's header colour, so its white text reads on a sheet without the banding (its
    /// styling refused, or a sheet the app did not style). They name only those fields, so values, notes, number
    /// formats and every background below the header row (a teacher's colour, the white of a changed Work cell) stay
    /// as they are.
    static func cellFormatRequests(sheetId: Int, grid: (rows: Int, columns: Int)) -> [SheetsJSON.Request] {
        let header = GroupSheetStyle.headerRow
        let fill = colorStyle(GroupSheetStyle.headerFill)
        var requests = [
            SheetsJSON.Request(repeatCell: SheetsJSON.RepeatCell(
                range: SheetsJSON.GridRange(sheetId: sheetId),
                cell: SheetsJSON.CellData(userEnteredFormat: SheetsJSON.CellFormat(
                    textFormat: SheetsJSON.TextFormat(fontFamily: GroupSheetStyle.fontFamily))),
                fields: "userEnteredFormat.textFormat.fontFamily")),
            // Both fill fields, as for a changed Work cell: Google reads the style first, older clients the colour.
            SheetsJSON.Request(repeatCell: SheetsJSON.RepeatCell(
                range: SheetsJSON.GridRange(sheetId: sheetId, startRowIndex: header, endRowIndex: header + 1),
                cell: SheetsJSON.CellData(userEnteredFormat: SheetsJSON.CellFormat(
                    backgroundColor: fill.rgbColor, backgroundColorStyle: fill,
                    textFormat: SheetsJSON.TextFormat(bold: true, foregroundColorStyle: colorStyle(GroupSheetStyle.headerText)))),
                fields: ["backgroundColor", "backgroundColorStyle", "textFormat.bold", "textFormat.foregroundColorStyle"]
                    .map { "userEnteredFormat.\($0)" }.joined(separator: ","))),
        ]
        // A grid with no row below the hidden ID row has nothing to draw borders on.
        if grid.rows > header, grid.columns > 0 {
            let border = SheetsJSON.Border(style: "SOLID", colorStyle: colorStyle(GroupSheetStyle.borderColor))
            requests.append(SheetsJSON.Request(updateBorders: SheetsJSON.UpdateBorders(
                range: SheetsJSON.GridRange(sheetId: sheetId, startRowIndex: header, endRowIndex: grid.rows,
                                            startColumnIndex: 0, endColumnIndex: grid.columns),
                top: border, bottom: border, left: border, right: border, innerHorizontal: border, innerVertical: border)))
        }
        return requests
    }

    /// The style requests of `sheet` once added with the ID `sheetId`; none for a sheet that is not styled.
    static func styleRequests(of sheet: NewSheet, sheetId: Int) -> [SheetsJSON.Request] {
        sheet.isStyled ? styleRequests(sheetId: sheetId, grid: gridSize(of: sheet)) : []
    }

    /// "#RRGGBB" as Google's colour: each channel divided by 255.
    private static func colorStyle(_ hex: String) -> SheetsJSON.ColorStyle {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        let channel = { (shift: Int) in Double(value >> shift & 0xFF) / 255 }
        return SheetsJSON.ColorStyle(rgbColor: SheetsJSON.Color(red: channel(16), green: channel(8), blue: channel(0)))
    }

    /// One row of `cells` from (`row`, `column`); the parts of each cell in `fields` are written or cleared.
    private static func updateCells(_ sheetId: Int, row: Int, column: Int, cells: [SheetsJSON.CellData],
                                    fields: [String]) -> SheetsJSON.Request {
        SheetsJSON.Request(updateCells: SheetsJSON.UpdateCells(
            start: SheetsJSON.GridCoordinate(sheetId: sheetId, rowIndex: row, columnIndex: column),
            rows: [SheetsJSON.RowData(values: cells)], fields: fields.joined(separator: ",")))
    }

    private static func hiddenByUser(_ hidden: Bool, _ range: SheetsJSON.DimensionRange) -> SheetsJSON.Request {
        SheetsJSON.Request(updateDimensionProperties: SheetsJSON.UpdateDimensionProperties(
            range: range, properties: SheetsJSON.DimensionProperties(hiddenByUser: hidden), fields: "hiddenByUser"))
    }

    /// Row or column `index` alone.
    private static func range(_ sheetId: Int, _ dimension: Dimension, _ index: Int) -> SheetsJSON.DimensionRange {
        SheetsJSON.DimensionRange(sheetId: sheetId, dimension: name(of: dimension), startIndex: index, endIndex: index + 1)
    }

    /// Every cell of row or column `index`.
    private static func gridRange(_ sheetId: Int, _ dimension: Dimension, _ index: Int) -> SheetsJSON.GridRange {
        switch dimension {
        case .rows: SheetsJSON.GridRange(sheetId: sheetId, startRowIndex: index, endRowIndex: index + 1)
        case .columns: SheetsJSON.GridRange(sheetId: sheetId, startColumnIndex: index, endColumnIndex: index + 1)
        }
    }

    private static func name(of dimension: Dimension) -> String {
        switch dimension {
        case .rows: "ROWS"
        case .columns: "COLUMNS"
        }
    }

    /// Text always goes as a string, so Sheets never reads "21-1" or "1/3" as a date. Empty sends nothing, which
    /// clears the cell when "userEnteredValue" is in the field mask.
    private static func value(of content: CellContent) -> SheetsJSON.ExtendedValue? {
        switch content {
        case .empty: nil
        case .text(let text): SheetsJSON.ExtendedValue(stringValue: text)
        case .number(let number): SheetsJSON.ExtendedValue(numberValue: number)
        case .formula(let formula): SheetsJSON.ExtendedValue(formulaValue: formula)
        }
    }

    /// The requests that add `sheet` with the ID `sheetId`, fill it and, when it is styled, style it, and the grid it
    /// starts with.
    static func addSheet(_ sheet: NewSheet, sheetId: Int) -> (requests: [SheetsJSON.Request], grid: SheetGrid) {
        let size = gridSize(of: sheet)
        var requests = [
            SheetsJSON.Request(addSheet: SheetsJSON.AddSheet(properties: properties(of: sheet, sheetId: sheetId))),
            SheetsJSON.Request(updateCells: SheetsJSON.UpdateCells(
                start: SheetsJSON.GridCoordinate(sheetId: sheetId, rowIndex: 0, columnIndex: 0),
                rows: rowData(sheet.rows), fields: "userEnteredValue")),
        ]
        for row in sheet.hiddenRows.sorted() where row < size.rows {
            requests.append(hiddenByUser(true, range(sheetId, .rows, row)))
        }
        for column in sheet.hiddenColumns.sorted() where column < size.columns {
            requests.append(hiddenByUser(true, range(sheetId, .columns, column)))
        }
        for column in sheet.textColumns.sorted() where column < size.columns {
            requests.append(SheetsJSON.Request(repeatCell: SheetsJSON.RepeatCell(
                range: gridRange(sheetId, .columns, column), cell: SheetsJSON.CellData(userEnteredFormat: textFormat),
                fields: "userEnteredFormat.numberFormat")))
        }
        requests += styleRequests(of: sheet, sheetId: sheetId)
        return (requests, SheetGrid(sheetId: sheetId, rowCount: size.rows, columnCount: size.columns))
    }

    /// A sheet of `createSpreadsheet`, with its cells and its rows' and columns' hidden flags.
    static func sheetWithGrid(_ sheet: NewSheet) -> SheetsJSON.SheetWithGrid {
        let size = gridSize(of: sheet)
        let grid = SheetsJSON.StartingGrid(
            rowData: rowData(sheet.rows, textColumns: sheet.textColumns.filter { $0 < size.columns }),
            rowMetadata: (0..<size.rows).map { SheetsJSON.DimensionProperties(hiddenByUser: sheet.hiddenRows.contains($0)) },
            columnMetadata: (0..<size.columns).map { SheetsJSON.DimensionProperties(hiddenByUser: sheet.hiddenColumns.contains($0)) })
        return SheetsJSON.SheetWithGrid(properties: properties(of: sheet, sheetId: nil), data: [grid])
    }

    /// The properties freeze the sheet's first rows and columns when it asks for it.
    private static func properties(of sheet: NewSheet, sheetId: Int?) -> SheetsJSON.NewSheetProperties {
        let size = gridSize(of: sheet)
        let grid = SheetsJSON.GridProperties(rowCount: size.rows, columnCount: size.columns,
                                             frozenRowCount: sheet.frozenRows > 0 ? sheet.frozenRows : nil,
                                             frozenColumnCount: sheet.frozenColumns > 0 ? sheet.frozenColumns : nil)
        return SheetsJSON.NewSheetProperties(sheetId: sheetId, title: sheet.title, gridProperties: grid,
                                             hidden: sheet.isHidden ? true : nil)
    }

    /// Exactly the sheet's rows by its widest row, and at least one cell, as Google allows no smaller grid.
    private static func gridSize(of sheet: NewSheet) -> (rows: Int, columns: Int) {
        (max(sheet.rows.count, 1), max(sheet.rows.map(\.count).max() ?? 0, 1))
    }

    /// Rows of text; an empty string sends no value. A cell of a column in `textColumns` is formatted as text, and a
    /// row too short to reach such a column gets empty cells up to it.
    private static func rowData(_ rows: [[String]], textColumns: Set<Int> = []) -> [SheetsJSON.RowData] {
        let width = (textColumns.max() ?? -1) + 1
        return rows.map { row in
            let cells = (0..<max(row.count, width)).map { column in
                SheetsJSON.CellData(
                    userEnteredValue: column < row.count && !row[column].isEmpty ? SheetsJSON.ExtendedValue(stringValue: row[column]) : nil,
                    userEnteredFormat: textColumns.contains(column) ? textFormat : nil)
            }
            return SheetsJSON.RowData(values: cells)
        }
    }
}
