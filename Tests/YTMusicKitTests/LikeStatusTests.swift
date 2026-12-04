//
//  LikeStatusTests.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/4/26.
//

import Foundation
import Testing
@testable import YTMusicKit

/// Rows carry the like state in their menu's like button (only when signed in).
@Suite struct LikeStatusTests {
    private func row(_ likeStatus: String?) throws -> JSON {
        var menu: [String: Any] = ["menuRenderer": ["items": []]]
        if let likeStatus {
            menu = ["menuRenderer": ["topLevelButtons": [["likeButtonRenderer": ["likeStatus": likeStatus, "target": ["videoId": "abc123"]]]]]]
        }
        return try JSON(data: JSONSerialization.data(withJSONObject: [
            "videoId": "abc123", "title": ["runs": [["text": "Made-up Song"]]], "menu": menu,
        ]))
    }

    @Test func readsTheLikeButton() throws {
        #expect(Parse.likeStatus(try row("LIKE")) == .like)
        #expect(Parse.likeStatus(try row("INDIFFERENT")) == .indifferent)
        #expect(Parse.likeStatus(try row("DISLIKE")) == .dislike)
    }

    @Test func unknownWhenSignedOutOrNew() throws {
        #expect(Parse.likeStatus(try row(nil)) == nil)
        #expect(Parse.likeStatus(try row("SOMETHING_NEW")) == nil)
    }

    @Test func queueRowsCarryIt() throws {
        let item = try JSON(data: JSONSerialization.data(withJSONObject: ["playlistPanelVideoRenderer": (try row("LIKE")).raw!]))
        #expect(Parse.queueItem(item, preferSongs: false)?.likeStatus == .like)
    }
}
