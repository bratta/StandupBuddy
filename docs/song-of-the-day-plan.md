# Song of the Day feature

## Context

Tim shares a daily "Song of the Day" in his standup — a YouTube link to a song, optional notes, and a link to an Apple Music playlist that archives every past pick. Today this is manual (find song, add to playlist, find YouTube link, format Slack markdown). This plan builds it into Standup Buddy: a new main-window tab to manage songs, Apple Music catalog search + auto-add to the archive playlist via MusicKit, a paste-in YouTube link, and a new templated section in the generated standup that appears only when a song exists for today.

Decisions already made with the user:
- **Full MusicKit** for search + playlist add. The Apple Developer account is **active** and builds are team-signed via the gitignored `project.yml` (real `DEVELOPMENT_TEAM` + "Standup Buddy Provisioning Profile"), so the automatic developer token will work once one manual portal step is done: **enable the MusicKit App Service on the app's App ID** in the developer portal (and regenerate/re-download the provisioning profile if the portal requires it). Runtime also needs an Apple Music subscription + user authorization.
- **YouTube**: a "Search YouTube" button opens `https://www.youtube.com/results?search_query=<artist+title>` in the browser; user pastes the video URL back. No API key.
- **Output line is a customizable template setting** (consistent with the header-template settings), with graceful degradation for missing notes/playlist/links.

Target example output (Slack flavor; default template uses a literal 🎵 for portability instead of the Slack-only `:musical_note:` shortcode):

```
*Song of the Day:*
* 🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵 - Side project from John F. of TMBG - [Playlist](https://music.apple.com/...)
```

Deployment target is macOS 26.0, so all needed MusicKit APIs (`MusicCatalogSearchRequest`, `MusicLibraryRequest`, `MusicLibrary.shared.add(_:to:)`) are available.

## 1. Migration — `Sources/Database/AppDatabase.swift`

Append `v7_songOfDay` after `v6_section_enabled` in `makeMigrator()`:
- Table `songOfDay`: autoincrement `id`; text `date` (ISO8601), `artist`, `title`, `appleMusicID`, `appleMusicURL`, `youtubeURL`, `notes` (notNull, default ""); boolean `addedToPlaylist` (default false); text `createdAt`, `updatedAt`.
- Seed settings via `INSERT OR IGNORE` (matching v4/v6 style): `songOfDayEnabled`="true"; empty strings for `songOfDayHeader`, `songLineTemplate`, `songPlaylistID`, `songPlaylistName`, `songPlaylistShareURL`.

## 2. Model — `Sources/Models/SongOfDay.swift` (new)

Clone `StandupItem`'s shape: `Codable, Identifiable, Sendable`, `FetchableRecord, MutablePersistableRecord`, `databaseDateEncodingStrategy = .iso8601`, `Columns` enum, `didInsert` sets id, `willSave` bumps `updatedAt`.

## 3. Queries — `Sources/Database/Queries.swift`

- `pagedSongs(page:pageSize:)` — order `date DESC, createdAt DESC`, limit/offset like `pagedItems`.
- `songCount()` — COUNT(*).
- `song(forDate:)` — same startOfDay/endOfDay ISO8601 range filter as `items(forDate:)` (Queries.swift:34), ordered `createdAt DESC` so `fetchOne` = "latest wins" if two songs share a day.

## 4. Setting keys — `Sources/Models/Setting.swift`

`songOfDayEnabledKey`, `songOfDayHeaderKey` + `songOfDayHeaderDefault = "Song of the Day"`, `songLineTemplateKey` + default (literal 🎵 rather than the Slack-only `:musical_note:` shortcode, so the default is portable across flavors — Slack renders the Unicode emoji fine):

```
🎵 {{song_link}} 🎵 - {{notes}} - {{playlist_link}}
```

plus `songPlaylistIDKey`, `songPlaylistNameKey` (cached display name shown when MusicKit is unavailable), `songPlaylistShareURLKey`.

## 5. `Sources/Services/SongLineRenderer.swift` (new — pure, unit-tested)

`static func render(template:song:playlistURL:flavor:) -> String`.
- `{{artist}}` / `{{title}}` / `{{notes}}` → raw text.
- `{{song_link}}` → `flavor.link(text: "Artist - Title", url:)`, preferring `youtubeURL`, falling back to `appleMusicURL`, plain unlinked "Artist - Title" if both empty.
- `{{playlist_link}}` → `flavor.link(text: "Playlist", url: shareURL)`, empty string if no share URL.
- Degradation: after substitution, collapse duplicated ` - ` separators left by empty tokens and trim stray leading/trailing ` - `/whitespace, so "no notes + no playlist" yields just the emoji-wrapped link.

