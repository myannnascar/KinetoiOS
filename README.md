# KinetoiOS

Native iOS client for Jellyfin, built with SwiftUI and MPVUI. This project is independent of the Kineto desktop app (which targets Windows and macOS); it shares no web view layer.

## Features

- Connect to a Jellyfin server and browse libraries.
- Direct-play media through MPVUI with server-authoritative resume.
- Report playback start, progress, and stop back to Jellyfin.

## Requirements

- macOS 26.2 or later on any Mac (Intel supported).
- Xcode 26.6 or later (Swift 6.3).
- XcodeGen (`brew install xcodegen`).
- A Jellyfin 12.x server.

## Build

For local development on a Mac:

```sh
brew install xcodegen
xcodegen generate --spec project.yml
open KinetoiOS.xcodeproj
```

Since this app installs on iOS 27 devices but the development Mac may be Intel
(Xcode 27 requires Apple silicon), the release build is produced by CI as an
unsigned IPA and sideloaded with a free Apple ID:

1. Push to `main`/`master` (or dispatch the `iOS build (unsigned IPA for sideload)` workflow).
2. Download the `kinetoios-unsigned-ipa` artifact.
3. Open the IPA in Sideloadly, sign with a free Apple ID, and install on the device.
   Free accounts re-sign every 7 days; Sideloadly's refresh daemon handles this.

## License

MIT
