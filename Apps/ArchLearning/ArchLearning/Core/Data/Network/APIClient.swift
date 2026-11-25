//
//  APIClient.swift
//  ArchLearning
//
//  Minimal, testable networking abstraction. Any data source depends on
//  this protocol rather than URLSession directly, so tests can inject a
//  stub/mock without touching the real network.
//
//  This is also the single place where transport/HTTP failures are
//  classified. Callers only ever see `APIClientError` for HTTP-level
//  outcomes; decoding failures propagate unchanged as `DecodingError`
//  because they are contract violations, not something the UI can act on.
//

import Foundation

protocol APIClient: Sendable {
    func get<T: Decodable>(_ url: URL) async throws -> T
}

enum APIClientError: Error, Equatable {
    /// Transient failure (offline, timeout, 429, 502–504). Safe to retry,
    /// ideally no sooner than `retryAfter` seconds when the server sent it.
    case unavailable(retryAfter: TimeInterval?)
    case unauthorized
    /// The response was not HTTP at all.
    case invalidResponse
    /// Any status the client contract does not expect (e.g. 404, 500, 501).
    case unexpectedStatus(Int)
}

extension APIClientError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unavailable(let retryAfter?):
            "The service is temporarily unavailable. Please try again in \(Int(retryAfter.rounded(.up))) seconds."
        case .unavailable(nil):
            "The service is temporarily unavailable. Please try again later."
        case .unauthorized:
            "You are not authorized to view this content."
        case .invalidResponse, .unexpectedStatus:
            "Something went wrong. Please try again."
        }
    }
}

struct URLSessionAPIClient: APIClient {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Connectivity failures worth retrying. `.cancelled` is deliberately
    /// excluded: it is not a failure and should propagate as-is.
    static let transientURLErrors: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut,
        .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed
    ]

    func get<T: Decodable>(_ url: URL) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch let error as URLError where Self.transientURLErrors.contains(error.code) {
            throw APIClientError.unavailable(retryAfter: nil)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIClientError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200..<300:
            return try JSONDecoder().decode(T.self, from: data)
        case 401, 403:
            throw APIClientError.unauthorized
        case 429, 502...504:
            throw APIClientError.unavailable(retryAfter: Self.retryAfter(from: httpResponse))
        default:
            throw APIClientError.unexpectedStatus(httpResponse.statusCode)
        }
    }

    /// Parses `Retry-After`, which may be delta-seconds or an HTTP-date.
    static func retryAfter(from response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespaces) else {
            return nil
        }
        if let seconds = TimeInterval(value) {
            return max(0, seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else {
            return nil
        }
        return max(0, date.timeIntervalSince(now))
    }
}
