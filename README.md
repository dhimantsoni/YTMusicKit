# YTMusicKit

Part of a native YouTube Music client (personal use). Used by
[PlayerKit](https://github.com/dhimantsoni/PlayerKit) and [EncoreForYTMusic](https://github.com/dhimantsoni/EncoreForYTMusic)
on macOS, and by [EncoreDesktop](https://github.com/dhimantsoni/EncoreDesktop) on Linux.

Builds on macOS 14+, Linux and Windows; off Apple platforms it uses
[swift-crypto](https://github.com/apple/swift-crypto) in place of CryptoKit.


Swift port of the parts of [ytmusicapi](https://github.com/sigma67/ytmusicapi) the app needs.
`YTMusic` talks to `music.youtube.com/youtubei/v1` as the website's WEB_REMIX client.

| Call | Auth | Notes |
|---|---|---|
| `search(_:filter:)`, `searchMore(continuation:)` | no | top results (mixed) or one category, paged |
| `playlist(_:limit:)` | no (`"LM"` needs auth) | follows continuations; `limit: nil` loads all |
| `watchQueue(videoId:playlistId:radio:preferSongs:)`, `watchQueueMore` | no | "Up next" / radio, plus lyrics & related ids; `preferSongs` swaps music videos for their song version |
| `lyrics(browseId:)` | no | timed line by line when available (via the Android client), otherwise plain text |
| `home(params:)`, `explore()`, `feedMore(continuation:)` | no (personal when signed in) | shelves of songs, cards and buttons; mood chips filter Home |
| `album(_:)`, `artist(_:)` | no | album tracks (with the album's artwork and artists filled in), artist banner, top songs with plays, Shuffle / Mix targets, shelves, About |
| `accountInfo`, `libraryPlaylists/Albums/Artists`, `librarySongs`, `likedSongs` | yes | |
| `library(_:sort:)`, `libraryMore(continuation:)` | yes | a library page (`recent`, `playlists`, `albums`, `artists`, `songs`) with YouTube's sort menu; pass one of `sorts` back to re-sort. Library artists carry their `UC…` channel id |
| `rate`, `likeStatus(of:)`, `playlistChoices(for:)`, `addToPlaylist`, `removeFromPlaylist`, `moveInPlaylist`, `createPlaylist`, `editPlaylistDetails`, `deletePlaylist` | yes | likes and your playlists; `addToPlaylist` skips songs already there |
| `setInLibrary(_:_:)`, `setSubscribed(_:_:)`, `history()`, `removeFromHistory(_:)` | yes | save albums and playlists, subscribe to artists, your history in YouTube's day groups |
| `playerStreams(videoId:signatureTimestamp:)` | no (Premium streams need auth) | the player endpoint's formats as the website asks for them; URLs still need the player's challenges solved (PlayerKit does that) |
| `addToHistory(videoId:)` | yes | reports a play as the website does: the song goes into your history and counts toward recommendations |

Parsers classify items by endpoint metadata (page type, video type), not by the
English labels, so they keep working with other `hl` languages.

### Signing in

Auth is the same as ytmusicapi's browser auth: in Chrome open music.youtube.com,
DevTools → Network, filter `browse`, click a request, and copy its **Request Headers**.

```bash
swift run ytm-cli login     # reads the copied headers from the clipboard
```

The headers are checked against your account, then saved with mode 600 to
`~/Library/Application Support/YTMusicClient/headers.txt`. The app will move them to the Keychain.

### Dev CLI (in the [EncoreForYTMusic](https://github.com/dhimantsoni/EncoreForYTMusic) repo)

```bash
swift run ytm-cli search "daft punk" [--filter songs|videos|albums|artists|communityPlaylists|featuredPlaylists|episodes|podcasts|profiles]
swift run ytm-cli playlist <playlistId> [--limit 50]
swift run ytm-cli queue <videoId> [--radio]
swift run ytm-cli lyrics <videoId>
swift run ytm-cli whoami | library | liked | songs [--limit 50]
swift test                  # parser tests against captured responses in Tests/…/Fixtures
```

## License

MIT. See [LICENSE](LICENSE).
