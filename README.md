# skala

A minimal web radio for the macOS menu bar.

Skala plays internet radio streams from a station list that you edit by hand.
It shows the stream title in the menu and in Control Center.
The media keys control it.
It reconnects when a stream drops and after the Mac wakes from sleep.
Skala does nothing more, on purpose.

## Requirements

- macOS 27 or later (Apple silicon).
- The Swift toolchain (Swift 6.2 or later) from Xcode or the Command Line Tools. You never need to open the Xcode window.

## Build and run

    make            # list the targets
    make run        # build, then run in the foreground with the log
    make test       # run the unit tests
    make install    # copy Skala.app to ~/Applications

## App icon

The icon is a layered Icon Composer document in `packaging/macos/AppIcon.icon`: an `icon.json` and SVG layers.
Edit these files as text.
`make icon-preview` renders the icon in light and dark appearance with Apple's renderer and opens the images.
`make build` compiles the icon into the app.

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

## Track information

Most streams send only a line of text, the ICY title: often the show, a slogan or a headline. For four ARD stations Skala reads ARD's own programme service instead: radioeins, Inforadio, Deutschlandfunk and Deutschlandfunk Nova. The menu, Control Center and the window then show the artist, the title and the cover of the track. In the window, **Now Playing** lists the tracks of the last hour.

Skala asks the service again when a track ends. Between songs it keeps the show on screen, so a weather or traffic clip does not replace it. One minute after a song ends, while the host talks, the show replaces the song. The service is not documented; if it changes, Skala falls back to the ICY title.

When a source knows a track but has no cover for it (DLF Nova, for example, has a placeholder picture for almost every song), Skala looks the track up by artist and title in music catalogues: first Apple's iTunes Search, then Deezer, then MusicBrainz with the Cover Art Archive. All three are free and need no account. A cover counts only when the artist and the title match; Skala shows no cover rather than a wrong one. A plain title line such as ByteFM's `Serge Chaloff - Thanks For The Memory` becomes artist, title and cover in the same way, but only when a catalogue knows the recording. A show name with a dash stays as the station sent it. Skala keeps what it found, and that a catalogue does not know a track, in `~/.cache/skala` for 30 days.

## Groups

A group shows as a submenu. A static group holds stations and other groups:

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

**Show Window…** (⌘0) in the menu opens the Skala window. While it is open, Skala has a Dock icon and is in Cmd-Tab. When you close it, Skala is a menu bar app again.

- The sidebar has **Now Playing**, your stations and your groups. A station plays at a click. A group shows its channels in the middle; a click plays one.
- **Now Playing** shows what the current channel holds: the tracks of a radio show, or the albums of a Daily article. A tick marks what you have heard. A click jumps there.
- The bar at the bottom shows the artwork, the titles, the position with a slider for Bandcamp channels, the controls with **Mute**, and the links.

The menu stays the quick control. It has **Mute** too.

## Media keys

The media keys control what is running. They do not switch stations; that is the job of the menu.

- Play/pause starts and stops a live stream. A Bandcamp show pauses and resumes.
- Next jumps to the next track within a Bandcamp channel, like **Skip**.
- Previous jumps back to the start of the track. Pressed again within 3 seconds, it goes to the track before: inside a radio show to the previous track, in a Daily article to the previous album, at the start of a show to the show played before it.
- A live stream has no tracks, so next and previous do nothing there.

Skala takes the media keys only after you play a station for the first time.

## Files

- `~/.config/skala/stations.json`: your stations and groups. This is yours; keep it in a backup.
- `~/.cache/skala`: what Skala has found out about your stations, for example their websites. You can delete it at any time; Skala finds it again. Skala marks the folder as excluded from Time Machine backups.

## Log

    /usr/bin/log stream --predicate 'subsystem == "com.crux.skala"'