## 6. `Sources/Services/MusicService.swift` (new — the only file importing MusicKit)

`@MainActor final class` exposing MusicKit-free value types `SongSearchResult` (id/artist/title/album/url/artworkURL) and `PlaylistInfo` (id/name), plus `MusicServiceError` (notAuthorized, developerTokenUnavailable, playlistNotFound, underlying) with human-readable messages:
- `requestAuthorization()` → `MusicAuthorization.request()`
- `search(term:limit:)` → `MusicCatalogSearchRequest(term:types:[Song.self])`
- `libraryPlaylists()` → `MusicLibraryRequest<Playlist>()`
- `addSong(catalogID:toPlaylistID:)` → resolve via `MusicCatalogResourceRequest` + filtered `MusicLibraryRequest`, then `MusicLibrary.shared.add(_:to:)`

Log every call through `APILogger.shared.log(source: "Apple Music", ...)` like `DadJokeService`. Views never touch MusicKit directly; all testable logic lives outside this class.

## 7. AppModel — `Sources/ViewModels/AppModel.swift`

State: `songs: [SongOfDay]`, `totalSongCount`, `songPage` (+ computed `songPageCount`, reuse `pageSize`), `todaySong: SongOfDay?`, hydrated song settings, `let musicService = MusicService()`, `songPlaylistWarning: String?`.

Methods (existing guard/do-catch pattern): `loadSongs()`, `goToSongPage(_:)`; extend `loadSectionItems()` to fetch `todaySong`; extend `loadSettings()`/`loadAll()`; `addSong`/`updateSong`/`deleteSong` (delete uses the same last-row page-decrement as `deleteItem`); `addSongToPlaylist(_:) async -> Bool` — skips with a warning when playlist/appleMusicID unset; on success flips `addedToPlaylist` and updates the row; on failure sets `songPlaylistWarning`. **The DB save never depends on the playlist add succeeding**; retry is a row action.

## 8. Tab — `Sources/Views/ContentView.swift`

Add `case songOfDay = "Song of the Day"` between `entries` and `quickPreview` (declaration order = tab order), icon `music.note`, its own activeColor; switch arm in `contentArea` → `SongOfDayView()`.

## 9. Views (new, mirroring the Entries tab)

- **`SongOfDayView.swift`** — mirrors `DataEntryView`: add form on top, list with `ScrollViewReader`, `ContentUnavailableView` empty state, pagination bar bound to `songPage`/`goToSongPage`, dismissible warning banner for `songPlaylistWarning`.
- **`SongFormView.swift`** — `DatePickerButton` (default today) + Artist / Title / YouTube URL / Notes fields.
  - "Search Apple Music" (disabled until artist+title filled): results in a sheet/popover list (`AsyncImage` artwork, artist–title–album); picking one fills `appleMusicID`/`appleMusicURL` and canonicalizes artist/title. MusicKit errors render inline; the form stays usable without a match.
  - "Search YouTube": `NSWorkspace.shared.open` on the percent-encoded results URL; user pastes the video URL back.
  - Add → `model.addSong`, then if matched + playlist configured, `model.addSongToPlaylist`.
- **`SongRowView.swift`** — mirrors `EntryRowView`: display (artist – title, date, YT/Music/playlist badges, notes) with double-click → inline edit (date editable, enabling "change date to today to repeat"), context menu Edit / "Add to Playlist" retry / Delete, `confirmationDialog` delete, Save/Cancel.

## 10. Settings

- New 7th tab `Sources/Views/Settings/MusicSettingsView.swift` ("Music", `music.note`) in `SettingsView.swift`, grouped Form:
  - *Apple Music*: authorization status + request button; playlist `Picker` populated from `libraryPlaylists()`, persisting id + name; when MusicKit is unavailable show the cached playlist name read-only plus a caption listing prerequisites (membership, MusicKit App ID service, subscription).
  - *Standup Output*: playlist share-URL text field; song line template field with token + degradation docs in the footer.
- `StandupSectionsSettingsView.swift`: add a sixth section row (header `songOfDayHeaderKey`, toggle `songOfDayEnabledKey`).

