//
//  Models.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation

public struct Thumbnail: Codable, Hashable, Sendable {
    public var url: URL
    public var width: Int?
    public var height: Int?

    public init(url: URL, width: Int? = nil, height: Int? = nil) {
        self.url = url
        self.width = width
        self.height = height
    }
}

public extension Array where Element == Thumbnail {
    /// The smallest thumbnail at least `size` points wide, else the largest available.
    func best(atLeast size: Int = 0) -> Thumbnail? {
        let sorted = self.sorted { ($0.width ?? 0) < ($1.width ?? 0) }
        return sorted.first { ($0.width ?? 0) >= size } ?? sorted.last
    }
}

public struct ArtistRef: Codable, Hashable, Sendable {
    public var name: String
    /// Channel id (`UC…`), nil when YouTube shows the name without a link.
    public var id: String?
}

public struct AlbumRef: Codable, Hashable, Sendable {
    public var name: String
    /// Album browse id (`MPREb_…`).
    public var id: String?
}

/// A song's rating on your account.
public enum LikeStatus: String, Codable, Hashable, Sendable {
    case like = "LIKE", dislike = "DISLIKE", indifferent = "INDIFFERENT"
}

/// Anything playable: a song, a music video or a podcast episode.
public struct Track: Codable, Hashable, Sendable, Identifiable {
    public var id: String { videoId }
    public var videoId: String
    public var title: String
    public var artists: [ArtistRef]
    public var album: AlbumRef?
    public var duration: TimeInterval?
    public var thumbnails: [Thumbnail]
    public var isExplicit: Bool
    /// `MUSIC_VIDEO_TYPE_ATV` (song), `_OMV`/`_UGC` (video), `_PODCAST_EPISODE`, …
    public var musicVideoType: String?
    /// Identifies this entry inside a playlist (needed to remove/move it).
    public var setVideoId: String?
    /// Whether you've liked it, when YouTube said (signed in, from a row's menu); nil if unknown.
    public var likeStatus: LikeStatus? = nil
    /// History rows only: the token for Remove from history.
    public var historyToken: String? = nil
    /// How often it's been played ("31M plays"), where YouTube shows it: album tracks
    /// and artists' top songs.
    public var plays: String? = nil

    public var artistLine: String { artists.map(\.name).joined(separator: ", ") }
}

public struct AlbumSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String { browseId }
    public var browseId: String
    public var title: String
    public var artists: [ArtistRef]
    public var year: String?
    public var thumbnails: [Thumbnail]
    public var isExplicit: Bool
}

public struct ArtistSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String { browseId }
    public var browseId: String
    public var name: String
    public var subtitle: String?
    public var thumbnails: [Thumbnail]
}

public struct PlaylistSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String { playlistId }
    /// Playlist id without the `VL` browse prefix.
    public var playlistId: String
    public var title: String
    public var authors: [ArtistRef]
    public var subtitle: String?
    public var thumbnails: [Thumbnail]
}

public enum SearchResult: Hashable, Sendable {
    case song(Track)
    case video(Track)
    case episode(Track)
    case album(AlbumSummary)
    case artist(ArtistSummary)
    case playlist(PlaylistSummary)
    /// Podcasts, profiles and anything newer than this parser.
    case other(kind: String, title: String, browseId: String?)

    public var title: String {
        switch self {
        case .song(let t), .video(let t), .episode(let t): t.title
        case .album(let a): a.title
        case .artist(let a): a.name
        case .playlist(let p): p.title
        case .other(_, let title, _): title
        }
    }
}

public enum SearchFilter: String, CaseIterable, Sendable {
    case songs, videos, albums, artists, communityPlaylists, featuredPlaylists, episodes, podcasts, profiles

