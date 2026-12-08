import Foundation
import Synchronization
import Testing
@testable import MobileApp

/// An `HTTPTransport` that never touches the network: it answers from a queue of canned replies, first in first out,
/// and records every request it was sent and whether it was sent on the main thread.
final class StubTransport: HTTPTransport {
    private enum Reply {
        case response(status: Int, json: String)
        case failure(URLError)
    }

    private struct State {
        var replies: [Reply] = []
        var requests: [URLRequest] = []
        var ranOnMainThread: [Bool] = []
    }

    private let state = Mutex(State())

    /// Every request sent, in order.
    var requests: [URLRequest] { state.withLock { $0.requests } }
    /// For each request sent, whether `send` ran on the main thread.
    var ranOnMainThread: [Bool] { state.withLock { $0.ranOnMainThread } }

    /// The next request is answered with `status` and `json` as its body.
    func enqueue(status: Int = 200, json: String) {
        state.withLock { $0.replies.append(.response(status: status, json: json)) }
    }

    /// The next request fails with `error`, as URLSession fails when there is no answer.
    func enqueue(_ error: URLError) {
        state.withLock { $0.replies.append(.failure(error)) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let onMainThread = pthread_main_np() != 0
        let reply = state.withLock { state -> Reply? in
            state.requests.append(request)
            state.ranOnMainThread.append(onMainThread)
            return state.replies.isEmpty ? nil : state.replies.removeFirst()
        }
        switch reply {
        case .response(let status, let json):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json; charset=UTF-8"])!
            return (Data(json.utf8), response)
        case .failure(let error):
            throw error
        case nil:
            Issue.record("No reply queued for \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "")")
            throw URLError(.resourceUnavailable)
        }
    }
}
