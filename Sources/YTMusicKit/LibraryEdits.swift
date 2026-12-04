//
//  LibraryEdits.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/4/26.
//

import Foundation

/// Who can see a playlist you make.
public enum PlaylistPrivacy: String, CaseIterable, Sendable {
    case `private` = "PRIVATE", unlisted = "UNLISTED", `public` = "PUBLIC"
}

/// A playlist a song can be added to, from YouTube Music's "Save to playlist" list.
public struct PlaylistChoice: Hashable, Sendable, Identifiable {
    public var id: String { playlistId }
    public var playlistId: String
    public var title: String
}

public enum AddToPlaylistResult: Sendable, Equatable {
    case added
    /// Some songs were already in the playlist; the others were added.
    case addedSome(added: Int, alreadyThere: Int)
    /// Every song was already in the playlist, so nothing changed.
    case alreadyThere
}

// MARK: - Likes and playlist editing (requires auth)

public extension YTMusic {
    /// Likes a song, dislikes it, or clears either (`.indifferent`).
    func rate(_ videoId: String, _ status: LikeStatus) async throws {
        let endpoint = switch status {
        case .like: "like/like"
        case .dislike: "like/dislike"
        case .indifferent: "like/removelike"
        }
        _ = try await send(endpoint, ["target": ["videoId": videoId]], requiresAuth: true)
    }

    /// Whether you've liked a song (from the player's like button for it).
    func likeStatus(of videoId: String) async throws -> LikeStatus? {
        let json = try await send("next", ["videoId": videoId, "isAudioOnly": true], requiresAuth: true)
        let button = json.first("likeButtonRenderer")
        guard button["target"]["videoId"].string == videoId else { return nil }
        return button["likeStatus"].string.flatMap(LikeStatus.init(rawValue:))
    }

    /// Your playlists a song can go in (the ones you own), in YouTube Music's order.
    func playlistChoices(for videoId: String) async throws -> [PlaylistChoice] {
        let json = try await send("playlist/get_add_to_playlist", ["videoIds": [videoId]], requiresAuth: true)
        return json.first("addToPlaylistRenderer")["playlists"].array.compactMap { item in
            let r = item["playlistAddToOptionRenderer"]
            guard let id = r["playlistId"].string, let title = r["title"].text else { return nil }
            return PlaylistChoice(playlistId: id, title: title)
        }
    }

    /// Adds songs to the end of one of your playlists, leaving out any already in it.
    /// YouTube refuses the whole edit when any song is a duplicate (and nothing changes),
    /// so then the playlist is read and only the missing songs are sent.
    func addToPlaylist(_ playlistId: String, videoIds: [String]) async throws -> AddToPlaylistResult {
        if try await addChecked(playlistId, videoIds) { return .added }
        let present = Set(try await playlist(playlistId).tracks.map(\.videoId))
        var seen = Set<String>()
        let missing = videoIds.filter { !present.contains($0) && seen.insert($0).inserted }
        guard !missing.isEmpty else { return .alreadyThere }
        guard missing.count < videoIds.count, try await addChecked(playlistId, missing) else {
            throw YTMusicError.parse("YouTube refused to add the songs")
        }
        return .addedSome(added: missing.count, alreadyThere: videoIds.count - missing.count)
    }

