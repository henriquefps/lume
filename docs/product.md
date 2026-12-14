# Lume

Lume is a personal macOS app for playing a console on the Mac screen. An Xbox goes into an HDMI capture
card connected to the Mac; Lume shows the card's picture and plays its sound with as little delay as it
can, in a window or in full screen. Its window is what the Openlive helper shares to stream the game
(ScreenCaptureKit window capture plus that app's sound), so nothing in Openlive changes for it.

## Features

1. **Viewer.** Picks the capture device and its format (resolution and frame rate, default the best
   1080p, which on the card is 1920 x 1080 at 120 fps) and remembers both. When the chosen card is
   unplugged it shows "Waiting for the capture card" and reconnects when it comes back; it never swaps
   to another camera on its own. Each frame is shown as it arrives, aspect fit with black bars. The
   controls, the window buttons and the pointer hide after 2.5 s without pointer movement, so the
   shared window shows only the game.
2. **Window and full screen.** A normal window whose picture fills it edge to edge (transparent title
   bar, aspect ratio locked to the source), View › Actual size (Command-1) for one source pixel per
   screen pixel (1920 x 1080 pixels, divided by the screen's backing scale in points), and native full
   screen (double-click the picture or the control bar button).
3. **Sound.** The card's audio input plays on the output the owner picks (default: system output) with
   its own volume and mute.
4. **Replay buffer.** A toggle and a window of 1 to 30 minutes (default 5). While on, Lume encodes the
   picture and sound continuously (hardware HEVC, AAC) into ~2 s segments on disk and drops the oldest
   beyond the window. Save clip saves the last 30 s, 1, 2 or 5 minutes or the whole buffer (never more
   than is buffered) to `~/Movies/Lume/<yyyy-MM-dd HH.mm.ss>.mp4`, remuxed without re-encoding, with a
   short confirmation. A global shortcut (default Control-Option-Command-S, configurable) saves the
   default length (1 minute); the Clip menu, the control bar and the menu bar item offer every length.
5. **Library.** A Library button in the control bar, Clip › Library… (Shift-Command-L) and the menu
   bar item open a window listing the clips in `~/Movies/Lume` and the screenshots in
   `~/Pictures/Lume`, newest first, with a thumbnail, date and time, duration (clips) and size, plus
   the total of what is listed. A filter (All, Clips, Screenshots) narrows the list. It follows the folder, so files added or removed
   in Finder show up. A clip plays inside the app (AVKit player, with scrubbing); a screenshot shows as a picture.
   Show in Finder, Keep (a pin that protects a clip from the automatic cleanup) and Move to Trash (with
   a confirmation) work on one item or several. The "saved" confirmation of a clip or a screenshot has
   a Show button that opens the library on it.
6. **Screenshot.** A Screenshot button in the control bar, Clip › Take screenshot and the menu bar item
   (global shortcut default Control-Option-Command-P, configurable in Settings › Shortcuts) save the
   current frame at the source's full resolution (1920 x 1080 for a 1080p format) as
   `~/Pictures/Lume/<yyyy-MM-dd HH.mm.ss>.png` and copy the image to the clipboard. It is the capture
   card's frame, so it has no controls and no black bars. Two in the same second get a " 2", " 3" suffix.
7. **Automatic cleanup** (Settings › Automatic cleanup, off by default): delete clips older than N days
   and/or keep the folder under N GB, oldest first. It deletes permanently (the point is to free disk),
   runs on launch and after each saved clip, and never touches kept clips, screenshots or files that are
   not marked as Lume clips.
8. **Settings.** Picture, Sound, Replay buffer, Shortcuts and Automatic cleanup screens (hfps settings pattern: a list of
   screens, each control saying what it changes). UI in English and pt-BR.

## The card

ezcap GameLink Neo Pro: UVC, no driver. Video and audio are separate devices; the audio input has the
same name as the video device, which is how Lume pairs them by default.

| Resolution | Pixel formats | Frame rates |
| --- | --- | --- |
| 3840 x 2160 | 420v | 30, 25 |
| 2560 x 1440 | 420v (yuvs up to 50) | 60, 50, 30, 25 |
| 2560 x 1080 | 420v, yuvs | 60, 50, 30, 25 |
| 1920 x 1080 | 420v | 120, 60, 50, 30, 25, 20, 15, 10, 5 |
| 1920 x 1080 | yuvs | 60 and below |
| 1360 x 768, 1280 x 1024, 1280 x 720, 1024 x 768, 800 x 600, 720 x 576, 720 x 480 | 420v and/or yuvs | 60, 50, 30, 25 |

Lume prefers the 420v (4:2:0 video range) variant of a format: it goes to the screen and to the encoder
without conversion.

## Decisions

- **Rendering.** `AVCaptureVideoDataOutput` (420v, native size, late frames discarded) feeds an
  `AVSampleBufferDisplayLayer` whose control timebase runs on the host clock, the clock capture stamps
  frames with. Every frame is due the moment it is enqueued, so it shows on the next screen refresh and
  nothing queues. Capture sample buffers are never mutated (the capture graph shares them; marking them
  "display immediately" crashed it).
- **Sound monitoring** uses `AVCaptureAudioPreviewOutput` (output device UID, volume). It plays inside
  Lume's process, so ScreenCaptureKit's per-app audio captures it with the window. Mute and volume
  therefore also apply to what a stream hears; clips always record the input at full level.
- **Replay buffer.** `AVAssetWriter` with the `mpeg4AppleHLS` profile writes fragmented MP4 segments
  (2 s, key frame every second, HEVC average bit rate 0.08 bits per pixel per frame, about 20 Mbit/s at
  1080p120, 1440p60 and 4K30; AAC 192 kbit/s). Segments live in
  `~/Library/Caches/dev.hfps.lume/Replay/<run>/`, never in memory. A clip is the init segment plus the
  newest segments, concatenated (a valid fragmented MP4) and remuxed by `AVAssetExportSession`
  passthrough into a regular MP4 that starts at zero. Clip lengths round up to whole segments (about
  2 s), and the segment still being written is not in the clip.
- **Cleanup and disk.** The replay folder is deleted on launch (leftovers of a crash or forced quit), on
  quit, when the buffer is turned off and when the format changes (segments of different formats cannot
  be joined without re-encoding, so the buffer starts over). The buffer stops itself when less than 2 GB
  is free on the disk.
- **Screenshot.** The next frame the capture delivers after the request (one-shot hook in `MediaPipe`,
  no buffer is held between frames) is rendered by Core Image to sRGB PNG off the media queue, written
  atomically, tagged `dev.hfps.lume.clip` like clips, and put on the pasteboard as PNG. The cleanup
  skips every `.png`, and a screenshot's size does not count toward its size limit.
- **Which clips are Lume's.** A saved clip gets the extended attribute `dev.hfps.lume.clip`, and a
  kept clip `dev.hfps.lume.keep`. Attributes stay with the file when it is renamed in Finder. Only
  marked, unkept clips are ever deleted automatically. Clips saved before the library existed are not
  marked, so they are never cleaned up. Clips are exported to a temporary file and moved in when they
  are complete, so the library never lists a half-written clip.
- **Library player** is AVKit's `AVPlayerView`. AVKit is linked explicitly in `Package.swift`, because
  autolinking from the static library missed it in the Xcode app.
- **Shortcuts.** Carbon hot keys (save clip, screenshot): global, no Accessibility permission, one
  event handler dispatching by hot key id. Each needs Control, Option or Command (function keys may
  stand alone).
- **Confirmation** is a small panel at the top of the screen, outside the viewer window, so the stream
  never shows it; it also shows over full screen.
- **Window.** Closing the viewer quits Lume (the buffer and the sound stop with it). Not sandboxed (clips
  go to `~/Movies/Lume`); hardened runtime with the camera and audio-input entitlements. Signed with the
  owner's Developer ID so the camera and microphone permission survives rebuilds.
- **App icon:** concept A, viewfinder corners around a gamepad, a white glyph on the hfps blue tile
  `#2063b0`. Sources in `scripts/`: `glyph.designer.json` (the Designer project) and `glyph.svg`
  exported from it, `glyph-small.svg` (thicker corners, a pad with only the cross and one button, for
  16-48 px) and `glyph-menubar.svg` (the small glyph in an 18 pt box). `scripts/build-icons.sh` rebuilds
  `Packaging/AppIcon.icon` (Icon Composer, macOS 26), `Packaging/Assets.xcassets/AppIcon.appiconset`
  (macOS 14/15), the menu bar template in `Sources/LumeCore/Resources/MenuBar` and `docs/img`. Keylines:
  glyph 0.60 T, ink 11.6 %, corner strokes 0.055 T.

## Measured (Mac mini, 3440 x 1440 at 175 Hz, macOS 26, Xbox in a game, 2026-12-14)

| What | Result |
| --- | --- |
| Frames delivered by the card at 1920 x 1080 "120 fps" | 109 fps average over 60 s of gameplay (96 to 117 per second), 0 dropped by Lume; 113 to 117 fps on the dashboard |
| Capture to screen hand-off (frame timestamp to enqueue) | 14 ms average on the dashboard, 16 ms in game, worst 39 ms; the screen adds up to one refresh (5.7 ms at 175 Hz) |
| Window as ScreenCaptureKit sees it | listed as shareable; at actual size 1920 x 1080 px at about 102 fps (window capture skips unchanged frames); full screen 3440 x 1440 px at 114 fps |
| Lume's sound in a per-app ScreenCaptureKit capture | captured (test signal through a loopback input: peak -15 dBFS) |
| Disk use of the buffer at 1080p120 in game | 136 MB per minute (about 18 Mbit/s); 5 min about 680 MB, 30 min about 4 GB |
| Whole-buffer clip, 1 min window | 60.0 s, HEVC 1920 x 1080 at 110 fps average, AAC 48 kHz stereo, 135 MB |
| Lume while buffering | about 10 % CPU, 224 MB memory footprint |

Glass-to-glass delay was not measured (it needs a camera filming both screens).

## Known limits

- Audio and picture are not aligned by timestamps: both play as they arrive. Not measured; if the sound
  feels early or late, an offset setting is the next step.
- In windowed mode macOS rounds the window's corners, so a shared window loses a few pixels at each
  corner; full screen has none.
- With a tiling window manager (AeroSpace on the owner's Mac) the window is tiled, which undoes Actual
  size. Float it with a rule in `~/.aerospace.toml`:
  `[[on-window-detected]] if.app-id = 'dev.hfps.lume' run = 'layout floating'`.

## Screenshots

Viewer with the controls showing ([dark](screenshots/viewer-dark.png), [light](screenshots/viewer-light.png)),
waiting for the card in pt-BR ([waiting-pt-br](screenshots/waiting-pt-br.png)), settings:
[picture](screenshots/settings-picture.png), [sound](screenshots/settings-sound.png),
[replay buffer](screenshots/settings-replay.png), [shortcut](screenshots/settings-shortcut.png),
[automatic cleanup](screenshots/settings-cleanup.png). Library: [one clip](screenshots/library-clip.png),
[several clips](screenshots/library-several.png), [Move to Trash](screenshots/library-trash.png),
[Clips button](screenshots/viewer-clips-button.png), [a screenshot](screenshots/library-screenshot.png),
[Screenshots filter](screenshots/library-screenshot-filter.png). Control bar with the Screenshot button
([viewer](screenshots/viewer-screenshot-button.png)).
Icon: [review sheet](screenshots/icon-sheet.png), [Finder](screenshots/icon-finder.png),
[as macOS draws it, light and dark](screenshots/icon-light-dark.png), [menu bar](screenshots/icon-menubar.png).
