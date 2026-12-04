//
//  PlayerStreams.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/4/26.
//

import Foundation

/// One audio or video format from the player endpoint's `streamingData.adaptiveFormats`.
/// Its URL still needs YouTube's challenges solved (see `PlayerStreams`).
public struct StreamFormat: Sendable, Hashable {
    /// 141 = 256k AAC (Premium only), 140 = 128k AAC, 251 = Opus, …
    public var itag: Int
    public var mimeType: String
    public var bitrate: Int?
    /// The stream's URL when it isn't scrambled; its `n` parameter still needs solving.
    public var url: String?
    /// `s=<scrambled signature>&sp=<parameter name>&url=<url>` when the URL is scrambled.
    public var signatureCipher: String?
    public var contentLength: Int?
    public var approxDurationMs: Int?

    public var isAudioOnly: Bool { mimeType.hasPrefix("audio/") }

    /// The URL, scrambled signature and the parameter the solved signature goes in.
    public var cipher: (url: String, signature: String?, parameter: String)? {
        if let url { return (url, nil, "sig") }
        guard let signatureCipher,
              let items = URLComponents(string: "?" + signatureCipher)?.queryItems,
              let url = items.first(where: { $0.name == "url" })?.value else { return nil }
        let signature = items.first { $0.name == "s" }?.value
        return (url, signature, items.first { $0.name == "sp" }?.value ?? "signature")
    }
}

/// What the player endpoint says about a song: whether it can play and in which formats.
public struct PlayerStreams: Sendable {
    /// "OK" when it can play; otherwise "UNPLAYABLE", "LOGIN_REQUIRED", "ERROR", …
    public var status: String
    public var reason: String?
    public var formats: [StreamFormat]
    public var duration: TimeInterval?

    public var isPlayable: Bool { status == "OK" }
}

public extension YTMusic {
    /// The User-Agent stream URLs from `playerStreams` must be fetched with.
    var streamUserAgent: String { auth?.userAgent ?? Self.defaultUserAgent }

    /// A song's streams, asked for the way music.youtube.com's player does (the WEB_REMIX
    /// client, signed in when there's a sign-in). `signatureTimestamp` is the `sts` of the
    /// player JavaScript whose challenges will be solved; YouTube scrambles the URLs for it.
    func playerStreams(videoId: String, signatureTimestamp: Int?) async throws -> PlayerStreams {
        var context: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
        if let signatureTimestamp { context["signatureTimestamp"] = signatureTimestamp }
        let json = try await send("player", [
            "videoId": videoId,
            "playbackContext": ["contentPlaybackContext": context],
            "contentCheckOk": true,
            "racyCheckOk": true,
        ])
        return Parse.playerStreams(json)
    }
}

extension Parse {
    static func playerStreams(_ json: JSON) -> PlayerStreams {
        let playability = json["playabilityStatus"]
        let formats = json["streamingData"]["adaptiveFormats"].array.compactMap { f -> StreamFormat? in
            guard let itag = f["itag"].int, let mime = f["mimeType"].string else { return nil }
            return StreamFormat(itag: itag, mimeType: mime, bitrate: f["bitrate"].int, url: f["url"].string,
                                signatureCipher: f["signatureCipher"].string ?? f["cipher"].string,
                                contentLength: f["contentLength"].int, approxDurationMs: f["approxDurationMs"].int)
        }
        return PlayerStreams(status: playability["status"].string ?? "ERROR",
                             reason: playability["reason"].string,
                             formats: formats,
                             duration: json["videoDetails"]["lengthSeconds"].int.map(TimeInterval.init))
    }
}
