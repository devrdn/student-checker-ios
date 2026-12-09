import Foundation
import Synchronization

/// The teacher's spreadsheets through the Google Sheets API v4, one HTTP request per gateway call.
/// Nothing here runs on the main actor: requests are sent and answers decoded on the concurrent pool.
nonisolated final class GoogleSheetsGateway: SubjectSpreadsheetGateway, Sendable {
    /// A sheet's ID and grid size as Google last described them.
    struct SheetGrid: Equatable, Sendable {
        var sheetId: Int
        var rowCount: Int
        var columnCount: Int

        func count(of dimension: Dimension) -> Int {
            switch dimension {
            case .rows: rowCount
            case .columns: columnCount
            }
        }

        mutating func resize(_ dimension: Dimension, by delta: Int) {
            switch dimension {
            case .rows: rowCount += delta
            case .columns: columnCount += delta
            }
        }
    }

    /// A sheet's grid as a batch found it in the sheet map and as the batch leaves it.
    private struct GridChange {
        var title: String
        var before: SheetGrid
        var after: SheetGrid
    }

    /// Google refused a request as malformed (HTTP 400). What that means depends on the request, so the caller decides.
    private struct BadRequest: Error {
        var message: String
    }

    /// Google refused the access token (HTTP 401). `send` resends the request once with a refreshed token.
    private struct Unauthorized: Error {}

    private static let baseURL = URL(string: "https://sheets.googleapis.com/v4/spreadsheets")!
    private static let sheetProperties = "sheetId,title,gridProperties(rowCount,columnCount)"
    private static let infoFields = "properties.title,sheets.properties(\(sheetProperties))"
    private static let createdFields = "spreadsheetId,sheets.properties(\(sheetProperties))"
    /// The unreserved characters of RFC 3986: everything else in a query value is percent-encoded, so a "+" in a title
    /// does not reach Google as a space, nor an "&" as the next parameter.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private let transport: any HTTPTransport
    private let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String
    private let tokenRejected: @Sendable () async -> Void
    /// Per spreadsheet, the sheets Google described by title. Every read response refreshes it, and every write that
    /// Google accepts updates it.
    private let sheetMap = Mutex<[SpreadsheetID: [String: SheetGrid]]>([:])

    /// `accessToken` is asked once per request, so a token refreshed in between is used; with `forceRefresh` it
    /// refreshes even a token that has not expired. When Google refuses a token it just refreshed, the gateway calls
    /// `tokenRejected` and throws `.notSignedIn`.
    init(transport: any HTTPTransport,
         accessToken: @escaping @Sendable (_ forceRefresh: Bool) async throws -> String,
         tokenRejected: @escaping @Sendable () async -> Void) {
        self.transport = transport
        self.accessToken = accessToken
        self.tokenRejected = tokenRejected
    }

    // MARK: Gateway

    @concurrent func createSpreadsheet(title: String, sheets: [NewSheet]) async throws -> SpreadsheetID {
        let body = SheetsJSON.NewSpreadsheet(properties: SheetsJSON.SpreadsheetProperties(title: title),
                                             sheets: sheets.map(Self.sheetWithGrid))
        let response: SheetsJSON.Spreadsheet
        do {
            response = try Self.decoded(try await post(body, to: Self.url(path: nil, query: [("fields", Self.createdFields)])))
        } catch let refusal as BadRequest {
            throw GatewayError.rejected(refusal.message)
        }
        // Not retried: the spreadsheet may exist, and a second attempt would make another.
        guard let id = response.spreadsheetId else { throw GatewayError.rejected("Google's answer has no spreadsheet ID.") }
        let spreadsheet = SpreadsheetID(rawValue: id)
        remember(response.sheets ?? [], in: spreadsheet, listsEverySheet: true)
        return spreadsheet
    }

    func url(of spreadsheet: SpreadsheetID) -> URL {
        URL(string: "https://docs.google.com/spreadsheets/d/\(spreadsheet.rawValue)/edit")!
    }

    @concurrent func info(of spreadsheet: SpreadsheetID) async throws -> SpreadsheetInfo {
        let response: SheetsJSON.Spreadsheet
        do {
            response = try await get(spreadsheet, query: [("fields", Self.infoFields)])
        } catch let refusal as BadRequest {
            throw GatewayError.rejected(refusal.message)
        }
        let sheets = response.sheets ?? []
        remember(sheets, in: spreadsheet, listsEverySheet: true)
        return SpreadsheetInfo(title: response.properties?.title ?? "", sheetTitles: sheets.map(\.properties.title))
    }

    @concurrent func addSheets(_ sheets: [NewSheet], in spreadsheet: SpreadsheetID) async throws {
        guard !sheets.isEmpty else { return }
        // The app picks the sheet IDs, so one request both adds the sheets and fills them.
        var taken = Set(knownSheets(in: spreadsheet).values.map(\.sheetId))
        var requests: [SheetsJSON.Request] = []
        var added: [(title: String, grid: SheetGrid)] = []
        for sheet in sheets {
            var sheetId: Int
            repeat { sheetId = Int(Int32.random(in: 1...Int32.max)) } while taken.contains(sheetId)
            taken.insert(sheetId)
            let size = Self.gridSize(of: sheet)
            requests.append(SheetsJSON.Request(addSheet: SheetsJSON.AddSheet(properties: Self.properties(of: sheet, sheetId: sheetId))))
            requests.append(SheetsJSON.Request(updateCells: SheetsJSON.UpdateCells(
                start: SheetsJSON.GridCoordinate(sheetId: sheetId, rowIndex: 0, columnIndex: 0),
                rows: Self.rowData(sheet.rows), fields: "userEnteredValue")))
            for row in sheet.hiddenRows.sorted() where row < size.rows {
                requests.append(Self.hiddenByUser(true, Self.range(sheetId, .rows, row)))
            }
            for column in sheet.hiddenColumns.sorted() where column < size.columns {
                requests.append(Self.hiddenByUser(true, Self.range(sheetId, .columns, column)))
            }
            added.append((sheet.title, SheetGrid(sheetId: sheetId, rowCount: size.rows, columnCount: size.columns)))
        }
        do {
            try await post(requests, to: spreadsheet)
        } catch let refusal as BadRequest {
            throw GatewayError.rejected(refusal.message)
        }
        remember(added, in: spreadsheet, listsEverySheet: false)
    }

    @concurrent func readRows(sheets titles: [String], in spreadsheet: SpreadsheetID) async throws -> [[[String]]] {
        let grids = try await readGrids(titles, ranges: titles.map(A1.quoted), cellField: "formattedValue", in: spreadsheet)
        return grids.map { rows in
            Self.trimmed(rows.map { $0.map { $0.formattedValue ?? "" } }, isEmpty: \.isEmpty)
        }
    }

    @concurrent func readContents(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[CellContent]] {
        let grids = try await readGrids([sheet], ranges: [A1.quoted(sheet)], cellField: "userEnteredValue", in: spreadsheet)
        return Self.trimmed(grids[0].map { $0.map { Self.content($0.userEnteredValue) } }) { content in
            if case .empty = content { true } else { false }
        }
    }

    @concurrent func readColumn(_ column: Int, sheets titles: [String], in spreadsheet: SpreadsheetID) async throws -> [[String]] {
        let letters = A1.column(column)
        let ranges = titles.map { "\(A1.quoted($0))!\(letters):\(letters)" }
        let grids = try await readGrids(titles, ranges: ranges, cellField: "formattedValue", in: spreadsheet)
        return grids.map { rows in
            var texts = rows.map { $0.first?.formattedValue ?? "" }
            while texts.last == "" { texts.removeLast() }
            return texts
        }
    }

    @concurrent func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws {
        guard !changes.isEmpty else { return }
        let titles = changes.map(Self.title(of:))
        let known = knownSheets(in: spreadsheet)
        if titles.contains(where: { known[$0] == nil }) {
            _ = try await info(of: spreadsheet)
        }
        var batch = try Self.batch(changes, titles: titles, grids: knownSheets(in: spreadsheet))
        do {
            try await post(batch.requests, to: spreadsheet)
        } catch is BadRequest {
            // The map may be out of date: the teacher deleted, re-made or resized a sheet. Ask Google once more.
            forgetSheets(in: spreadsheet)
            _ = try await info(of: spreadsheet)
            batch = try Self.batch(changes, titles: titles, grids: knownSheets(in: spreadsheet))
            do {
                try await post(batch.requests, to: spreadsheet)
            } catch let refusal as BadRequest {
                throw GatewayError.rejected(refusal.message)
            }
        }
        update(batch.grids, in: spreadsheet)
    }

    // MARK: Writes

    /// The requests for `changes`, each on the sheet titled in `titles` at the same index, and each named sheet's grid
    /// as the batch found it and as the batch leaves it. Throws `.sheetNotFound` for the first title `grids` does not know.
    private static func batch(_ changes: [SheetChange], titles: [String],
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
                if index == grid.count(of: dimension) {
                    requests.append(SheetsJSON.Request(appendDimension: SheetsJSON.AppendDimension(
                        sheetId: sheetId, dimension: name(of: dimension), length: 1)))
                } else {
                    requests.append(SheetsJSON.Request(insertDimension: SheetsJSON.InsertDimension(
                        range: range(sheetId, dimension, index), inheritFromBefore: index > 0)))
                }
                // A new row or column inherits its neighbour's hidden flag and format; it starts plain instead.
                requests.append(hiddenByUser(false, range(sheetId, dimension, index)))
                requests.append(SheetsJSON.Request(repeatCell: SheetsJSON.RepeatCell(
                    range: gridRange(sheetId, dimension, index), cell: SheetsJSON.CellData(), fields: "userEnteredFormat")))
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
            }
            grids[title] = grid
        }
        var named: Set<String> = []
        let touched = titles.filter { named.insert($0).inserted }.map { GridChange(title: $0, before: known[$0]!, after: grids[$0]!) }
        return (requests, touched)
    }

    private static func title(of change: SheetChange) -> String {
        switch change {
        case .insert(_, _, let sheet), .delete(_, _, let sheet), .move(_, _, _, let sheet),
             .writeRow(_, _, let sheet), .writeCell(_, _, _, _, _, let sheet):
            sheet
        }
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

    /// A sheet of `createSpreadsheet`, with its cells and its rows' and columns' hidden flags.
    private static func sheetWithGrid(_ sheet: NewSheet) -> SheetsJSON.SheetWithGrid {
        let size = gridSize(of: sheet)
        let grid = SheetsJSON.StartingGrid(
            rowData: rowData(sheet.rows),
            rowMetadata: (0..<size.rows).map { SheetsJSON.DimensionProperties(hiddenByUser: sheet.hiddenRows.contains($0)) },
            columnMetadata: (0..<size.columns).map { SheetsJSON.DimensionProperties(hiddenByUser: sheet.hiddenColumns.contains($0)) })
        return SheetsJSON.SheetWithGrid(properties: properties(of: sheet, sheetId: nil), data: [grid])
    }

    private static func properties(of sheet: NewSheet, sheetId: Int?) -> SheetsJSON.NewSheetProperties {
        let size = gridSize(of: sheet)
        return SheetsJSON.NewSheetProperties(sheetId: sheetId, title: sheet.title,
                                             gridProperties: SheetsJSON.GridProperties(rowCount: size.rows, columnCount: size.columns))
    }

    /// Exactly the sheet's rows by its widest row, and at least one cell, as Google allows no smaller grid.
    private static func gridSize(of sheet: NewSheet) -> (rows: Int, columns: Int) {
        (max(sheet.rows.count, 1), max(sheet.rows.map(\.count).max() ?? 0, 1))
    }

    /// Rows of text; an empty string sends no value.
    private static func rowData(_ rows: [[String]]) -> [SheetsJSON.RowData] {
        rows.map { row in
            SheetsJSON.RowData(values: row.map { text in
                SheetsJSON.CellData(userEnteredValue: text.isEmpty ? nil : SheetsJSON.ExtendedValue(stringValue: text))
            })
        }
    }

    // MARK: Reads

    /// One `spreadsheets.get` with `ranges`, one range per title in `titles`. Returns each range's rows of cells, in
    /// the order of `titles`, with only `cellField` of each cell asked for.
    private func readGrids(_ titles: [String], ranges: [String], cellField: String,
                           in spreadsheet: SpreadsheetID) async throws -> [[[SheetsJSON.CellData]]] {
        // Without ranges Google would send every cell of every sheet.
        guard !titles.isEmpty else { return [] }
        let fields = "sheets(properties(\(Self.sheetProperties)),data(rowData(values(\(cellField)))))"
        let response: SheetsJSON.Spreadsheet
        do {
            response = try await get(spreadsheet, query: ranges.map { ("ranges", $0) } + [("fields", fields)])
        } catch let refusal as BadRequest {
            throw try await readError(refusal, titles: titles, in: spreadsheet)
        }
        let sheets = response.sheets ?? []
        remember(sheets, in: spreadsheet, listsEverySheet: false)
        // Google lists the sheets in the spreadsheet's order, each with one grid per range asked of it, in order.
        var gridsTaken: [String: Int] = [:]
        return try titles.map { title in
            guard let sheet = sheets.first(where: { $0.properties.title == title }) else {
                throw GatewayError.sheetNotFound(title)
            }
            let index = gridsTaken[title, default: 0]
            gridsTaken[title] = index + 1
            let grids = sheet.data ?? []
            let rows = index < grids.count ? grids[index].rowData ?? [] : []
            return rows.map { $0.values ?? [] }
        }
    }

    /// A read Google refused as malformed. One metadata request tells a sheet the teacher renamed or deleted (the
    /// first one asked for that is gone) from any other refusal.
    private func readError(_ refusal: BadRequest, titles: [String], in spreadsheet: SpreadsheetID) async throws -> GatewayError {
        let existing = Set(try await info(of: spreadsheet).sheetTitles)
        if let missing = titles.first(where: { !existing.contains($0) }) {
            return .sheetNotFound(missing)
        }
        return .rejected(refusal.message)
    }

    /// Records the sheets a response described. When it `listsEverySheet`, a title it does not list is forgotten;
    /// otherwise only an older title of a described sheet's ID is.
    private func remember(_ sheets: [SheetsJSON.Sheet], in spreadsheet: SpreadsheetID, listsEverySheet: Bool) {
        let described = sheets.map { sheet in
            let properties = sheet.properties
            return (properties.title, SheetGrid(sheetId: properties.sheetId,
                                                rowCount: properties.gridProperties?.rowCount ?? 0,
                                                columnCount: properties.gridProperties?.columnCount ?? 0))
        }
        remember(described, in: spreadsheet, listsEverySheet: listsEverySheet)
    }

    private func remember(_ sheets: [(title: String, grid: SheetGrid)], in spreadsheet: SpreadsheetID, listsEverySheet: Bool) {
        sheetMap.withLock { map in
            var grids = listsEverySheet ? [:] : map[spreadsheet, default: [:]]
            for (title, grid) in sheets {
                grids = grids.filter { $0.value.sheetId != grid.sheetId }
                grids[title] = grid
            }
            map[spreadsheet] = grids
        }
    }

    /// Stores each grid a batch left. When a read stored another grid for that sheet while the batch was on its way, the
    /// read may have counted the sheet before Google applied the batch, so the counts are no longer known: the sheet is
    /// forgotten and the next batch on it asks Google first. Only a grid that already equals the batch's result stays.
    private func update(_ changes: [GridChange], in spreadsheet: SpreadsheetID) {
        sheetMap.withLock { map in
            guard var grids = map[spreadsheet] else { return }
            for change in changes {
                switch grids[change.title] {
                case change.before: grids[change.title] = change.after
                case change.after: break
                default: grids[change.title] = nil
                }
            }
            map[spreadsheet] = grids
        }
    }

    private func knownSheets(in spreadsheet: SpreadsheetID) -> [String: SheetGrid] {
        sheetMap.withLock { $0[spreadsheet] ?? [:] }
    }

    private func forgetSheets(in spreadsheet: SpreadsheetID) {
        sheetMap.withLock { $0[spreadsheet] = nil }
    }

    /// Without trailing empty cells in each row and without trailing empty rows.
    private static func trimmed<Value>(_ rows: [[Value]], isEmpty: (Value) -> Bool) -> [[Value]] {
        var rows = rows.map { row in
            var row = row
            while let last = row.last, isEmpty(last) { row.removeLast() }
            return row
        }
        while rows.last?.isEmpty == true { rows.removeLast() }
        return rows
    }

    /// A cell as the teacher typed it; a checkbox's value reads as the text Sheets shows for it.
    private static func content(_ value: SheetsJSON.ExtendedValue?) -> CellContent {
        if let formula = value?.formulaValue { return .formula(formula) }
        if let text = value?.stringValue { return .text(text) }
        if let number = value?.numberValue { return .number(number) }
        if let bool = value?.boolValue { return .text(bool ? "TRUE" : "FALSE") }
        return .empty
    }

    // MARK: Transport

    /// `GET /<id>` with `query`, decoded as `Response`.
    private func get<Response: Decodable>(_ spreadsheet: SpreadsheetID, query: [(String, String)]) async throws -> Response {
        var request = URLRequest(url: Self.url(path: spreadsheet.rawValue, query: query))
        request.httpMethod = "GET"
        return try Self.decoded(try await send(request))
    }

    /// `POST /<id>:batchUpdate` with `requests`; Google's answer is not needed.
    private func post(_ requests: [SheetsJSON.Request], to spreadsheet: SpreadsheetID) async throws {
        _ = try await post(SheetsJSON.BatchUpdate(requests: requests),
                           to: Self.url(path: "\(spreadsheet.rawValue):batchUpdate", query: []))
    }

    /// POSTs `body` as JSON to `url` and returns the body of the answer.
    private func post(_ body: some Encodable, to url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            // Only a NaN or an infinity fails to encode, and Google could not store it either.
            request.httpBody = try JSONEncoder().encode(body)
        } catch is EncodingError {
            throw GatewayError.rejected("A number in the change is not finite.")
        }
        return try await send(request)
    }

    /// The API's URL for `path` (none for the spreadsheets collection) with `query`, every name and value
    /// percent-encoded.
    private static func url(path: String?, query: [(String, String)]) -> URL {
        let url = path.map { baseURL.appending(path: $0) } ?? baseURL
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.percentEncodedQuery = query
                .map { name, value in "\(percentEncoded(name))=\(percentEncoded(value))" }
                .joined(separator: "&")
        }
        return components.url!
    }

    private static func decoded<Response: Decodable>(_ body: Data) throws -> Response {
        do {
            return try JSONDecoder().decode(Response.self, from: body)
        } catch {
            // A 2xx that is not JSON at all comes from something between the phone and Google, such as a captive
            // portal's page, and may go away. JSON of another shape is Google's own answer: asking again would get the
            // same one.
            guard (try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed)) != nil else {
                throw GatewayError.temporarilyUnavailable
            }
            throw GatewayError.rejected("Google's answer could not be read.")
        }
    }

    private static func percentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved)!
    }

    /// Sends `request` with a fresh access token and returns the body of a 2xx answer. Every failure is thrown as a
    /// `GatewayError`, except a 400, thrown as `BadRequest`, and a cancelled request, thrown as `CancellationError`;
    /// errors of the token closure pass through as they are.
    ///
    /// A 401 means Google no longer honours the token although it has not expired (the teacher revoked access, or
    /// Google ended the session), so the request is sent once more with a token refreshed for it. When Google refuses
    /// that one too, the sign-in is dead: `tokenRejected` is told and `.notSignedIn` thrown.
    private func send(_ request: URLRequest) async throws -> Data {
        do {
            return try await send(request, forceRefresh: false)
        } catch is Unauthorized {
            do {
                return try await send(request, forceRefresh: true)
            } catch is Unauthorized {
                await tokenRejected()
                throw GatewayError.notSignedIn
            }
        }
    }

    /// Sends `request` once, with a token asked for with `forceRefresh`. Like `send(_:)`, but a 401 is thrown as
    /// `Unauthorized`.
    private func send(_ request: URLRequest, forceRefresh: Bool) async throws -> Data {
        var request = request
        let token = try await accessToken(forceRefresh)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body: Data, response: HTTPURLResponse
        do {
            (body, response) = try await transport.send(request)
        } catch let error as URLError where error.code == .cancelled {
            // URLSession's way of saying the task that sent the request was cancelled.
            throw CancellationError()
        } catch let error as URLError {
            throw Self.gatewayError(error)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            throw GatewayError.temporarilyUnavailable
        }
        if let error = Self.error(status: response.statusCode, body: body) { throw error }
        return body
    }

    private static func gatewayError(_ error: URLError) -> GatewayError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
            .offline
        default:
            .temporarilyUnavailable
        }
    }

    /// The error an answer with `status` stands for, or nil for a 2xx.
    private static func error(status: Int, body: Data) -> (any Error)? {
        guard !(200..<300).contains(status) else { return nil }
        let details = (try? JSONDecoder().decode(SheetsJSON.ErrorResponse.self, from: body))?.error
        let message = details?.message ?? "HTTP \(status)"
        switch status {
        case 400: return BadRequest(message: message)
        case 401: return Unauthorized()
        case 403: return details?.status == "RESOURCE_EXHAUSTED" ? GatewayError.rateLimited : GatewayError.permissionDenied
        case 404: return GatewayError.spreadsheetNotFound
        case 429: return GatewayError.rateLimited
        case 500...: return GatewayError.temporarilyUnavailable
        default: return GatewayError.rejected(message)
        }
    }
}
