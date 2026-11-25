//
//  URLSessionAPIClientTests.swift
//  ArchLearningTests
//
//  Exercises the real URLSessionAPIClient against a stubbed URLProtocol, so
//  status-code and URLError classification are verified without a network.
//

import Testing
import Foundation
@testable import ArchLearning

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.unknown) }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// Serialized because StubURLProtocol.handler is shared static state.
@Suite(.serialized)
struct URLSessionAPIClientTests {
    private let url = URL(string: "https://example.com/api/users")!

    private struct Payload: Decodable, Equatable {
        let name: String
    }

    private func makeSUT() -> URLSessionAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSessionAPIClient(session: URLSession(configuration: config))
    }

    private func stub(status: Int, body: String = "{}", headers: [String: String]? = nil) {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers
            )!
            return (response, Data(body.utf8))
        }
    }

    private func stub(error: URLError.Code) {
        StubURLProtocol.handler = { _ in throw URLError(error) }
    }

    private func fetch() async throws -> Payload {
        try await makeSUT().get(url)
    }

    @Test func decodesBodyOn2xx() async throws {
        stub(status: 200, body: #"{"name":"ok"}"#)
        #expect(try await fetch() == Payload(name: "ok"))
    }

    @Test(arguments: [401, 403])
    func mapsAuthStatusesToUnauthorized(status: Int) async {
        stub(status: status)
        await #expect(throws: APIClientError.unauthorized) { try await fetch() }
    }

    @Test(arguments: [429, 502, 503, 504])
    func mapsRetryableStatusesToUnavailable(status: Int) async {
        stub(status: status)
        await #expect(throws: APIClientError.unavailable(retryAfter: nil)) { try await fetch() }
    }

    @Test(arguments: [400, 404, 500, 501, 505])
    func mapsOtherStatusesToUnexpectedStatus(status: Int) async {
        stub(status: status)
        await #expect(throws: APIClientError.unexpectedStatus(status)) { try await fetch() }
    }

    @Test func passesRetryAfterSecondsThrough() async {
        stub(status: 429, headers: ["Retry-After": "120"])
        await #expect(throws: APIClientError.unavailable(retryAfter: 120)) { try await fetch() }
    }

    @Test func parsesRetryAfterHTTPDate() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let response = HTTPURLResponse(
            url: url, statusCode: 503, httpVersion: nil,
            headerFields: ["Retry-After": "Sun, 09 Sep 2001 01:47:10 GMT"]
        )!
        #expect(URLSessionAPIClient.retryAfter(from: response, now: now) == 30)
    }

    @Test func ignoresUnparseableRetryAfter() {
        let response = HTTPURLResponse(
            url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "soon"]
        )!
        #expect(URLSessionAPIClient.retryAfter(from: response) == nil)
    }

    @Test(arguments: [
        URLError.Code.notConnectedToInternet, .networkConnectionLost, .timedOut,
        .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed
    ])
    func mapsTransientURLErrorsToUnavailable(code: URLError.Code) async {
        stub(error: code)
        await #expect(throws: APIClientError.unavailable(retryAfter: nil)) { try await fetch() }
    }

    @Test func propagatesNonTransientURLErrorsUnchanged() async {
        stub(error: .badURL)
        await #expect(throws: URLError.self) { try await fetch() }
    }

    @Test func propagatesMalformedBodyAsDecodingError() async {
        stub(status: 200, body: "not json")
        await #expect(throws: DecodingError.self) { try await fetch() }
    }

    @Test func unavailableErrorHasActionableMessage() {
        let message = APIClientError.unavailable(retryAfter: 30).localizedDescription
        #expect(message.contains("30 seconds"))
    }
}
