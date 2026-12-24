# OpenWebRX Remote for iOS

A native SwiftUI client for OpenWebRX+ receivers: tune, listen, record and
watch the waterfall. The layout is designed for the iPhone Duo's inner display
unfolded, and also runs half-folded, on the cover screen, and on iPhone and iPad.

It is the iOS companion to the desktop OpenWebRX client, with the look of
KiwiSDR Remote. It leaves out rigctld, the HTTP API, the `ctl` command line and
virtual audio cables.

## Features

- Connects over `ws://` or `wss://`, reconnects by itself, and saves receivers.
  Magic keys are kept in the Keychain.
- AM, SAM, LSB, USB, CW, NFM, WFM, stereo FM (BCFM) with RDS, HD Radio with
  program selection, song art and station logos, and whichever digital voice modes the receiver offers.
- Switches profile when you tune outside the current one, with a limit on how
  often, so the receiver doesn't ban the client.
- Waterfall with tap to tune, zoom, bookmarks and a passband marker.
- Quick Tune presets, a digital voice call log and a log of APRS, ACARS, VDL2,
  Meshtastic and MeshCore (Public and hashtag channels) messages, both with CSV export.
- Squelch with Auto, noise reduction on the receiver, and bandpass and notch
  filters on the device.
- WAV and M4A recording. A new file starts when the audio format changes.
- Background audio, Now Playing, a Live Activity and 11 themes.

HD Radio usually needs 10 to 30 seconds to sync before there is any sound.
Weak stations may never sync.

## Layout

```
OwrxKit/            Swift package: protocol, tuning engine, audio decoder, owrx-probe tool, tests
OwrxRemote/         The app
OwrxRemoteWidgets/  Live Activity extension
Shared/             Live Activity attributes used by both
project.yml         XcodeGen specification
```

## Build

Needs Xcode 27.3 and XcodeGen. The app is built with the iOS 27.3 SDK and runs
on iOS 27.1 or later.

```sh
brew install xcodegen
xcodegen generate
open OwrxRemote.xcodeproj
```

To run on a device, set `DEVELOPMENT_TEAM` in `project.yml` for both targets and
generate the project again.

## Test

```sh
cd OwrxKit
swift test
```

`owrx-probe` checks a live receiver without the app. This listens to 162.55 MHz
for 20 seconds. Set `OWRX_KEY` in the environment if the receiver needs a key.

```sh
swift run owrx-probe host:8073 162.55 nfm 20
```

Changing profile affects everyone listening to the same SDR.

Debug builds of the app can connect at launch with
`-OwrxAddress host:8073 -OwrxFrequency 162.55 -OwrxMode nfm`.
