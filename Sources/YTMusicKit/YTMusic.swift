//
//  YTMusic.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Client for YouTube Music's InnerTube API (`music.youtube.com/youtubei/v1`), using the
/// same WEB_REMIX client the website uses. A Swift port of the parts of ytmusicapi
/// this app needs.
public final class YTMusic: Sendable {
    public static let origin = "https://music.youtube.com"
    static let baseURL = URL(string: "https://music.youtube.com/youtubei/v1/")!
    static let defaultUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    /// The sign-in used for the next request (nil when signed out).
    public var auth: BrowserAuth? { authProvider() }
    public let language: String
    let session: URLSession
    private let authProvider: @Sendable () -> BrowserAuth?
    /// Signed out, YouTube hands each new visitor an id in its first reply and ties
    /// continuation tokens to it: without it, "the next page of Home" comes back as the
    /// first page again. Kept for the next requests (the sign-in brings its own).
    private let visitorData = Locked<String?>(nil)

    public convenience init(auth: BrowserAuth? = nil, language: String = "en", session: URLSession = .shared) {
        self.init(language: language, session: session, authProvider: { auth })
    }

    /// Asks `authProvider` for the sign-in before each request, so it can change while the
    /// app runs: read from a browser's cookie store, signed in or out. Keep it fast (cache).
    public init(language: String = "en", session: URLSession = .shared,
                authProvider: @escaping @Sendable () -> BrowserAuth?) {
        self.authProvider = authProvider
        self.language = language
        self.session = session
    }

    public var isAuthenticated: Bool { auth != nil }

    /// Same scheme as ytmusicapi: "1.<UTC date>.01.00".
    static func clientVersion(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd"
        return "1.\(f.string(from: date)).01.00"
    }

    /// The InnerTube client a request poses as. Almost everything uses the website's
    /// client; timed lyrics are only served to the Android app.
    enum Client {
        case web
        case androidMusic

        static let androidVersion = "7.21.50"
        static let androidUserAgent = "com.google.android.apps.youtube.music/\(androidVersion) (Linux; U; Android 14) gzip"
    }

    func context(for client: Client) -> [String: Any] {
        if client == .androidMusic {
            return ["client": [
                "clientName": "ANDROID_MUSIC",
                "clientVersion": Client.androidVersion,
                "androidSdkVersion": 34,
                "hl": language,
            ]]
        }
        var user: [String: Any] = [:]
        if let pageId = auth?.pageId { user["onBehalfOfUser"] = pageId }
        var webClient: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": Self.clientVersion(),
            "hl": language,
        ]
        if auth?.visitorId == nil, let visitor = visitorData.value { webClient["visitorData"] = visitor }
        return ["client": webClient, "user": user]
    }

    /// POSTs `body` (plus the client context) to an InnerTube endpoint.
    /// Android requests are sent signed out: the browser session belongs to the website.
    func send(_ endpoint: String, _ body: [String: Any] = [:], requiresAuth: Bool = false,
              client: Client = .web) async throws -> JSON {
        if requiresAuth, auth == nil { throw YTMusicError.notAuthenticated }

        var components = URLComponents(url: Self.baseURL.appendingPathComponent(endpoint), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "alt", value: "json")]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "POST"

        var payload = body
        payload["context"] = context(for: client)
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if client == .androidMusic {
            req.setValue(Client.androidUserAgent, forHTTPHeaderField: "User-Agent")
            req.httpShouldHandleCookies = false
            return try await perform(req)
        }
        signIn(&req)
        let json = try await perform(req)
        if visitorData.value == nil, let visitor = json["responseContext"]["visitorData"].string {
            visitorData.value = visitor
        }
        return json
    }

    /// The website's origin, User-Agent and (when signed in) sign-in headers.
    func signIn(_ req: inout URLRequest) {
        req.setValue(Self.origin, forHTTPHeaderField: "Origin")
        req.setValue(Self.origin, forHTTPHeaderField: "X-Origin")
        req.setValue(auth?.userAgent ?? Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        if let auth {
            req.setValue(auth.cookie, forHTTPHeaderField: "Cookie")
            req.setValue(auth.authUser, forHTTPHeaderField: "X-Goog-AuthUser")
            if let a = auth.authorization(origin: Self.origin) { req.setValue(a, forHTTPHeaderField: "Authorization") }
            if let v = auth.visitorId { req.setValue(v, forHTTPHeaderField: "X-Goog-Visitor-Id") }
            if let p = auth.pageId { req.setValue(p, forHTTPHeaderField: "X-Goog-PageId") }
            // URLSession would otherwise merge in its own cookie store.
            req.httpShouldHandleCookies = false
        }
        if auth?.visitorId == nil, let visitor = visitorData.value {
            req.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
    }

    private func perform(_ req: URLRequest) async throws -> JSON {
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw YTMusicError.http(status: status, body: String(decoding: data, as: UTF8.self))
        }
        return try JSON(data: data)
    }

    /// Token for the next page, in either of the shapes InnerTube uses.
    ///
    /// The inline `continuationItemRenderer` (last row of a list) wins: on playlist pages
    /// the section list *also* carries a `nextContinuationData`, but that one loads the
    /// suggestions shelves below the playlist, not more tracks.
    static func nextContinuation(in json: JSON) -> String? {
        if let t = json.first("continuationItemRenderer")["continuationEndpoint"]["continuationCommand"]["token"].string { return t }
        if let t = json.first("nextContinuationData")["continuation"].string { return t }
        if let t = json.first("nextRadioContinuationData")["continuation"].string { return t }
        return nil
    }
}

/// A value behind a lock, for the little state `YTMusic` keeps between requests.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
}
