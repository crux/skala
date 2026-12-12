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

Bandcamp has no official API. Skala reads the same page data that Bandcamp's web player uses. If Bandcamp changes its pages, the menu shows "Bandcamp: page format changed".

## Media keys

- Play/pause starts and stops a live stream. A Bandcamp show pauses and resumes.
- Next and previous step through the station list.

Skala takes the media keys only after you play a station for the first time.

## Log

    /usr/bin/log stream --predicate 'subsystem == "com.crux.skala"'
