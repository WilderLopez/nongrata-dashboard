// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
@testable import NonGrataAdminKit

/// Lets a test decide when an operation in flight finishes, instead of waiting for time.
@MainActor
final class Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// Yields until `condition` holds (or gives up after many turns). No sleeping.
@MainActor
func settle(until condition: () -> Bool) async {
    for _ in 0..<1000 where !condition() {
        await Task.yield()
    }
}

/// A transport that answers from a script and records every request.
@MainActor
final class FakeTransport: HTTPTransport {
    enum Reply {
        case status(Int, String)
        case failure(any Error)
    }

    private(set) var requests: [HTTPRequest] = []
    var replies: [Reply] = []
    /// Used when `replies` runs out.
    var fallback: Reply = .status(500, "")
    /// When set, the next request waits on it before answering.
    var nextGate: Gate?

    init(_ replies: Reply...) {
        self.replies = replies
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        let reply = replies.isEmpty ? fallback : replies.removeFirst()
        if let gate = nextGate {
            nextGate = nil
            await gate.wait()
        }
        switch reply {
        case .status(let status, let body): return HTTPResponse(status: status, body: Data(body.utf8))
        case .failure(let error): throw error
        }
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

extension HTTPRequest {
    var bodyJSON: [String: Any]? {
        body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    var queryItems: [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }
}

/// Fixed values shared by the vector tests. Generated with openssl and shasum, not with Swift
/// (see the comments where each is used).
enum Vectors {
    /// `openssl ecparam -name prime256v1 -genkey`; private scalar and uncompressed public point.
    static let privateKey = Data(hex: "b27170221cd67841e2cd5dad9dc235c1348c48ffa7e66d9586d96ca3b0f672b8")
    static let publicKeyHex = "0402edfa3e06a53a2d8a9fe50452d17ebd169c174609e3eb3cfde95d5e635afaa59c934a483e20a59eecd4eee9523c6e6d11eff0d35e182ba903f69c2d65dd3321"
    /// `xxd -r -p | base64 | tr '+/' '-_' | tr -d '='` of the point above.
    static let publicKey = "BALt-j4GpTotip_lBFLRfr0WnBdGCePrPP3pXV5jWvqlnJNKSD4gpZ7s1O7pUjxubRHv8NNeGCupA_acLWXdMyE"
    /// Bytes 0x10…0x1f, base64url.
    static let pairingID = "EBESExQVFhcYGRobHB0eHw"
    /// 32 bytes of 0xaa, base64url.
    static let secret = "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqo"
    /// Bytes 0x00…0x0f, base64url.
    static let nonce = "AAECAwQFBgcICQoLDA0ODw"
    static let nonceBytes = Data((0..<16).map { UInt8($0) })
    static let timestamp: Int64 = 1_762_790_400_000
    static let deviceID = "dev_7sK2"
    static let emptySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
}
