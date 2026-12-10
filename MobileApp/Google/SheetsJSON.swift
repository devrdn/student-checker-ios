/// The parts of the Sheets API v4 JSON that the adapter reads and sends. Every field the field masks may leave out is
/// optional, and an optional left nil is not sent.
nonisolated enum SheetsJSON {
    /// A `Spreadsheet` resource from `spreadsheets.get` or `spreadsheets.create`.
    struct Spreadsheet: Decodable {
        var spreadsheetId: String?
        var properties: SpreadsheetProperties?
        var sheets: [Sheet]?
    }

    struct SpreadsheetProperties: Codable {
        var title: String?
    }

    struct Sheet: Decodable {
        var properties: SheetProperties
        /// One entry per requested range on this sheet, in the order of the ranges.
        var data: [GridData]?
    }

    struct SheetProperties: Decodable {
        var sheetId: Int
        var title: String
        var gridProperties: GridProperties?

        private enum CodingKeys: String, CodingKey {
            case sheetId, title, gridProperties
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // Google may leave out a field at its default value, and the first sheet's ID is often 0.
            sheetId = try container.decodeIfPresent(Int.self, forKey: .sheetId) ?? 0
            title = try container.decode(String.self, forKey: .title)
            gridProperties = try container.decodeIfPresent(GridProperties.self, forKey: .gridProperties)
        }
    }

    struct GridProperties: Codable {
        var rowCount: Int?
        var columnCount: Int?
        /// Sent only for a sheet created with frozen rows or columns.
        var frozenRowCount: Int?
        var frozenColumnCount: Int?
    }

    struct GridData: Decodable {
        /// Google leaves out trailing empty rows, and sends an empty row as `{}`.
        var rowData: [ReadRowData]?
    }

    /// A row as Google sends it back; `RowData` is the row the adapter sends.
    struct ReadRowData: Decodable {
        var values: [ReadCellData]?
    }

    /// The parts of a cell a read asks for.
    struct ReadCellData: Decodable {
        var formattedValue: String?
        var userEnteredValue: ExtendedValue?
    }

    struct RowData: Encodable {
        var values: [CellData]?
    }

    struct CellData: Encodable {
        var userEnteredValue: ExtendedValue?
        var note: String?
        var userEnteredFormat: CellFormat?
    }

    /// What the teacher typed into a cell: exactly one of these is set, or none for an empty cell.
    struct ExtendedValue: Codable {
        var stringValue: String?
        var numberValue: Double?
        var boolValue: Bool?
        var formulaValue: String?
    }

    struct CellFormat: Encodable {
        var numberFormat: NumberFormat?
        /// Deprecated by Google, but still read by older clients.
        var backgroundColor: Color?
        /// Wins over `backgroundColor`; the Sheets UI stores a fill here.
        var backgroundColorStyle: ColorStyle?
        var textFormat: TextFormat?
    }

    struct TextFormat: Encodable {
        var fontFamily: String?
        var bold: Bool?
        var foregroundColorStyle: ColorStyle?
    }

    struct NumberFormat: Encodable {
        /// "TEXT" keeps what is typed as text.
        var type: String
    }

    struct ColorStyle: Encodable {
        var rgbColor: Color?
    }

    /// Each channel from 0 to 1.
    struct Color: Encodable {
        var red: Double
        var green: Double
        var blue: Double
    }

    /// The body of every error response.
    struct ErrorResponse: Decodable {
        struct Status: Decodable {
            var code: Int?
            var message: String?
            /// Google's canonical code, such as "PERMISSION_DENIED" or "RESOURCE_EXHAUSTED".
            var status: String?
        }

        var error: Status
    }

    // MARK: Requests

    /// The body of `spreadsheets.create`.
    struct NewSpreadsheet: Encodable {
        var properties: SpreadsheetProperties
        var sheets: [SheetWithGrid]
    }

    /// A sheet to create, with its cells and which of its rows and columns are hidden.
    struct SheetWithGrid: Encodable {
        var properties: NewSheetProperties
        var data: [StartingGrid]
    }

    /// A new sheet's properties; Google picks the `sheetId` when it is nil. `hidden` is sent only for a hidden sheet.
    struct NewSheetProperties: Encodable {
        var sheetId: Int?
        var title: String
        var gridProperties: GridProperties
        var hidden: Bool?
    }

    /// Cells from the top-left corner, and one metadata entry per row and per column of the grid.
    struct StartingGrid: Encodable {
        var startRow = 0
        var startColumn = 0
        var rowData: [RowData]
        var rowMetadata: [DimensionProperties]
        var columnMetadata: [DimensionProperties]
    }

    struct DimensionProperties: Encodable {
        var hiddenByUser: Bool
    }

    /// The body of `spreadsheets.batchUpdate`.
    struct BatchUpdate: Encodable {
        var requests: [Request]
    }

    /// One request of a batch: exactly one of these is set.
    struct Request: Encodable {
        var addSheet: AddSheet?
        var insertDimension: InsertDimension?
        var appendDimension: AppendDimension?
        var deleteDimension: DeleteDimension?
        var moveDimension: MoveDimension?
        var updateDimensionProperties: UpdateDimensionProperties?
        var repeatCell: RepeatCell?
        var copyPaste: CopyPaste?
        var updateCells: UpdateCells?
        var updateBorders: UpdateBorders?
        var addBanding: AddBanding?
        var setBasicFilter: SetBasicFilter?
        var updateSheetProperties: UpdateSheetProperties?
    }

    /// Changes the properties of sheet `properties.sheetId` that `fields` names.
    struct UpdateSheetProperties: Encodable {
        var properties: SheetPropertiesUpdate
        var fields: String
    }

    struct SheetPropertiesUpdate: Encodable {
        var sheetId: Int
        var gridProperties: GridProperties
    }

    struct AddSheet: Encodable {
        var properties: NewSheetProperties
    }

    /// Rows or columns `startIndex..<endIndex` of a sheet.
    struct DimensionRange: Encodable {
        var sheetId: Int
        /// "ROWS" or "COLUMNS"
        var dimension: String
        var startIndex: Int
        var endIndex: Int
    }

    struct InsertDimension: Encodable {
        var range: DimensionRange
        var inheritFromBefore: Bool
    }

    struct AppendDimension: Encodable {
        var sheetId: Int
        var dimension: String
        var length: Int
    }

    struct DeleteDimension: Encodable {
        var range: DimensionRange
    }

    struct MoveDimension: Encodable {
        var source: DimensionRange
        /// Where the moved rows or columns start, counted before they are taken out of `source`.
        var destinationIndex: Int
    }

    struct UpdateDimensionProperties: Encodable {
        var range: DimensionRange
        var properties: DimensionProperties
        var fields: String
    }

    /// A rectangle of a sheet; a bound left out is unbounded.
    struct GridRange: Encodable {
        var sheetId: Int
        var startRowIndex: Int?
        var endRowIndex: Int?
        var startColumnIndex: Int?
        var endColumnIndex: Int?
    }

    struct RepeatCell: Encodable {
        var range: GridRange
        var cell: CellData
        var fields: String
    }

    /// Copies `source` onto `destination`; `pasteType` says what: "PASTE_FORMAT" is the formatting only.
    struct CopyPaste: Encodable {
        var source: GridRange
        var destination: GridRange
        var pasteType: String
    }

    struct GridCoordinate: Encodable {
        var sheetId: Int
        var rowIndex: Int
        var columnIndex: Int
    }

    /// Writes `rows` from `start`. Only the parts of a cell that `fields` names change; a named part the cell leaves
    /// out is cleared.
    struct UpdateCells: Encodable {
        var start: GridCoordinate
        var rows: [RowData]
        var fields: String
    }

    /// Sets the borders of `range`: its outer edges and the lines between its rows and its columns. A border left out
    /// stays as it is.
    struct UpdateBorders: Encodable {
        var range: GridRange
        var top: Border?
        var bottom: Border?
        var left: Border?
        var right: Border?
        var innerHorizontal: Border?
        var innerVertical: Border?
    }

    struct Border: Encodable {
        /// "SOLID" is a thin line.
        var style: String
        var colorStyle: ColorStyle
    }

    struct AddBanding: Encodable {
        var bandedRange: BandedRange
    }

    /// Alternating row colours over `range`; its first row takes the header colour. A cell's own background shows
    /// over the banding. It has no ID: Google picks one, so it cannot clash with another banding of the spreadsheet.
    struct BandedRange: Encodable {
        var range: GridRange
        var rowProperties: BandingProperties
    }

    struct BandingProperties: Encodable {
        var headerColorStyle: ColorStyle?
        var firstBandColorStyle: ColorStyle?
        var secondBandColorStyle: ColorStyle?
    }

    struct SetBasicFilter: Encodable {
        var filter: BasicFilter
    }

    /// The sheet's filter: arrows on the first row of `range`.
    struct BasicFilter: Encodable {
        var range: GridRange
    }
}
