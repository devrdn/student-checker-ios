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
        GoogleSheetsGateway(transport: transport, accessToken: accessToken)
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

        let contents = try await makeGateway().readContents(sheet: "Summary", in: spreadsheet)

        #expect(contents == [[.formula(#"=IFERROR(AVERAGE(D3:E3),"")"#), .number(7), .text("21-1"), .empty, .text("TRUE")]])
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(query("ranges", of: request) == ["'Summary'"])
        #expect(query("fields", of: request) == [Self.contentFields])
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

        await #expect(throws: GatewayError.notSignedIn) {
            try await makeGateway().info(of: spreadsheet)
        }
        #expect(transport.requests.count == 1)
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
