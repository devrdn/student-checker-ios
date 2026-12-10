import Foundation
import Synchronization
import Testing
@testable import MobileApp

@MainActor
@Suite struct GoogleSheetsGatewayTests {
    private let transport = StubTransport()
    private let spreadsheet = SpreadsheetID(rawValue: "S1")

    private static let infoFields = "properties.title,sheets.properties(sheetId,title,gridProperties(rowCount,columnCount))"
    private static let displayedFields = "sheets(properties(sheetId,title,gridProperties(rowCount,columnCount)),data(rowData(values(formattedValue))))"
    private static let contentFields = "sheets(properties(sheetId,title,gridProperties(rowCount,columnCount)),data(rowData(values(userEnteredValue))))"

    /// The gateway as the app holds it: through the protocol.
    private func makeGateway(accessToken: @escaping @Sendable () async throws -> String = { "token" }) -> any SubjectSpreadsheetGateway {
        GoogleSheetsGateway(transport: transport, accessToken: { _ in try await accessToken() }, tokenRejected: { _ in })
    }

    /// The gateway with `signIn` handing out its access tokens and hearing about a token Google refused.
    private func makeGateway(signIn: RecordingSignIn) -> any SubjectSpreadsheetGateway {
        GoogleSheetsGateway(transport: transport, accessToken: { try signIn.token(forceRefresh: $0) },
                            tokenRejected: { signIn.tokenWasRejected($0) })
    }

    /// The percent-decoded values of query parameter `name`, in order.
    private func query(_ name: String, of request: URLRequest) -> [String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.filter { $0.name == name }.compactMap(\.value)
    }

    /// A sheet's `properties` as Google sends them.
    private static func properties(_ title: String, id: Int, rows: Int = 1000, columns: Int = 26) -> String {
        #"{"sheetId":\#(id),"title":"\#(title)","gridProperties":{"rowCount":\#(rows),"columnCount":\#(columns)}}"#
    }

