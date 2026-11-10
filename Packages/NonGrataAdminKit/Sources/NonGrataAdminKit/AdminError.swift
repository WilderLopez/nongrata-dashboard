// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// Everything that can go wrong talking to a Worker. The app turns these into messages; the
/// Worker's own `error` strings are short English sentences meant to be shown as they are.
public enum AdminError: Error, Sendable, Equatable {
    /// `400 {"error": "..."}`: the request was invalid (`app not configured`, `invalid ref`…).
    case badRequest(String)
    /// `400 {"error":"invalid pairing"}` from the claim: expired, already used, wrong secret or
    /// burned. The Worker never says which.
    case invalidPairing
    /// `401`: wrong or revoked credential, or a device that is not active.
    case unauthorized
    /// `401 {"error":"unauthorized","reason":"clock","server_time":…}`: the device clock is more
    /// than 5 minutes off.
    case clockSkew(serverTime: Date)
    /// `403`: the device's role does not allow this route.
    case forbidden
    /// `404`: this Worker does not have the route (for example, it predates pairing).
    case notFound
    /// `429`: too many attempts.
    case rateLimited
    /// `5xx`, with the `error` string when there was one.
    case server(status: Int, message: String?)
    /// Any other status.
    case unexpectedStatus(Int, message: String?)
    /// A `200` whose body is not what the contract says.
    case invalidResponse
    /// The request never got an answer (offline, timeout, TLS…).
    case transport(String)

    /// Maps a non-`200` answer. `body` may be anything, including empty or not JSON.
    public static func from(status: Int, body: Data) -> AdminError {
        let payload = try? JSONDecoder().decode(ErrorBody.self, from: body)
        let message = payload?.error
        switch status {
        case 400:
            if message == "invalid pairing" { return .invalidPairing }
            return .badRequest(message ?? "bad request")
        case 401:
            if payload?.reason == "clock", let ms = payload?.serverTime {
                return .clockSkew(serverTime: Date(milliseconds: ms))
            }
            return .unauthorized
        case 403: return .forbidden
        case 404: return .notFound
        case 429: return .rateLimited
        case 500...599: return .server(status: status, message: message)
        default: return .unexpectedStatus(status, message: message)
        }
    }

    /// Whether repeating the same `GET` may succeed.
    public var isRetryable: Bool {
        switch self {
        case .transport, .server, .rateLimited: true
        default: false
        }
    }
}

struct ErrorBody: Decodable {
    var error: String?
    var reason: String?
    var serverTime: Int64?

    enum CodingKeys: String, CodingKey {
        case error, reason
        case serverTime = "server_time"
    }
}