    /// One add with YouTube's duplicate check: true if added, false if YouTube refused it
    /// (as it does when any song is already there).
    private func addChecked(_ playlistId: String, _ videoIds: [String]) async throws -> Bool {
        let actions = videoIds.map { ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0, "dedupeOption": "DEDUPE_OPTION_CHECK"] }
        let json = try await editPlaylist(playlistId, actions: actions, check: false)
        if Self.succeeded(json) { return true }
        if json["status"].string == "STATUS_FAILED" { return false }
        throw YTMusicError.parse("couldn't add to the playlist (\(json["status"].string ?? "no status"))")
    }

    /// Removes songs from one of your playlists. Each needs its `setVideoId` (playlist rows have it).
    func removeFromPlaylist(_ playlistId: String, tracks: [Track]) async throws {
        let actions: [[String: String]] = tracks.compactMap { t in
            t.setVideoId.map { ["action": "ACTION_REMOVE_VIDEO", "setVideoId": $0, "removedVideoId": t.videoId] }
        }
        guard !actions.isEmpty else { throw YTMusicError.parse("these songs have no playlist entry ids") }
        try await editPlaylist(playlistId, actions: actions)
    }

    /// Moves one entry of your playlist so it sits just before `successor` (another entry's
    /// `setVideoId`), or to the end when `successor` is nil.
    func moveInPlaylist(_ playlistId: String, setVideoId: String, before successor: String?) async throws {
        var action = ["action": "ACTION_MOVE_VIDEO_BEFORE", "setVideoId": setVideoId]
        if let successor { action["movedSetVideoIdSuccessor"] = successor }
        try await editPlaylist(playlistId, actions: [action])
    }

    /// Makes a playlist, optionally with songs in it. Returns its id.
    func createPlaylist(title: String, description: String = "", privacy: PlaylistPrivacy = .private,
                        videoIds: [String] = []) async throws -> String {
        var body: [String: Any] = ["title": title, "description": description, "privacyStatus": privacy.rawValue]
        if !videoIds.isEmpty { body["videoIds"] = videoIds }
        let json = try await send("playlist/create", body, requiresAuth: true)
        guard let id = json["playlistId"].string else { throw YTMusicError.parse("no playlist id in the reply") }
        return id
    }

    /// Deletes one of your playlists.
    func deletePlaylist(_ playlistId: String) async throws {
        _ = try await send("playlist/delete", ["playlistId": Self.bare(playlistId)], requiresAuth: true)
    }

    /// Changes one of your playlists' name, description or visibility (only what's given).
    func editPlaylistDetails(_ playlistId: String, title: String? = nil, description: String? = nil,
                             privacy: PlaylistPrivacy? = nil) async throws {
        var actions: [[String: String]] = []
        if let title { actions.append(["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": title]) }
        if let description { actions.append(["action": "ACTION_SET_PLAYLIST_DESCRIPTION", "playlistDescription": description]) }
        if let privacy { actions.append(["action": "ACTION_SET_PLAYLIST_PRIVACY", "playlistPrivacy": privacy.rawValue]) }
        guard !actions.isEmpty else { return }
        try await editPlaylist(playlistId, actions: actions)
    }

    @discardableResult
    private func editPlaylist(_ playlistId: String, actions: [[String: String]], check: Bool = true) async throws -> JSON {
        let json = try await send("browse/edit_playlist", ["playlistId": Self.bare(playlistId), "actions": actions], requiresAuth: true)
        if check, !Self.succeeded(json) {
            throw YTMusicError.parse("couldn't change the playlist (\(json["status"].string ?? "no status"))")
        }
        return json
    }

    private static func succeeded(_ json: JSON) -> Bool { json["status"].string?.contains("SUCCEEDED") == true }
    private static func bare(_ id: String) -> String { id.hasPrefix("VL") ? String(id.dropFirst(2)) : id }
}

// MARK: - Library, subscriptions and history (requires auth)

public extension YTMusic {
    /// Saves an album (its audio playlist, "OLAK5uy_…") or someone's playlist to your
    /// library, or takes it out.
    func setInLibrary(_ playlistId: String, _ saved: Bool) async throws {
        _ = try await send(saved ? "like/like" : "like/removelike",
                           ["target": ["playlistId": Self.bare(playlistId)]], requiresAuth: true)
    }

    /// Subscribes to an artist's channel ("UC…"), or unsubscribes.
    func setSubscribed(_ channelId: String, _ subscribed: Bool) async throws {
        _ = try await send(subscribed ? "subscription/subscribe" : "subscription/unsubscribe",
                           ["channelIds": [channelId]], requiresAuth: true)
    }

    /// What you've played, in YouTube Music's groups ("Today", "Yesterday", …).
    func history() async throws -> [HistorySection] {
        let json = try await send("browse", ["browseId": "FEmusic_history"], requiresAuth: true)
        let shelves = json.first("sectionListRenderer")["contents"].array.map { $0["musicShelfRenderer"] }.filter(\.exists)
        return shelves.compactMap { shelf in
            let tracks: [Track] = shelf["contents"].array.compactMap { item in
                let row = item["musicResponsiveListItemRenderer"]
                switch Parse.listItem(row) {
                case .song(var t)?, .video(var t)?, .episode(var t)?:
                    t.historyToken = Parse.historyToken(row)
                    return t
                default: return nil
                }
            }
            guard !tracks.isEmpty else { return nil }
            return HistorySection(title: shelf["title"].text ?? "", tracks: tracks)
        }
    }

    /// Removes songs from your history (each needs its `historyToken`).
    func removeFromHistory(_ tracks: [Track]) async throws {
        let tokens = tracks.compactMap(\.historyToken)
        guard !tokens.isEmpty else { throw YTMusicError.parse("these songs have no history tokens") }
        let json = try await send("feedback", ["feedbackTokens": tokens], requiresAuth: true)
        let processed = json["feedbackResponses"].array.compactMap { $0["isProcessed"].bool }
        guard !processed.isEmpty, processed.allSatisfy({ $0 }) else {
            throw YTMusicError.parse("YouTube didn't remove them from history")
        }
    }
}
