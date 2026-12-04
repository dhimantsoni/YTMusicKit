//
//  LibraryStateTests.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/4/26.
//

import Foundation
import Testing
@testable import YTMusicKit

/// Library state read from page headers and history rows (made-up values, shaped like YouTube's).
@Suite struct LibraryStateTests {
    private func json(_ object: Any) throws -> JSON {
        try JSON(data: JSONSerialization.data(withJSONObject: object))
    }

    private func header(saved: Bool?) throws -> JSON {
        var buttons: [Any] = [["musicPlayButtonRenderer": [:]]]
        if let saved {
            buttons.append(["toggleButtonRenderer": [
                "isToggled": saved,
                "defaultServiceEndpoint": ["likeEndpoint": ["status": "LIKE", "target": ["playlistId": "OLAK5uy_madeup"]]],
            ]])
        }
        // A shuffle toggle that isn't about the library.
        buttons.append(["toggleButtonRenderer": ["isToggled": true, "defaultServiceEndpoint": ["feedbackEndpoint": [:]]]])
        return try json(["buttons": buttons, "subtitle": ["runs": [["text": "Playlist"], ["text": " • "], ["text": "Unlisted"]]]])
    }

    @Test func readsTheSaveToLibraryToggle() throws {
        #expect(Parse.inLibrary(try header(saved: true)) == true)
        #expect(Parse.inLibrary(try header(saved: false)) == false)
        #expect(Parse.inLibrary(try header(saved: nil)) == nil)
    }

    @Test func readsPrivacyFromTheSubtitle() throws {
        #expect(Parse.privacy(try header(saved: nil)) == .unlisted)
        #expect(Parse.privacy(try json(["subtitle": ["runs": [["text": "Album"]]]])) == nil)
    }

    @Test func readsTheRemoveFromHistoryToken() throws {
        let row = try json(["menu": ["menuRenderer": ["items": [
            ["menuServiceItemRenderer": ["serviceEndpoint": ["queueAddEndpoint": [:]]]],
            ["menuServiceItemRenderer": ["serviceEndpoint": ["feedbackEndpoint": ["feedbackToken": "token-1"]]]],
        ]]]])
        #expect(Parse.historyToken(row) == "token-1")
        #expect(Parse.historyToken(try json(["menu": [:]])) == nil)
    }
}
