# OWRX+ Remote for iOS

**[Download on the App Store](https://apps.apple.com/us/app/owrx-remote/id6851023848)** (free, needs iOS or iPadOS 27.1)

A native SwiftUI client for OpenWebRX+ receivers: tune, listen, record and
watch the waterfall. The layout is designed for the iPhone Duo's inner display
unfolded, and also runs half-folded, on the cover screen, and on iPhone and iPad.

It is the iOS companion to the desktop OpenWebRX client, with the look of
KiwiSDR Remote. It leaves out rigctld, the HTTP API, the `ctl` command line and
virtual audio cables.

This is an independent app, not part of the OpenWebRX or OpenWebRX+ projects. It
was called OpenWebRX Remote before its release.

![Tuned to a weather channel on the iPhone Duo's inner display](docs/screenshots/duo-listen.jpg)

| HD Radio | Digital voice | Aircraft messages | Mesh messages |
|---|---|---|---|
| ![HD Radio with song art](docs/screenshots/iphone-hd-radio.jpg) | ![DMR callers and call log](docs/screenshots/iphone-digital-voice.jpg) | ![ACARS messages](docs/screenshots/iphone-aircraft.jpg) | ![Meshtastic messages](docs/screenshots/iphone-mesh.jpg) |

The pictures show the demo receiver below; its stations and callsigns are invented.

## Features

- Connects over `ws://` or `wss://`, reconnects by itself, and saves receivers.
  Magic keys are kept in the Keychain.
- AM, SAM, LSB, USB, CW, NFM, WFM, stereo FM (BCFM) with RDS, HD Radio with
  program selection, song art and station logos, and whichever digital voice
  modes the receiver offers (DMR, YSF, D-STAR, NXDN, P25, M17).
- Switches profile when you tune outside the current one, with a limit on how
  often, so the receiver doesn't ban the client.
- Waterfall with tap to tune, zoom, bookmarks and a passband marker.
- Quick Tune presets, with `quicktune.txt` import and export.
- A digital voice call log and a log of APRS, ACARS, VDL2, Meshtastic and
  MeshCore (Public and hashtag channels) messages, both with CSV export.
- Squelch with Auto, noise reduction on the receiver, and bandpass and notch
  filters on the device.
- WAV and M4A recording. A new file starts when the audio format changes.
- Background audio, Now Playing, a Live Activity and 11 themes.

HD Radio usually needs 10 to 30 seconds to sync before there is any sound.
Weak stations may never sync.

## Use

1. Tap Connect and enter a receiver's address, such as `192.168.1.50:8073`. Use
   `https://` for one behind a secure proxy.
2. If the receiver protects profile changes, enter its magic key in Settings,
   under Advanced.
3. Tap the waterfall, a preset or the frequency to tune.

The app doesn't include a list of receivers. Changing profile affects everyone
listening to the same SDR.

## Layout

```
OwrxKit/            Swift package: protocol, tuning engine, audio decoder, owrx-probe tool, tests
OwrxRemote/         The app
OwrxRemoteWidgets/  Live Activity extension
OwrxRemoteUITests/  Takes the screenshots
Shared/             Live Activity attributes used by both
tools/              Demo receiver and screenshot scripts
AppReview/          App Store text, review notes, privacy answers, screenshots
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

Debug builds of the app can connect at launch with
`-OwrxAddress host:8073 -OwrxFrequency 162.55 -OwrxMode nfm`.

### Demo receiver

`tools/demo_receiver.py` pretends to be an OpenWebRX+ receiver, with a waterfall,
HD Radio, DMR, APRS, ACARS and Meshtastic. It needs only Python 3. In the
simulator, connect to `127.0.0.1:8073`. For a device on your network, add
`--host 0.0.0.0` and connect to your Mac's address.

```sh
python3 tools/demo_receiver.py --tone    # without --tone, the audio is silent
```

### Screenshots

`tools/screenshots.sh` runs the app against the demo receiver in temporary
simulators and writes every App Store size to `AppReview/screenshots`.

## Release

See [CHANGELOG.md](CHANGELOG.md) for changes and [AppReview](AppReview/README.md)
for the App Store text, review notes and what is still open.

## License

[MIT](LICENSE)