## 11. Generation — `Sources/Services/GenerateService.swift`

Fetch `Queries.song(forDate: today).fetchOne`; read header/enabled/template/shareURL settings alongside the existing setting tuples; header default + `textEngine.process` like the other headers. Append **after Gratitude** (making it the last section, per the example):

```swift
if songOfDayEnabled, let song = todaySong {
    if !lines.isEmpty { lines.append("") }
    lines.append(flavor.header(songHeader))
    let raw = SongLineRenderer.render(template: effectiveTemplate, song: song, playlistURL: shareURL, flavor: flavor)
    lines.append("* \(try await textEngine.process(raw, date: today, entryDate: song.date))")
}
```

Song tokens render first (TextReplacementEngine doesn't know them), then the assembled line runs through `textEngine.process` so `{{format_date}}` etc. in notes/template still work. No `* None`, no `hideEmptySections` interplay — the section is skipped entirely when there's no song for today.

## 12. Quick Preview — `Sources/Views/SectionsView.swift`

Same block in `buildMarkdown()` after gratitude, using `model.todaySong` + `SongLineRenderer` directly (no TextReplacementEngine — remaining `{{tokens}}` get the existing code-span highlighting). Purely local DB; no API calls, consistent with the tab's promise.

## 13. Plist / entitlements / project

- `Sources/Info.plist`: add `NSAppleMusicUsageDescription`.
- `StandupBuddy.entitlements`: add `com.apple.security.assets.music.read-write` (sandboxed music-library writes; catalog search rides the existing `network.client`).
- `project.yml.example`: no structural change expected (`import MusicKit` auto-links). If any project change *is* needed, apply it to both the gitignored `project.yml` (which holds the real team ID and provisioning profile name) and `project.yml.example` (which keeps the `XXXXXXXXXX` placeholders) — never let team details land in the example file.
- One-time manual step for Tim (developer portal, not code): enable the **MusicKit App Service** on the Standup Buddy App ID; regenerate/re-download the provisioning profile if prompted.
- Run `xcodegen generate` after adding the new Swift files.

## 14. Tests (swift-testing, `Tests/`)

- **New `SongLineRendererTests.swift`**: exact example line (Slack); YouTube-preferred / Apple-Music-fallback / no-link cases; empty notes / empty playlist / both-empty separator cleanup; GitHub flavor; minimal custom template.
- **Extend `GenerateServiceTests.swift`**: add `songOfDay` DDL + optional songs param to `makeDB`; cases: section rendered for today's song; absent when no song for today; absent when toggle off; custom template honored; share URL flows into `{{playlist_link}}`; song section appears after gratitude.
- `AppDatabaseSafetyTests` is generic over `makeMigrator()` — v7 covered for free.
- `MusicService` itself is untested (thin MusicKit wrapper requiring tokens/entitlements); decision logic deliberately lives in renderer/model.

## Order of work

Setting keys → model → migration → Queries → SongLineRenderer + tests → GenerateService + tests → AppModel → MusicService → tab + views → settings UI → Info.plist/entitlements → `xcodegen generate` → build + full test run.

## Verification

1. `xcodegen generate`, then `xcodebuild build` and the full test suite (`xcodebuild test`) — per project convention, no launching/screenshotting the app; Tim verifies GUI manually.
2. Unit-level: `SongLineRendererTests` proves the exact example line renders; `GenerateServiceTests` proves section presence/absence and template plumbing end-to-end against an in-memory DB.
3. Manual checklist for Tim: enable MusicKit on the App ID in the portal; authorize Apple Music in Settings → Music and pick the archive playlist; add a song (search → confirm match → paste YouTube URL → save) and confirm it lands in the playlist; confirm the section in Quick Preview and Generate output; edit a row's date to today to repeat a song; verify a save still succeeds cleanly (with a visible warning + retry action) when the playlist add fails; toggle the section off in Settings → Sections.

## Risks / notes

- MusicKit's automatic developer token only works in builds signed with the real team — fine here since Debug uses the team from gitignored `project.yml`, but the App ID needs the MusicKit service enabled first or search/add will fail with a token error.
- Sandbox + MusicKit playlist writes on macOS are under-documented; `com.apple.security.assets.music.read-write` is the expected entitlement — first knob to check if playlist adds are denied at runtime.
- Multiple songs on one day resolve as "latest createdAt wins" (no unique index — keeps the repeat-by-editing-date workflow simple).