    /// The answer to `info(of:)` for a spreadsheet with these sheets.
    private static func infoJSON(title: String = "Web development", sheets: [String]) -> String {
        let sheets = sheets.enumerated().map { #"{"properties":\#(properties($1, id: $0))}"# }
        return #"{"properties":{"title":"\#(title)"},"sheets":[\#(sheets.joined(separator: ","))]}"#
    }

    private static func errorJSON(_ code: Int, _ status: String, _ message: String = "Google says no") -> String {
        #"{"error":{"code":\#(code),"message":"\#(message)","status":"\#(status)"}}"#
    }

    /// The answer to `info(of:)` listing exactly these sheets, with their IDs and grid sizes.
    private static func gridsJSON(_ grids: [(title: String, id: Int, rows: Int, columns: Int)]) -> String {
        let sheets = grids.map { #"{"properties":\#(properties($0.title, id: $0.id, rows: $0.rows, columns: $0.columns))}"# }
        return #"{"properties":{"title":"Web development"},"sheets":[\#(sheets.joined(separator: ","))]}"#
    }

    /// Fills the sheet map of `gateway` through one `info(of:)`.
    private func warm(_ gateway: any SubjectSpreadsheetGateway, _ grids: [(title: String, id: Int, rows: Int, columns: Int)]) async throws {
        transport.enqueue(json: Self.gridsJSON(grids))
        _ = try await gateway.info(of: spreadsheet)
    }

    /// A POST's JSON body.
    private func body(of request: URLRequest) throws -> NSDictionary {
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    /// The requests of a `batchUpdate` POST to `spreadsheet`, each as its one kind and that kind's parameters.
    private func batch(_ request: URLRequest, in spreadsheet: SpreadsheetID? = nil) throws -> [(kind: String, value: NSDictionary)] {
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/v4/spreadsheets/\((spreadsheet ?? self.spreadsheet).rawValue):batchUpdate")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let requests = try #require(try body(of: request)["requests"] as? [NSDictionary])
        return try requests.map { request in
            try #require(request.count == 1)
            let kind = try #require(request.allKeys.first as? String)
            return (kind, try #require(request[kind] as? NSDictionary))
        }
    }

    /// The sheet IDs a batch's `updateCells` requests start at, in order.
    private func updatedSheetIDs(_ request: URLRequest) throws -> [Int?] {
        try batch(request).map { ($0.value["start"] as? NSDictionary)?["sheetId"] as? Int }
    }

    /// One row or column as a `DimensionRange`.
    private static func range(_ sheetId: Int, _ dimension: String, _ index: Int) -> NSDictionary {
        ["sheetId": sheetId, "dimension": dimension, "startIndex": index, "endIndex": index + 1]
    }

    /// The `updateDimensionProperties` that shows or hides one row or column.
    private static func hidden(_ hidden: Bool, _ range: NSDictionary) -> NSDictionary {
        ["range": range, "properties": ["hiddenByUser": hidden], "fields": "hiddenByUser"]
    }

    /// Every `userEnteredFormat` field but `numberFormat`, so an inserted row or column keeps the number format.
    private static let formatResetFields = [
        "backgroundColor", "backgroundColorStyle", "borders", "padding", "horizontalAlignment", "verticalAlignment",
        "wrapStrategy", "textDirection", "textFormat", "hyperlinkDisplayType", "textRotation",
    ].map { "userEnteredFormat.\($0)" }.joined(separator: ",")

    /// The `repeatCell` that resets the format of one row or column, except its number format.
    private static func formatReset(_ gridRange: NSDictionary) -> NSDictionary {
        ["range": gridRange, "cell": NSDictionary(), "fields": formatResetFields]
    }

    /// The `repeatCell` that resets the whole format of one column, number format included.
    private static func columnFormatReset(_ gridRange: NSDictionary) -> NSDictionary {
        ["range": gridRange, "cell": NSDictionary(), "fields": "userEnteredFormat"]
    }

    /// The `copyPaste` that gives an appended row or column the format of the one before it.
    private static func formatCopy(from source: NSDictionary, to destination: NSDictionary) -> NSDictionary {
        ["source": source, "destination": destination, "pasteType": "PASTE_FORMAT"]
    }

    private static func start(_ sheetId: Int, row: Int, column: Int) -> NSDictionary {
        ["sheetId": sheetId, "rowIndex": row, "columnIndex": column]
    }

    /// `sheet` without the Group sheet look and frozen panes, for a test of grids, hidden flags and sheet IDs alone (the look has its
    /// own tests under "Group sheet style").
    private static func unstyled(_ sheet: NewSheet) -> NewSheet {
        var sheet = sheet
        sheet.isStyled = false
        sheet.frozenRows = 0
        sheet.frozenColumns = 0
        return sheet
    }

    // MARK: Reads

    @Test func readRowsAsksForAllSheetsInOneRequestAndTrims() async throws {
        // Google lists sheets in the spreadsheet's order, which here is not the order asked for.
        transport.enqueue(json: #"""
        {"sheets":[
          {"properties":\#(Self.properties("Works", id: 2)),
           "data":[{"rowData":[{"values":[{"formattedValue":"ID"}]}]}]},
          {"properties":\#(Self.properties("Students", id: 1)),
           "data":[{"rowData":[
             {"values":[{"formattedValue":"ID"},{"formattedValue":"Full Name"},{}]},
             {"values":[{"formattedValue":"a"},{"formattedValue":"Ann"}]},
             {},
             {"values":[{},{}]}
           ]}]}
        ]}
        """#)

        let rows = try await makeGateway().readRows(sheets: ["Students", "Works"], in: spreadsheet)

        #expect(rows == [[["ID", "Full Name"], ["a", "Ann"]], [["ID"]]])
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.host() == "sheets.googleapis.com")
        #expect(request.url?.path() == "/v4/spreadsheets/S1")
        #expect(query("ranges", of: request) == ["'Students'", "'Works'"])
        #expect(query("fields", of: request) == [Self.displayedFields])
    }

    @Test func readColumnUsesAColumnRange() async throws {
        let gateway = makeGateway()
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Journal", id: 3)),
          "data":[{"rowData":[{"values":[{"formattedValue":"ID"}]},{},{"values":[{"formattedValue":"x"}]},{"values":[{}]}]}]}]}
        """#)
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Journal", id: 3)),"data":[{}]}]}"#)

        let first = try await gateway.readColumn(0, sheets: ["Journal"], in: spreadsheet)
        let second = try await gateway.readColumn(27, sheets: ["Journal"], in: spreadsheet)

        #expect(first == [["ID", "", "x"]])
        #expect(second == [[]])
        let requests = transport.requests
        try #require(requests.count == 2)
        #expect(query("ranges", of: requests[0]) == ["'Journal'!A:A"])
        #expect(query("ranges", of: requests[1]) == ["'Journal'!AB:AB"])
        #expect(query("fields", of: requests[1]) == [Self.displayedFields])
        #expect([0, 25, 26, 27, 701, 702].map(A1.column) == ["A", "Z", "AA", "AB", "ZZ", "AAA"])
    }

    @Test func readContentsKeepsFormulasAndTypes() async throws {
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Summary", id: 5)),
          "data":[{"rowData":[{"values":[
            {"userEnteredValue":{"formulaValue":"=IFERROR(AVERAGE(D3:E3),\"\")"}},
            {"userEnteredValue":{"numberValue":7}},
            {"userEnteredValue":{"stringValue":"21-1"}},
            {},
            {"userEnteredValue":{"boolValue":true}},
            {}
          ]},{}]}]}]}
        """#)

        let contents = try await makeGateway().readContents(sheets: ["Summary"], in: spreadsheet)

        #expect(contents == [[[.formula(#"=IFERROR(AVERAGE(D3:E3),"")"#), .number(7), .text("21-1"), .empty, .text("TRUE")]]])
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(query("ranges", of: request) == ["'Summary'"])
        #expect(query("fields", of: request) == [Self.contentFields])
    }

    @Test func readContentsOfSeveralSheetsIsOneRequest() async throws {
        transport.enqueue(json: #"""
        {"sheets":[
          {"properties":\#(Self.properties("Summary", id: 5)),"data":[{"rowData":[{"values":[{"userEnteredValue":{"formulaValue":"=A1"}}]}]}]},
          {"properties":\#(Self.properties("Journal", id: 6)),"data":[{"rowData":[{"values":[{"userEnteredValue":{"stringValue":"x"}}]}]}]}]}
        """#)

        let contents = try await makeGateway().readContents(sheets: ["Summary", "Journal"], in: spreadsheet)

        #expect(contents == [[[.formula("=A1")]], [[.text("x")]]])
        #expect(transport.requests.count == 1)
        #expect(query("ranges", of: try #require(transport.requests.first)) == ["'Summary'", "'Journal'"])
    }

    @Test func readContentsGivesNilForAMissingSheet() async throws {
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Unable to parse range: 'Gone'"))
        transport.enqueue(json: Self.infoJSON(sheets: ["Summary"]))
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Summary", id: 5)),
          "data":[{"rowData":[{"values":[{"userEnteredValue":{"stringValue":"h"}}]}]}]}]}
        """#)

        let contents = try await makeGateway().readContents(sheets: ["Summary", "Gone"], in: spreadsheet)

        #expect(contents == [[[.text("h")]], nil])
        let requests = transport.requests
        try #require(requests.count == 3)
        #expect(query("fields", of: requests[1]) == [Self.infoFields])
        #expect(query("ranges", of: requests[2]) == ["'Summary'"])
    }

    @Test func readContentsGivesNilForAMissingSheetBeforeOneThatExists() async throws {
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Unable to parse range: 'Gone'"))
        transport.enqueue(json: Self.infoJSON(sheets: ["Web development-21-1"]))
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Web development-21-1", id: 5)),
          "data":[{"rowData":[{"values":[{"userEnteredValue":{"stringValue":"ID"}}]}]}]}]}
        """#)

        let contents = try await makeGateway().readContents(sheets: ["Gone", "Web development-21-1"], in: spreadsheet)

        #expect(contents == [nil, [[.text("ID")]]])
        let requests = transport.requests
        try #require(requests.count == 3)
        #expect(query("ranges", of: requests[2]) == ["'Web development-21-1'"])
    }

    @Test func readContentsFindsASheetTitledInAnotherCase() async throws {
        // Google may resolve a range's sheet name ignoring case, as its formulas do, and answers with the real title.
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Algorithms-21-1", id: 5)),
          "data":[{"rowData":[{"values":[{"userEnteredValue":{"stringValue":"ID"}}]}]}]}]}
        """#)

        let contents = try await makeGateway().readContents(sheets: ["algorithms-21-1"], in: spreadsheet)

        #expect(contents == [[[.text("ID")]]])
        #expect(transport.requests.count == 1)
    }

    @Test func readContentsWithAMissingSheetFindsTheOtherInAnotherCase() async throws {
        // One sheet is gone, so Google refuses the read; the other exists under a title in another case, and is
        // re-read rather than taken as missing.
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Unable to parse range: 'Gone'"))
        transport.enqueue(json: Self.infoJSON(sheets: ["Algebra-21-1"]))
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Algebra-21-1", id: 0)),
          "data":[{"rowData":[{"values":[{"userEnteredValue":{"stringValue":"ID"}}]}]}]}]}
        """#)

        let contents = try await makeGateway().readContents(sheets: ["algebra-21-1", "Gone"], in: spreadsheet)

        #expect(contents == [[[.text("ID")]], nil])
        let requests = transport.requests
        try #require(requests.count == 3)
        #expect(query("ranges", of: requests[2]) == ["'algebra-21-1'"])
    }

    @Test func batchOnATitleInAnotherCaseGoesToThatSheet() async throws {
        let gateway = makeGateway()
        transport.enqueue(json: #"""
        {"sheets":[{"properties":\#(Self.properties("Algorithms-21-1", id: 5, rows: 2, columns: 3)),"data":[{}]}]}
        """#)
        _ = try await gateway.readContents(sheets: ["algorithms-21-1"], in: spreadsheet)
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "algorithms-21-1")], in: spreadsheet)

        // No metadata request: the read put the sheet in the map under its own title.
        let requests = transport.requests
        try #require(requests.count == 2)
        #expect(try updatedSheetIDs(requests[1]) == [5])
    }

    @Test func readContentsOfOnlyMissingSheetsSkipsTheReRead() async throws {
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Unable to parse range: 'Gone'"))
        transport.enqueue(json: Self.infoJSON(sheets: ["Summary"]))

        let contents = try await makeGateway().readContents(sheets: ["Gone", "Lost"], in: spreadsheet)

        #expect(contents == [nil, nil])
        #expect(transport.requests.count == 2)
    }

    @Test func readContentsOfNoSheetsSendsNothing() async throws {
        let contents = try await makeGateway().readContents(sheets: [], in: spreadsheet)

        #expect(contents.isEmpty)
        #expect(transport.requests.isEmpty)
    }

    @Test func rangesQuoteTitlesWithApostrophes() async throws {
        let title = "Teacher's C++ 2 Students"
        #expect(A1.quoted("Students") == "'Students'")
        #expect(A1.quoted(title) == "'Teacher''s C++ 2 Students'")
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties(title, id: 1)),"data":[{}]}]}"#)

        let rows = try await makeGateway().readRows(sheets: [title], in: spreadsheet)

        #expect(rows == [[]])
        let request = try #require(transport.requests.first)
        #expect(query("ranges", of: request) == ["'Teacher''s C++ 2 Students'"])
        // A "+" left as it is would reach Google as a space.
        let rawQuery = try #require(request.url?.query(percentEncoded: true))
        #expect(rawQuery.contains("C%2B%2B"))
        #expect(!rawQuery.contains("+"))
        #expect(!rawQuery.contains("'"))
    }

    @Test func infoReturnsTitleAndSheetTitles() async throws {
        transport.enqueue(json: Self.infoJSON(title: "Web development", sheets: ["Students", "Works", "Journal"]))

        let info = try await makeGateway().info(of: spreadsheet)

        #expect(info == SpreadsheetInfo(title: "Web development", sheetTitles: ["Students", "Works", "Journal"]))
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path() == "/v4/spreadsheets/S1")
        #expect(query("fields", of: request) == [Self.infoFields])
        #expect(query("ranges", of: request).isEmpty)
    }

    @Test func urlOpensTheSpreadsheetInGoogleSheets() {
        #expect(makeGateway().url(of: spreadsheet) == URL(string: "https://docs.google.com/spreadsheets/d/S1/edit"))
        #expect(transport.requests.isEmpty)
    }

    @Test func everyRequestCarriesAFreshBearerToken() async throws {
        let tokens = TokenSource(["t1", "t2"])
        let gateway = makeGateway(accessToken: { tokens.next() })
        transport.enqueue(json: Self.infoJSON(sheets: ["Students"]))
        transport.enqueue(json: Self.infoJSON(sheets: ["Students"]))

        _ = try await gateway.info(of: spreadsheet)
        _ = try await gateway.info(of: spreadsheet)

        #expect(transport.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer t1", "Bearer t2"])
    }

    // MARK: Errors

    @Test func readOfMissingSheetThrowsSheetNotFound() async throws {
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Unable to parse range: 'Journal'"))
        transport.enqueue(json: Self.infoJSON(sheets: ["Students", "Works"]))

        await #expect(throws: GatewayError.sheetNotFound("Journal")) {
            try await makeGateway().readRows(sheets: ["Students", "Journal"], in: spreadsheet)
        }
        try #require(transport.requests.count == 2)
        #expect(query("fields", of: transport.requests[1]) == [Self.infoFields])
    }

    @Test func badReadOfSheetsThatExistIsRejectedWithGooglesMessage() async throws {
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Range ('Journal'!A:A) exceeds grid limits"))
        transport.enqueue(json: Self.infoJSON(sheets: ["Students", "Journal"]))

        await #expect(throws: GatewayError.rejected("Range ('Journal'!A:A) exceeds grid limits")) {
            try await makeGateway().readColumn(0, sheets: ["Journal"], in: spreadsheet)
        }
        #expect(transport.requests.count == 2)
    }

    @Test func unauthorizedMapsToNotSignedIn() async throws {
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))

        await #expect(throws: GatewayError.notSignedIn) {
            try await makeGateway().info(of: spreadsheet)
        }
        #expect(transport.requests.count == 2)
    }

    @Test func unauthorizedRetriesOnceWithARefreshedToken() async throws {
        let signIn = RecordingSignIn(["t1", "t2"])
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))
        transport.enqueue(json: Self.infoJSON(sheets: ["Students"]))

        let info = try await makeGateway(signIn: signIn).info(of: spreadsheet)

        #expect(info.sheetTitles == ["Students"])
        let requests = transport.requests
        try #require(requests.count == 2)
        #expect(requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer t1", "Bearer t2"])
        #expect(requests[1].url == requests[0].url)
        #expect(signIn.forceRefreshes == [false, true])
        #expect(signIn.rejections == 0)
    }

    @Test func failedRefreshAfterUnauthorizedPassesItsErrorOn() async throws {
        let signIn = RecordingSignIn(["t1"], failingForcedRefreshWith: .offline)
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))

        await #expect(throws: GatewayError.offline) {
            try await makeGateway(signIn: signIn).info(of: spreadsheet)
        }
        #expect(transport.requests.count == 1)
        #expect(signIn.forceRefreshes == [false, true])
        #expect(signIn.rejections == 0)
    }

    @Test func secondUnauthorizedReportsTheRejectedToken() async throws {
        let signIn = RecordingSignIn(["t1", "t2"])
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))

        await #expect(throws: GatewayError.notSignedIn) {
            try await makeGateway(signIn: signIn).info(of: spreadsheet)
        }
        #expect(transport.requests.count == 2)
        #expect(signIn.forceRefreshes == [false, true])
        #expect(signIn.rejectedTokens == ["t2"])
    }

    @Test func unauthorizedResendsTheSameMethodAndBody() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Journal", 1, 3, 4)])
        transport.enqueue(status: 401, json: Self.errorJSON(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."))
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Journal")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 3)
        let (refused, resent) = (requests[1], requests[2])
        #expect(refused.httpMethod == "POST")
        #expect(resent.httpMethod == "POST")
        #expect(resent.url == refused.url)
        #expect(refused.httpBody != nil)
        #expect(resent.httpBody == refused.httpBody)
        #expect(resent.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(resent.value(forHTTPHeaderField: "Content-Type") == refused.value(forHTTPHeaderField: "Content-Type"))
    }

    @Test(arguments: [(429, GatewayError.rateLimited), (403, .permissionDenied), (404, .spreadsheetNotFound), (503, .temporarilyUnavailable)])
    func httpErrorsMapToGatewayErrors(status: Int, expected: GatewayError) async throws {
        let googleStatus = [429: "RESOURCE_EXHAUSTED", 403: "PERMISSION_DENIED", 404: "NOT_FOUND", 503: "UNAVAILABLE"][status]!
        transport.enqueue(status: status, json: Self.errorJSON(status, googleStatus))

        await #expect(throws: expected) {
            try await makeGateway().readRows(sheets: ["Students"], in: spreadsheet)
        }
        #expect(transport.requests.count == 1)
    }

    @Test func everyRequestAsksForCompactJSON() async throws {
        let gateway = makeGateway()
        let journal = SheetKind.journal.newSheet(prefix: nil, style: .spaced)
        let columns = journal.rows.map(\.count).max() ?? 1
        transport.enqueue(json: #"{"spreadsheetId":"S1","sheets":[{"properties":\#(Self.properties(journal.title, id: 7, rows: journal.rows.count, columns: columns))}]}"#)
        transport.enqueue(json: "{}")
        transport.enqueue(json: Self.infoJSON(sheets: ["Journal"]))
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Journal", id: 7)),"data":[{}]}]}"#)

        _ = try await gateway.createSpreadsheet(title: "Web development", sheets: [journal])
        try await gateway.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "Journal")], in: spreadsheet)
        _ = try await gateway.info(of: spreadsheet)
        _ = try await gateway.readRows(sheets: ["Journal"], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 4)
        for request in requests {
            #expect(query("prettyPrint", of: request) == ["false"], "\(request.httpMethod ?? "") \(request.url?.path() ?? "")")
        }
    }

    @Test func deferrableRequestsAreNotSentInLowDataMode() async throws {
        let gateway = makeGateway()
        let reply = #"{"sheets":[{"properties":\#(Self.properties("Students", id: 1)),"data":[{}]}]}"#
        transport.enqueue(json: reply)
        transport.enqueue(json: reply)

        _ = try await DeferrableRequest.isDeferrable.withValue(true) {
            try await gateway.readRows(sheets: ["Students"], in: spreadsheet)
        }
        _ = try await gateway.readRows(sheets: ["Students"], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 2)
        #expect(!requests[0].allowsConstrainedNetworkAccess)
        #expect(requests[1].allowsConstrainedNetworkAccess)
    }

    @Test func lowDataModeRefusalOfADeferrableRequestIsADeferral() async throws {
        let gateway = makeGateway()
        // How URLSession refuses a request that may not use a constrained network.
        transport.enqueue(URLError(.notConnectedToInternet, userInfo: [
            NSURLErrorNetworkUnavailableReasonKey: URLError.NetworkUnavailableReason.constrained.rawValue,
        ]))

        await #expect(throws: DeferredInLowDataMode()) {
            try await DeferrableRequest.isDeferrable.withValue(true) {
                try await gateway.readRows(sheets: ["Students"], in: spreadsheet)
            }
        }
    }

    @Test func forbiddenForExhaustedQuotaMapsToRateLimited() async throws {
        transport.enqueue(status: 403, json: Self.errorJSON(403, "RESOURCE_EXHAUSTED", "Quota exceeded"))

        await #expect(throws: GatewayError.rateLimited) {
            try await makeGateway().info(of: spreadsheet)
        }
    }

    @Test func noNetworkMapsToOffline() async throws {
        transport.enqueue(URLError(.notConnectedToInternet))

        await #expect(throws: GatewayError.offline) {
            try await makeGateway().readColumn(0, sheets: ["Journal"], in: spreadsheet)
        }
    }

    @Test func otherNetworkFailuresMapToTemporarilyUnavailable() async throws {
        transport.enqueue(URLError(.secureConnectionFailed))

        await #expect(throws: GatewayError.temporarilyUnavailable) {
            try await makeGateway().info(of: spreadsheet)
        }
    }

    @Test func cancelledRequestThrowsCancellation() async throws {
        transport.enqueue(URLError(.cancelled))

        await #expect(throws: CancellationError.self) {
            try await makeGateway().info(of: spreadsheet)
        }
    }

    @Test func transportCancellationErrorThrowsCancellation() async throws {
        transport.enqueue(CancellationError())

        await #expect(throws: CancellationError.self) {
            try await makeGateway().info(of: spreadsheet)
        }
    }

    @Test func otherTransportErrorsMapToTemporarilyUnavailable() async throws {
        transport.enqueue(CocoaError(.fileReadUnknown))

        await #expect(throws: GatewayError.temporarilyUnavailable) {
            try await makeGateway().info(of: spreadsheet)
        }
    }

    @Test func nonFiniteNumberIsRejectedAndNothingIsSent() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Summary", 5, 4, 6)])

        await #expect(throws: GatewayError.rejected("A number in the change is not finite.")) {
            try await gateway.batchUpdate([.writeCell(.number(.nan), note: .keep, whiteBackground: false,
                                                      row: 2, column: 3, sheet: "Summary")], in: spreadsheet)
        }
        // Only the warm-up request.
        #expect(transport.requests.count == 1)
    }

    @Test func answerThatIsNotJSONIsTemporarilyUnavailable() async throws {
        // A captive portal's page.
        transport.enqueue(json: "<html><body>Sign in to the Wi-Fi</body></html>")

        await #expect(throws: GatewayError.temporarilyUnavailable) {
            try await makeGateway().info(of: spreadsheet)
        }
    }

    @Test func answerOfTheWrongShapeIsRejected() async throws {
        transport.enqueue(json: #"{"sheets":"x"}"#)

        await #expect(throws: GatewayError.rejected("Google's answer could not be read.")) {
            try await makeGateway().info(of: spreadsheet)
        }
        #expect(transport.requests.count == 1)
    }

    @Test func otherClientErrorIsRejectedWithGooglesMessage() async throws {
        transport.enqueue(status: 409, json: Self.errorJSON(409, "ABORTED", "The operation was aborted."))

        await #expect(throws: GatewayError.rejected("The operation was aborted.")) {
            try await makeGateway().info(of: spreadsheet)
        }
        #expect(transport.requests.count == 1)
    }

    @Test func emptySheetListsSendNoRequest() async throws {
        let gateway = makeGateway()

        let rows = try await gateway.readRows(sheets: [], in: spreadsheet)
        let columns = try await gateway.readColumn(0, sheets: [], in: spreadsheet)

        #expect(rows.isEmpty)
        #expect(columns.isEmpty)
        #expect(transport.requests.isEmpty)
    }

    @Test func infoWithoutATitleGivesAnEmptyTitle() async throws {
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Students", id: 1))}]}"#)

        let info = try await makeGateway().info(of: spreadsheet)

        #expect(info == SpreadsheetInfo(title: "", sheetTitles: ["Students"]))
    }

    // MARK: Creating sheets

    @Test func createAndAddSheetsRefusedWith400AreRejected() async throws {
        let gateway = makeGateway()
        let sheet = NewSheet(title: "Journal", rows: [["ID"]], hiddenRows: [], hiddenColumns: [])
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Invalid spreadsheet title"))
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "A sheet named Journal already exists."))

        await #expect(throws: GatewayError.rejected("Invalid spreadsheet title")) {
            try await gateway.createSpreadsheet(title: "Web development", sheets: [sheet])
        }
        await #expect(throws: GatewayError.rejected("A sheet named Journal already exists.")) {
            try await gateway.addSheets([sheet], in: spreadsheet)
        }
        #expect(transport.requests.count == 2)
    }

    @Test func createAnswerWithoutSpreadsheetIDIsRejected() async throws {
        transport.enqueue(json: #"{"sheets":[]}"#)

        await #expect(throws: GatewayError.rejected("Google's answer has no spreadsheet ID.")) {
            try await makeGateway().createSpreadsheet(
                title: "Web development", sheets: [NewSheet(title: "Journal", rows: [["ID"]], hiddenRows: [], hiddenColumns: [])])
        }
        #expect(transport.requests.count == 1)
    }

    @Test func hiddenIndexesOutsideTheGridAreNotSent() async throws {
        let gateway = makeGateway()
        let sheet = NewSheet(title: "Extra", rows: [["a", "b"]], hiddenRows: [5], hiddenColumns: [9])
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[]}"#)

        try await gateway.addSheets([sheet], in: spreadsheet)
        _ = try await gateway.createSpreadsheet(title: "Web development", sheets: [sheet])

        let requests = transport.requests
        try #require(requests.count == 3)
        #expect(try batch(requests[1]).map(\.kind) == ["addSheet", "updateCells"])
        let sent = try #require(try body(of: requests[2])["sheets"] as? [NSDictionary])
        let grid = try #require((sent.first?["data"] as? [NSDictionary])?.first)
        #expect((grid["rowMetadata"] as? [NSDictionary])?.map { $0["hiddenByUser"] as? Bool } == [false])
        #expect((grid["columnMetadata"] as? [NSDictionary])?.map { $0["hiddenByUser"] as? Bool } == [false, false])
    }

    @Test func createSpreadsheetSendsTheFourServiceSheetsAndAGroupSheetWithExactGridsAndHiddenIDs() async throws {
        let gateway = makeGateway()
        let sheets = SheetKind.allCases.map { $0.newSheet(prefix: nil, style: .spaced) } + [Self.unstyled(GroupSheetLayout.newSheet(title: "Summary"))]
        let created = sheets.enumerated().map { index, sheet in
            let columns = sheet.rows.map(\.count).max() ?? 1
            return #"{"properties":\#(Self.properties(sheet.title, id: 100 + index, rows: sheet.rows.count, columns: columns))}"#
        }
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[\#(created.joined(separator: ","))]}"#)
        transport.enqueue(json: "{}")

        let id = try await gateway.createSpreadsheet(title: "Web development", sheets: sheets)
        try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Journal")], in: id)

        #expect(id == SpreadsheetID(rawValue: "new-id"))
        let requests = transport.requests
        try #require(requests.count == 2)
        let create = requests[0]
        #expect(create.httpMethod == "POST")
        #expect(create.url?.path() == "/v4/spreadsheets")
        #expect(query("fields", of: create) == ["spreadsheetId,sheets.properties(sheetId,title,gridProperties(rowCount,columnCount))"])
        #expect(create.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(create.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        let body = try body(of: create)
        #expect(body["properties"] as? NSDictionary == ["title": "Web development"])
        let sent = try #require(body["sheets"] as? [NSDictionary])
        try #require(sent.count == 5)
        #expect(sent.map { ($0["properties"] as? NSDictionary)?["title"] as? String }
                == ["Students", "Works", "Questions", "Journal", "Summary"])

        #expect(sent[4]["properties"] as? NSDictionary == ["title": "Summary", "gridProperties": ["rowCount": 2, "columnCount": 3]])
        let summary = try #require((sent[4]["data"] as? [NSDictionary])?.first)
        #expect((sent[4]["data"] as? [NSDictionary])?.count == 1)
        #expect(summary["startRow"] as? Int == 0)
        #expect(summary["startColumn"] as? Int == 0)
        #expect((summary["rowMetadata"] as? [NSDictionary])?.map { $0["hiddenByUser"] as? Bool } == [true, false])
        #expect((summary["columnMetadata"] as? [NSDictionary])?.map { $0["hiddenByUser"] as? Bool } == [true, false, false])
        let summaryRows = try #require(summary["rowData"] as? [NSDictionary])
        try #require(summaryRows.count == 2)
        let id0: NSDictionary = ["userEnteredValue": ["stringValue": "ID"]]
        let marker: NSDictionary = ["userEnteredValue": ["stringValue": SummaryLayout.labTotalMarker]]
        #expect(summaryRows[0]["values"] as? [NSDictionary] == [id0, NSDictionary(), marker])

        #expect(sent[3]["properties"] as? NSDictionary == ["title": "Journal", "gridProperties": ["rowCount": 1, "columnCount": 12]])
        let journal = try #require((sent[3]["data"] as? [NSDictionary])?.first)
        #expect((journal["rowMetadata"] as? [NSDictionary])?.map { $0["hiddenByUser"] as? Bool } == [false])
        #expect((journal["columnMetadata"] as? [NSDictionary])?.map { $0["hiddenByUser"] as? Bool }
                == [true, false, true, false, false, false, false, false, false, false, false, false])

        // The response seeded the sheet map: the batch on "Journal" goes out at once, with Journal's sheet ID.
        let write = try batch(requests[1], in: id)
        #expect((write.first?.value["start"] as? NSDictionary)?["sheetId"] as? Int == 103)
    }

    @Test func createSpreadsheetFormatsGroupAndSubgroupAsText() async throws {
        let gateway = makeGateway()
        let sheets = SheetKind.allCases.map { $0.newSheet(prefix: nil, style: .spaced) } + [GroupSheetLayout.newSheet(title: "Summary")]
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[]}"#)

        _ = try await gateway.createSpreadsheet(title: "Web development", sheets: sheets)

        let create = try #require(transport.requests.first)
        let sent = try #require(try body(of: create)["sheets"] as? [NSDictionary])
        try #require(sent.count == 5)
        let text: NSDictionary = ["numberFormat": ["type": "TEXT"]]
        func formats(_ sheet: Int) throws -> [[NSDictionary?]] {
            let data = try #require((sent[sheet]["data"] as? [NSDictionary])?.first)
            let rows = try #require(data["rowData"] as? [NSDictionary])
            return try rows.map { row in
                try #require(row["values"] as? [NSDictionary]).map { $0["userEnteredFormat"] as? NSDictionary }
            }
        }
        // Students: C and D are text, A and B are not.
        let students = try formats(0)
        #expect(students.first?.count == 4)
        #expect(students.first?.map { $0 == text } == [false, false, true, true])
        #expect(students.first?[1] == nil)
        // Journal: Group and Subgroup (E and F); Summary: none.
        #expect(try formats(3).first?.enumerated().filter { $0.element == text }.map(\.offset) == [4, 5])
        #expect(try formats(4).flatMap { $0.enumerated().filter { $0.element == text }.map(\.offset) } == [])
        #expect(try formats(1).flatMap { $0 }.allSatisfy { $0 == nil })
        // A text cell keeps its value next to the format.
        let group = try #require(((sent[0]["data"] as? [NSDictionary])?.first?["rowData"] as? [NSDictionary])?.first?["values"] as? [NSDictionary])[2]
        #expect(group == ["userEnteredValue": ["stringValue": "Group"], "userEnteredFormat": text])
    }

    @Test func addSheetsFormatsGroupAndSubgroupAsText() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")

        try await gateway.addSheets([SheetKind.journal.newSheet(prefix: "Algebra", style: .spaced), SheetKind.works.newSheet(prefix: "Algebra", style: .spaced)],
                                    in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        let journalID = try #require((sent[0].value["properties"] as? NSDictionary)?["sheetId"] as? Int)
        let worksID = try #require((sent.first { $0.kind == "addSheet" && ($0.value["properties"] as? NSDictionary)?["title"] as? String == "Algebra - Works" }?
            .value["properties"] as? NSDictionary)?["sheetId"] as? Int)
        let textFormat: NSDictionary = ["numberFormat": ["type": "TEXT"]]
        let formats = sent.filter { $0.kind == "repeatCell" }.map(\.value)
        let expected = [4, 5].map { column -> NSDictionary in
            ["range": ["sheetId": journalID, "startColumnIndex": column, "endColumnIndex": column + 1],
             "cell": ["userEnteredFormat": textFormat], "fields": "userEnteredFormat.numberFormat"]
        }
        #expect(formats == expected)
        #expect(!formats.contains { ($0["range"] as? NSDictionary)?["sheetId"] as? Int == worksID })
    }

    @Test func hiddenSheetIsAddedHidden() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Web development-No Group", 1, 2, 3)])
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")

        try await gateway.addSheets([SheetKind.works.newSheet(prefix: "Algebra", style: .joined),
                                     GroupSheetLayout.newSheet(title: "Algebra-21-1")], in: spreadsheet)

        // The add, before the Group sheet's style.
        let added = try batch(try #require(transport.requests.dropFirst().first)).filter { $0.kind == "addSheet" }
            .compactMap { $0.value["properties"] as? NSDictionary }
        try #require(added.count == 2)
        #expect(added[0]["title"] as? String == "Algebra-Works")
        #expect(added[0]["hidden"] as? Bool == true)
        #expect(added[1]["title"] as? String == "Algebra-21-1")
        #expect(added[1]["hidden"] == nil)
    }

    @Test func hiddenSheetIsCreatedHidden() async throws {
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[]}"#)

        _ = try await makeGateway().createSpreadsheet(title: "Algebra", sheets: [
            GroupSheetLayout.newSheet(title: "Algebra-No Group"), SheetKind.students.newSheet(prefix: "Algebra", style: .joined),
        ])

        let create = try #require(transport.requests.first)
        let sent = try #require(try body(of: create)["sheets"] as? [NSDictionary])
        try #require(sent.count == 2)
        let properties = sent.compactMap { $0["properties"] as? NSDictionary }
        #expect(properties.map { $0["title"] as? String } == ["Algebra-No Group", "Algebra-Students"])
        #expect(properties[0]["hidden"] == nil)
        #expect(properties[1]["hidden"] as? Bool == true)
    }

    @Test func createdGridIsTheRowsByTheWidestRowAndAtLeastOneCell() async throws {
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[]}"#)

        _ = try await makeGateway().createSpreadsheet(title: "Grids", sheets: [
            NewSheet(title: "Empty", rows: [], hiddenRows: [], hiddenColumns: []),
            NewSheet(title: "Ragged", rows: [["a"], ["b", "", "d"]], hiddenRows: [], hiddenColumns: []),
        ])

        let create = try #require(transport.requests.first)
        let sent = try #require(try body(of: create)["sheets"] as? [NSDictionary])
        try #require(sent.count == 2)
        #expect((sent[0]["properties"] as? NSDictionary)?["gridProperties"] as? NSDictionary == ["rowCount": 1, "columnCount": 1])
        let empty = try #require((sent[0]["data"] as? [NSDictionary])?.first)
        #expect((empty["rowData"] as? [NSDictionary])?.isEmpty == true)
        #expect((empty["rowMetadata"] as? [NSDictionary])?.count == 1)
        #expect((empty["columnMetadata"] as? [NSDictionary])?.count == 1)

        #expect((sent[1]["properties"] as? NSDictionary)?["gridProperties"] as? NSDictionary == ["rowCount": 2, "columnCount": 3])
        let ragged = try #require((sent[1]["data"] as? [NSDictionary])?.first)
        let rows = try #require(ragged["rowData"] as? [NSDictionary])
        let b: NSDictionary = ["userEnteredValue": ["stringValue": "b"]]
        let d: NSDictionary = ["userEnteredValue": ["stringValue": "d"]]
        #expect(rows.map { ($0["values"] as? [NSDictionary])?.count } == [1, 3])
        #expect(rows.last?["values"] as? [NSDictionary] == [b, NSDictionary(), d])
        #expect((ragged["columnMetadata"] as? [NSDictionary])?.count == 3)
    }

    @Test func addSheetsIsOneBatchWithChosenSheetIDs() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4), ("Works", 2, 2, 3)])
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")

        try await gateway.addSheets([SheetKind.journal.newSheet(prefix: nil, style: .spaced), Self.unstyled(GroupSheetLayout.newSheet(title: "Summary"))], in: spreadsheet)
        try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Journal")], in: spreadsheet)

        let requests = transport.requests
        // No metadata request before the last batch: the added sheets are in the map.
        try #require(requests.count == 3)
        let sent = try batch(requests[1])
        #expect(sent.map(\.kind) == ["addSheet", "updateCells", "updateDimensionProperties", "updateDimensionProperties",
                                     "repeatCell", "repeatCell",
                                     "addSheet", "updateCells", "updateDimensionProperties", "updateDimensionProperties"])
        try #require(sent.count == 10)
        let journalProperties = try #require(sent[0].value["properties"] as? NSDictionary)
        let journalID = try #require(journalProperties["sheetId"] as? Int)
        let summaryProperties = try #require(sent[6].value["properties"] as? NSDictionary)
        let summaryID = try #require(summaryProperties["sheetId"] as? Int)
        for chosen in [journalID, summaryID] {
            #expect((1...Int(Int32.max)).contains(chosen))
            #expect(![1, 2].contains(chosen))
        }
        #expect(journalID != summaryID)
        #expect(journalProperties == ["sheetId": journalID, "title": "Journal", "gridProperties": ["rowCount": 1, "columnCount": 12]])
        #expect(summaryProperties == ["sheetId": summaryID, "title": "Summary", "gridProperties": ["rowCount": 2, "columnCount": 3]])

        #expect(sent[1].value["start"] as? NSDictionary == Self.start(journalID, row: 0, column: 0))
        #expect(sent[1].value["fields"] as? String == "userEnteredValue")
        let journalRows = try #require(sent[1].value["rows"] as? [NSDictionary])
        #expect(journalRows.map { ($0["values"] as? [NSDictionary])?.count } == [12])
        #expect(sent[2].value == Self.hidden(true, Self.range(journalID, "COLUMNS", 0)))
        #expect(sent[3].value == Self.hidden(true, Self.range(journalID, "COLUMNS", 2)))

        #expect(sent[7].value["start"] as? NSDictionary == Self.start(summaryID, row: 0, column: 0))
        let summaryRows = try #require(sent[7].value["rows"] as? [NSDictionary])
        #expect((summaryRows.first?["values"] as? [NSDictionary])?[1] == NSDictionary())
        #expect(sent[8].value == Self.hidden(true, Self.range(summaryID, "ROWS", 0)))
        #expect(sent[9].value == Self.hidden(true, Self.range(summaryID, "COLUMNS", 0)))

        #expect(try updatedSheetIDs(requests[2]) == [journalID])
    }

    @Test func emptyWritesSendNothing() async throws {
        let gateway = makeGateway()

        try await gateway.addSheets([], in: spreadsheet)
        try await gateway.batchUpdate([], in: spreadsheet)

        #expect(transport.requests.isEmpty)
    }

    // MARK: Group sheet style

    /// A colour as the adapter sends it: each channel of `hex` divided by 255.
    private static func color(_ hex: Int) -> NSDictionary {
        ["red": Double(hex >> 16 & 0xFF) / 255, "green": Double(hex >> 8 & 0xFF) / 255, "blue": Double(hex & 0xFF) / 255]
    }

    /// The cell formats of a Group sheet over a grid of `rows` × `columns`: the font everywhere, the header row filled
    /// dark green with its text bold and white (so it reads without the banding), thin borders below the hidden ID row.
    private static func cellFormats(_ sheetId: Int, rows: Int, columns: Int) -> [NSDictionary] {
        let border: NSDictionary = ["style": "SOLID", "colorStyle": ["rgbColor": color(0xB7B7B7)]]
        let header: NSDictionary = [
            "backgroundColor": color(0x356854), "backgroundColorStyle": ["rgbColor": color(0x356854)],
            "textFormat": ["bold": true, "foregroundColorStyle": ["rgbColor": color(0xFFFFFF)]],
        ]
        return [
            ["range": ["sheetId": sheetId], "cell": ["userEnteredFormat": ["textFormat": ["fontFamily": "Roboto Mono"]]],
             "fields": "userEnteredFormat.textFormat.fontFamily"],
            ["range": ["sheetId": sheetId, "startRowIndex": 1, "endRowIndex": 2], "cell": ["userEnteredFormat": header],
             "fields": "userEnteredFormat.backgroundColor,userEnteredFormat.backgroundColorStyle,"
                + "userEnteredFormat.textFormat.bold,userEnteredFormat.textFormat.foregroundColorStyle"],
            ["range": ["sheetId": sheetId, "startRowIndex": 1, "endRowIndex": rows, "startColumnIndex": 0, "endColumnIndex": columns],
             "top": border, "bottom": border, "left": border, "right": border, "innerHorizontal": border, "innerVertical": border],
        ]
    }

    /// The banding and the basic filter of a Group sheet, open to the right and downwards from the header row. The
    /// banded range has no ID: Google picks one.
    private static func bandingAndFilter(_ sheetId: Int) -> [NSDictionary] {
        let range: NSDictionary = ["sheetId": sheetId, "startRowIndex": 1]
        return [
            ["bandedRange": ["range": range, "rowProperties": [
                "headerColorStyle": ["rgbColor": color(0x356854)],
                "firstBandColorStyle": ["rgbColor": color(0xFFFFFF)],
                "secondBandColorStyle": ["rgbColor": color(0xF6F8FA)],
            ]]],
            ["filter": ["range": range]],
        ]
    }

    /// Whether `request` sets or clears a background anywhere but the header row (row 1 alone), where the teacher's
    /// colours and the white of changed Work cells live.
    private static func touchesBodyBackground(_ request: (kind: String, value: NSDictionary)) -> Bool {
        guard "\(request.value)".contains("background") else { return false }
        let range = request.value["range"] as? NSDictionary
        let isHeaderRow = range?["startRowIndex"] as? Int == 1 && range?["endRowIndex"] as? Int == 2
        return !(request.kind == "repeatCell" && isHeaderRow)
    }

    private static let styleKinds = ["repeatCell", "repeatCell", "updateBorders", "addBanding", "setBasicFilter"]

    @Test func addingAGroupSheetStylesItInASecondRequest() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Algebra-Students", 1, 3, 4)])
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")

        try await gateway.addSheets([GroupSheetLayout.newSheet(title: "Algebra-21-1")], in: spreadsheet)

        // The sheet is added first, on its own, so a style Google refuses can never stop a Group sheet from being made.
        let requests = transport.requests
        try #require(requests.count == 3)
        let add = try batch(requests[1])
        #expect(add.map(\.kind) == ["addSheet", "updateCells", "updateDimensionProperties", "updateDimensionProperties"])
        let properties = try #require(add.first?.value["properties"] as? NSDictionary)
        let sheetId = try #require(properties["sheetId"] as? Int)
        #expect(properties["gridProperties"] as? NSDictionary
                == ["rowCount": 2, "columnCount": 3, "frozenColumnCount": 2])
        let style = try batch(requests[2])
        #expect(style.map(\.kind) == Self.styleKinds)
        #expect(style.map(\.value) == Self.cellFormats(sheetId, rows: 2, columns: 3) + Self.bandingAndFilter(sheetId))
        let banding = try #require(style[3].value["bandedRange"] as? NSDictionary)
        let header = try #require((banding["rowProperties"] as? NSDictionary)?["headerColorStyle"] as? NSDictionary)
        #expect(header == ["rgbColor": ["red": Double(0x35) / 255, "green": Double(0x68) / 255, "blue": Double(0x54) / 255]])
        // No style request touches a background below the header row, so a colour set by hand or the white of a
        // changed cell stays.
        #expect(!style.contains(where: Self.touchesBodyBackground))
    }

    @Test func refusedOrLostStyleBatchAfterAddStillAddsTheSheet() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Algebra-Students", 1, 3, 4)])
        // Refused by Google, then lost on the way: either way the sheet was added and is kept, plain.
        transport.enqueue(json: "{}")
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Invalid requests[3].addBanding"))
        transport.enqueue(json: "{}")
        transport.enqueue(URLError(.networkConnectionLost))
        transport.enqueue(json: "{}")

        try await gateway.addSheets([GroupSheetLayout.newSheet(title: "Algebra-21-1")], in: spreadsheet)
        try await gateway.addSheets([GroupSheetLayout.newSheet(title: "Algebra-21-2")], in: spreadsheet)
        try await gateway.batchUpdate([.writeRow([.text("a")], row: 1, sheet: "Algebra-21-1"),
                                       .writeRow([.text("b")], row: 1, sheet: "Algebra-21-2")], in: spreadsheet)

        // No metadata request before the batch: both added sheets are in the map.
        let requests = transport.requests
        try #require(requests.count == 6)
        let first = try batch(requests[1]), second = try batch(requests[3])
        #expect(first.first?.kind == "addSheet")
        #expect(try batch(requests[2]).map(\.kind) == Self.styleKinds)
        #expect(second.first?.kind == "addSheet")
        #expect(try batch(requests[4]).map(\.kind) == Self.styleKinds)
        let ids = [first, second].map { ($0.first?.value["properties"] as? NSDictionary)?["sheetId"] as? Int }
        #expect(try updatedSheetIDs(requests[5]) == ids)
    }

    @Test func noRequestNamesABandedRangeID() async throws {
        let gateway = makeGateway()
        let created = Self.properties("Algebra-No Group", id: 0, rows: 2, columns: 3)
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[{"properties":\#(created)}]}"#)
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")

        let id = try await gateway.createSpreadsheet(title: "Algebra", sheets: [GroupSheetLayout.newSheet(title: "Algebra-No Group")])
        try await gateway.addSheets([GroupSheetLayout.newSheet(title: "Algebra-21-1")], in: id)

        // Google picks the banded range's ID: one the app picked could clash with another banding of the spreadsheet.
        let requests = transport.requests
        try #require(requests.count == 4)
        let bodies = try requests.map { String(decoding: try #require($0.httpBody), as: UTF8.self) }
        #expect(bodies.filter { $0.contains("addBanding") }.count == 2)
        #expect(!bodies.contains { $0.contains("bandedRangeId") })
    }

    @Test func restyleCoversColumnsInsertedEarlierInTheBatch() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Algebra-21-1", 7, 4, 5)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.columns, at: 4, sheet: "Algebra-21-1"), .restyle(sheet: "Algebra-21-1")],
                                      in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["insertDimension", "updateDimensionProperties", "repeatCell",
                                     "repeatCell", "repeatCell", "updateBorders"])
        try #require(sent.count == 6)
        #expect(Array(sent[3...].map(\.value)) == Self.cellFormats(7, rows: 4, columns: 6))
        let borders = try #require(sent[5].value["range"] as? NSDictionary)
        #expect(borders["endColumnIndex"] as? Int == 5 + 1)
        #expect(!sent[3...].contains(where: Self.touchesBodyBackground))
    }

    @Test func firstStudentRowFreezesTheHeaderRowsAfterItsInsert() async throws {
        let gateway = makeGateway()
        // A new Group sheet: the hidden ID row and the header row, nothing frozen yet.
        try await warm(gateway, [("Algebra-21-1", 7, 2, 3)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([
            .insert(.rows, at: 2, sheet: "Algebra-21-1"),
            .freezeRows(2, sheet: "Algebra-21-1"),
            .writeRow([.text("id"), .text("Kozak Ivan")], row: 2, sheet: "Algebra-21-1"),
        ], in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell",
                                     "updateSheetProperties", "updateCells"])
        try #require(sent.count == 6)
        #expect(sent[4].value == ["properties": ["sheetId": 7, "gridProperties": ["frozenRowCount": 2]],
                                  "fields": "gridProperties.frozenRowCount"])
    }

    @Test func createSpreadsheetStylesItsGroupSheetInASecondRequest() async throws {
        let gateway = makeGateway()
        let sheets = [GroupSheetLayout.newSheet(title: "Algebra-No Group"), SheetKind.students.newSheet(prefix: "Algebra", style: .joined)]
        // Google may answer with a title in another case; titles are unique ignoring case.
        let noGroup = Self.properties("Algebra-No group", id: 0, rows: 2, columns: 3)
        let students = Self.properties("Algebra-Students", id: 41, rows: 1, columns: 4)
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[{"properties":\#(noGroup)},{"properties":\#(students)}]}"#)
        transport.enqueue(json: "{}")

        let id = try await gateway.createSpreadsheet(title: "Algebra", sheets: sheets)

        let requests = transport.requests
        try #require(requests.count == 2)
        let sent = try #require(try body(of: requests[0])["sheets"] as? [NSDictionary])
        try #require(sent.count == 2)
        #expect((sent[0]["properties"] as? NSDictionary)?["gridProperties"] as? NSDictionary
                == ["rowCount": 2, "columnCount": 3, "frozenColumnCount": 2])
        #expect((sent[1]["properties"] as? NSDictionary)?["gridProperties"] as? NSDictionary == ["rowCount": 1, "columnCount": 4])
        let style = try batch(requests[1], in: id)
        #expect(style.map(\.kind) == Self.styleKinds)
        #expect(style.map(\.value) == Self.cellFormats(0, rows: 2, columns: 3) + Self.bandingAndFilter(0))
    }

    @Test func failedStyleBatchAfterCreateStillGivesTheSpreadsheet() async throws {
        let gateway = makeGateway()
        let noGroup = Self.properties("Algebra-No Group", id: 3, rows: 2, columns: 3)
        let created = #"{"spreadsheetId":"new-id","sheets":[{"properties":\#(noGroup)}]}"#
        // Refused by Google, then lost on the way: either way the spreadsheet exists and is kept, its sheet plain.
        transport.enqueue(json: created)
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Invalid requests[3].addBanding"))
        transport.enqueue(json: created)
        transport.enqueue(URLError(.networkConnectionLost))

        let refused = try await gateway.createSpreadsheet(title: "Algebra", sheets: [GroupSheetLayout.newSheet(title: "Algebra-No Group")])
        let lost = try await gateway.createSpreadsheet(title: "Algebra", sheets: [GroupSheetLayout.newSheet(title: "Algebra-No Group")])

        #expect(refused == SpreadsheetID(rawValue: "new-id"))
        #expect(lost == SpreadsheetID(rawValue: "new-id"))
        let requests = transport.requests
        try #require(requests.count == 4)
        #expect(try batch(requests[1], in: refused).map(\.kind) == Self.styleKinds)
        #expect(try batch(requests[3], in: lost).map(\.kind) == Self.styleKinds)
    }

    @Test func unstyledSheetsGetNoStyleRequests() async throws {
        let gateway = makeGateway()
        let services = SheetKind.allCases.map { $0.newSheet(prefix: "Algebra", style: .joined) }
        let visible = NewSheet(title: "Algebra-Notes", rows: [["Notes"]], hiddenRows: [], hiddenColumns: [])
        transport.enqueue(json: #"{"spreadsheetId":"new-id","sheets":[]}"#)
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")

        let id = try await gateway.createSpreadsheet(title: "Algebra", sheets: [visible] + services)
        try await gateway.addSheets([SheetKind.works.newSheet(prefix: "Geometry", style: .joined)], in: id)
        try await gateway.batchUpdate([.insert(.rows, at: 1, sheet: "Geometry-Works")], in: id)

        // No styling request after the creation: the next two are the added sheet and the batch.
        let requests = transport.requests
        try #require(requests.count == 3)
        let created = try #require(try body(of: requests[0])["sheets"] as? [NSDictionary])
        #expect(!created.contains { "\($0)".contains("frozen") })
        let sent = try requests[1...].flatMap { try batch($0, in: id) }
        #expect(!sent.contains { ["updateBorders", "addBanding", "setBasicFilter"].contains($0.kind) })
        #expect(!sent.contains { "\($0.value)".contains("fontFamily") || "\($0.value)".contains("frozen") })
    }

    // MARK: Batch writes

    @Test func insertInsideTheGridInheritsFromBeforeAndResetsFormat() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 2, sheet: "Students")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 2)
        let sent = try batch(requests[1])
        #expect(sent.map(\.kind) == ["insertDimension", "updateDimensionProperties", "repeatCell"])
        try #require(sent.count == 3)
        #expect(sent[0].value == ["range": Self.range(1, "ROWS", 2), "inheritFromBefore": true])
        #expect(sent[1].value == Self.hidden(false, Self.range(1, "ROWS", 2)))
        #expect(sent[2].value == Self.formatReset(["sheetId": 1, "startRowIndex": 2, "endRowIndex": 3]))
    }

    @Test func insertAtRowZeroDoesNotInheritFromBefore() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 0, sheet: "Students"), .insert(.columns, at: 0, sheet: "Students")],
                                      in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["insertDimension", "updateDimensionProperties", "repeatCell",
                                     "insertDimension", "updateDimensionProperties", "repeatCell"])
        try #require(sent.count == 6)
        #expect(sent[0].value == ["range": Self.range(1, "ROWS", 0), "inheritFromBefore": false])
        #expect(sent[2].value == Self.formatReset(["sheetId": 1, "startRowIndex": 0, "endRowIndex": 1]))
        #expect(sent[3].value == ["range": Self.range(1, "COLUMNS", 0), "inheritFromBefore": false])
        #expect(sent[4].value == Self.hidden(false, Self.range(1, "COLUMNS", 0)))
        #expect(sent[5].value == Self.columnFormatReset(["sheetId": 1, "startColumnIndex": 0, "endColumnIndex": 1]))
    }

    @Test func insertAtTheGridEdgeAppends() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([
            .insert(.rows, at: 3, sheet: "Students"),
            .insert(.rows, at: 4, sheet: "Students"),
            .insert(.columns, at: 4, sheet: "Students"),
        ], in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell",
                                     "appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell",
                                     "appendDimension", "updateDimensionProperties", "repeatCell"])
        try #require(sent.count == 11)
        #expect(sent[0].value == ["sheetId": 1, "dimension": "ROWS", "length": 1])
        #expect(sent[2].value == Self.hidden(false, Self.range(1, "ROWS", 3)))
        #expect(sent[3].value == Self.formatReset(["sheetId": 1, "startRowIndex": 3, "endRowIndex": 4]))
        #expect(sent[4].value == ["sheetId": 1, "dimension": "ROWS", "length": 1])
        #expect(sent[6].value == Self.hidden(false, Self.range(1, "ROWS", 4)))
        #expect(sent[8].value == ["sheetId": 1, "dimension": "COLUMNS", "length": 1])
        #expect(sent[9].value == Self.hidden(false, Self.range(1, "COLUMNS", 4)))
        #expect(sent[10].value == Self.columnFormatReset(["sheetId": 1, "startColumnIndex": 4, "endColumnIndex": 5]))
    }

    @Test func insertKeepsTheNumberFormat() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 1, sheet: "Students"), .insert(.columns, at: 2, sheet: "Students")],
                                      in: spreadsheet)

        let resets = try batch(try #require(transport.requests.last)).filter { $0.kind == "repeatCell" }
        try #require(resets.count == 2)
        #expect(resets[1].value["fields"] as? String == "userEnteredFormat")
        for reset in resets.prefix(1) {
            let fields = try #require(reset.value["fields"] as? String).split(separator: ",").map(String.init)
            #expect(fields.count == 11)
            #expect(fields.allSatisfy { $0.hasPrefix("userEnteredFormat.") })
            #expect(!fields.contains("userEnteredFormat.numberFormat"))
            #expect(fields.contains("userEnteredFormat.backgroundColor"))
            #expect(fields.contains("userEnteredFormat.textFormat"))
        }
    }

    @Test func appendedRowCopiesTheFormatOfTheRowBefore() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 3, sheet: "Students")], in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell"])
        try #require(sent.count == 4)
        #expect(sent[1].value == Self.formatCopy(from: ["sheetId": 1, "startRowIndex": 2, "endRowIndex": 3],
                                                 to: ["sheetId": 1, "startRowIndex": 3, "endRowIndex": 4]))
    }

    @Test func insertedColumnResetsTheWholeFormat() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Summary", 1, 3, 4)])
        transport.enqueue(json: "{}")

        // Inside the grid, then at the edge: the new column must not inherit the text format of the Group column.
        try await gateway.batchUpdate([.insert(.columns, at: 3, sheet: "Summary"), .insert(.columns, at: 5, sheet: "Summary")],
                                      in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["insertDimension", "updateDimensionProperties", "repeatCell",
                                     "appendDimension", "updateDimensionProperties", "repeatCell"])
        try #require(sent.count == 6)
        #expect(sent[2].value == Self.columnFormatReset(["sheetId": 1, "startColumnIndex": 3, "endColumnIndex": 4]))
        #expect(sent[5].value == Self.columnFormatReset(["sheetId": 1, "startColumnIndex": 5, "endColumnIndex": 6]))
    }

    @Test func appendedFirstRowHasNoRowToCopyFrom() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 0, 4)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 0, sheet: "Students")], in: spreadsheet)

        #expect(try batch(try #require(transport.requests.last)).map(\.kind) == ["appendDimension", "updateDimensionProperties", "repeatCell"])
    }

    @Test func gridCountsFollowDeletesAndCarryToTheNextBatch() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")

        // 3 rows → 4 → 5 → 4, then an insert inside the grid → 5.
        try await gateway.batchUpdate([
            .insert(.rows, at: 3, sheet: "Students"),
            .insert(.rows, at: 4, sheet: "Students"),
            .delete(.rows, at: 0, sheet: "Students"),
            .insert(.rows, at: 3, sheet: "Students"),
        ], in: spreadsheet)
        try await gateway.batchUpdate([.insert(.rows, at: 5, sheet: "Students")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 3)
        let first = try batch(requests[1])
        #expect(first.map(\.kind) == ["appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell",
                                      "appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell",
                                      "deleteDimension",
                                      "insertDimension", "updateDimensionProperties", "repeatCell"])
        try #require(first.count == 12)
        #expect(first[8].value == ["range": Self.range(1, "ROWS", 0)])
        #expect(first[9].value == ["range": Self.range(1, "ROWS", 3), "inheritFromBefore": true])
        // The next batch starts from the 5 rows this one left.
        #expect(try batch(requests[2]).first?.kind == "appendDimension")
    }

    @Test func moveDownConvertsToSheetsDestinationIndex() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 10, 6)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([
            .move(.rows, from: 2, to: 5, sheet: "Students"),
            .move(.rows, from: 5, to: 2, sheet: "Students"),
            .move(.columns, from: 1, to: 3, sheet: "Students"),
        ], in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["moveDimension", "moveDimension", "moveDimension"])
        try #require(sent.count == 3)
        #expect(sent[0].value == ["source": Self.range(1, "ROWS", 2), "destinationIndex": 6])
        #expect(sent[1].value == ["source": Self.range(1, "ROWS", 5), "destinationIndex": 2])
        #expect(sent[2].value == ["source": Self.range(1, "COLUMNS", 1), "destinationIndex": 4])
    }

    @Test func textThatLooksLikeADateIsWrittenAsAString() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Journal", 3, 10, 12)])
        transport.enqueue(json: "{}")
        let uuid = UUID()

        try await gateway.batchUpdate([.writeRow([.text("21-1"), .text("1/3"), .id(uuid), .number(7), .formula("=A1"), .empty],
                                                 row: 4, sheet: "Journal")], in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["updateCells"])
        let update = try #require(sent.first?.value)
        #expect(update["start"] as? NSDictionary == Self.start(3, row: 4, column: 0))
        #expect(update["fields"] as? String == "userEnteredValue")
        let rows = try #require(update["rows"] as? [NSDictionary])
        try #require(rows.count == 1)
        let values = try #require(rows[0]["values"] as? [NSDictionary])
        let expected: [NSDictionary?] = [["stringValue": "21-1"], ["stringValue": "1/3"], ["stringValue": uuid.uuidString],
                                         ["numberValue": 7], ["formulaValue": "=A1"], nil]
        #expect(values.map { $0["userEnteredValue"] as? NSDictionary } == expected)
        #expect(values.last == NSDictionary())
    }

    @Test func writeCellFieldsFollowNoteAndBackground() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Journal", 3, 10, 12)])
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([
            .writeCell(.text("A"), note: .keep, whiteBackground: false, row: 2, column: 3, sheet: "Journal"),
            .writeCell(.number(5), note: .set("n"), whiteBackground: true, row: 2, column: 4, sheet: "Journal"),
            .writeCell(.empty, note: .clear, whiteBackground: false, row: 2, column: 5, sheet: "Journal"),
        ], in: spreadsheet)

        let sent = try batch(try #require(transport.requests.last))
        #expect(sent.map(\.kind) == ["updateCells", "updateCells", "updateCells"])
        try #require(sent.count == 3)
        let text: NSDictionary = ["userEnteredValue": ["stringValue": "A"]]
        // Google reads backgroundColorStyle before the deprecated backgroundColor, and the Sheets UI fills only the
        // style: both are set, or a cell the teacher coloured by hand keeps its colour.
        let white: NSDictionary = ["backgroundColor": ["red": 1, "green": 1, "blue": 1],
                                   "backgroundColorStyle": ["rgbColor": ["red": 1, "green": 1, "blue": 1]]]
        let noted: NSDictionary = ["userEnteredValue": ["numberValue": 5], "note": "n", "userEnteredFormat": white]
        #expect(sent[0].value == ["start": Self.start(3, row: 2, column: 3), "rows": [["values": [text]]], "fields": "userEnteredValue"])
        #expect(sent[1].value == ["start": Self.start(3, row: 2, column: 4), "rows": [["values": [noted]]],
                                  "fields": "userEnteredValue,note,userEnteredFormat.backgroundColor,userEnteredFormat.backgroundColorStyle"])
        #expect(sent[2].value == ["start": Self.start(3, row: 2, column: 5), "rows": [["values": [NSDictionary()]]],
                                  "fields": "userEnteredValue,note"])
    }

    // MARK: Sheet map

    @Test func coldMapCostsOneMetadataRequestThenNone() async throws {
        let gateway = makeGateway()
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 3, 4), ("Journal", 3, 10, 12)]))
        transport.enqueue(json: "{}")
        transport.enqueue(json: "{}")
        let change = SheetChange.writeRow([.text("x")], row: 1, sheet: "Journal")

        try await gateway.batchUpdate([change], in: spreadsheet)
        try await gateway.batchUpdate([change], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 3)
        #expect(requests[0].httpMethod == "GET")
        #expect(query("fields", of: requests[0]) == [Self.infoFields])
        #expect(try updatedSheetIDs(requests[1]) == [3])
        #expect(try updatedSheetIDs(requests[2]) == [3])
        #expect(transport.ranOnMainThread == [false, false, false])
    }

    @Test func eachGatewayCallIsOneRequestWhenTheMapIsWarm() async throws {
        let gateway = makeGateway()
        let journal = #"{"properties":\#(Self.properties("Journal", id: 3, rows: 10, columns: 12)),"data":[{}]}"#
        let summary = #"{"properties":\#(Self.properties("Summary", id: 5, rows: 4, columns: 6)),"data":[{}]}"#
        let students = #"{"properties":\#(Self.properties("Students", id: 1, rows: 3, columns: 4)),"data":[{}]}"#
        let works = #"{"properties":\#(Self.properties("Works", id: 2, rows: 3, columns: 3)),"data":[{}]}"#
        transport.enqueue(json: #"{"sheets":[\#(journal),\#(summary)]}"#)
        _ = try await gateway.readColumn(0, sheets: ["Journal", "Summary"], in: spreadsheet)
        transport.enqueue(json: #"{"sheets":[\#(summary)]}"#)
        transport.enqueue(json: #"{"sheets":[\#(students),\#(works),\#(journal)]}"#)
        transport.enqueue(json: #"{"sheets":[\#(journal),\#(summary)]}"#)
        transport.enqueue(json: "{}")

        _ = try await gateway.readContents(sheets: ["Summary"], in: spreadsheet)
        _ = try await gateway.readRows(sheets: ["Students", "Works", "Journal"], in: spreadsheet)
        _ = try await gateway.readColumn(0, sheets: ["Journal", "Summary"], in: spreadsheet)
        try await gateway.batchUpdate([
            .writeRow([.text("x")], row: 1, sheet: "Journal"),
            .writeCell(.number(5), note: .keep, whiteBackground: false, row: 2, column: 3, sheet: "Summary"),
        ], in: spreadsheet)

        let requests = transport.requests
        #expect(requests.count == 1 + 4)
        #expect(try updatedSheetIDs(try #require(requests.last)) == [3, 5])
    }

    @Test func infoReplacesTheSheetMap() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4), ("Journal", 3, 10, 12)])
        // The teacher deleted Journal; the next info lists only Students, so the map forgets Journal.
        try await warm(gateway, [("Students", 1, 3, 4)])
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 3, 4), ("Journal", 4, 1, 12)]))
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Journal")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 4)
        #expect(requests[2].httpMethod == "GET")
        #expect(query("fields", of: requests[2]) == [Self.infoFields])
        #expect(try updatedSheetIDs(requests[3]) == [4])
    }

    @Test func rangeReadMergesIntoTheSheetMap() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4), ("Journal", 3, 10, 12)])
        // The teacher deleted Journal and made a new one; a read of it alone keeps Students in the map.
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Journal", id: 9, rows: 1, columns: 12)),"data":[{}]}]}"#)
        transport.enqueue(json: "{}")

        _ = try await gateway.readRows(sheets: ["Journal"], in: spreadsheet)
        try await gateway.batchUpdate([
            .writeRow([.text("a")], row: 1, sheet: "Students"),
            .writeRow([.text("x")], row: 1, sheet: "Journal"),
        ], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 3)
        #expect(try updatedSheetIDs(requests[2]) == [1, 9])
    }

    @Test func sheetWithoutSheetIdIsSheetZero() async throws {
        let gateway = makeGateway()
        // Google may leave out a field that has its default value, and the first sheet's ID is often 0.
        transport.enqueue(json: #"""
        {"sheets":[{"properties":{"title":"Students","gridProperties":{"rowCount":3,"columnCount":4}},
          "data":[{"rowData":[{"values":[{"formattedValue":"ID"}]}]}]}]}
        """#)
        transport.enqueue(json: "{}")

        let rows = try await gateway.readRows(sheets: ["Students"], in: spreadsheet)
        try await gateway.batchUpdate([.writeRow([.text("a")], row: 1, sheet: "Students")], in: spreadsheet)

        #expect(rows == [[["ID"]]])
        let requests = transport.requests
        try #require(requests.count == 2)
        #expect(try updatedSheetIDs(requests[1]) == [0])
    }

    @Test func rangeReadEvictsAnOlderTitleOfTheSameSheet() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4), ("Journal", 3, 10, 12)])
        // The teacher renamed Journal to "Old Journal" and made a new "Journal".
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Old Journal", id: 3, rows: 10, columns: 12)),"data":[{}]}]}"#)
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 3, 4), ("Old Journal", 3, 10, 12), ("Journal", 9, 1, 12)]))
        transport.enqueue(json: "{}")

        _ = try await gateway.readRows(sheets: ["Old Journal"], in: spreadsheet)
        try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Journal")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 4)
        // "Journal" no longer names sheet 3, so the batch first asks where Journal is now.
        #expect(query("fields", of: requests[2]) == [Self.infoFields])
        #expect(try updatedSheetIDs(requests[3]) == [9])
    }

    /// Appends a row to Students (sheet 1, 3 rows) with Google's answer held back; while it is held, a read of Students
    /// answers `rowsSeen` rows.
    private func appendWhileAReadSees(rowsSeen: Int, gateway: any SubjectSpreadsheetGateway) async throws {
        try await warm(gateway, [("Students", 1, 3, 4)])
        let latch = ReplyLatch()
        transport.enqueue(json: "{}", heldBy: latch)

        let batch = Task {
            try await gateway.batchUpdate([.insert(.rows, at: 3, sheet: "Students")], in: spreadsheet)
        }
        await latch.waitUntilHolding()
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Students", id: 1, rows: rowsSeen, columns: 4)),"data":[{}]}]}"#)
        _ = try await gateway.readRows(sheets: ["Students"], in: spreadsheet)
        latch.release()
        try await batch.value
    }

    @Test(.timeLimit(.minutes(1)))
    func gridCountsChangedDuringTheBatchAreReadAgain() async throws {
        let gateway = makeGateway()
        // The read saw the teacher's 10 rows before Google applied the append, which makes 11.
        try await appendWhileAReadSees(rowsSeen: 10, gateway: gateway)
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 11, 4)]))
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 10, sheet: "Students")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 5)
        #expect(try batch(requests[1]).first?.kind == "appendDimension")
        #expect(requests[3].httpMethod == "GET")
        #expect(query("fields", of: requests[3]) == [Self.infoFields])
        let sent = try batch(requests[4])
        #expect(sent.first?.kind == "insertDimension")
        #expect(sent.first?.value == ["range": Self.range(1, "ROWS", 10), "inheritFromBefore": true])
    }

    @Test(.timeLimit(.minutes(1)))
    func readDuringTheBatchThatEqualsItsResultIsForgotten() async throws {
        let gateway = makeGateway()
        // The read saw 4 rows, the batch's result, but it cannot be told whether Google had applied the append, so the
        // counts are asked again.
        try await appendWhileAReadSees(rowsSeen: 4, gateway: gateway)
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 4, 4)]))
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 4, sheet: "Students")], in: spreadsheet)

        let requests = transport.requests
        try #require(requests.count == 5)
        #expect(requests[3].httpMethod == "GET")
        #expect(query("fields", of: requests[3]) == [Self.infoFields])
        #expect(try batch(requests[4]).first?.kind == "appendDimension")
    }

    @Test(.timeLimit(.minutes(1)))
    func batchOverAForgottenSheetMapLeavesItForgotten() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4)])
        let latch = ReplyLatch()
        transport.enqueue(json: "{}", heldBy: latch)
        let held = Task {
            try await gateway.batchUpdate([.insert(.rows, at: 3, sheet: "Students")], in: spreadsheet)
        }
        await latch.waitUntilHolding()
        // Meanwhile a batch is refused, forgets the map, and fails to ask Google for it again.
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "No grid with id: 1"))
        transport.enqueue(URLError(.notConnectedToInternet))
        await #expect(throws: GatewayError.offline) {
            try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Students")], in: spreadsheet)
        }
        latch.release()
        try await held.value
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 4, 4)]))
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([.insert(.rows, at: 4, sheet: "Students")], in: spreadsheet)

        let requests = transport.requests
        // Warm-up, the held batch, the refused batch and its failed ask, then the next batch's ask and send.
        try #require(requests.count == 6)
        #expect(requests[4].httpMethod == "GET")
        #expect(query("fields", of: requests[4]) == [Self.infoFields])
        #expect(try batch(requests[5]).first?.kind == "appendDimension")
    }

    @Test func batchRejectedOnceIsResentWithFreshSheetIDs() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Journal", 7, 10, 12)])
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "No grid with id: 7"))
        transport.enqueue(json: Self.gridsJSON([("Journal", 9, 10, 12)]))
        transport.enqueue(json: "{}")

        try await gateway.batchUpdate([
            .writeRow([.text("x")], row: 1, sheet: "Journal"),
            .insert(.rows, at: 10, sheet: "Journal"),
        ], in: spreadsheet)

        let requests = Array(transport.requests.dropFirst())
        try #require(requests.count == 3)
        #expect(try updatedSheetIDs(requests[0]) == [7, nil, nil, nil, nil])
        #expect(query("fields", of: requests[1]) == [Self.infoFields])
        let resent = try batch(requests[2])
        #expect(resent.map(\.kind) == ["updateCells", "appendDimension", "copyPaste", "updateDimensionProperties", "repeatCell"])
        #expect(try updatedSheetIDs(requests[2]) == [9, nil, nil, nil, nil])
        #expect(resent.dropFirst().first?.value == ["sheetId": 9, "dimension": "ROWS", "length": 1])
        // Every request that names a sheet names the new one.
        func sheetID(_ value: NSDictionary, _ key: String) -> Int? { (value[key] as? NSDictionary)?["sheetId"] as? Int }
        #expect(sheetID(resent[2].value, "source") == 9)
        #expect(sheetID(resent[2].value, "destination") == 9)
        #expect(sheetID(resent[3].value, "range") == 9)
        #expect(sheetID(resent[4].value, "range") == 9)
    }

    @Test func batchRejectedTwiceThrowsGooglesMessage() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Journal", 7, 10, 12)])
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "No grid with id: 7"))
        transport.enqueue(json: Self.gridsJSON([("Journal", 7, 10, 12)]))
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "Invalid requests[0].updateCells"))

        await #expect(throws: GatewayError.rejected("Invalid requests[0].updateCells")) {
            try await gateway.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "Journal")], in: spreadsheet)
        }
        #expect(transport.requests.count == 1 + 3)
    }

    @Test func batchRejectedForASheetThatIsGoneThrowsSheetNotFound() async throws {
        let gateway = makeGateway()
        try await warm(gateway, [("Students", 1, 3, 4), ("Journal", 7, 10, 12)])
        transport.enqueue(status: 400, json: Self.errorJSON(400, "INVALID_ARGUMENT", "No grid with id: 7"))
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 3, 4)]))

        await #expect(throws: GatewayError.sheetNotFound("Journal")) {
            try await gateway.batchUpdate([
                .writeRow([.text("a")], row: 1, sheet: "Students"),
                .writeRow([.text("x")], row: 1, sheet: "Journal"),
            ], in: spreadsheet)
        }
        #expect(transport.requests.count == 1 + 2)
    }

    @Test func batchNamingAMissingSheetSendsNothing() async throws {
        transport.enqueue(json: Self.gridsJSON([("Students", 1, 3, 4), ("Journal", 3, 10, 12)]))

        await #expect(throws: GatewayError.sheetNotFound("Summary")) {
            try await makeGateway().batchUpdate([
                .writeRow([.text("x")], row: 1, sheet: "Journal"),
                .writeRow([.text("y")], row: 2, sheet: "Summary"),
            ], in: spreadsheet)
        }
        try #require(transport.requests.count == 1)
        #expect(transport.requests[0].httpMethod == "GET")
    }

    // MARK: Threads and caching

    @Test func requestsAreSentOffTheMainThread() async throws {
        transport.enqueue(json: #"{"sheets":[{"properties":\#(Self.properties("Students", id: 1)),"data":[{}]}]}"#)

        _ = try await makeGateway().readRows(sheets: ["Students"], in: spreadsheet)

        #expect(transport.ranOnMainThread == [false])
    }

    @Test func productionTransportCachesNothing() {
        let configuration = URLSessionTransport().configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(configuration.timeoutIntervalForRequest == 30)
    }
}

/// Hands out the given access tokens one per call, as a sign-in that refreshes its token between requests.
private final class TokenSource: Sendable {
    private let tokens: Mutex<[String]>

    init(_ tokens: [String]) {
        self.tokens = Mutex(tokens)
    }

    func next() -> String {
        tokens.withLock { $0.removeFirst() }
    }
}

/// A sign-in as the gateway sees it: hands out the given access tokens one per call, or fails a forced refresh with
/// `forcedRefreshError`, and records whether each call asked for a refresh and which tokens the gateway reported as
/// refused by Google.
private final class RecordingSignIn: Sendable {
    private struct State {
        var tokens: [String]
        var forceRefreshes: [Bool] = []
        var rejectedTokens: [String] = []
    }

    private let state: Mutex<State>
    private let forcedRefreshError: GatewayError?

    init(_ tokens: [String], failingForcedRefreshWith forcedRefreshError: GatewayError? = nil) {
        state = Mutex(State(tokens: tokens))
        self.forcedRefreshError = forcedRefreshError
    }

    /// For each token handed out, whether it was asked for with `forceRefresh`.
    var forceRefreshes: [Bool] { state.withLock { $0.forceRefreshes } }
    /// The tokens the gateway reported Google refused, in order.
    var rejectedTokens: [String] { state.withLock { $0.rejectedTokens } }
    var rejections: Int { rejectedTokens.count }

    func token(forceRefresh: Bool) throws -> String {
        try state.withLock { state in
            state.forceRefreshes.append(forceRefresh)
            if forceRefresh, let forcedRefreshError { throw forcedRefreshError }
            return state.tokens.removeFirst()
        }
    }

    func tokenWasRejected(_ token: String) {
        state.withLock { $0.rejectedTokens.append(token) }
    }
}
