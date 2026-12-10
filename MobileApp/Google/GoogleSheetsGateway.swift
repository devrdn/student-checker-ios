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
    struct GridChange {
        var title: String
        var before: SheetGrid
        var after: SheetGrid
    }

    /// Google refused a request as malformed (HTTP 400). What that means depends on the request, so the caller decides.
    private struct BadRequest: Error {
        var message: String
    }

    /// Google refused the access token (HTTP 401). `send` resends the request once with a refreshed token.
    private struct Unauthorized: Error {
        /// The access token Google refused.
        var token: String
    }

    private static let baseURL = URL(string: "https://sheets.googleapis.com/v4/spreadsheets")!
    private static let sheetProperties = "sheetId,title,gridProperties(rowCount,columnCount)"
    private static let infoFields = "properties.title,sheets.properties(\(sheetProperties))"
    private static let createdFields = "spreadsheetId,sheets.properties(\(sheetProperties))"
    /// The unreserved characters of RFC 3986: everything else in a query value is percent-encoded, so a "+" in a title
    /// does not reach Google as a space, nor an "&" as the next parameter.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private let transport: any HTTPTransport
    private let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String
    private let tokenRejected: @Sendable (_ token: String) async -> Void
    /// Per spreadsheet, the sheets Google described by title. Every read response refreshes it, and every write that
    /// Google accepts updates it.
    private let sheetMap = Mutex<[SpreadsheetID: [String: SheetGrid]]>([:])

    /// `accessToken` is asked once per request, so a token refreshed in between is used; with `forceRefresh` it
    /// refreshes even a token that has not expired. When Google refuses a token it just refreshed, the gateway calls
    /// `tokenRejected` with that token and throws `.notSignedIn`.
    init(transport: any HTTPTransport,
         accessToken: @escaping @Sendable (_ forceRefresh: Bool) async throws -> String,
         tokenRejected: @escaping @Sendable (_ token: String) async -> Void) {
        self.transport = transport
        self.accessToken = accessToken
        self.tokenRejected = tokenRejected
    }

    // MARK: Gateway

    @concurrent func createSpreadsheet(title: String, sheets: [NewSheet]) async throws -> SpreadsheetID {
        let body = SheetsJSON.NewSpreadsheet(properties: SheetsJSON.SpreadsheetProperties(title: title),
                                             sheets: sheets.map(SheetsRequests.sheetWithGrid))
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
        await style(sheets, createdAs: response.sheets ?? [], in: spreadsheet)
        return spreadsheet
    }

    /// Styles the styled sheets among `sheets` with one more request, each found by its title among the sheets
    /// Google created (in any case); no request when none is styled. These are the requests an added sheet gets
    /// (`SheetsRequests.styleRequests`), so both paths style alike. A failure leaves the sheets plain instead of
    /// failing the creation, since the spreadsheet exists and trying again would make another.
    private func style(_ sheets: [NewSheet], createdAs created: [SheetsJSON.Sheet], in spreadsheet: SpreadsheetID) async {
        let requests = sheets.filter(\.isStyled).flatMap { sheet -> [SheetsJSON.Request] in
            guard let properties = (created.first { $0.properties.title == sheet.title }
                                    ?? created.first { Self.isSameTitle($0.properties.title, sheet.title) })?.properties else {
                return []
            }
            return SheetsRequests.styleRequests(of: sheet, sheetId: properties.sheetId)
        }
        guard !requests.isEmpty else { return }
        // Deliberately swallowed (controller's ruling): a refused or failed styling leaves the sheets plain, while
        // throwing would lose the spreadsheet just made and a retry would create another.
        try? await post(requests, to: spreadsheet)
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
        // The app picks the sheet IDs, so one request both adds the sheets and fills them, and the next styles them.
        var taken = Set(knownSheets(in: spreadsheet).values.map(\.sheetId))
        var requests: [SheetsJSON.Request] = []
        var styleRequests: [SheetsJSON.Request] = []
        var added: [(title: String, grid: SheetGrid)] = []
        for sheet in sheets {
            var sheetId: Int
            repeat { sheetId = Int(Int32.random(in: 1...Int32.max)) } while taken.contains(sheetId)
            taken.insert(sheetId)
            let new = SheetsRequests.addSheet(sheet, sheetId: sheetId)
            requests += new.requests
            styleRequests += SheetsRequests.styleRequests(of: sheet, sheetId: sheetId)
            added.append((sheet.title, new.grid))
        }
        do {
            try await post(requests, to: spreadsheet)
        } catch let refusal as BadRequest {
            throw GatewayError.rejected(refusal.message)
        }
        remember(added, in: spreadsheet, listsEverySheet: false)
        guard !styleRequests.isEmpty else { return }
        // Deliberately swallowed (controller's ruling), as after `createSpreadsheet`: the sheets exist, and a refused
        // or failed styling leaves them plain but usable, while throwing would stop the layout that fills them, and
        // with it every Defense of the Subject. The style requests touch only formats, never the grid in the map.
        try? await post(styleRequests, to: spreadsheet)
    }

    @concurrent func readRows(sheets titles: [String], in spreadsheet: SpreadsheetID) async throws -> [[[String]]] {
        let grids = try await readGrids(titles, ranges: titles.map(A1.quoted), cellField: "formattedValue", in: spreadsheet)
        return grids.map { rows in
            Self.trimmed(rows.map { $0.map { $0.formattedValue ?? "" } }, isEmpty: \.isEmpty)
        }
    }

    @concurrent func readContents(sheets titles: [String], in spreadsheet: SpreadsheetID) async throws -> [[[CellContent]]?] {
        let grids = try await readGridsAllowingMissing(titles, ranges: titles.map(A1.quoted), cellField: "userEnteredValue",
                                                       in: spreadsheet)
        return grids.map { grid in
            grid.map { rows in
                Self.trimmed(rows.map { $0.map { Self.content($0.userEnteredValue) } }) { content in
                    if case .empty = content { true } else { false }
                }
            }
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
        let asked = changes.map(SheetsRequests.title(of:))
        var titles = Self.resolved(asked, in: knownSheets(in: spreadsheet))
        if titles.contains(where: { knownSheets(in: spreadsheet)[$0] == nil }) {
            _ = try await info(of: spreadsheet)
            titles = Self.resolved(asked, in: knownSheets(in: spreadsheet))
        }
        var batch = try SheetsRequests.batch(changes, titles: titles, grids: knownSheets(in: spreadsheet))
        do {
            try await post(batch.requests, to: spreadsheet)
        } catch is BadRequest {
            // The map may be out of date: the teacher deleted, re-made or resized a sheet. Ask Google once more.
            forgetSheets(in: spreadsheet)
            _ = try await info(of: spreadsheet)
            titles = Self.resolved(asked, in: knownSheets(in: spreadsheet))
            batch = try SheetsRequests.batch(changes, titles: titles, grids: knownSheets(in: spreadsheet))
            do {
                try await post(batch.requests, to: spreadsheet)
            } catch let refusal as BadRequest {
                throw GatewayError.rejected(refusal.message)
            }
        }
        update(batch.grids, in: spreadsheet)
    }

    // MARK: Reads

    /// One `spreadsheets.get` with `ranges`, one range per title in `titles`. Returns each range's rows of cells, in
    /// the order of `titles`, with only `cellField` of each cell asked for.
    private func readGrids(_ titles: [String], ranges: [String], cellField: String,
                           in spreadsheet: SpreadsheetID) async throws -> [[[SheetsJSON.ReadCellData]]] {
        do {
            return try await fetchGrids(titles, ranges: ranges, cellField: cellField, in: spreadsheet)
        } catch let refusal as BadRequest {
            throw try await readError(refusal, titles: titles, in: spreadsheet)
        }
    }

    /// As `readGrids`, but a title the spreadsheet has no sheet of gives `nil`. Google refuses the whole request when
    /// one range names a missing sheet, so a refusal asks `info(of:)` once and re-reads only the sheets that exist
    /// (no re-read when none does). A refusal with no sheet missing is `.rejected`.
    private func readGridsAllowingMissing(_ titles: [String], ranges: [String], cellField: String,
                                          in spreadsheet: SpreadsheetID) async throws -> [[[SheetsJSON.ReadCellData]]?] {
        do {
            return try await fetchGrids(titles, ranges: ranges, cellField: cellField, in: spreadsheet)
        } catch let refusal as BadRequest {
            let existing = try await info(of: spreadsheet).sheetTitles
            // Ignoring case, as Google resolves a range's sheet name (`fetchGrids`).
            let present = titles.indices.filter { index in existing.contains { Self.isSameTitle($0, titles[index]) } }
            guard present.count < titles.count else { throw GatewayError.rejected(refusal.message) }
            var result = [[[SheetsJSON.ReadCellData]]?](repeating: nil, count: titles.count)
            guard !present.isEmpty else { return result }
            do {
                let grids = try await fetchGrids(present.map { titles[$0] }, ranges: present.map { ranges[$0] },
                                                 cellField: cellField, in: spreadsheet)
                for (position, index) in present.enumerated() { result[index] = grids[position] }
            } catch let again as BadRequest {
                throw GatewayError.rejected(again.message)
            }
            return result
        }
    }

    /// One `spreadsheets.get`; throws `BadRequest` when Google refuses it and `sheetNotFound` when the answer lacks a sheet.
    private func fetchGrids(_ titles: [String], ranges: [String], cellField: String,
                            in spreadsheet: SpreadsheetID) async throws -> [[[SheetsJSON.ReadCellData]]] {
        // Without ranges Google would send every cell of every sheet.
        guard !titles.isEmpty else { return [] }
        let fields = "sheets(properties(\(Self.sheetProperties)),data(rowData(values(\(cellField)))))"
        let response: SheetsJSON.Spreadsheet = try await get(spreadsheet, query: ranges.map { ("ranges", $0) } + [("fields", fields)])
        let sheets = response.sheets ?? []
        remember(sheets, in: spreadsheet, listsEverySheet: false)
        // Google lists the sheets in the spreadsheet's order, each with one grid per range asked of it, in order. It
        // may resolve a range's sheet name ignoring case and answer with the sheet's own title; titles are unique
        // ignoring case, so that sheet is the one asked for.
        var gridsTaken: [String: Int] = [:]
        return try titles.map { title in
            guard let sheet = sheets.first(where: { $0.properties.title == title })
                    ?? sheets.first(where: { Self.isSameTitle($0.properties.title, title) }) else {
                throw GatewayError.sheetNotFound(title)
            }
            let index = gridsTaken[sheet.properties.title, default: 0]
            gridsTaken[sheet.properties.title] = index + 1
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
    /// forgotten and the next batch on it asks Google first, even when that grid equals the batch's result: the read
    /// cannot be told apart from one that saw the batch already applied. Only a map that still holds the grid the batch
    /// was built from takes the result.
    private func update(_ changes: [GridChange], in spreadsheet: SpreadsheetID) {
        sheetMap.withLock { map in
            guard var grids = map[spreadsheet] else { return }
            for change in changes {
                grids[change.title] = grids[change.title] == change.before ? change.after : nil
            }
            map[spreadsheet] = grids
        }
    }

    /// Sheets compares titles ignoring case, and never holds two that differ only in case.
    private static func isSameTitle(_ first: String, _ second: String) -> Bool {
        first.caseInsensitiveCompare(second) == .orderedSame
    }

    /// Each title as the sheet map knows it: itself when known, else the known title equal to it ignoring case (a
    /// change planned on a sheet a read found under another case), else itself.
    private static func resolved(_ titles: [String], in known: [String: SheetGrid]) -> [String] {
        titles.map { title in
            known[title] != nil ? title : known.keys.first { isSameTitle($0, title) } ?? title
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
    /// percent-encoded. Every URL asks for JSON without indentation, which is most of the bytes of a grid of short
    /// cells.
    private static func url(path: String?, query: [(String, String)]) -> URL {
        let url = path.map { baseURL.appending(path: $0) } ?? baseURL
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = (query + [("prettyPrint", "false")])
            .map { name, value in "\(percentEncoded(name))=\(percentEncoded(value))" }
            .joined(separator: "&")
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
    /// `GatewayError`, except a 400, thrown as `BadRequest`, a cancelled request, thrown as `CancellationError`, and a
    /// deferrable request refused in Low Data Mode, thrown as `DeferredInLowDataMode`; errors of the token closure
    /// pass through as they are.
    ///
    /// A 401 means Google no longer honours the token although it has not expired (the teacher revoked access, or
    /// Google ended the session), so the request is sent once more with a token refreshed for it. When Google refuses
    /// that one too, the sign-in is dead: `tokenRejected` is told the refused token, so that a sign-in made meanwhile,
    /// with another token, is not ended by it, and `.notSignedIn` thrown.
    private func send(_ request: URLRequest) async throws -> Data {
        do {
            return try await send(request, forceRefresh: false)
        } catch is Unauthorized {
            do {
                return try await send(request, forceRefresh: true)
            } catch let refusal as Unauthorized {
                await tokenRejected(refusal.token)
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
        request.allowsConstrainedNetworkAccess = !DeferrableRequest.isDeferrable.get()
        let body: Data, response: HTTPURLResponse
        do {
            (body, response) = try await transport.send(request)
        } catch let error as URLError where error.networkUnavailableReason == .constrained {
            // Low Data Mode, and the request may wait for another network.
            throw DeferredInLowDataMode()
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
        if response.statusCode == 401 { throw Unauthorized(token: token) }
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

    /// The error an answer with `status` stands for, or nil for a 2xx. A 401 is handled by `send(_:forceRefresh:)`.
    private static func error(status: Int, body: Data) -> (any Error)? {
        guard !(200..<300).contains(status) else { return nil }
        let details = (try? JSONDecoder().decode(SheetsJSON.ErrorResponse.self, from: body))?.error
        let message = details?.message ?? "HTTP \(status)"
        switch status {
        case 400: return BadRequest(message: message)
        case 403: return details?.status == "RESOURCE_EXHAUSTED" ? GatewayError.rateLimited : GatewayError.permissionDenied
        case 404: return GatewayError.spreadsheetNotFound
        case 429: return GatewayError.rateLimited
        case 500...: return GatewayError.temporarilyUnavailable
        default: return GatewayError.rejected(message)
        }
    }
}
