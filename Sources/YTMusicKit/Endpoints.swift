//
//  Endpoints.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation

// MARK: - Search

public extension YTMusic {
    /// Search. With no filter you get the mixed "top results" list (top card first);
    /// with a filter you get one category and can page with `searchMore`.
    func search(_ query: String, filter: SearchFilter? = nil) async throws -> Page<SearchResult> {
        var body: [String: Any] = ["query": query]
        if let filter { body["params"] = filter.params }
        let json = try await send("search", body)
        let sections = json["contents"]["tabbedSearchResultsRenderer"]["tabs"][0]["tabRenderer"]["content"]["sectionListRenderer"]["contents"]

        var results: [SearchResult] = []
        for section in sections.array {
            if section["musicCardShelfRenderer"].exists {
                let card = section["musicCardShelfRenderer"]
                if let top = Parse.topResultCard(card) { results.append(top) }
                results += card["contents"].array.compactMap { Parse.listItem($0["musicResponsiveListItemRenderer"]) }
            } else {
                results += Parse.listItems(in: section)
            }
        }
        return Page(items: results, continuation: filter == nil ? nil : YTMusic.nextContinuation(in: sections))
    }

    func searchMore(continuation: String) async throws -> Page<SearchResult> {
        let json = try await send("search", ["continuation": continuation])
        let cc = json["continuationContents"]
        return Page(items: Parse.listItems(in: cc), continuation: YTMusic.nextContinuation(in: cc))
    }
}

// MARK: - Playlists

public extension YTMusic {
    /// Loads a playlist with up to `limit` tracks (nil = all). Accepts ids with or
    /// without the `VL` prefix; "LM" is your Liked Music.
    func playlist(_ id: String, limit: Int? = nil) async throws -> Playlist {
        let playlistId = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
        let json = try await send("browse", ["browseId": "VL" + playlistId], requiresAuth: playlistId == "LM")
        let root = json["contents"]["twoColumnBrowseResultsRenderer"]

        let header = root.first("musicResponsiveHeaderRenderer").exists
            ? root.first("musicResponsiveHeaderRenderer")
            : root.first("musicEditablePlaylistDetailHeaderRenderer").first("musicResponsiveHeaderRenderer")
        let secondary = root["secondaryContents"]
        let shelf = secondary.first("musicPlaylistShelfRenderer")

        var tracks = Parse.tracks(in: shelf)
        // The shelf's own token only: the section list's leads to the suggestions under
        // your own playlists, which aren't in the playlist.
        var token = YTMusic.nextContinuation(in: shelf)
        while let t = token, limit.map({ tracks.count < $0 }) ?? true {
            let page = try await playlistMore(continuation: t)
            if page.items.isEmpty { token = nil; break }
            tracks += page.items
            token = page.continuation
        }
        if let limit, tracks.count > limit { tracks = Array(tracks.prefix(limit)) }

        var authors = Parse.byline(header["straplineTextOne"]["runs"].array).artists
        if authors.isEmpty, let name = header["facepile"]["avatarStackViewModel"]["text"]["content"].string {
            // Community playlists show the owner as an avatar "facepile".
            let id = header["facepile"].first("browseEndpoint")["browseId"].string
            authors = [ArtistRef(name: name, id: id)]
        }
        var result = Playlist(
            playlistId: playlistId,
            title: header["title"].text ?? json.first("title").text ?? playlistId,
            authors: authors,
            description: header["description"].first("description").text ?? header["description"].text,
            subtitle: header["subtitle"].text,
            secondSubtitle: header["secondSubtitle"].text,
            thumbnails: Parse.thumbnails(header["thumbnail"]),
            tracks: tracks,
            continuation: token
        )
        // Your own playlists get the editable header (Liked Music doesn't count: it's ordered by YouTube).
        result.isEditable = playlistId != "LM" && root.first("musicEditablePlaylistDetailHeaderRenderer").exists
        result.inLibrary = result.isEditable ? nil : Parse.inLibrary(header)
        result.privacy = Parse.privacy(header)
        return result
    }

    func playlistMore(continuation: String) async throws -> Page<Track> {
        let json = try await send("browse", ["continuation": continuation])
        // Old shape: continuationContents.*; new shape: onResponseReceivedActions[].appendContinuationItemsAction.
        let scope = json["continuationContents"].exists ? json["continuationContents"] : json["onResponseReceivedActions"]
        return Page(items: Parse.tracks(in: scope), continuation: YTMusic.nextContinuation(in: scope))
    }
}

// MARK: - Watch queue ("Up next" / radio)

