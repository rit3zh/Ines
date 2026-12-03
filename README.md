<p align="center">
  <img src="Assets/ines-icon.svg" width="128" alt="Inès icon">
</p>

<h1 align="center">Inès</h1>

<p align="center">What you’re playing, on your lock screen, your desktop and your menu bar.</p>

---

Inès is a macOS menu bar app. It shows the track playing in Spotify or Apple Music:

- **Lock screen**: animated album artwork, with synced lyrics as an option.
- **Desktop**: the cover in the centre of the screen, with a sticky player beside it.
- **Menu bar**: a now playing item with playback controls.
- **Discord**: what you're listening to on your profile, with the animated cover.
- **Level bars**: they move with the music, using a system audio tap.

## Requirements

- macOS 27.2 or later
- Xcode 27.2 or later

## Building

```sh
open Inès.xcodeproj
```

Choose the **Inès** scheme and run it. Inès needs these permissions on first launch:

- **Automation** for Spotify and Apple Music, to read what’s playing.
- **Audio capture**, for the level bars. Nothing is recorded.

## Project layout

```
.
├── Assets/              Design sources (app icon SVG)
├── Config/              Info.plist and entitlements
├── Sources/Inès/
│   ├── App/             App entry point and delegate
│   ├── Discord/         Rich Presence over Discord's local socket, animated cover GIFs
│   ├── Glass/           Liquid glass surfaces
│   ├── Home/            Desktop cover and sticky player
│   ├── LockScreen/      Lock screen window and login window monitoring
│   ├── Lyrics/          Synced lyrics fetching and display
│   ├── MenuBar/         Status item
│   ├── NowPlaying/      Spotify / Apple Music now playing service
│   ├── Settings/        Settings window
│   ├── UI/              Shared views (card, scrub bar, controls)
│   ├── Wallpaper/       Artwork canvas, shaders, wallpaper control
│   ├── Waves/           Audio tap and spectrum analysis
│   └── Resources/       Asset catalog
├── Tests/
│   ├── InèsTests/
│   └── InèsUITests/
├── docs/                Design and architecture notes
└── Inès.xcodeproj
```
