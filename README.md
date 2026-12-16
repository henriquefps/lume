<img src="docs/img/icon.svg" alt="" width="96" height="96">

# Lume

Play your console on your Mac through a UVC capture card: low delay, its sound, and a replay buffer that saves clips of what just happened.

![Lume showing a capture card with its control bar](docs/screenshots/viewer-xbox-home.png)

## Features

- Low-delay viewer in a window or full screen; the picture fills the window and the controls hide when you stop moving the pointer.
- Plays the card's sound on the output you choose, with its own volume and mute.
- Replay buffer: encodes continuously to disk (hardware HEVC) and saves the last 30 seconds to the whole buffer as an MP4, without re-encoding.
- Screenshots at the source's full resolution, saved as PNG and copied to the clipboard.
- Library window to play, keep, reveal and trash clips and screenshots, with an optional automatic cleanup of old clips.
- English and Brazilian Portuguese.

![Library](docs/screenshots/library-screenshot-filter.png)

![Settings](docs/screenshots/settings-replay.png)

## Requirements

- macOS 14 or later.
- A UVC capture card, no driver needed. Tested with the ezcap GameLink Neo Pro: 1080p120, 1440p60 and 4K30.

## Download

Get `Lume-<version>.zip` from the [latest release](https://github.com/henriquefps/lume/releases/latest), unzip it and move `Lume.app` to Applications. It is signed with a Developer ID and notarized by Apple. On first launch, allow Camera and Microphone.

## Build from source

You need Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
scripts/run.sh
```

This generates the Xcode project, builds `Lume.app` and opens it. `project.yml` signs with the author's Developer ID; set your own `CODE_SIGN_IDENTITY` and `DEVELOPMENT_TEAM` there first. On first launch, allow Camera and Microphone.

`swift build` and `swift test` work for day-to-day development.

`NOTARY_PROFILE=<keychain profile> scripts/release.sh` builds Release, notarizes, staples and writes `build/Lume-<version>.zip` (create the profile with `xcrun notarytool store-credentials`).

## Shortcuts and files

| Action | Shortcut |
| --- | --- |
| Save clip (default: last minute) | Control-Option-Command-S (global, configurable) |
| Screenshot | Control-Option-Command-P (global, configurable) |
| Library | Shift-Command-L |
| Actual size | Command-1 |

- Clips: `~/Movies/Lume`
- Screenshots: `~/Pictures/Lume`

## Streaming

Lume's window can be shared by any window-capture tool (OBS, the [Openlive](https://github.com/henriquefps/openlive) helper) together with its sound. The controls hide while idle, so the stream shows only the game.

## Details

See [docs/product.md](docs/product.md) for features, decisions and measured numbers.

## Credits

- [Inter](https://rsms.me/inter/) (SIL Open Font License; the license is in `Sources/LumeCore/Resources/Fonts`).
- [Phosphor icons](https://phosphoricons.com) (MIT).

## License

[MIT](LICENSE)