public extension YTMusic {
    /// The queue YouTube Music builds when you play `videoId`, optionally within
    /// `playlistId`. `radio: true` starts a radio (endless mix) instead. `preferSongs` swaps
    /// music videos for their audio-only song version when YouTube pairs them.
    func watchQueue(videoId: String? = nil, playlistId: String? = nil, radio: Bool = false,
                    preferSongs: Bool = false) async throws -> WatchQueue {
        precondition(videoId != nil || playlistId != nil, "need a videoId or a playlistId")
        var body: [String: Any] = [
            "enablePersistentPlaylistPanel": true,
            "isAudioOnly": true,
            "tunerSettingValue": "AUTOMIX_SETTING_NORMAL",
        ]
        if let videoId {
            body["videoId"] = videoId
            body["watchEndpointMusicSupportedConfigs"] = [
                "watchEndpointMusicConfig": ["hasPersistentPlaylistPanel": true, "musicVideoType": "MUSIC_VIDEO_TYPE_ATV"],
            ]
        }
        var pid = playlistId.map { $0.hasPrefix("VL") ? String($0.dropFirst(2)) : $0 }
        if radio {
            pid = pid.map { "RDAMPL" + $0 } ?? videoId.map { "RDAMVM" + $0 }
            body["params"] = "wAEB"
        }
        if let pid { body["playlistId"] = pid }

        let json = try await send("next", body)
        let tabs = json["contents"]["singleColumnMusicWatchNextResultsRenderer"]["tabbedRenderer"]["watchNextTabbedResultsRenderer"]["tabs"].array
        let panel = json.first("playlistPanelRenderer")

        func tabBrowseId(_ prefix: String) -> String? {
            tabs.lazy.compactMap { $0["tabRenderer"]["endpoint"]["browseEndpoint"]["browseId"].string }.first { $0.hasPrefix(prefix) }
        }
        return WatchQueue(
            playlistId: panel["playlistId"].string ?? pid,
            tracks: panel["contents"].array.compactMap { Parse.queueItem($0, preferSongs: preferSongs) },
            continuation: YTMusic.nextContinuation(in: panel["continuations"]),
            lyricsBrowseId: tabBrowseId("MPLY"),
            relatedBrowseId: tabBrowseId("MPTR")
        )
    }

    /// Next page of a (radio) queue.
    func watchQueueMore(continuation: String, preferSongs: Bool = false) async throws -> Page<Track> {
        let json = try await send("next", [
            "continuation": continuation,
            "enablePersistentPlaylistPanel": true,
            "isAudioOnly": true,
        ])
        let panel = json["continuationContents"]["playlistPanelContinuation"]
        return Page(items: panel["contents"].array.compactMap { Parse.queueItem($0, preferSongs: preferSongs) },
                    continuation: YTMusic.nextContinuation(in: panel["continuations"]))
    }

    /// Lyrics from `WatchQueue.lyricsBrowseId`: timed line by line when YouTube has timing
    /// (asked as the Android app, the only client it sends timing to), otherwise plain text
    /// from the website. Nil if the track has no lyrics.
    func lyrics(browseId: String) async throws -> Lyrics? {
        if let android = try? await send("browse", ["browseId": browseId], client: .androidMusic),
           let lyrics = Parse.lyrics(android) {
            return lyrics
        }
        return Parse.lyrics(try await send("browse", ["browseId": browseId]))
    }
}

// MARK: - Home and Explore

public extension YTMusic {
    /// Home: personal when signed in. `params` is a mood chip's, to filter Home by it.
    func home(params: String? = nil) async throws -> Feed {
        var body: [String: Any] = ["browseId": "FEmusic_home"]
        if let params { body["params"] = params }
        return Parse.feed(try await send("browse", body))
    }

    /// Explore: the New releases / Charts / Moods & genres / Podcasts buttons, then shelves.
    func explore() async throws -> Feed {
        Parse.feed(try await send("browse", ["browseId": "FEmusic_explore"]))
    }

    /// More shelves for Home or Explore, from `Feed.continuation`.
    func feedMore(continuation: String) async throws -> Feed {
        Parse.feed(try await send("browse", ["continuation": continuation]))
    }
}

// MARK: - Albums and artists

public extension YTMusic {
    /// An album (or single or EP) by its browse id ("MPREb_…").
    func album(_ browseId: String) async throws -> Album {
        let json = try await send("browse", ["browseId": browseId])
        guard let album = Parse.album(json, browseId: browseId) else { throw YTMusicError.parse("no album header") }
        return album
    }

