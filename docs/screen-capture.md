# Capturing Inès for the website

Notes from recording Inès's desktop artwork mode on 2026-12-05 (macOS 27.3, MacBook display at
1470×956 pt / 2940×1912 px). The four APIs we looked at, and what we use.

**Short version:** use **ScreenCaptureKit**, with the recorder in `Tools/capture/ines-capture.swift`.
`CGDisplayStream` is gone. WindowServer, loginwindow and SkyLight explain *why* some things behave as they
do, but we don't need to call any of them to capture.

---

## 1. CGDisplayStream: obsolete

- The macOS 27 SDK marks `CGDisplayStreamCreate` / `…WithDispatchQueue` `SCREEN_CAPTURE_OBSOLETE(10.8, 14.0, 15.0)`:
  deprecated in 14 and not callable when building for 15+. `CGWindowListCreateImage` is the same.
- Their replacement is ScreenCaptureKit. There's nothing here worth building on.

## 2. ScreenCaptureKit: what we use

`ines-capture` drives it. Measured here:

| | |
|---|---|
| Output | `SCRecordingOutput` (macOS 15+) writes the `.mov` directly. No `AVAssetWriter` needed |
| Video | HEVC, 2940×1912 (native pixels), 60 fps cap, Display P3 |
| Audio | System audio via `capturesAudio`, AAC 48 kHz stereo. Spotify is recorded straight from the mix, so no loopback driver is needed |
| Filtering | `SCContentFilter(display:excludingApplications:…)` / `excludingWindows:`. Can be changed mid-stream with `updateContentFilter` |
| Cost | Two 2940×1912@60 HEVC streams ran at once with no dropped song changes |

Build and run:

```sh
swiftc -O -parse-as-library Tools/capture/ines-capture.swift -o /tmp/ines-capture
/tmp/ines-capture --out take.mov --seconds 90 --reveal-desktop --no-menu-bar --audio --exclude com.apple.finder
```

### Gotchas we hit

1. **Excluding windows doesn't reveal the desktop for Inès.** SCK can leave VS Code out of the picture, but
   Inès pauses the animated cover while its windows are *occluded* (`occlusionState`, see
   `HomeScreenController` / `MotionArtworkPlayer`). So the frame shows a frozen cover. `--reveal-desktop`
   really hides every regular app except Finder and Inès (`NSRunningApplication.hide()`, no Accessibility
   permission needed), waits 1.5 s for occlusion to update, and unhides them afterwards. It also parks the
   pointer on bare desktop (away from the widgets and hot corners) so nothing sits in its hover state.
2. **The recording indicator is in the shot.** While capturing, macOS adds two things:
   - a purple dot: a WindowServer window titled `StatusIndicator`, layer ≈ INT_MAX, which only exists *after*
     capture starts. `ines-capture` finds it and removes it with `updateContentFilter`. Trim the first
     ~0.5 s, where it can still appear.
   - a screen-sharing pill in the status area. On macOS 26+ status items are **not separate windows**.
     They're all drawn inside WindowServer's single `Menubar` window, so the pill can only go together
     with the whole bar (`--no-menu-bar` leaves out `Menubar` + `underbelly`). On the notched display the
     pill also pushed Inès's own menu bar title ("Feel Good Inc. · Gorillaz") out of view. If we want that
     title in a shot, capture a still with `screencapture` instead of video, or mock it.
3. **Desktop icons are Finder's.** `--exclude com.apple.finder` drops them, and any personal folders,
   from the capture without changing anyone's desktop. The wallpaper belongs to the Dock and Inès's
   gradient sits over it anyway, so nothing else changes.
4. **Variable frame rate.** SCK only delivers a frame when something changes (174 frames in a 3 s idle
   test at a 60 fps cap). Convert to constant frame rate on export (below).
5. **Screen Recording permission (TCC)** belongs to whatever *launched* the tool (Terminal, VS Code…).
   macOS 15+ asks again periodically. A purpose-built Inès "record demo" feature would ask under Inès's
   own name.
6. **Some windows refuse capture.** Canapé's widgets go through the system Picture in Picture service,
   and those windows come out blank in SCK (`screencapture -l <id>` still gets them). Inès draws into its
   own windows, so SCK sees them. **Never set `sharingType = .none` on Inès's desktop windows** (that's
   `SLSSetWindowSharingState` underneath), or they'd vanish from every recording and from screen sharing.

## 3. WindowServer / loginwindow

