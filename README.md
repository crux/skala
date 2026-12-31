# skala

A small radio for the macOS menu bar.

I wanted a radio that does one thing well: play the stations I like, and tell me what is actually on. Most streams send a single line of text - sometimes the song, often a slogan. Skala works harder for that line. It reads ARD's own programme data, looks up covers in music catalogues, and turns a plain "Artist - Title" into a real track when a catalogue knows it. It also plays Bandcamp Radio shows and Bandcamp Daily articles as if they were stations.

It stays a radio, not a music library: no queue, no downloads, no account. What you heard goes into plain text files on your Mac, and nowhere else.

![The Skala window: ByteFM plays, the list shows what Skala heard on it, with covers from music catalogues](docs/window.png)

## What it does

- Plays any internet radio stream (MP3 or AAC, Icecast or Shoutcast) from a station list that you edit as JSON.
- Shows artist, title and cover for radioeins, Inforadio, Deutschlandfunk and Deutschlandfunk Nova, from ARD's programme service.
- Finds covers for tracks that have none, in iTunes Search, Deezer and MusicBrainz. You can turn this off.
- Plays Bandcamp Radio series and Bandcamp Daily articles as channels, with their track lists, and remembers where you stopped.
- Has a window with your stations, the tracks of the current channel or what the station played recently, and a card for each track.
- Uses the media keys and Control Center, with the cover.
- Reconnects when a stream drops and after the Mac wakes.
- Keeps a private listening history in plain text files, with your likes in it.

## Install

Skala runs on macOS 27 or later, on Apple silicon.

### Download

