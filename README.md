# Standup Buddy

A macOS app for writing daily standups. Log what you worked on, track blockers and gratitude items, pull in your calendar and GitHub pull requests, and generate a formatted standup message with one keystroke.

![Standup Buddy](standup-buddy-goose.jpg)

---

# For users

## What it does

Standup Buddy keeps a running log of work entries organized into three categories:

- **Standup** — tasks worked on each day; automatically split into *Previous* (last workday) and *Today* sections when generating
- **Blocker** — open items that stay in the output until manually closed
- **Gratitude/Joy/Others** — open items similar to blockers

The main window has three tabs:

- **Entries** — add, edit, and complete your log entries
- **Song of the Day** — log a song for today and (optionally) archive it to an Apple Music playlist — see [Song of the Day](#song-of-the-day)
- **Quick Preview** — a read-only look at your current sections

The window toolbar holds three actions:

- **Import from Calendar** — pull today's calendar events in as entries (see [Calendars](#calendars))
- **Generate** (`⌘⇧G`) — open the standup output window
- **Settings** (gear) — open Settings

## Generating a standup

When you generate a standup (`⌘⇧G`), the app produces a Markdown-formatted message and opens it in the **Standup Output** window:

```
*Previous:*
* Fixed the login bug

*Today:*
* Reviewing the auth PR

*Blockers:*
* None

*Open Pull Requests:*
* My Repo: [Fix login flow](https://github.com/...) (assigned to octocat) ✅

*Gratitude/Joy/Others:*
* Great team retro today
```

The output window has two tabs:

- **Preview** — the rendered result, with clickable links
- **Text** — the editable Markdown source. A formatting toolbar lets you apply **bold**, *italic*, underline, ~~strikethrough~~, links, inline code, and code blocks; insert an emoji (via the macOS character palette); and insert any built-in or custom replacement token. Underline is disabled when the Slack flavor is selected, since Slack has no underline.

Edits you make in the Text tab are reflected in the Preview. When you're happy with it, click **Copy to Clipboard**. The current [Markdown flavor](#markdown-flavor) is shown in the top-right corner of the window.

## Markdown flavor

Standup Buddy can emit two Markdown dialects, selected under **Settings → General → Markdown Engine**:

- **Slack mrkdwn** (default) — single-asterisk `*bold*`, underscore `_italics_`, single-tilde `~strikethrough~`, and no underline. Links use `[text](url)`, which the Slack message composer auto-links.
- **GitHub-Flavored Markdown** — the familiar `**bold**`, `*italics*`, `~~strikethrough~~`, and `<u>underline</u>`.

The chosen flavor drives the section headers (`*Today:*` vs `**Today:**`), the editor toolbar, and how the preview is rendered, so the formatting buttons always insert the tokens that match where you'll paste the result.

## Text replacements

Entry text can include special tokens that are expanded at generate time:

| Token | Expands to |
|---|---|
| `{{today}}` | The current workday name (e.g. `Friday`). Accepts an optional strftime format: `{{today('%A')}}`. |
| `{{format_date}}` | A synonym for `{{today}}`. |
| `{{previous}}` | The previous workday name (e.g. `Friday`). Accepts an optional strftime format: `{{previous('%Y-%m-%d')}}`. |
| `{{yesterday}}` | A synonym for `{{previous}}`. |
| `{{emoji_of_day}}` | A consistent emoji for today's date — changes each day, the same for everyone. |
| `{{entry_date}}` | The date of the entry the token appears in (e.g. `2025-06-02`). Accepts an optional strftime format: `{{entry_date('%A')}}`. |

These tokens come from [plugins](#plugins) that ship with the app. Each one calls an external API:

| Token | Expands to |
|---|---|
| `{{dad_joke}}` | A random dad joke from [icanhazdadjoke.com](https://icanhazdadjoke.com). |
| `{{fun_fact}}` | A random fun fact from [uselessfacts.jsph.pl](https://uselessfacts.jsph.pl). |
| `{{affirmation}}` | A random positive affirmation from [affirmations.dev](https://www.affirmations.dev). |

Tokens use double curly braces (mustache/handlebars-style) so a single brace inside a pasted code snippet doesn't get mistaken for a replacement. Each built-in token and each plugin can be toggled on or off, and custom regex-based replacements can be configured. See [Settings](#settings) below.

Replacements run in this order: the built-in date and emoji tokens, then plugins, then your custom regex rules. Text a plugin returns is never scanned again for tokens, so an API can't inject `{{today}}` or another plugin's tag. Your custom regex rules do still apply to it.

## Plugins

Plugins are API-driven text replacements defined in JSON files, so you can add your own or fix an existing one without a new app version. They live in a `plugins` folder inside your [data folder](#database), next to `standupbuddy.sqlite`, so they sync with your database.

The first time Standup Buddy opens a data folder, it copies in the three default plugins: `dad_joke.json`, `fun_fact.json` and `affirmation.json`. After that the files are yours to edit. If you delete a default plugin it stays deleted, and **Restore Defaults…** in [Settings → Plugins](#plugins-1) puts the shipped versions back.

A plugin that fails never breaks your standup. A network error, a bad status code or an unexpected response is replaced with the plugin's `fallback` text (empty by default), and the error appears in the [API Console](#api-console). Each occurrence of a tag makes its own request, so two `{{dad_joke}}` tokens give two different jokes.

### Writing a plugin

Use **Settings → Plugins → New Plugin…** to create a starter file, or write one by hand. The file name must be the plugin's tag, e.g. `cat_fact.json` for `{{cat_fact}}`:

```json
{
  "schemaVersion": 1,
  "id": "cat_fact",
  "tag": "cat_fact",
  "name": "Cat Fact",
  "description": "A random cat fact from catfact.ninja",
  "enabledByDefault": true,
  "request": {
    "url": "https://catfact.ninja/fact",
    "query": { "max_length": "140" },
    "headers": { "Accept": "application/json" },
    "timeoutSeconds": 10
  },
  "response": {
    "format": "json",
    "template": "🐱 ${fact}"
  },
  "output": { "flatten": true, "maxLength": 500, "fallback": "" }
}
```

| Key | Required | Meaning |
|---|---|---|
| `schemaVersion` | yes | Always `1` for now. |
| `id`, `tag` | yes | The token name, the same in both. 2–40 characters: lowercase letters, digits and `_`, starting with a letter. Must match the file name. |
| `name` | yes | Shown in Settings and the API Console. |
| `description` | no | Shown in Settings. |
| `enabledByDefault` | no | Whether the plugin starts out on (default `true`). After that, the toggle in Settings decides. |
| `request.url` | yes | An `https` URL. Plugins only make `GET` requests. |
| `request.query` | no | Extra query parameters, added to the URL. |
| `request.headers` | no | Request headers. `Host`, `Content-Length` and `User-Agent` can't be set. Standup Buddy always sends its own `User-Agent`. |
| `request.timeoutSeconds` | no | 1–15 seconds (default `10`). |
| `response.format` | yes | `json` or `text`. |
| `response.template` | yes | The text to insert, with `${…}` placeholders (see below). |
| `output.flatten` | no | Join multi-line text into one line for Slack (default `true`). |
| `output.maxLength` | no | Longer text is cut off with `…`, 1–2000 characters (default `500`). |
| `output.fallback` | no | Text to insert when the plugin fails (default empty). |
| `secrets` | no | API keys the plugin needs (see below). |

**Template placeholders.** For a `json` response, `${path}` reads a value by dot path, and array items are reached by index: `${data.items.0.text}`. One template can combine several fields, e.g. `${setup} … ${punchline}`. For a `text` response, `${body}` is the whole response. A path must lead to text, a number, `true`/`false` or `null`, not to an object or array.

**API keys.** Declare each secret and reference it as `${secret.name}` in a header or query value:

```json
"request": {
  "url": "https://api.example.com/quote",
  "headers": { "X-Api-Key": "${secret.apiKey}" }
},
"secrets": [
  { "name": "apiKey", "label": "API Key", "help": "Get a free key at example.com/keys" }
]
```

Enter the value with **Set API Key…** in Settings → Plugins. It's stored in your Mac's Keychain, never in the JSON file, and it's hidden in the API Console log. A plugin is marked **Needs setup** and skipped until every secret has a value. Secrets can't appear in the URL itself or in the output template.

**Validation.** Standup Buddy checks every plugin when it loads, and a plugin with an error can't be turned on. Errors include:

- invalid JSON, missing required keys, or a file larger than 32 KB
- a non-`https` URL, or a tag that is reserved by a built-in token (`today`, `format_date`, `yesterday`, `previous`, `emoji_of_day`, `entry_date`, or a Song of the Day token) or used by another plugin
- out-of-range limits, malformed placeholders, or placeholders that don't match the response format

Unknown keys only produce a warning. When the plugin runs, responses larger than 64 KB are rejected, and redirects must stay on `https`. A plugin that sends secrets may also only redirect to its own host. Plugins share no cookies.

## Song of the Day

The **Song of the Day** tab lets you log a song for today and (optionally) archive it to an Apple Music playlist. When a song exists for today, generated standups get an extra section:

```
*Song of the Day:*
* 🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵 - Side project from John F. of TMBG - [Playlist](https://music.apple.com/...)
```

If no song is logged for today, the section is skipped entirely — no `* None` placeholder, and it doesn't count as an "empty section" for the [Hide empty sections](#sections) setting.

**Adding a song:**

1. Enter an **Artist** and **Song title**.
2. Click **Search Apple Music** to find a catalog match (requires an Apple Music subscription and authorization — see [Music](#music)). Picking a result fills in the Apple Music link and canonicalizes the artist/title spelling. Editing the artist or title afterward clears the match.
3. Click **Search YouTube** to open a YouTube search for the song in your browser, then paste the video URL into the **YouTube URL** field.
4. Add optional **Notes**, then click **Add**. If the song matched on Apple Music and an archive playlist is configured, it's added to the playlist automatically.

Each row in the list shows the date, badges for what's attached (YouTube, Apple Music, In Playlist), and any notes. Double-click a row (or its **Edit** button) to edit it in place — the date, artist, title, links, and notes are all editable, and you can re-run the Apple Music/YouTube searches. Right-click a row for more actions:

- **Edit** / **Delete**
- **Repeat Today** — moves the song's date to today, a quick way to feature the same song again
- **Add to Playlist** — retries the playlist add for a matched song that isn't in the playlist yet (e.g. after fixing the archive playlist setting)
- **Open in Apple Music** / **Open on YouTube**

Saving a song never depends on the playlist add succeeding — if it fails (no playlist configured, no network, playlist not found), a dismissible warning banner explains why, and you can retry from the row's context menu.

The standup output line is generated from a customizable template — see **Standup Output** under [Music settings](#music). The template supports `{{song_link}}` (YouTube URL if set, else the Apple Music URL, else plain text), `{{artist}}`, `{{title}}`, `{{notes}}`, and `{{playlist_link}}`, plus the standard [text replacement](#text-replacements) tokens like `{{format_date('%A')}}`. Empty tokens and their surrounding ` - ` separators are dropped automatically, so a song with no notes or no playlist link still renders cleanly.

## Settings

Settings is organized into tabs.

### General

- **Markdown Engine** — choose the [Markdown flavor](#markdown-flavor).
- **Built-in Text Replacements** — toggle each date and emoji token from the table above. None of them need network access. API-driven tokens are [plugins](#plugins) and are toggled under [Plugins](#plugins-1).

### Database

On first launch Standup Buddy asks you to choose a folder for its single SQLite database file. Pick a folder inside iCloud Drive to sync between Macs, or any local folder for single-machine use.

You can move the database later under **Settings → Database**:

- **Change Folder…** — pick a new location. If the folder already contains a compatible Standup Buddy database, the app switches to it. If the folder is empty, you're asked whether to **move your current data** into it or **start fresh** with an empty database. The change is validated before it's applied, and your previous folder is left untouched if anything goes wrong.
- **Show in Finder** — reveal the current database file in Finder.

**Automatic backups.** Whenever Standup Buddy needs to upgrade the database to a new schema (after you install an app update) or replace it during a reset, it first writes a timestamped copy into a `Backups` subfolder of your data folder (e.g. `Backups/standupbuddy-backup-20260624-093015-premigration.sqlite`). Backups are never deleted automatically, so you can always restore an earlier copy by hand.

**Opening a newer database.** If the database in your folder was created by a *newer* version of Standup Buddy than the one you're running — for example, an older Mac syncing a file written by a newer one — the app won't risk opening it and reading against an unexpected schema. Instead it shows a dialog offering to **Quit Standup Buddy** (so you can update the app or move the file yourself), **Choose Different Folder…**, or **Start Fresh** — which backs the existing file up before creating a new, empty database.

### Sections

**Settings → Sections** controls which sections appear in generated standups and what they're called:

- Toggle any of **Previous**, **Today**, **Blockers**, **Open Pull Requests**, **Gratitude/Joy/Others**, and **Song of the Day** on or off. Disabled sections are hidden from the preview and excluded from the generated output. (Song of the Day is also skipped automatically on any day with no song logged, regardless of this toggle.)
- Give any section a **custom header**. Leave it blank to use the default. Headers support text replacements like `{{yesterday}}` and `{{format_date('%A')}}`.
- **Hide empty sections** — when enabled, any section with no content is omitted entirely from the generated standup instead of showing a `* None` bullet. Off by default.

### Text Replacements

**Settings → Replacements** lets you define additional regex rules applied after the built-in tokens. Each rule has:

- **Pattern** — a regular expression matched against the entry text
- **Template** — the substitution string (supports capture group references like `$1`)
- **Sort Order** — controls the order rules are applied

Custom replacements also appear in the output editor's **Insert Replacement** menu.

### Plugins

**Settings → Plugins** lists every file in the plugins folder. Each row shows the plugin's `{{tag}}`, its name, description and host, and a status: **OK**, **Warning**, **Error**, **Needs setup** (an API key is missing) or **Not downloaded** (iCloud hasn't fetched the file yet).

- Use the toggle to turn a plugin on or off. Plugins with errors or missing keys can't be turned on. Turning one off means its tag is left in your text as-is.
- **Show Issues** lists validation errors and warnings.
- **Test** runs the plugin once and shows the result or the error.
- **Set API Key…** appears for plugins that declare secrets.
- **Show File** reveals the plugin's JSON file in Finder.
- **Reveal in Finder** opens the plugins folder, and **Reload** re-reads it after you edit a file. Plugins are also re-read every time you generate a standup.
- **New Plugin…** asks for a tag, writes a starter file and shows it in Finder. New plugins start out off.
- **Restore Defaults…** overwrites the three default plugin files with the shipped versions. Other plugins aren't touched.

Turned-on plugins appear in the output editor's **Insert Replacement** menu.

### GitHub

To include your open pull requests in generated standups:

1. Create a GitHub [Personal Access Token](https://github.com/settings/tokens) with `repo` scope (classic) or `pull_requests:read` (fine-grained).
2. Open **Settings → GitHub** and paste the token into the Personal Access Token field, then click **Save**.
3. Add one or more repositories with **+**. Each repository requires an owner, a name (`owner/name`), and a display name shown in the standup output.

The token is stored in the macOS Keychain; it is never written to disk or included in any file tracked by the project.

### Calendars

Standup Buddy can turn today's calendar events into standup entries.

1. Open **Settings → Calendars** and click **Grant Calendar Access** (macOS will prompt for permission).
2. Enable the calendars you want to draw from. Calendars are grouped by account; to add Google, Exchange, or other calendars, add the account in **System Settings → Internet Accounts** and it will appear here automatically.
3. Back in the main window, click **Import from Calendar** in the toolbar. Pick the events you want and click **Add Events as Entries** — each becomes a Standup entry for today. Events you've declined are skipped.

### Music

**Settings → Music** configures the [Song of the Day](#song-of-the-day) feature. Using it requires an Apple Music subscription.

- **Apple Music** — click **Request Access** to authorize Apple Music. Once authorized, pick your **Archive playlist** from a list of your editable library playlists. Choosing a playlist tries to fetch its public share link automatically (used as `{{playlist_link}}`); if the playlist has never been shared, you'll see a note to share it manually in Music (**Share Playlist → Copy Link**) and paste the link into the field below.
- **Standup Output** — the **Playlist share URL** (auto-filled when possible, or paste it yourself) and the **Song line template** used to render the generated line. Leave the template blank to use the default shown above.

## Checking for updates

**Check for Updates…** appears in the application menu, just after **About Standup Buddy**. It compares the running version against the latest published [GitHub release](https://github.com/bratta/StandupBuddy/releases) and tells you whether you're up to date or offers a **View Release** button to open the release page. The check is unauthenticated and requires only network access to the public repository.

## API Console

Choose **View → Show API Console Log** to open the **API Console**, which logs all outbound requests (plugins, GitHub, and update checks) and their responses. It's handy for debugging a GitHub token, a plugin, or a network issue. Plugin API keys are hidden in the log.

## Requirements

- macOS 26 (Tahoe) or later
- An Apple Music subscription (only needed for the [Song of the Day](#song-of-the-day) feature's catalog search and playlist archiving)

---

# For contributors

## Build requirements

- macOS 26 (Tahoe) or later
- Xcode 26 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

The Xcode project is generated by XcodeGen from `project.yml` and is **not** committed. Always run `xcodegen generate` after pulling changes that touch the project configuration or after adding/removing source files. Swift Package dependencies (GRDB and MarkdownUI) are declared in `project.yml` and resolved by Xcode on first open.

## First-time setup

Two files contain signing identity and are not committed to the repository. Copy each example and fill in your values before building.

### project.yml

```bash
cp project.yml.example project.yml
```

Open `project.yml` and replace the two placeholders:

| Placeholder | Where to find it |
|---|---|
| `XXXXXXXXXX` (Team ID) | [Apple Developer → Account → Membership](https://developer.apple.com/account) — the 10-character string next to your name |
| `Your Provisioning Profile Name` | The name shown in Xcode → Settings → Accounts → Manage Certificates, or in the Apple Developer portal under Profiles |

Debug builds are team-signed (`CODE_SIGN_STYLE: Automatic`, `CODE_SIGN_IDENTITY: "Apple Development"`) rather than ad-hoc, because MusicKit's automatic developer token — needed by the [Song of the Day](#song-of-the-day) feature — only works in a build signed with a real team. A free Apple ID's personal team is enough to build and run; the MusicKit-specific features additionally need a paid Apple Developer Program membership with the MusicKit App ID service enabled (see below).

### scripts/exportOptions.plist (release builds only)

```bash
cp scripts/exportOptions.plist.example scripts/exportOptions.plist
```

Open `scripts/exportOptions.plist` and replace the `XXXXXXXXXX` placeholders with your Team ID and fill in your certificate and provisioning profile names. This file is only needed when running `scripts/release.sh`.

### MusicKit (Song of the Day)

The [Song of the Day](#song-of-the-day) feature needs MusicKit enabled on the app's App ID before catalog search or playlist adds will work:

1. In the [Apple Developer portal](https://developer.apple.com/account), enable the **MusicKit** App Service on the `house.gourley.StandupBuddy` App ID.
2. Regenerate and re-download the provisioning profile if the portal prompts you to.
3. At runtime, the signed-in user needs an Apple Music subscription and to authorize access in **Settings → Music** (see [Music settings](#music)).

MusicKit's developer token is derived automatically from the app's code signature — there's no API key to configure. `MusicService.swift` (`Sources/Services/MusicService.swift`) is the only file that imports `MusicKit`; playlist listing and adding songs go through the Apple Music REST API (`MusicDataRequest`) rather than `MusicLibraryRequest`/`MusicLibrary.add(_:to:)`, since library-scoped IDs from the local request API aren't accepted by the REST tracks endpoint on macOS.

## Building

1. Complete the first-time setup above.
2. Generate the Xcode project:
   ```
   xcodegen generate
   ```
3. Open the generated project:
   ```
   open StandupBuddy.xcodeproj
   ```
4. Build and run with `⌘R`.

The default plugins ship as JSON in `Resources/Plugins/`, which `project.yml` copies into the app bundle as a `Plugins` folder. To add a new default plugin, drop a valid file there: existing users get it once, on their next launch, because already-copied ids are tracked in the `pluginsSeededIDs` setting. The plugin code lives in `Sources/Plugins/`.

## Running tests

```
xcodebuild test -project StandupBuddy.xcodeproj -scheme StandupBuddy -destination 'platform=macOS'
```

Or run the test suite directly from Xcode with `⌘U`. Tests live in `Tests/` and cover the generator, text-replacement engine, plugin validation, running, seeding and migration, workday calculation, update checker, database migration backups and safety guards, Song of the Day line rendering, and supporting helpers. `MusicService` itself is untested (a thin MusicKit/REST wrapper requiring real tokens and entitlements) — its decision logic lives in `SongLineRenderer` and `AppModel`, which are tested.

### Testing the update checker

**Check for Updates…** compares the running version against the latest GitHub release. To exercise the "update available" path without bumping the version or publishing a release, set an environment variable that overrides the version the app reports for itself. This override only takes effect in **DEBUG** builds and is compiled out of release builds.

1. In Xcode, choose **Product → Scheme → Edit Scheme…** (`⌘<`).
2. Select **Run → Arguments**.
3. Under **Environment Variables**, add `UPDATE_CHECK_CURRENT_VERSION` with a value older than the latest release (e.g. `1.0.0`).
4. Run the app and choose **Check for Updates…** — it will report an update and the **View Release** button opens the GitHub release page.

Toggle the variable's checkbox to flip between the "update available" and "up to date" results without rebuilding. Remove or uncheck it to test against the real bundle version. The check hits the public `releases/latest` endpoint, so it requires the `bratta/StandupBuddy` repository to be public (or network access to it).

## Releasing

Releases are produced by `scripts/release.sh` (build, sign, notarize, and package the DMG) together with the helpers in `scripts/release/`. The versioned `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` live in the gitignored `project.yml`, so a version bump produces no committable change — a release is a tag on `main` plus a published GitHub release. The notarization step requires a keychain profile named `StandupBuddy`.