    /// An artist's page by channel id ("UC…").
    func artist(_ browseId: String) async throws -> Artist {
        let json = try await send("browse", ["browseId": browseId])
        guard let artist = Parse.artist(json, browseId: browseId) else { throw YTMusicError.parse("no artist header") }
        return artist
    }
}

// MARK: - Library (requires auth)

public extension YTMusic {
    func accountInfo() async throws -> AccountInfo {
        let json = try await send("account/account_menu", requiresAuth: true)
        let h = json.first("activeAccountHeaderRenderer")
        guard let name = h["accountName"].text else { throw YTMusicError.parse("no account header (cookie expired?)") }
        return AccountInfo(name: name, handle: h["channelHandle"].text, thumbnails: Parse.thumbnails(h["accountPhoto"]))
    }

    func libraryPlaylists() async throws -> [PlaylistSummary] {
        try await libraryGrid("FEmusic_liked_playlists").compactMap {
            if case .playlist(let p) = $0 { p } else { nil }
        }
    }

    func libraryAlbums() async throws -> [AlbumSummary] {
        try await libraryGrid("FEmusic_liked_albums").compactMap {
            if case .album(let a) = $0 { a } else { nil }
        }
    }

    func libraryArtists() async throws -> [ArtistSummary] {
        let json = try await send("browse", ["browseId": "FEmusic_library_corpus_track_artists"], requiresAuth: true)
        return try await collectAll(Parse.listItems(in: json["contents"]), YTMusic.nextContinuation(in: json["contents"])) {
            Parse.listItems(in: $0)
        }.compactMap { if case .artist(let a) = $0 { a } else { nil } }
    }

    /// Songs saved to your library (not the same as Liked Music — use `playlist("LM")` for that).
    func librarySongs(limit: Int? = nil) async throws -> [Track] {
        let json = try await send("browse", ["browseId": "FEmusic_liked_videos"], requiresAuth: true)
        let all = try await collectAll(Parse.tracks(in: json["contents"]), YTMusic.nextContinuation(in: json["contents"]), limit: limit) {
            Parse.tracks(in: $0)
        }
        return limit.map { Array(all.prefix($0)) } ?? all
    }

    func likedSongs(limit: Int? = nil) async throws -> Playlist {
        try await playlist("LM", limit: limit)
    }

    /// A library page in YouTube's order, or in `sort`'s (one of a previous page's `sorts`).
    func library(_ section: LibrarySection, sort: LibrarySort? = nil) async throws -> LibraryPage {
        if let sort {
            let json = try await send("browse", ["continuation": sort.token], requiresAuth: true)
            let cc = json["continuationContents"]
            return LibraryPage(items: Parse.libraryItems(in: cc), sorts: Parse.librarySorts(json),
                               continuation: YTMusic.nextContinuation(in: cc))
        }
        let json = try await send("browse", ["browseId": section.browseId], requiresAuth: true)
        return LibraryPage(items: Parse.libraryItems(in: json["contents"]), sorts: Parse.librarySorts(json),
                           continuation: YTMusic.nextContinuation(in: json["contents"]))
    }

    /// The next part of a long library page.
    func libraryMore(continuation: String) async throws -> LibraryPage {
        let json = try await send("browse", ["continuation": continuation], requiresAuth: true)
        let scope = json["continuationContents"].exists ? json["continuationContents"] : json["onResponseReceivedActions"]
        return LibraryPage(items: Parse.libraryItems(in: scope), sorts: [], continuation: YTMusic.nextContinuation(in: scope))
    }

    private func libraryGrid(_ browseId: String) async throws -> [SearchResult] {
        let json = try await send("browse", ["browseId": browseId], requiresAuth: true)
        return try await collectAll(json["contents"].findAll("musicTwoRowItemRenderer").compactMap(Parse.twoRowItem),
                                    YTMusic.nextContinuation(in: json["contents"])) {
            $0.findAll("musicTwoRowItemRenderer").compactMap(Parse.twoRowItem)
        }
    }

    /// Follows browse continuations until exhausted or `limit` items are loaded.
    private func collectAll<T>(_ first: [T], _ firstToken: String?, limit: Int? = nil,
                               parse: (JSON) -> [T]) async throws -> [T] {
        var items = first
        var token = firstToken
        while let t = token, limit.map({ items.count < $0 }) ?? true {
            let json = try await send("browse", ["continuation": t], requiresAuth: true)
            let scope = json["continuationContents"].exists ? json["continuationContents"] : json["onResponseReceivedActions"]
            let page = parse(scope)
            if page.isEmpty { break }
            items += page
            token = YTMusic.nextContinuation(in: scope)
        }
        return items
    }
}