Download `Skala-<version>.dmg` from the [releases page](https://github.com/crux/skala/releases), open it and drag **Skala** to **Applications**. Each DMG has a `.sha256` file next to it. It shows that the download is complete. It does not prove where the file comes from.

Skala is not notarized: this project chooses not to let Apple be the gatekeeper. So macOS blocks the first start once:

1. Open **Skala** from Applications. macOS shows a warning. Click **Done**.
2. Open **System Settings → Privacy & Security**. Scroll to **Security**.
3. Click **Open Anyway** next to the message about Skala, and confirm.

macOS remembers the decision. Later starts show no warning. Skala appears in the menu bar. **Launch at Login** in the menu starts it with your Mac.

### Dev builds

The pre-release **dev** on the releases page always holds the newest build of `main`: `Skala-dev.dmg`. It installs as **Skala (dev)** next to Skala, with its own settings, and shares `~/.config/skala` with it. Run one of them at a time. The first start needs the same Gatekeeper step. **About Skala (dev)** in the menu shows the exact version, for example `0.1.0-3-g9c5473e`: three commits after 0.1.0.

### From source

You need the Swift toolchain (Swift 6.2 or later) with the macOS 27 SDK, from Xcode 27 or its Command Line Tools. You never need to open the Xcode window.

```sh
git clone https://github.com/crux/skala.git
cd skala
make install    # builds Skala.app and copies it to ~/Applications
```

## Stations

On first launch, Skala creates `~/.config/skala/stations.json` from `stations.example.json`.
Open it with **Edit Stations…** in the menu, or with any editor.
Skala reloads the file when you save it.

```json
{
  "stations": [
    { "name": "ByteFM", "url": "https://streams.byte.fm/live/mp3-128/" },
    {
      "name": "radioeins",
      "url": "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3",
      "ignoreTitles": ["radioeins vom rbb", "nur für Erwachsene", "www.radioeins.de"]
    }
  ]
}
```

- `name`: the name in the menu.
- `url`: the stream URL. Use the stable entry URL of the station. Many stations redirect to a URL with a session token, and that token expires.
- `ignoreTitles` (optional): stream titles that Skala does not show, for example station slogans. Skala keeps the previous title instead.
- `website` (optional): the page that **Open Website** (⌘O) opens. Most streams name their website themselves in the `icy-url` header, and Skala uses that. Set `website` only for a stream that names none, or to open another page.

The order in the file is the order in the menu.

### Groups

A group shows as a submenu, and in the sidebar of the window. A static group holds stations and other groups:

```json
{ "group": "ARD", "stations": [
    { "name": "radioeins", "url": "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3" },
    { "name": "Inforadio", "url": "https://dispatcher.rndfnk.com/rbb/inforadio/live/mp3/128/stream.mp3" }
]}
```

A dynamic group gets its channels from a `source`. Skala reads the source at launch, when the station file changes, after the Mac wakes, and once an hour. Two sources work today:

```json
{ "group": "Bandcamp", "stations": [
    { "group": "Radio", "source": "https://bandcamp.com/radio" },
    { "group": "Daily", "source": "https://daily.bandcamp.com", "exclude": ["album-of-the-day"] }
]}
```

- `https://bandcamp.com/radio` lists the Bandcamp Radio series. `exclude` takes series names from the URL, for example `the-metal-show`.
- `https://daily.bandcamp.com` lists the newest Bandcamp Daily articles from its RSS feed. Each article is a channel. `exclude` takes sections, for example `album-of-the-day`.

A group that holds the playing channel shows a dash in the menu.

## What is playing

### ARD stations

For radioeins, Inforadio, Deutschlandfunk and Deutschlandfunk Nova, Skala reads ARD's own programme service instead of the stream title. The menu, Control Center and the window show the artist, the title and the cover of the track. In the window, **Now Playing** lists the tracks of the last hour.

Skala asks the service again when a track ends. Between songs it keeps the show on screen, so a weather or traffic clip does not replace it. One minute after a song ends, while the host talks, the show replaces the song. The service is not documented. If it changes, Skala falls back to the stream title.

### Covers from music catalogues

Some sources know a track but have no cover for it. Deutschlandfunk Nova, for example, has a placeholder picture for almost every song. Then Skala looks the track up by artist and title: first in Apple's iTunes Search, then in Deezer, then in MusicBrainz with the Cover Art Archive. All three are free and need no account.

A plain title line such as ByteFM's `Serge Chaloff - Thanks For The Memory` becomes artist, title and cover in the same way, but only when a catalogue knows the recording. A show name with a dash stays as the station sent it.

Skala keeps what it found, and that no catalogue knows a track, in `~/.cache/skala` for 30 days. When a catalogue was busy, Skala asks again after a day.

### How a match is decided

Skala gives each candidate of a catalogue a score from 0 to 1:

- Case, accents, punctuation and tags like "(Radio Edit)" do not count.
- The score is the share of letters that are the same, for the artist and for the title. The lower of the two counts. Two swapped letters count as one change.
- Different numbers give 0, so "Part 1" never matches "Part 2".

A score of at least 0.81 counts. So a missing word or a typo still matches: "Sing About Me, I'm Dying Thirst" finds Kendrick Lamar's "…Dying of Thirst" at 0.91, and "Chico Buraque" finds Chico Buarque at 0.92. A cover from such a near match has a small ≈ in its corner. Its tooltip names the catalogue, the title that the catalogue knows, and the score.

To make the match stricter or looser (from 0.5 to 1; 1 accepts only exact matches):

```sh
defaults write com.crux.skala matchThreshold -float 0.9
```

The change counts at once, because Skala keeps the best candidate with its score.

### Stations without track data

A station without a programme service, such as ByteFM, gets its own list in the window. **Now Playing** shows what Skala heard on it since you tuned in, newest first, with covers where a catalogue confirmed the track. The list starts empty at each launch. The history files keep everything (see Files).

## Bandcamp Radio

A Bandcamp Radio series is a channel too. Use the series page as `url`:

```json
{ "name": "Bandcamp · The Metal Show", "url": "https://bandcamp.com/radio/the-metal-show" }
```

Skala plays the newest show that you have not finished. At its end, the next older show follows.
When you have heard all shows, the channel stops and the menu says "all heard".
The menu shows the current track with its artist, and the position in the show.
A show can pause, and **Back 30 s** and **Forward 30 s** move within it.
**Skip** jumps to the next track, and from the last track to the next show.
Skala remembers the position of each show.
**Open Show Page** and **Open Track on Bandcamp** open the pages in the browser.

## Bandcamp Daily

A Bandcamp Daily section, for example a monthly genre column, is a channel too. So is a single Daily article:

```json
{ "name": "Bandcamp Daily · Electronic", "url": "https://daily.bandcamp.com/best-electronic" },
{ "name": "Best Albums of 2026", "url": "https://daily.bandcamp.com/best-of-2026/the-best-albums-of-2026" }
```

A Daily channel is a sampler. It plays one track per album, the editors' pick, in the order of the article.
For a section, Skala reads the section again at each track, so a new article comes in by itself.
It plays the newest article that has tracks you have not heard. Then the article before it follows.
A track that you have heard counts as heard in every channel.
When you have heard everything, the channel stops and the menu says "all heard".
**Skip** moves on to the next album. **Open Article** and **Open Album on Bandcamp** open the pages.

Bandcamp has no official API. Skala reads the same page data that Bandcamp's web player uses. If Bandcamp changes its pages, the menu shows "Bandcamp: page format changed" or "Bandcamp Daily: page format changed".

## Window

**Show Window…** (⌘1) in the menu opens the Skala window. While it is open, Skala has a Dock icon and is in Cmd-Tab. When you close it, Skala is a menu bar app again.

The window has three columns: the sidebar, the middle for looking around, and **Now Playing** on the right. So you can browse while something plays.

- The sidebar has **Liked**, your stations and your groups. A station plays at a click. A group shows its channels in the middle.
- A click on a channel of a group shows it in the middle first: what it is, and what **Play** does. What plays now keeps playing. **Play**, the ▶ at the end of a row, a double click, or Return in the preview starts the channel. The arrow at the top leads back to the group.
- **Now Playing** on the right shows what the current channel holds: the tracks of a radio show, the albums of a Daily article, or what a live station played recently. A tick marks what you have heard. A click jumps there. ⌥⌘I or the button at the right of the bar hides and shows the column. In a narrow window it hides by itself; the button then makes the window wider, so the column fits.
- The bar at the bottom shows the cover, the titles, the position with a slider for Bandcamp channels, the controls with **Mute**, and the links.
- A click on a cover opens the **track card**: the cover large, title and artist, album and year, where and when it played, and where the cover comes from. Its links open the track's own page (on Bandcamp, or in Apple Music for an iTunes match), search for it on Bandcamp, or copy it. **Not this track** tells Skala that a catalogue's cover belongs to another recording. Skala then shows none for this track. A double click on a cover opens the track's page straight away.

The menu stays the quick control: now playing, **Copy Title**, **Like**, **Open Website**, the stations, **Mute**, and **Launch at Login**.

## Likes

Like what plays with the heart in the bar, with **Like** in the track card, or with **Like** (⌘L) in the menu. The same button takes the like back.

- A like keeps a snapshot: artist, title, album, year, cover, link, the station, and when it played. So you can also like a track from a station's list of recent tracks, and the like stays complete when the station or the catalogue forgets the track.
- A like counts for the song, not for the station: the same artist and title show as liked on every station. A near match counts too, with the same score as for covers, so a station's typo does not hide a like. A line like ByteFM's `Artist - Title` is read as artist and title for this, also without a catalogue.
- **Liked** in the sidebar of the window lists your likes, newest first. A click on a cover opens the track card with its links. The heart at the end of a row takes the like back.
- Likes and unlikes are lines in your history files (see Files).

## Media keys

The media keys control what is running. They do not switch stations; that is the job of the menu.

- Play/pause starts and stops a live stream. A Bandcamp show pauses and resumes.
- Next jumps to the next track within a Bandcamp channel, like **Skip**.
- Previous jumps back to the start of the track. Pressed again within 3 seconds, it goes to the track before: inside a radio show to the previous track, in a Daily article to the previous album, at the start of a show to the show played before it.
- A live stream has no tracks, so next and previous do nothing there.

Skala takes the media keys only after you play a station for the first time.

## Privacy

Skala has no account, no analytics and no server of its own. Your stations and your listening history stay on your Mac.

What does leave your Mac: Skala plays the streams and reads the pages of the stations you chose. For a track without a cover of its own, it asks music catalogues (iTunes Search, Deezer, MusicBrainz) by artist and title. A catalogue then sees which track your IP address asks about. To turn these lookups off (cover-free mode):

```sh
defaults write com.crux.skala lookUpCovers -bool false
```

Such tracks then have no cover, also those that Skala looked up before, and a title line like ByteFM's stays as the station sent it. Covers from the stations themselves (ARD, Bandcamp) stay. `defaults delete com.crux.skala lookUpCovers` turns the lookups on again.

## Files

- `~/.config/skala/stations.json`: your stations and groups. This is yours; keep it in a backup.
- `~/.config/skala/history/`: your listening history, one file per month (`2026-12.jsonl`). Each line is one item that played for at least 30 seconds: start, end, channel, artist, title, album, year, cover and link; for a Bandcamp show also the show page and the position. Your likes are lines in the same files. Skala only appends to these files. They are plain text: read them with any editor, `jq` or a spreadsheet.
- `~/.cache/skala`: what Skala has found out about your stations and tracks, for example websites and covers. You can delete it at any time; Skala finds it again. Skala marks the folder as excluded from Time Machine backups.

## Platform support

Skala runs on macOS 27 or later, on Apple silicon. It needs the macOS 27 SDK to build. Older macOS versions and Intel Macs are not supported.

## Development

```sh
make            # list the targets
make run        # build, then run in the foreground with the log
make test       # run the unit tests
make install    # copy Skala.app to ~/Applications
```

A local build takes its version from git, as the dev builds do.

The log:

```sh
/usr/bin/log stream --predicate 'subsystem == "com.crux.skala"'
```

The icon is a layered Icon Composer document in `packaging/macos/AppIcon.icon`: an `icon.json` and SVG layers. Edit these files as text. `make icon-preview` renders the icon in light and dark appearance with Apple's renderer and opens the images. `make build` compiles the icon into the app.

## Releasing

For maintainers. Releases come only from CI, on GitHub's macOS 27 runner (`xcode-27`) with Xcode 27.3.

- **Every push to `main`** runs the build and the tests (workflow CI). When they pass, CI replaces the pre-release **dev** with a new `Skala-dev.dmg`. Pushes that change only documentation skip both.
- **A release:** commit and push to `main`, then run `make release VERSION=0.1.x`. The target checks the repo, creates the tag `v0.1.x` and pushes it. The workflow Release builds `Skala-0.1.x.dmg` with its `.sha256` and creates the GitHub release. The notes list the commit subjects since the previous release.
- **Versions** stay in the series 0.1: 0.1.0, 0.1.1, 0.1.2 and so on. `make release` refuses another version. `VERSION_SERIES` in `release.env` sets the series.
- The tag `dev` belongs to CI. Never push it by hand. Switch off "push all tags" in Git clients such as Fork.

The app is signed ad hoc, without an Apple developer account and without notarization. No secrets are needed: the workflows use the token that GitHub gives each run.

The moving parts: `Makefile`, `release.env`, `scripts/`, `.github/workflows/`.

## License

MIT, see [LICENSE](LICENSE).