    /// Values of the filter chips on music.youtube.com's search page.
    var params: String {
        switch self {
        case .songs: "EgWKAQIIAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        case .videos: "EgWKAQIQAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        case .albums: "EgWKAQIYAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        case .artists: "EgWKAQIgAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        case .communityPlaylists: "EgeKAQQoAEABahIQBRAJEAMQChAEEA4QEBAVEBE="
        case .featuredPlaylists: "EgeKAQQoADgBahIQBRAJEAMQChAEEA4QEBAVEBE="
        case .episodes: "EgWKAQJIAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        case .podcasts: "EgWKAQJQAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        case .profiles: "EgWKAQJYAWoSEAUQCRADEAoQBBAOEBAQFRAR"
        }
    }
}

/// One page of a paginated list. Pass `continuation` back to fetch the next page.
/// The pages of your library, as YouTube Music's Library tab shows them.
public enum LibrarySection: String, CaseIterable, Sendable {
    /// Everything you've saved, mixed (the Library landing page).
    case recent
    case playlists, albums, artists, songs

    var browseId: String {
        switch self {
        case .recent: "FEmusic_library_landing"
        case .playlists: "FEmusic_liked_playlists"
        case .albums: "FEmusic_liked_albums"
        case .artists: "FEmusic_library_corpus_track_artists"
        case .songs: "FEmusic_liked_videos"
        }
    }
}

/// One entry of a library page's sort menu ("Recently saved", "A to Z"…).
public struct LibrarySort: Hashable, Sendable, Identifiable {
    public var id: String { title }
    public var title: String
    public var isSelected: Bool
    /// Reload token; pass the sort back to `library(_:sort:)`.
    var token: String
}

public struct LibraryPage: Sendable {
    public var items: [SearchResult]
    public var sorts: [LibrarySort]
    /// For `libraryMore(continuation:)`.
    public var continuation: String?
}

public struct Page<Item: Sendable>: Sendable {
    public var items: [Item]
    public var continuation: String?
}

public struct Playlist: Sendable {
    public var playlistId: String
    public var title: String
    public var authors: [ArtistRef]
    public var description: String?
    /// e.g. "Playlist • 2026"
    public var subtitle: String?
    /// e.g. "52 songs • 3 hours, 23 minutes"
    public var secondSubtitle: String?
    public var thumbnails: [Thumbnail]
    public var tracks: [Track]
    /// Set when `limit` stopped loading before the end.
    public var continuation: String?
    /// One of your own playlists: songs can be added, removed and moved.
    public var isEditable = false
    /// Saved to your library (someone else's playlist, signed in); nil when it can't be saved.
    public var inLibrary: Bool? = nil
    /// Who can see it, when YouTube says (your own playlists).
    public var privacy: PlaylistPrivacy? = nil
}

/// The "Up next" queue for a track or playlist (the `next` endpoint).
public struct WatchQueue: Sendable {
    public var playlistId: String?
    public var tracks: [Track]
    public var continuation: String?
    public var lyricsBrowseId: String?
    public var relatedBrowseId: String?
}

public struct Lyrics: Sendable, Hashable {
    /// One line of timed lyrics, shown from `start` until `end` (seconds into the track).
    public struct Line: Sendable, Hashable {
        public var text: String
        public var start: TimeInterval
        public var end: TimeInterval

        public init(text: String, start: TimeInterval, end: TimeInterval) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// The whole lyrics as plain text (the timed lines joined with newlines when timed).
    public var text: String
    /// Timed lines in order; empty when YouTube only has plain text for the track.
    public var lines: [Line]
    /// Credit line, e.g. "Source: Musixmatch".
    public var source: String?

    public init(text: String, lines: [Line] = [], source: String? = nil) {
        self.text = text
        self.lines = lines
        self.source = source
    }

    public var isTimed: Bool { !lines.isEmpty }

