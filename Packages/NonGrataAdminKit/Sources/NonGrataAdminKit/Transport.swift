// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// A request as it will be sent. The authenticator signs exactly these bytes.
public struct HTTPRequest: Sendable, Equatable {
    public enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
    }

    public var method: Method
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: Method, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }

    /// Header lookup without regard to case, like HTTP.
    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// Sends a request. Tests and demo mode use fakes; the app uses `URLSessionTransport`.
@MainActor
public protocol HTTPTransport: AnyObject {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// The real transport: an ephemeral session (no cache, no cookies) that never follows
/// redirects, so a credential is never forwarded to another origin.
@MainActor
public final class URLSessionTransport: HTTPTransport {
    private let session: URLSession
    private let redirectBlocker = RedirectBlocker()

    public init(timeout: TimeInterval = 20) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: urlRequest, delegate: redirectBlocker)
        guard let http = response as? HTTPURLResponse else { throw AdminError.invalidResponse }
        return HTTPResponse(status: http.statusCode, body: data)
    }
}

private final class RedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
