/// The parts of the Sheets API v4 JSON that the adapter reads. Every field the field masks may leave out is optional.
nonisolated enum SheetsJSON {
    /// A `Spreadsheet` resource from `spreadsheets.get`.
    struct Spreadsheet: Decodable {
        var properties: SpreadsheetProperties?
        var sheets: [Sheet]?
    }

    struct SpreadsheetProperties: Decodable {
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
    }

    struct GridProperties: Decodable {
        var rowCount: Int?
        var columnCount: Int?
    }

    struct GridData: Decodable {
        /// Google leaves out trailing empty rows, and sends an empty row as `{}`.
        var rowData: [RowData]?
    }

    struct RowData: Decodable {
        var values: [CellData]?
    }

    struct CellData: Decodable {
        var formattedValue: String?
        var userEnteredValue: ExtendedValue?
    }

    /// What the teacher typed into a cell: exactly one of these is set, or none for an empty cell.
    struct ExtendedValue: Decodable {
        var stringValue: String?
        var numberValue: Double?
        var boolValue: Bool?
        var formulaValue: String?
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
}
