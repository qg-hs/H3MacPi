import Foundation
import StudioCore

/// What went wrong talking to H3MacPi, sorted the way the screen needs it
/// (7.1): not running or the API off, the token, a refusal with its reason.
public struct H3APIError: LocalizedError, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case notReachable, unauthorized, forbidden, badRequest, conflict, notFound, server, badReply
        /// The request may have reached H3MacPi (a POST cut off): not resent.
        case unknownOutcome
    }
    public let kind: Kind
    public let status: Int
    public let message: String

    public var errorDescription: String? {
        switch kind {
        case .notReachable: return "Cannot reach H3MacPi (it is not running, or the API is off in its general settings)"
        case .unauthorized: return "H3MacPi's API token does not match (if the app was just restarted, try again)"
        case .forbidden: return "H3MacPi refused the request (403): \(message)"
        case .badRequest: return "H3MacPi did not accept the request (400): \(message)"
        case .conflict: return "H3MacPi cannot accept it now (409): \(message)"
        case .notFound: return "H3MacPi did not find it (404): \(message)"
        case .server: return "H3MacPi error (\(status)): \(message)"
        case .badReply: return "Cannot read H3MacPi's reply: \(message)"
        case .unknownOutcome: return "The connection broke while sending. It is not known whether H3MacPi took the request. It will not be sent again automatically: \(message)"
        }
    }
}

/// H3MacPi's local API (v0.13.1, docs/API.md): loopback only, the token
/// read from H3MacPi's file for every request and never written anywhere.
public final class H3API: @unchecked Sendable {
    public let port: Int
    public let tokenURL: URL
    let session: URLSession

    public static var defaultTokenURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("H3MacPi/api-token")
    }

    public init(port: Int = 8420, tokenURL: URL = H3API.defaultTokenURL, session: URLSession = .shared) {
        self.port = port
        self.tokenURL = tokenURL
        self.session = session
    }

    func token() throws -> String {
        guard let text = try? String(contentsOf: tokenURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw H3APIError(kind: .notReachable, status: 0, message: "the token file is missing")
        }
        return text
    }

    /// One request; the parsed JSON body (or the text) of a 2xx reply.
    public func call(_ method: String, _ path: String, body: Data? = nil,
                     timeout: TimeInterval = 30) async throws -> (Int, Any) {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            throw H3APIError(kind: .badReply, status: 0, message: "bad path \(path)")
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(try token())", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            let refused = [.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet].contains(error.code)
            if method == "POST" && !refused {
                throw H3APIError(kind: .unknownOutcome, status: 0, message: error.localizedDescription)
            }
            throw H3APIError(kind: refused ? .notReachable : .badReply, status: 0,
                             message: error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsed = (try? JSONSerialization.jsonObject(with: data)) ?? String(decoding: data, as: UTF8.self)
        guard (200..<300).contains(status) else {
            let message = (parsed as? [String: Any])?["error"] as? String
                ?? (parsed as? String) ?? "HTTP \(status)"
            let kind: H3APIError.Kind
            switch status {
            case 401: kind = .unauthorized
            case 403: kind = .forbidden
            case 400: kind = .badRequest
            case 404: kind = .notFound
            case 409: kind = .conflict
            default: kind = .server
            }
            throw H3APIError(kind: kind, status: status, message: message)
        }
        return (status, parsed)
    }

    public func get(_ path: String) async throws -> [String: Any] {
        let (_, body) = try await call("GET", path)
        guard let object = body as? [String: Any] else {
            throw H3APIError(kind: .badReply, status: 200, message: "\(path) is not a JSON object")
        }
        return object
    }

    public func getList(_ path: String) async throws -> [[String: Any]] {
        let (_, body) = try await call("GET", path)
        if let list = body as? [[String: Any]] { return list }
        if let object = body as? [String: Any],
           let list = (object["models"] ?? object["image_models"]) as? [[String: Any]] { return list }
        throw H3APIError(kind: .badReply, status: 200, message: "\(path) is not a list")
    }

    public func post(_ path: String, _ object: [String: Any]) async throws -> (Int, Any) {
        try await call("POST", path, body: try JSONSerialization.data(withJSONObject: object))
    }

    public func postRaw(_ path: String, _ json: String) async throws -> (Int, Any) {
        try await call("POST", path, body: Data(json.utf8), timeout: 120)
    }
}
