//
//  PlayerStreamsTests.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/4/26.
//

import Foundation
import Testing
@testable import YTMusicKit

/// The player endpoint's streams (made-up values, shaped like YouTube's).
@Suite struct PlayerStreamsTests {
    private func json(_ object: Any) throws -> JSON {
        try JSON(data: JSONSerialization.data(withJSONObject: object))
    }

    @Test func parsesFormatsAndCiphers() throws {
        let streams = Parse.playerStreams(try json([
            "playabilityStatus": ["status": "OK"],
            "videoDetails": ["lengthSeconds": "212"],
            "playbackTracking": ["videostatsPlaybackUrl": ["baseUrl": "https://s.youtube.com/api/stats/playback?docid=abc&ei=xyz"]],
            "streamingData": ["adaptiveFormats": [
                ["itag": 141, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "bitrate": 260_000, "contentLength": "6800000",
                 "signatureCipher": "s=AbC%3D%3Dxyz&sp=sig&url=https%3A%2F%2Frr1.googlevideo.com%2Fvideoplayback%3Fitag%3D141%26n%3Dqwerty"],
                ["itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                 "url": "https://rr1.googlevideo.com/videoplayback?itag=140&n=asdf"],
                ["itag": 137, "mimeType": "video/mp4; codecs=\"avc1\""],
            ]],
        ]))
        #expect(streams.isPlayable)
        #expect(streams.duration == 212)
        #expect(streams.playbackReportURL == "https://s.youtube.com/api/stats/playback?docid=abc&ei=xyz")
        #expect(streams.formats.map(\.itag) == [141, 140, 137])
        #expect(streams.formats.filter(\.isAudioOnly).count == 2)

        let premium = try #require(streams.formats[0].cipher)
        #expect(premium.url == "https://rr1.googlevideo.com/videoplayback?itag=141&n=qwerty")
        #expect(premium.signature == "AbC==xyz")
        #expect(premium.parameter == "sig")

        let plain = try #require(streams.formats[1].cipher)
        #expect(plain.signature == nil)
        #expect(plain.url.hasSuffix("n=asdf"))
    }

    @Test func playbackReportAddsTheWebsitesParameters() throws {
        let nonce = YTMusic.playbackNonce()
        #expect(nonce.count == 16)
        #expect(nonce.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        let url = try #require(YTMusic.playbackReportURL("https://s.youtube.com/api/stats/playback?docid=abc&ver=1", playbackNonce: "n0nce"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["docid", "ver", "c", "cpn"])
        #expect(items.first { $0.name == "ver" }?.value == "2")
        #expect(items.first { $0.name == "c" }?.value == "WEB_REMIX")
        #expect(items.first { $0.name == "cpn" }?.value == "n0nce")
    }

    @Test func addingToHistoryNeedsASignIn() async {
        await #expect(throws: YTMusicError.self) { try await YTMusic().addToHistory(videoId: "abc") }
    }

    @Test func unplayableKeepsTheReason() throws {
        let streams = Parse.playerStreams(try json([
            "playabilityStatus": ["status": "UNPLAYABLE", "reason": "This video is not available"],
        ]))
        #expect(!streams.isPlayable)
        #expect(streams.reason == "This video is not available")
        #expect(streams.formats.isEmpty)
    }
}