- **WindowServer** (`/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer`)
  composites everything, and its own windows show up in `CGWindowListCopyWindowInfo` owned by
  "Window Server": `Menubar`, `underbelly` (the bar's backing), `StatusIndicator`, `Display 1 Backstop`.
  That list is the quickest way to find what to exclude from a capture.
- Inès's desktop windows as SCK sees them: gradient at desktop level (full screen), cover and player
  just above the icon level, plus a larger shadow child window under each widget.
- **loginwindow** owns the lock screen. Inès draws its whole lock screen itself (clock, "Touch ID or Enter
  Password", card, password field) in a SkyLight space above the system's, so a capture of the screen while
  locked shows Inès's version.

### Recording the lock screen (tested 2026-12-05)

- **ScreenCaptureKit is cut off after about 6.5 s of a lock.** The first seconds come through cleanly (the
  lock transition, Inès's clock, card and motion wallpaper, no gaps), then the stream stops with "Failed
  to find any displays or windows to capture".
- **`CGDisplayStream` still works at runtime.** It's obsolete in the SDK but present in CoreGraphics, so
  `dlsym` reaches it (about 56 fps, 2940×1912, '420v' IOSurfaces → HEVC). It's an independent path. Whether
  it survives a lock is what the next take with `record-lock.sh` answers.
- **macOS won't *start* a capture on a locked screen.** Started after the lock, the display stream comes
  back empty and ScreenCaptureKit fails with "user declined TCCs", even though the same app has Screen
  Recording permission. Both must already be running when the lock happens.
- `Tools/capture/record-lock.sh` therefore starts both streams first (frames are discarded), locks the Mac
  after a 3 s countdown, keeps frames from the lock to the unlock, then saves `lock-<time>.mov` (display
  stream, video) and `lock-<time>-sck.mov` (ScreenCaptureKit, video + audio, expected to end ~6.5 s in). It
  prints how many seconds each kept and quits.
- For a scripted demo instead, the preview flags draw the lock UI in an ordinary window:
  `-InesLockPreview YES` (+ `-InesPreviewLyrics YES`, `-InesPreviewPassword YES`). They use stand-in
  tracks, not what's playing.

## 4. SkyLight (private)

- `dlopen` + `dlsym` on `SkyLight.framework`. Inès already uses `SLSSpaceCreate` /
  `SLSSpaceSetAbsoluteLevel` to put its lock overlay in a space at absolute level 400, above the lock
  screen (`SkyLight.swift`).
- Capture-related symbols present on 27.3: `SLSHWCaptureWindowList` / `CGSHWCaptureWindowList`,
  `SLSHWCaptureDesktop`, `SLSCaptureWindowsContentsToRectWithOptions`,
  `SLSGet/SetWindowSharingState`. Window switchers use the HW capture calls to grab windows on other
  spaces. We don't need them: they give stills, not a stream, aren't App Store safe, can break in any
  release, and still need Screen Recording permission.

---

## Export for the web

Takes from 2026-12-05 in `recordings/` (git-ignored). Each is ~99 s, HEVC 2940×1912 ~58 fps + AAC, ~660 MB,
and plays Feel Good Inc. (Demon Days) → On Melancholy Hill (Plastic Beach) → The Less I Know The Better
(Currents) → Levitating (Future Nostalgia) → Kill Bill (SOS), ~18 s each. All five albums have square and tall
motion covers on Apple Music. RAM, Starboy and Espresso don't, so avoid them for demos.

- `ines-home-noicons.mov`: no menu bar, no desktop icons, with audio. **The one to use.**
- `ines-home-clean.mov`: no menu bar, desktop icons visible, with audio.
- `ines-home-full.mov`: with the menu bar (and its recording pill), no audio.
- `ines-home-web.mp4` + `ines-home-poster.jpg`: muted 1920-wide H.264 export of the noicons take.

From an HEVC master:

```sh
# H.264 MP4, constant 30 fps, 1920 wide, muted, for <video autoplay muted loop playsinline>
ffmpeg -ss 0.5 -i ines-home-noicons.mov -an -vf "fps=30,scale=1920:-2" \
  -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p -movflags +faststart ines-home.mp4

# Smaller AV1 WebM for browsers that take it
ffmpeg -ss 0.5 -i ines-home-noicons.mov -an -vf "fps=30,scale=1920:-2" \
  -c:v libsvtav1 -crf 34 -preset 6 ines-home.webm

# Poster frame
ffmpeg -ss 3 -i ines-home-noicons.mov -frames:v 1 -vf "scale=1920:-2" ines-home-poster.jpg

# Crop to one widget, e.g. the cover, from its window bounds in points ×2
ffmpeg -i ines-home-noicons.mov -vf "crop=W:H:X:Y" …
```

**Before publishing:** the takes contain real album artwork and, in the `--audio` take, the songs
themselves. Ship the site muted (`-an`), and check whether album covers of real releases are OK to show
in marketing, or record with artwork we have rights to.
