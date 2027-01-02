# SingBing

A native Mac music player for your own music folder, with color that moves with the music. Made for macOS 27.

- Your library by artist, album, song, genre and composer, with playlists and search
- Command+K finds music and runs the app
- A queue with Up Next, history and undo. Playing a song from an album lines up the rest
- A control strip at any edge of the window, with a progress bar and a volume roller
- Colors composed to suit the cover, moving with the tempo and the beat, and four visualizers
- Lyrics that follow the song word by word, Karaoke, and a page that shows a song's voice, drums, bass and the rest
- An equalizer and mixer in color or in black and white
- Apple Music songs and search, if you have a subscription
- It can share your library with an iPhone on the same network. That is off until you switch it on
- It only reads your music folder and never changes a file. It runs in Apple's sandbox

## Build

You need macOS 27 and Xcode 27. There are no outside dependencies.

```bash
scripts/make-app.sh
```

This makes `dist/SingBing.app`. To try it with invented music instead of your own:

```bash
open dist/SingBing.app --args --demo
```

## Test

```bash
./test.sh
```

Tests only use generated sound and artwork. GitHub's Macs run them on each push, and use the app in its window with `scripts/drive.swift`.

The design is in [docs/DESIGN.md](docs/DESIGN.md).

## Services

If they are switched on in Settings, covers, song info, lyrics and texts come from MusicBrainz, the Cover Art Archive, LRCLIB and Wikipedia, and covers for Apple Music albums from Apple. Only names and the length of a song are sent.
