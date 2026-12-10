//
//  YTMusicKitTests.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation
import Testing
@testable import YTMusicKit

/// Parser tests against real InnerTube responses captured on 12/2/26 (tracking
/// fields stripped). When YouTube changes a layout, re-capture and update these.
func fixture(_ name: String) throws -> JSON {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try JSON(data: Data(contentsOf: url))
}

@Suite struct AuthTests {
    @Test func sapisidHash() {
        let h = BrowserAuth.sapisidHash(sapisid: "abcDEF/ghi", origin: "https://music.youtube.com", timestamp: 1_700_000_000)
        #expect(h == "SAPISIDHASH 1700000000_f05a3b9d7e73d0897df18cf793218762a40e8803")
    }

    @Test func parsesDevToolsHeaders() throws {
        let raw = """
        :authority: music.youtube.com
        :method: POST
        accept: */*
        cookie: VISITOR_INFO1_LIVE=x; SAPISID=old; __Secure-3PAPISID=abc/def; SID=s
        user-agent: TestAgent/1.0
        x-goog-authuser: 1
        x-goog-visitor-id: CgtWSVM
        """
        let a = try BrowserAuth(rawHeaders: raw)
        #expect(a.authUser == "1")
        #expect(a.userAgent == "TestAgent/1.0")
        #expect(a.visitorId == "CgtWSVM")
        #expect(a.sapisid == "abc/def") // __Secure-3PAPISID preferred
    }

    @Test func acceptsBareCookie() throws {
        let a = try BrowserAuth(rawHeaders: "SID=s; SAPISID=xyz")
        #expect(a.sapisid == "xyz")
        #expect(a.authUser == "0")
    }

    @Test func rejectsSignedOutCookie() {
        #expect(throws: YTMusicError.self) { try BrowserAuth(rawHeaders: "cookie: VISITOR_INFO1_LIVE=x") }
    }
}

@Suite struct PrimitiveTests {
    @Test func durations() {
        #expect(Parse.duration("5:38") == 338)
        #expect(Parse.duration("1:02:03") == 3723)
        #expect(Parse.duration("1.2B plays") == nil)
        #expect(Parse.duration(nil) == nil)
    }

    @Test func clientVersionFormat() {
        let d = Date(timeIntervalSince1970: 1_764_633_600) // 2025-12-02 UTC
        #expect(YTMusic.clientVersion(date: d) == "1.20251202.01.00")
    }
}

@Suite struct ParserTests {
    @Test func filteredSongSearch() throws {
        let json = try fixture("search_songs")
        let items = Parse.listItems(in: json)
        #expect(items.count == 20)
        guard case .song(let t) = try #require(items.first) else { Issue.record("expected a song"); return }
        #expect(t.videoId == "khnokW3Mw24")
        #expect(t.title == "Instant Crush (feat. Julian Casablancas)")
        #expect(t.artists.map(\.name) == ["Daft Punk", "Julian Casablancas"])
        #expect(t.artists.first?.id == "UCRr1xG_2WIDs18a6cIiCxeA")
        #expect(t.album == AlbumRef(name: "Random Access Memories", id: "MPREb_K8qWMWVqXGi"))
        #expect(t.duration == 338)
        #expect(!t.thumbnails.isEmpty)
        #expect(YTMusic.nextContinuation(in: json) != nil)
    }

    @Test func topSearchMixesTypes() throws {
        let json = try fixture("search_top")
        let sections = json["contents"]["tabbedSearchResultsRenderer"]["tabs"][0]["tabRenderer"]["content"]["sectionListRenderer"]["contents"]
        let top = try #require(Parse.topResultCard(sections[0]["musicCardShelfRenderer"]))
        guard case .artist(let a) = top else { Issue.record("top result should be the artist"); return }
        #expect(a.name == "Daft Punk")

        let items = Parse.listItems(in: sections)
        let albums = items.compactMap { if case .album(let a) = $0 { a } else { nil } }
        let ram = try #require(albums.first { $0.title == "Random Access Memories" })
        #expect(ram.year == "2013")
        #expect(ram.artists.map(\.name) == ["Daft Punk"])
        #expect(items.contains { if case .video = $0 { true } else { false } })
        #expect(items.contains { if case .episode = $0 { true } else { false } })
        #expect(items.contains { if case .playlist(let p) = $0 { p.playlistId.hasPrefix("RDCLAK") } else { false } })
    }

    @Test func watchQueue() throws {
        let json = try fixture("watch_next")
        let panel = json.first("playlistPanelRenderer")
        let tracks = panel["contents"].array.compactMap(Parse.queueItem)
        #expect(tracks.count == 50)
        #expect(tracks[0].title == "Never Gonna Give You Up")
        #expect(tracks[0].artists.first?.name == "Rick Astley")
        #expect(tracks[0].duration == 214)
        #expect(tracks[0].setVideoId != nil)
        #expect(YTMusic.nextContinuation(in: panel["continuations"]) != nil)
    }

