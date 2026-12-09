import Foundation
import Synchronization
import Testing
@testable import MobileApp

/// An `HTTPTransport` that never touches the network: it answers from a queue of canned replies, first in first out,
/// and records every request it was sent and whether it was sent on the main thread.
final class StubTransport: HTTPTransport {
    private enum Reply {
        case response(status: Int, json: String, latch: ReplyLatch?)
        case failure(any Error)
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

    /// The next request is answered with `status` and `json` as its body; with a `latch`, only once it is released.
    func enqueue(status: Int = 200, json: String, heldBy latch: ReplyLatch? = nil) {
        state.withLock { $0.replies.append(.response(status: status, json: json, latch: latch)) }
    }

    /// The next request fails with `error`, as URLSession fails when there is no answer.
    func enqueue(_ error: any Error) {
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
        case .response(let status, let json, let latch):
            await latch?.hold()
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

/// Holds back the reply it was enqueued with until `release()`, so a test can act while a request is in flight.
final class ReplyLatch: Sendable {
    private struct State {
        var isReleased = false
        var isHolding = false
        var released: [CheckedContinuation<Void, Never>] = []
        var holding: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    /// Lets the held reply go.
    func release() {
        let waiters = state.withLock { state in
            state.isReleased = true
            defer { state.released = [] }
            return state.released
        }
        waiters.forEach { $0.resume() }
    }

    /// Returns once the request whose reply this latch holds has been sent.
    func waitUntilHolding() async {
        await withCheckedContinuation { continuation in
            let isHolding = state.withLock { state in
                if !state.isHolding { state.holding.append(continuation) }
                return state.isHolding
            }
            if isHolding { continuation.resume() }
        }
    }

    /// Called by the transport: waits until `release()`.
    fileprivate func hold() async {
        let holding = state.withLock { state in
            state.isHolding = true
            defer { state.holding = [] }
            return state.holding
        }
        holding.forEach { $0.resume() }
        await withCheckedContinuation { continuation in
            let isReleased = state.withLock { state in
                if !state.isReleased { state.released.append(continuation) }
                return state.isReleased
            }
            if isReleased { continuation.resume() }
        }
    }
}
