# Changelog

All notable changes to OWRX+ Remote for iOS. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

Version 1.0.1 in `project.yml`, not submitted yet.

### Added

- Link to the privacy policy and support page in Settings.
- Privacy manifest: no tracking, no data collection.
- `tools/demo_receiver.py`, a pretend receiver, and `tools/screenshots.sh`,
  which takes the App Store screenshots with it.
- `tools/kiwi_blacklist.py` and `tools/kiwi_blacklist_firewall.py`, which apply
  the KiwiSDR blacklist to an OpenWebRX+ server.

### Changed

- The app and its Live Activity are named OWRX+ Remote, like the App Store page.
- The magic key is at the bottom of Settings, under Advanced, and marked
  optional. Saved keys still work.

### Fixed

- Dragging up or down on the waterfall scrolls the page.

## [1.0] - 2026-12-26

First release, on the [App Store](https://apps.apple.com/us/app/owrx-remote/id6851023848)
as OWRX+ Remote.

### Added

- Connects to OpenWebRX+ receivers over `ws://` or `wss://`, reconnects by
  itself, and saves receivers. Magic keys are kept in the Keychain.
- AM, SAM, LSB, USB, CW, NFM, WFM, stereo FM with RDS, HD Radio, and the digital
  voice modes the receiver offers: DMR, YSF, D-STAR, NXDN, P25 and M17.
- HD Radio program selection, with song art and station logos, also in Now
  Playing.
- APRS, ACARS, VDL2, Meshtastic and MeshCore messages, with channel buttons, a
  shared log, map links and CSV export. MeshCore reads announcements, Public and
  an editable list of hashtag channels.
- Tapping a receiver bookmark starts the matching decoder.
- Switches profile when you tune outside the current one, or when a decoder's
  channel is at its edge, with a limit on how often.
- Waterfall with tap to tune, pan, zoom, bookmarks, presets and a passband marker.
- Quick Tune presets for NOAA Weather Radio and FRS/GMRS, with editing and
  `quicktune.txt` import and export.
- Digital voice call log with CSV export.
- Squelch with Auto, noise reduction on the receiver, and bandpass and notch
  filters on the device.
- WAV and M4A recording, with playback and sharing in the app and in Files.
- Background audio, Now Playing controls and a Live Activity.
- Side-by-side layout for the iPhone Duo's inner display and iPad, one column on
  iPhone and the Duo's cover display, and 11 themes.
- `owrx-probe`, which checks a receiver from the command line.