    /// Index of the line being sung at `time`: the last line that has started.
    /// Stays on a line through any gap until the next one starts; nil before the first line.
    public func lineIndex(at time: TimeInterval) -> Int? {
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}

public struct AccountInfo: Sendable {
    public var name: String
    public var handle: String?
    public var thumbnails: [Thumbnail]
}

// MARK: - Home and Explore

/// A page of shelves: Home, Explore, and (later) mood and genre pages.
public struct Feed: Sendable {
    /// Mood chips above Home ("Relax", "Workout", …). Pass a chip's `params` to `home(params:)`.
    public var chips: [Chip]
    public var shelves: [Shelf]
    /// More shelves further down the page; pass to `feedMore(continuation:)`.
    public var continuation: String?
}

public struct Chip: Sendable, Hashable, Identifiable {
    public var id: String { title }
    public var title: String
    public var params: String?
    public var isSelected: Bool
}

/// One row of a feed: a carousel of cards or songs, or a set of navigation buttons.
public struct Shelf: Sendable, Identifiable {
    /// Stable within one feed: the title plus its position.
    public var id: String
    /// Empty for the untitled button grid at the top of Explore.
    public var title: String
    /// Small line above the title on some shelves (often your name above "Listen again").
    public var strapline: String?
    public var items: [SearchResult]
    public var buttons: [NavigationButton]
    /// Where the shelf's "More" goes, when it has one.
    public var moreBrowseId: String?
    public var moreParams: String?

    /// Songs and videos only: these shelves show as a grid of rows (Quick picks, Trending).
    public var isSongList: Bool {
        !items.isEmpty && items.allSatisfy {
            switch $0 { case .song, .video, .episode: true; default: false }
        }
    }
}

/// A button that opens another page: the four at the top of Explore, and moods and genres.
public struct NavigationButton: Sendable, Hashable, Identifiable {
    public var id: String { browseId + (params ?? "") }
    public var title: String
    public var browseId: String
    public var params: String?
    /// The colored stripe on mood and genre buttons, as 0xAARRGGBB.
    public var stripeColor: UInt32?
    /// YouTube's icon name for the big Explore buttons, e.g. "MUSIC_NEW_RELEASE".
    public var iconType: String?
}

// MARK: - Albums and artists

public struct Album: Sendable {
    public var browseId: String
    /// The album's audio playlist ("OLAK5uy_…"), for playing it in order.
    public var playlistId: String?
    public var title: String
    public var artists: [ArtistRef]
    /// "Album", "Single" or "EP".
    public var kind: String?
    public var year: String?
    /// e.g. "9 songs • 40 minutes"
    public var secondSubtitle: String?
    public var description: String?
    public var thumbnails: [Thumbnail]
    public var isExplicit: Bool
    /// In album order; each carries the album's artwork, and its artists when YouTube leaves them out.
    public var tracks: [Track]
    /// Carousels under the track list ("More from …", other versions).
    public var shelves: [Shelf]
    /// Saved to your library (signed in); nil when YouTube offers no Save button.
    public var inLibrary: Bool? = nil
}

/// Where a ready-made watch list starts (an artist's Shuffle and Mix buttons).
public struct WatchTarget: Sendable, Hashable {
    public var videoId: String?
    public var playlistId: String
}

public struct Artist: Sendable {
    public struct TopSong: Sendable, Hashable, Identifiable {
        public var id: String { track.videoId }
        public var track: Track
        /// e.g. "118M plays"
        public var plays: String?
    }

    public var browseId: String
    public var name: String
    /// e.g. "104M monthly audience"
    public var audience: String?
    public var description: String?
    /// The wide banner photo (about 2.4:1).
    public var banner: [Thumbnail]
    public var shuffle: WatchTarget?
    public var mix: WatchTarget?
    public var topSongs: [TopSong]
    /// The playlist behind "Top songs", when YouTube links one.
    public var topSongsPlaylistId: String?
    /// Albums, Singles & EPs, Videos, Featured on, Playlists, Fans might also like.
    public var shelves: [Shelf]
    /// The YouTube channel behind Subscribe, and whether you're subscribed (signed in).
    public var channelId: String? = nil
    public var isSubscribed: Bool? = nil
    /// e.g. "28.7M"
    public var subscribers: String? = nil
}

/// One part of your listening history ("Today", "Yesterday", …), newest first.
public struct HistorySection: Sendable, Identifiable {
    public var id: String { title }
    public var title: String
    public var tracks: [Track]
}