    @Test func playlistPage() throws {
        let json = try fixture("playlist")
        let shelf = json.first("musicPlaylistShelfRenderer")
        let tracks = Parse.tracks(in: shelf)
        #expect(tracks.count == 52)
        #expect(tracks[0].title == "drop dead")
        #expect(tracks[0].duration == 251)
        #expect(tracks[0].setVideoId == "56B44F6D10557CC6")
        #expect(tracks.allSatisfy { !$0.artists.isEmpty })
    }

    /// Playlist pages carry two tokens; the one for more tracks must win.
    @Test func playlistContinuationPicksTrackToken() throws {
        let json = try fixture("playlist_paged")
        let secondary = json["contents"]["twoColumnBrowseResultsRenderer"]["secondaryContents"]
        let shelfToken = secondary.first("continuationItemRenderer")["continuationEndpoint"]["continuationCommand"]["token"].string
        #expect(shelfToken != nil)
        #expect(YTMusic.nextContinuation(in: secondary) == shelfToken)
        #expect(Parse.tracks(in: secondary).count == 100)

        let more = try fixture("playlist_continuation")
        let scope = more["onResponseReceivedActions"]
        #expect(Parse.tracks(in: scope).count == 100)
        #expect(YTMusic.nextContinuation(in: scope) != nil)
    }

    @Test func timedLyrics() throws {
        let lyrics = try #require(Parse.lyrics(try fixture("lyrics_timed")))
        #expect(lyrics.isTimed)
        #expect(lyrics.source == "Source: Musixmatch")
        #expect(lyrics.lines.count == 6)  // the blank line is dropped
        #expect(lyrics.lines[1] == Lyrics.Line(text: "Placeholder line 2", start: 8.15, end: 13.88))
        #expect(lyrics.text.hasPrefix("Placeholder line 1\nPlaceholder line 2"))
    }

    @Test func plainLyrics() throws {
        let lyrics = try #require(Parse.lyrics(try fixture("lyrics_plain")))
        #expect(!lyrics.isTimed)
        #expect(lyrics.text == "First placeholder line\nSecond placeholder line")
        #expect(lyrics.source == "Source: LyricFind")
        #expect(Parse.lyrics(JSON(["contents": [:]])) == nil)
    }

    @Test func currentLyricLine() {
        let lyrics = Lyrics(text: "", lines: [
            .init(text: "a", start: 2, end: 4),
            .init(text: "b", start: 4, end: 6),
            .init(text: "c", start: 9, end: 12),
        ])
        #expect(lyrics.lineIndex(at: 0) == nil)
        #expect(lyrics.lineIndex(at: 2) == 0)
        #expect(lyrics.lineIndex(at: 5.9) == 1)
        #expect(lyrics.lineIndex(at: 7) == 1)  // held through the gap
        #expect(lyrics.lineIndex(at: 100) == 2)
        #expect(Lyrics(text: "plain").lineIndex(at: 3) == nil)
    }
}

/// Home and Explore, captured signed out on 12/3/26 and trimmed to a few items per shelf.
@Suite struct FeedTests {
    @Test func home() throws {
        let feed = Parse.feed(try fixture("home"))
        #expect(feed.chips.map(\.title) == ["Podcasts", "Feel good", "Workout", "Energize"])
        #expect(feed.chips.allSatisfy { $0.params != nil })
        // Two playlist carousels; the signed-out taste picker is skipped.
        #expect(feed.shelves.count == 2)
        let first = try #require(feed.shelves.first)
        #expect(first.title == "Trending community playlists")
        #expect(first.items.count == 4)
        guard case .playlist(let p) = first.items[0] else { Issue.record("expected a playlist"); return }
        #expect(p.title == "Old is gold")
        #expect(!p.thumbnails.isEmpty)
        #expect(!first.isSongList)
        #expect(feed.continuation != nil)
    }

    @Test func explore() throws {
        let feed = Parse.feed(try fixture("explore"))
        let top = try #require(feed.shelves.first)
        #expect(top.title.isEmpty)
        #expect(top.buttons.map(\.title) == ["New releases", "Charts", "Moods & genres", "Podcasts"])
        #expect(top.buttons[0].iconType == "MUSIC_NEW_RELEASE")

        let albums = try #require(feed.shelves.first { $0.title == "New albums & singles" })
        #expect(albums.moreBrowseId == "FEmusic_new_releases_albums")
        #expect(albums.items.allSatisfy { if case .album = $0 { true } else { false } })

        let moods = try #require(feed.shelves.first { $0.title == "Moods & genres" })
        #expect(moods.buttons.count == 6)
        #expect(moods.buttons[0].title == "Chill")
        #expect(moods.buttons[0].stripeColor == 4_288_988_671)
        #expect(moods.buttons[0].browseId == "FEmusic_moods_and_genres_category")

        let trending = try #require(feed.shelves.first { $0.title == "Trending" })
        #expect(trending.isSongList)
        // Podcast episodes (multi-row items) aren't shown yet, so that shelf is left out.
        #expect(!feed.shelves.contains { $0.title == "Popular episodes" })
        #expect(feed.shelves.contains { $0.title == "New music videos" })
    }
}

