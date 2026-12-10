//
//  Parsers.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation

/// Turns InnerTube renderers into models. Classification relies on endpoint metadata
/// (page types, video types) rather than display labels, so it works in any `hl`.
enum Parse {
    // MARK: Primitives

    static func thumbnails(_ j: JSON) -> [Thumbnail] {
        // Accepts a renderer wrapper or the bare `thumbnails` array.
        let list = j["thumbnails"].exists ? j["thumbnails"] : j.first("thumbnails")
        return list.array.compactMap { t in
            guard let s = t["url"].string, let url = URL(string: s) else { return nil }
            return Thumbnail(url: url, width: t["width"].int, height: t["height"].int)
        }
    }

    /// "5:38" / "1:02:03" → seconds.
    static func duration(_ s: String?) -> TimeInterval? {
        guard let s, s.contains(":") else { return nil }
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return TimeInterval(parts.reduce(0) { $0 * 60 + $1! })
    }

    static func isExplicit(_ badges: JSON) -> Bool {
        badges.array.contains { $0["musicInlineBadgeRenderer"]["icon"]["iconType"].string == "MUSIC_EXPLICIT_BADGE" }
    }

    static func pageType(_ browseEndpoint: JSON) -> String? {
        browseEndpoint["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string
    }

    static func videoType(_ watchEndpoint: JSON) -> String? {
        watchEndpoint["watchEndpointMusicSupportedConfigs"]["watchEndpointMusicConfig"]["musicVideoType"].string
    }

    // MARK: Subtitle runs

    /// What a "Artist & Artist • Album • 3:45" style byline contains.
    struct Byline {
        var artists: [ArtistRef] = []
        var album: AlbumRef?
        var duration: TimeInterval?
        var year: String?
        /// Unlinked text segments (type labels, view counts, "2 songs", …).
        var other: [String] = []
    }

    static let separators: Set<String> = [" • ", " · ", "•"]

    /// Classifies runs by their browse endpoints; segments are split on " • ".
    static func byline(_ runs: [JSON]) -> Byline {
        var b = Byline()
        var segments: [[JSON]] = [[]]
        for r in runs {
            if let t = r["text"].string, separators.contains(t) { segments.append([]) } else { segments[segments.count - 1].append(r) }
        }
        var unlinked: [String] = []
        for seg in segments where !seg.isEmpty {
            var linked = false
            for r in seg {
                let be = r["navigationEndpoint"]["browseEndpoint"]
                guard let id = be["browseId"].string, let name = r["text"].string else { continue }
                linked = true
                switch pageType(be) {
                case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
                    b.album = AlbumRef(name: name, id: id)
                case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL", "MUSIC_PAGE_TYPE_LIBRARY_ARTIST":
                    b.artists.append(ArtistRef(name: name, id: id))
                default:
                    unlinked.append(name)
                }
            }
            if linked { continue }
            let text = seg.compactMap { $0["text"].string }.joined().trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            if let d = duration(text) { b.duration = d }
            else if text.count == 4, Int(text) != nil { b.year = text }
            else { unlinked.append(text) }
        }
        b.other = unlinked
        return b
    }

    /// Type labels the search page puts first in a subtitle ("Song • Artist • 3:45").
    static let typeLabels: Set<String> = [
        "Song", "Video", "Album", "Single", "EP", "Artist", "Playlist", "Episode", "Podcast", "Profile", "Audiobook",
    ]

    /// Artists for bylines where YouTube didn't link them: the first unlinked segment
    /// that isn't a type label or a count. English-only heuristic; links are preferred.
    static func fallbackArtists(_ b: Byline) -> [ArtistRef] {
        guard b.artists.isEmpty else { return b.artists }
        let counts = ["views", "plays", "songs", "subscribers", "monthly audience", "likes"]
        guard let name = b.other.first(where: { s in
            !typeLabels.contains(s) && !counts.contains(where: { s.hasSuffix($0) })
        }) else { return [] }
        return [ArtistRef(name: name, id: nil)]
    }

    // MARK: musicResponsiveListItemRenderer (search results, playlist & library rows)

    static func listItem(_ r: JSON) -> SearchResult? {
        let flex = r["flexColumns"].array.map { $0["musicResponsiveListItemFlexColumnRenderer"]["text"] }
        let fixed = r["fixedColumns"].array.map { $0["musicResponsiveListItemFixedColumnRenderer"]["text"] }
        guard let titleRun = flex.first?["runs"][0], let title = titleRun["text"].string else { return nil }
        let thumbs = thumbnails(r["thumbnail"])

        // Non-playable rows (albums, artists, playlists…) navigate via a browse endpoint.
        let browse = r["navigationEndpoint"]["browseEndpoint"]
        if let browseId = browse["browseId"].string {
            let sub = byline(columnRuns(Array(flex.dropFirst())))
            return summary(pageType: pageType(browse), browseId: browseId, title: title,
                           byline: sub, thumbnails: thumbs, isExplicit: isExplicit(r["badges"]))
        }

        let watch = titleRun["navigationEndpoint"]["watchEndpoint"]
        let overlayWatch = r["overlay"]["musicItemThumbnailOverlayRenderer"]["content"]["musicPlayButtonRenderer"]["playNavigationEndpoint"]["watchEndpoint"]
        guard let videoId = r["playlistItemData"]["videoId"].string ?? watch["videoId"].string ?? overlayWatch["videoId"].string
        else {
            // Unavailable tracks in playlists have no video id; skip them.
            return nil
        }
        let b = byline(columnRuns(Array(flex.dropFirst()) + fixed))
        let vtype = videoType(watch) ?? videoType(overlayWatch)
        var track = Track(
            videoId: videoId, title: title, artists: fallbackArtists(b), album: b.album,
            duration: b.duration, thumbnails: thumbs, isExplicit: isExplicit(r["badges"]),
            musicVideoType: vtype, setVideoId: r["playlistItemData"]["playlistSetVideoId"].string,
            likeStatus: likeStatus(r)
        )
        track.plays = plays(r)
        let titlePage = pageType(titleRun["navigationEndpoint"]["browseEndpoint"])
        switch vtype {
        case "MUSIC_VIDEO_TYPE_ATV": return .song(track)
        case "MUSIC_VIDEO_TYPE_PODCAST_EPISODE": return .episode(track)
        case .some: return .video(track)
        case nil: return titlePage == "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE" ? .episode(track) : .song(track)
        }
    }

    /// Runs of several columns, joined with " • " so each column is its own segment.
    static func columnRuns(_ columns: [JSON]) -> [JSON] {
        var out: [JSON] = []
        for col in columns {
            let runs = col["runs"].exists ? col["runs"].array : (col["simpleText"].string.map { [JSON(["text": $0])] } ?? [])
            guard !runs.isEmpty else { continue }
            if !out.isEmpty { out.append(JSON(["text": " • "])) }
            out += runs
        }
        return out
    }

    static func summary(pageType: String?, browseId: String, title: String, byline b: Byline,
                        thumbnails: [Thumbnail], isExplicit: Bool) -> SearchResult {
        switch pageType {
        case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
            return .album(AlbumSummary(browseId: browseId, title: title, artists: fallbackArtists(b),
                                       year: b.year, thumbnails: thumbnails, isExplicit: isExplicit))
        case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_LIBRARY_ARTIST":
            // Library rows point at "MPLA" + the channel id (your songs by them); use the artist page.
            let id = browseId.hasPrefix("MPLAUC") ? String(browseId.dropFirst(4)) : browseId
            return .artist(ArtistSummary(browseId: id, name: title,
                                         subtitle: b.other.filter { !typeLabels.contains($0) }.joined(separator: " • ").nilIfEmpty,
                                         thumbnails: thumbnails))
        case "MUSIC_PAGE_TYPE_PLAYLIST":
            let id = browseId.hasPrefix("VL") ? String(browseId.dropFirst(2)) : browseId
            return .playlist(PlaylistSummary(playlistId: id, title: title, authors: fallbackArtists(b),
                                             subtitle: b.other.filter { !typeLabels.contains($0) }.joined(separator: " • ").nilIfEmpty,
                                             thumbnails: thumbnails))
        case "MUSIC_PAGE_TYPE_USER_CHANNEL":
            return .other(kind: "profile", title: title, browseId: browseId)
        case "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE":
            return .other(kind: "podcast", title: title, browseId: browseId)
        default:
            return .other(kind: pageType ?? "unknown", title: title, browseId: browseId)
        }
    }

    // MARK: musicTwoRowItemRenderer (grids: library, home, artist pages)

    static func twoRowItem(_ r: JSON) -> SearchResult? {
        guard let title = r["title"]["runs"][0]["text"].string else { return nil }
        let thumbs = thumbnails(r["thumbnailRenderer"])
        let b = byline(r["subtitle"]["runs"].array)
        let browse = r["navigationEndpoint"]["browseEndpoint"]
        if let browseId = browse["browseId"].string {
            return summary(pageType: pageType(browse), browseId: browseId, title: title,
                           byline: b, thumbnails: thumbs, isExplicit: isExplicit(r["subtitleBadges"]))
        }
        let watch = r["navigationEndpoint"]["watchEndpoint"]
        if let videoId = watch["videoId"].string {
            let t = Track(videoId: videoId, title: title, artists: fallbackArtists(b), album: b.album,
                          duration: b.duration, thumbnails: thumbs, isExplicit: isExplicit(r["subtitleBadges"]),
                          musicVideoType: videoType(watch), setVideoId: nil)
            return videoType(watch) == "MUSIC_VIDEO_TYPE_ATV" ? .song(t) : .video(t)
        }
        return nil // e.g. the "New playlist" tile
    }

    // MARK: musicCardShelfRenderer (the "Top result" card in search)

    static func topResultCard(_ c: JSON) -> SearchResult? {
        guard let titleRun = c["title"]["runs"].array.first, let title = titleRun["text"].string else { return nil }
        let thumbs = thumbnails(c["thumbnail"])
        let b = byline(c["subtitle"]["runs"].array)
        let ne = titleRun["navigationEndpoint"]
        if let browseId = ne["browseEndpoint"]["browseId"].string {
            return summary(pageType: pageType(ne["browseEndpoint"]), browseId: browseId, title: title,
                           byline: b, thumbnails: thumbs, isExplicit: isExplicit(c["subtitleBadges"]))
        }
        if let videoId = ne["watchEndpoint"]["videoId"].string {
            let vt = videoType(ne["watchEndpoint"])
            let t = Track(videoId: videoId, title: title, artists: fallbackArtists(b), album: b.album,
                          duration: b.duration, thumbnails: thumbs, isExplicit: isExplicit(c["subtitleBadges"]),
                          musicVideoType: vt, setVideoId: nil)
            return vt == "MUSIC_VIDEO_TYPE_ATV" ? .song(t) : .video(t)
        }
        return nil
    }

    // MARK: playlistPanelVideoRenderer (watch queue)

    static func queueItem(_ item: JSON) -> Track? { queueItem(item, preferSongs: false) }

    /// Songs with both an audio and a video version come wrapped: the primary (usually the music
    /// video) and its counterpart. `preferSongs` takes the counterpart when it's the song (ATV).
    static func queueItem(_ item: JSON, preferSongs: Bool) -> Track? {
        var r = item["playlistPanelVideoRenderer"]
        if !r.exists {
            let wrapper = item["playlistPanelVideoWrapperRenderer"]
            r = wrapper["primaryRenderer"]["playlistPanelVideoRenderer"]
            if preferSongs, videoType(r["navigationEndpoint"]["watchEndpoint"]) != "MUSIC_VIDEO_TYPE_ATV",
               let song = wrapper["counterpart"].array.lazy
                   .map({ $0["counterpartRenderer"]["playlistPanelVideoRenderer"] })
                   .first(where: { videoType($0["navigationEndpoint"]["watchEndpoint"]) == "MUSIC_VIDEO_TYPE_ATV" }) {
                r = song
            }
        }
        guard let videoId = r["videoId"].string, let title = r["title"].text else { return nil }
        let watch = r["navigationEndpoint"]["watchEndpoint"]
        let b = byline(r["longBylineText"]["runs"].array)
        var artists = b.artists
        if artists.isEmpty, let short = r["shortBylineText"].text { artists = [ArtistRef(name: short, id: nil)] }
        return Track(
            videoId: videoId, title: title, artists: artists, album: b.album,
            duration: duration(r["lengthText"].text), thumbnails: thumbnails(r["thumbnail"]),
            isExplicit: isExplicit(r["badges"]), musicVideoType: videoType(watch),
            setVideoId: r["playlistSetVideoId"].string ?? watch["playlistSetVideoId"].string,
            likeStatus: likeStatus(r)
        )
    }

    /// The like button in a row's menu (only there when signed in).
    static func likeStatus(_ r: JSON) -> LikeStatus? {
        r["menu"].first("likeButtonRenderer")["likeStatus"].string.flatMap(LikeStatus.init(rawValue:))
    }

    // MARK: Library

    /// Items of a library page or its continuation: grids (two-row items) and lists.
    static func libraryItems(in j: JSON) -> [SearchResult] {
        j.findAll("musicTwoRowItemRenderer").compactMap(twoRowItem) + listItems(in: j)
    }

    /// The sort menu; which entry is selected lives in `frameworkUpdates`, keyed by its form item.
    static func librarySorts(_ json: JSON) -> [LibrarySort] {
        let selected = Set(json["frameworkUpdates"].findAll("musicFormBooleanChoice")
            .filter { $0["selected"].raw as? Bool == true }.compactMap { $0["id"].string })
        return json.findAll("musicMultiSelectMenuItemRenderer").compactMap { item in
            guard let title = item["title"].text,
                  let token = item["selectedCommand"].first("reloadContinuationData")["continuation"].string
            else { return nil }
            return LibrarySort(title: title, isSelected: item["formItemEntityKey"].string.map(selected.contains) ?? false,
                               token: token)
        }
    }

    // MARK: Collections

    static func listItems(in j: JSON) -> [SearchResult] {
        j.findAll("musicResponsiveListItemRenderer").compactMap(listItem)
    }

    static func tracks(in j: JSON) -> [Track] {
        listItems(in: j).compactMap { result in
            switch result {
            case .song(let t), .video(let t), .episode(let t): t
            default: nil
            }
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Parse {
    /// Lyrics from a lyrics `browse` response, in either shape: the Android app's
    /// `timedLyricsData` (one entry per line, times in milliseconds as strings) or the
    /// website's `musicDescriptionShelfRenderer` (plain text). Nil when neither is there.
    static func lyrics(_ json: JSON) -> Lyrics? {
        let data = json.first("timedLyricsData")
        let lines: [Lyrics.Line] = data.array.compactMap { entry in
            let cue = entry["cueRange"]
            guard let text = entry["lyricLine"].string?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
                  let start = cue["startTimeMilliseconds"].int, let end = cue["endTimeMilliseconds"].int
            else { return nil }
            return Lyrics.Line(text: text, start: Double(start) / 1000, end: Double(end) / 1000)
        }
        .sorted { $0.start < $1.start }
        if !lines.isEmpty {
            return Lyrics(text: lines.map(\.text).joined(separator: "\n"), lines: lines,
                          source: json.first("sourceMessage").string)
        }
        let shelf = json.first("musicDescriptionShelfRenderer")
        guard let text = shelf["description"].text else { return nil }
        return Lyrics(text: text, source: shelf["footer"].text)
    }
}

// MARK: - Feeds (Home, Explore)

extension Parse {
    /// Shelves and chips from a `browse` response for a feed page, or its continuation.
    static func feed(_ json: JSON) -> Feed {
        let list = json["contents"]["singleColumnBrowseResultsRenderer"]["tabs"][0]["tabRenderer"]["content"]["sectionListRenderer"]
        let continued = json["continuationContents"]["sectionListContinuation"]
        let section = list.exists ? list : continued
        let chips = section["header"]["chipCloudRenderer"]["chips"].array.compactMap { c -> Chip? in
            let r = c["chipCloudChipRenderer"]
            guard let title = r["text"].text else { return nil }
            return Chip(title: title, params: r["navigationEndpoint"]["browseEndpoint"]["params"].string,
                        isSelected: r["isSelected"].bool ?? false)
        }
        let shelves = section["contents"].array.enumerated().compactMap { shelf($0.element, index: $0.offset) }
        let token = section["continuations"].exists
            ? YTMusic.nextContinuation(in: section["continuations"])
            : nil
        return Feed(chips: chips, shelves: shelves, continuation: token)
    }

    static func shelf(_ s: JSON, index: Int) -> Shelf? {
        guard let (kind, r) = s.onlyEntry else { return nil }
        switch kind {
        case "musicCarouselShelfRenderer", "musicShelfRenderer":
            let header = r["header"]["musicCarouselShelfBasicHeaderRenderer"].exists
                ? r["header"]["musicCarouselShelfBasicHeaderRenderer"] : r
            let title = header["title"].text ?? ""
            var items: [SearchResult] = []
            var buttons: [NavigationButton] = []
            for item in r["contents"].array {
                guard let (itemKind, ir) = item.onlyEntry else { continue }
                switch itemKind {
                case "musicTwoRowItemRenderer": if let x = twoRowItem(ir) { items.append(x) }
                case "musicResponsiveListItemRenderer": if let x = listItem(ir) { items.append(x) }
                case "musicNavigationButtonRenderer": if let b = navigationButton(ir) { buttons.append(b) }
                default: continue // episodes in multi-row lists, and anything newer
                }
            }
            guard !items.isEmpty || !buttons.isEmpty else { return nil }
            let more = header["moreContentButton"]["buttonRenderer"]["navigationEndpoint"]["browseEndpoint"]
            let titleLink = header["title"]["runs"][0]["navigationEndpoint"]["browseEndpoint"]
            let link = more.exists ? more : titleLink
            return Shelf(id: "\(index)-\(title)", title: title, strapline: header["strapline"].text,
                         items: items, buttons: buttons,
                         moreBrowseId: link["browseId"].string, moreParams: link["params"].string)
        case "gridRenderer":
            let buttons = r["items"].array.compactMap { navigationButton($0["musicNavigationButtonRenderer"]) }
            let items = r["items"].array.compactMap { twoRowItem($0["musicTwoRowItemRenderer"]) }
            guard !items.isEmpty || !buttons.isEmpty else { return nil }
            return Shelf(id: "\(index)-grid", title: r["header"].first("title").text ?? "", strapline: nil,
                         items: items, buttons: buttons, moreBrowseId: nil, moreParams: nil)
        default:
            return nil // the signed-out taste picker, ads, and anything newer
        }
    }

    static func navigationButton(_ r: JSON) -> NavigationButton? {
        let be = r["clickCommand"]["browseEndpoint"]
        guard let title = r["buttonText"].text, let id = be["browseId"].string else { return nil }
        let stripe = (r["solid"]["leftStripeColor"].raw as? NSNumber).map { UInt32(truncatingIfNeeded: $0.int64Value) }
        return NavigationButton(title: title, browseId: id, params: be["params"].string,
                                stripeColor: stripe, iconType: r["iconStyle"]["icon"]["iconType"].string)
    }
}

// MARK: - Album and artist pages

extension Parse {
    static func album(_ json: JSON, browseId: String) -> Album? {
        let root = json["contents"]["twoColumnBrowseResultsRenderer"]
        let header = root.first("musicResponsiveHeaderRenderer")
        guard let title = header["title"].text else { return nil }
        let artists = byline(header["straplineTextOne"]["runs"].array).artists
        let sub = header["subtitle"]["runs"].array.compactMap { $0["text"].string }.filter { !separators.contains($0) }
        let thumbs = thumbnails(header["thumbnail"])
        let playlistId = header.first("watchPlaylistEndpoint")["playlistId"].string
            ?? json["microformat"]["microformatDataRenderer"]["urlCanonical"].string
                .flatMap { URLComponents(string: $0)?.queryItems?.first { $0.name == "list" }?.value }

        let secondary = root["secondaryContents"]["sectionListRenderer"]["contents"]
        let shelfJSON = secondary.array.first { $0["musicShelfRenderer"].exists }?["musicShelfRenderer"] ?? JSON(nil)
        let albumRef = AlbumRef(name: title, id: browseId)
        let tracks = Parse.tracks(in: shelfJSON).map { t -> Track in
            var t = t
            if t.artists.isEmpty { t.artists = artists }
            if t.thumbnails.isEmpty { t.thumbnails = thumbs }
            if t.album == nil { t.album = albumRef }
            return t
        }
        let shelves = secondary.array.enumerated().compactMap { i, s in
            s["musicShelfRenderer"].exists ? nil : shelf(s, index: i)
        }
        let description = header["description"].first("description").text
        var album = Album(browseId: browseId, playlistId: playlistId, title: title, artists: artists,
                          kind: sub.first, year: sub.first { $0.count == 4 && Int($0) != nil },
                          secondSubtitle: header["secondSubtitle"].text, description: description,
                          thumbnails: thumbs, isExplicit: isExplicit(header["subtitleBadge"]),
                          tracks: tracks, shelves: shelves)
        album.inLibrary = inLibrary(header)
        return album
    }

    static func artist(_ json: JSON, browseId: String) -> Artist? {
        let header = json["header"]["musicImmersiveHeaderRenderer"].exists
            ? json["header"]["musicImmersiveHeaderRenderer"]
            : json["header"]["musicVisualHeaderRenderer"]
        guard let name = header["title"].text else { return nil }
        let sections = json["contents"]["singleColumnBrowseResultsRenderer"]["tabs"][0]["tabRenderer"]["content"]["sectionListRenderer"]["contents"].array

        var topSongs: [Artist.TopSong] = []
        var topSongsPlaylistId: String?
        var about: String?
        var shelves: [Shelf] = []
        for (i, s) in sections.enumerated() {
            if s["musicShelfRenderer"].exists {
                let r = s["musicShelfRenderer"]
                topSongs = r["contents"].array.compactMap { item -> Artist.TopSong? in
                    let row = item["musicResponsiveListItemRenderer"]
                    switch listItem(row) {
                    case .song(let t)?, .video(let t)?: return Artist.TopSong(track: t, plays: plays(row))
                    default: return nil
                    }
                }
                let link = r["title"]["runs"][0]["navigationEndpoint"]["browseEndpoint"]["browseId"].string
                    ?? r["bottomEndpoint"]["browseEndpoint"]["browseId"].string
                topSongsPlaylistId = link.map { $0.hasPrefix("VL") ? String($0.dropFirst(2)) : $0 }
            } else if s["musicDescriptionShelfRenderer"].exists {
                about = s["musicDescriptionShelfRenderer"]["description"].text
            } else if let shelf = shelf(s, index: i) {
                shelves.append(shelf)
            }
        }
        func target(_ button: JSON) -> WatchTarget? {
            let w = button.first("watchEndpoint")
            guard let list = w["playlistId"].string else { return nil }
            return WatchTarget(videoId: w["videoId"].string, playlistId: list)
        }
        var artist = Artist(browseId: browseId, name: name, audience: header["monthlyListenerCount"].text,
                            description: about ?? header["description"].text,
                            banner: thumbnails(header["thumbnail"]),
                            shuffle: target(header["playButton"]), mix: target(header["startRadioButton"]),
                            topSongs: topSongs, topSongsPlaylistId: topSongsPlaylistId, shelves: shelves)
        let subscribe = header["subscriptionButton"]["subscribeButtonRenderer"]
        artist.channelId = subscribe["channelId"].string
        artist.isSubscribed = subscribe["subscribed"].bool
        artist.subscribers = subscribe["subscriberCountText"].text ?? subscribe["shortSubscriberCountText"].text
        return artist
    }

    /// "118M plays" from a top-song row.
    static func plays(_ row: JSON) -> String? {
        row["flexColumns"].array
            .compactMap { $0["musicResponsiveListItemFlexColumnRenderer"]["text"].text }
            .first { $0.hasSuffix(" plays") || $0.hasSuffix(" views") }
    }
}

// MARK: - Library state

extension Parse {
    /// The header's Save to library toggle (a like on the album's or playlist's own id):
    /// whether it's in your library, or nil when there's no such button.
    static func inLibrary(_ header: JSON) -> Bool? {
        for button in header["buttons"].array {
            let toggle = button["toggleButtonRenderer"]
            if toggle["defaultServiceEndpoint"]["likeEndpoint"].exists { return toggle["isToggled"].bool ?? false }
        }
        return nil
    }

    /// "Private", "Unlisted" or "Public" from a playlist header's subtitle.
    static func privacy(_ header: JSON) -> PlaylistPrivacy? {
        let words = header["subtitle"]["runs"].array.compactMap { $0["text"].string?.lowercased() }
        if words.contains("private") { return .private }
        if words.contains("unlisted") { return .unlisted }
        if words.contains("public") { return .public }
        return nil
    }

    /// History rows' Remove from history token (the menu item that sends feedback).
    static func historyToken(_ row: JSON) -> String? {
        for item in row["menu"]["menuRenderer"]["items"].array {
            if let token = item["menuServiceItemRenderer"]["serviceEndpoint"]["feedbackEndpoint"]["feedbackToken"].string {
                return token
            }
        }
        return nil
    }
}
