//
//  AuthProviderTests.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/3/26.
//

import Foundation
import Testing
@testable import YTMusicKit

/// A sign-in the test changes between requests.
private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value: BrowserAuth?
    var auth: BrowserAuth? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@Suite struct AuthProviderTests {
    @Test func followsTheProviderBetweenRequests() throws {
        let made = try BrowserAuth(cookie: "SAPISID=abc; OTHER=1")
        let current = Box()
        let yt = YTMusic(authProvider: { current.auth })
        #expect(!yt.isAuthenticated)
        current.auth = made
        #expect(yt.isAuthenticated)
        #expect(yt.auth?.cookie == "SAPISID=abc; OTHER=1")
        current.auth = nil
        #expect(!yt.isAuthenticated)
    }
}
