import Foundation

/// Sends one HTTP request and returns Google's answer, whatever its status. Fails only when no answer came, with a
/// `URLError` (`.cancelled` when the task sending it was cancelled), or with `CancellationError`.
nonisolated protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real network, through a session that keeps nothing: no disk cache, no memory cache, no cookies kept.
nonisolated final class URLSessionTransport: HTTPTransport {
    /// What the session was made with: `.ephemeral`, no URL cache, every request answered by Google.
    let configuration: URLSessionConfiguration
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        self.configuration = configuration
        session = URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}
