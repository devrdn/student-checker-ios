import Foundation
import Synchronization

/// The teacher's spreadsheets through the Google Sheets API v4, one HTTP request per gateway call.
/// Nothing here runs on the main actor: requests are sent and answers decoded on the concurrent pool.
nonisolated final class GoogleSheetsGateway: SubjectSpreadsheetGateway, Sendable {
    /// A sheet's ID and grid size as Google last described them.
    struct SheetGrid: Sendable {
        var sheetId: Int
        var rowCount: Int
        var columnCount: Int
    }

    /// Google refused a request as malformed (HTTP 400). What that means depends on the request, so the caller decides.
    private struct BadRequest: Error {
        var message: String
    }

    private static let baseURL = URL(string: "https://sheets.googleapis.com/v4/spreadsheets")!
    private static let sheetProperties = "sheetId,title,gridProperties(rowCount,columnCount)"
    private static let infoFields = "properties.title,sheets.properties(\(sheetProperties))"
    /// The unreserved characters of RFC 3986: everything else in a query value is percent-encoded, so a "+" in a title
    /// does not reach Google as a space, nor an "&" as the next parameter.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private let transport: any HTTPTransport
    private let accessToken: @Sendable () async throws -> String
    /// Per spreadsheet, the sheets Google described by title. Every read response refreshes it.
    private let sheetMap = Mutex<[SpreadsheetID: [String: SheetGrid]]>([:])

    /// `accessToken` is asked once per request, so a token refreshed in between is used.
    init(transport: any HTTPTransport, accessToken: @escaping @Sendable () async throws -> String) {
        self.transport = transport
        self.accessToken = accessToken
    }

    // MARK: Gateway

    @concurrent func createSpreadsheet(title: String, sheets: [NewSheet]) async throws -> SpreadsheetID {
        throw GatewayError.rejected("not implemented")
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
        throw GatewayError.rejected("not implemented")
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
        throw GatewayError.rejected("not implemented")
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
        sheetMap.withLock { map in
            var grids = listsEverySheet ? [:] : map[spreadsheet, default: [:]]
            for sheet in sheets {
                let properties = sheet.properties
                grids = grids.filter { $0.value.sheetId != properties.sheetId }
                grids[properties.title] = SheetGrid(sheetId: properties.sheetId,
                                                    rowCount: properties.gridProperties?.rowCount ?? 0,
                                                    columnCount: properties.gridProperties?.columnCount ?? 0)
            }
            map[spreadsheet] = grids
        }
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

    /// `GET /<id>` with `query`, every name and value percent-encoded, decoded as `Response`.
    private func get<Response: Decodable>(_ spreadsheet: SpreadsheetID, query: [(String, String)]) async throws -> Response {
        var components = URLComponents(url: Self.baseURL.appending(path: spreadsheet.rawValue), resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = query
            .map { name, value in "\(Self.percentEncoded(name))=\(Self.percentEncoded(value))" }
            .joined(separator: "&")
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        let body = try await send(request)
        do {
            return try JSONDecoder().decode(Response.self, from: body)
        } catch {
            // A 2xx that is not the Sheets JSON comes from something between the phone and Google, such as a
            // captive portal's page.
            throw GatewayError.temporarilyUnavailable
        }
    }

    private static func percentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved)!
    }

    /// Sends `request` with a fresh access token and returns the body of a 2xx answer. Every failure is thrown as a
    /// `GatewayError`, except a 400, thrown as `BadRequest`; errors of the token closure pass through as they are.
    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        let token = try await accessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body: Data, response: HTTPURLResponse
        do {
            (body, response) = try await transport.send(request)
        } catch let error as URLError {
            throw Self.gatewayError(error)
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
        case 401: return GatewayError.notSignedIn
        case 403: return details?.status == "RESOURCE_EXHAUSTED" ? GatewayError.rateLimited : GatewayError.permissionDenied
        case 404: return GatewayError.spreadsheetNotFound
        case 429: return GatewayError.rateLimited
        case 500...: return GatewayError.temporarilyUnavailable
        default: return GatewayError.rejected(message)
        }
    }
}
