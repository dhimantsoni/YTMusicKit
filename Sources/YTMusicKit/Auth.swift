//
//  Auth.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Browser-cookie authentication, as in ytmusicapi's `browser.json`.
///
/// Get it by opening music.youtube.com while signed in, finding any `browse` request
/// in DevTools → Network, and copying its request headers. Only the cookie (plus
/// `X-Goog-AuthUser` for secondary accounts) is required.
public struct BrowserAuth: Codable, Hashable, Sendable {
    public var cookie: String
    public var authUser: String
    /// `X-Goog-PageId`, present when signed into a brand account.
    public var pageId: String?
    public var visitorId: String?
    public var userAgent: String?

    public init(cookie: String, authUser: String = "0", pageId: String? = nil,
                visitorId: String? = nil, userAgent: String? = nil) throws {
        self.cookie = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authUser = authUser
        self.pageId = pageId
        self.visitorId = visitorId
        self.userAgent = userAgent
        guard sapisid != nil else { throw YTMusicError.invalidAuth("cookie has no SAPISID / __Secure-3PAPISID — are you signed in?") }
    }

    /// Parses headers pasted from DevTools ("name: value" per line), or a bare cookie string.
    public init(rawHeaders: String) throws {
        var headers: [String: String] = [:]
        for line in rawHeaders.split(whereSeparator: \.isNewline) {
            // Skip HTTP/2 pseudo-headers (":authority: …") and request lines.
            guard !line.hasPrefix(":"), let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !name.contains(" ") { headers[name] = value }
        }
        if let cookie = headers["cookie"] {
            try self.init(cookie: cookie,
                          authUser: headers["x-goog-authuser"] ?? "0",
                          pageId: headers["x-goog-pageid"],
                          visitorId: headers["x-goog-visitor-id"],
                          userAgent: headers["user-agent"])
        } else if rawHeaders.contains("SAPISID=") {
            try self.init(cookie: rawHeaders)
        } else {
            throw YTMusicError.invalidAuth("no Cookie header found in the pasted headers")
        }
    }

    var cookies: [String: String] {
        var out: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            out[kv[0].trimmingCharacters(in: .whitespaces)] = kv[1].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    var sapisid: String? {
        let c = cookies
        return c["__Secure-3PAPISID"] ?? c["SAPISID"]
    }

    /// `SAPISIDHASH <ts>_<sha1("<ts> <SAPISID> <origin>")>`
    func authorization(origin: String, date: Date = Date()) -> String? {
        guard let sapisid else { return nil }
        return Self.sapisidHash(sapisid: sapisid, origin: origin, timestamp: Int(date.timeIntervalSince1970))
    }

    static func sapisidHash(sapisid: String, origin: String, timestamp: Int) -> String {
        let digest = Insecure.SHA1.hash(data: Data("\(timestamp) \(sapisid) \(origin)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hex)"
    }
}

public enum YTMusicError: Error, CustomStringConvertible, Sendable {
    case invalidAuth(String)
    case notAuthenticated
    case http(status: Int, body: String)
    case parse(String)

    public var description: String {
        switch self {
        case .invalidAuth(let m): "Invalid auth: \(m)"
        case .notAuthenticated: "This call needs a signed-in BrowserAuth."
        case .http(let s, let b): "HTTP \(s): \(b.prefix(500))"
        case .parse(let m): "Could not parse response: \(m)"
        }
    }
}
