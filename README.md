# KinetoiOS

Native iOS client for Jellyfin, built with SwiftUI and MPVUI. This project is independent of the Kineto desktop app (which targets Windows and macOS); it shares no web view layer.

## Features

- Connect to a Jellyfin server and browse libraries.
- Direct-play media through MPVUI with server-authoritative resume.
- Report playback start, progress, and stop back to Jellyfin.

## Requirements

- iOS 27.2 or later (deployment target for all targets).
- An Apple silicon Mac with Xcode 27.2 or later (Swift 6.4.2) for local builds.
  Xcode 27 does not install or run on Intel Macs, and Xcode 26.6 cannot build the
  iOS 27.2 target.
- XcodeGen (`brew install xcodegen`).
- A Jellyfin 12.x server.

## Build

For local development on an Apple silicon Mac:

```sh
brew install xcodegen
xcodegen generate --spec project.yml
open KinetoiOS.xcodeproj
```

Release builds are produced by CI on a GitHub-hosted `xcode-27` runner (Xcode
27.2) as an unsigned IPA and sideloaded with a free Apple ID:

1. Push to `main` (or dispatch the `iOS build (unsigned IPA for sideload)` workflow).
2. Download the `kinetoios-unsigned-ipa` artifact.
3. Open the IPA in Sideloadly, sign with a free Apple ID, and install on the device.
   Free accounts re-sign every 7 days; Sideloadly's refresh daemon handles this.

## License

MIT