/// Album and artist pages, captured signed out on 12/3/26 (carousels trimmed to 3 items).
@Suite struct AlbumArtistTests {
    @Test func album() throws {
        let a = try #require(Parse.album(try fixture("album"), browseId: "MPREb_UDFNgq4WCZV"))
        #expect(a.title == "Cry")
        #expect(a.kind == "Album")
        #expect(a.year == "2019")
        #expect(a.artists.map(\.name) == ["Cigarettes After Sex"])
        #expect(a.artists.first?.id == "UCIMuwfTAzgZ5Dg84TmYxYkA")
        #expect(a.playlistId == "OLAK5uy_kRYDeHT59_Xe6XfRdk0_eFvNhFyvNFP1Y")
        #expect(a.secondSubtitle == "9 songs • 40 minutes")
        #expect(a.description?.hasPrefix("Cry is the second studio album") == true)
        #expect(a.tracks.count == 9)
        // Rows carry no artists or artwork of their own; they take the album's.
        #expect(a.tracks.allSatisfy { $0.artists.map(\.name) == ["Cigarettes After Sex"] && !$0.thumbnails.isEmpty })
        #expect(a.tracks.allSatisfy { $0.album?.id == "MPREb_UDFNgq4WCZV" })
        #expect(a.tracks[2].title == "Heavenly")
        #expect(a.tracks[2].duration == 287)
        #expect(a.tracks[0].plays == "31M plays")
        #expect(a.tracks.allSatisfy { $0.plays?.hasSuffix(" plays") == true })
        #expect(a.shelves.count == 1)
    }

    @Test func artist() throws {
        let a = try #require(Parse.artist(try fixture("artist"), browseId: "UCIMuwfTAzgZ5Dg84TmYxYkA"))
        #expect(a.name == "Cigarettes After Sex")
        #expect(a.audience == "104M monthly audience")
        #expect(a.banner.first.map { ($0.width ?? 0) > ($0.height ?? 0) } == true)
        #expect(a.shuffle?.playlistId.hasPrefix("RDAO") == true)
        #expect(a.mix?.playlistId.hasPrefix("RDEM") == true)
        #expect(a.topSongs.count == 5)
        #expect(a.topSongs.allSatisfy { $0.plays?.hasSuffix("plays") == true })
        #expect(a.topSongsPlaylistId == "OLAK5uy_nEsgAKAIG-99Yy_1L9p1UqxnCVekr5KSQ")
        #expect(a.shelves.map(\.title) == ["Albums", "Singles & EPs", "Videos", "Featured on",
                                           "Playlists by Cigarettes After Sex", "Fans might also like"])
        #expect(a.shelves.last?.items.allSatisfy { if case .artist = $0 { true } else { false } } == true)
        #expect(a.description != nil)
    }
}

@Suite struct LibraryTests {
    /// Hand-made in the shape of `FEmusic_library_corpus_track_artists` (no real library data).
    @Test func artistsWithSortMenu() throws {
        let json = try fixture("library_artists")
        let items = Parse.libraryItems(in: json["contents"])
        guard case .artist(let a) = try #require(items.first) else { Issue.record("not an artist"); return }
        #expect(a.name == "Nova Hale")
        #expect(a.browseId == "UCexampleartist01") // "MPLA" dropped so it opens the artist page
        #expect(a.subtitle == "3 songs")

        let sorts = Parse.librarySorts(json)
        #expect(sorts.map(\.title) == ["Recently saved", "A to Z"])
        #expect(sorts.map(\.isSelected) == [false, true])
        #expect(sorts.map(\.token) == ["token-recent", "token-az"])
    }
}

@Suite struct PreferSongsTests {
    /// A wrapped pair in the shape YouTube sends (hand-made): music video primary, song counterpart.
    static let pair = JSON(["playlistPanelVideoWrapperRenderer": [
        "primaryRenderer": ["playlistPanelVideoRenderer": [
            "videoId": "videoVersion", "title": ["runs": [["text": "Paper Moons"]]],
            "navigationEndpoint": ["watchEndpoint": ["videoId": "videoVersion", "watchEndpointMusicSupportedConfigs":
                ["watchEndpointMusicConfig": ["musicVideoType": "MUSIC_VIDEO_TYPE_OMV"]]]],
        ]],
        "counterpart": [["counterpartRenderer": ["playlistPanelVideoRenderer": [
            "videoId": "songVersion", "title": ["runs": [["text": "Paper Moons"]]],
            "navigationEndpoint": ["watchEndpoint": ["videoId": "songVersion", "watchEndpointMusicSupportedConfigs":
                ["watchEndpointMusicConfig": ["musicVideoType": "MUSIC_VIDEO_TYPE_ATV"]]]],
        ]]]],
    ]])

    @Test func takesTheVideoByDefault() throws {
        #expect(try #require(Parse.queueItem(Self.pair)).videoId == "videoVersion")
    }

    @Test func takesTheSongWhenPreferred() throws {
        let t = try #require(Parse.queueItem(Self.pair, preferSongs: true))
        #expect(t.videoId == "songVersion")
        #expect(t.musicVideoType == "MUSIC_VIDEO_TYPE_ATV")
    }
}
