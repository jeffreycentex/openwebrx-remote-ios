# Changelog

All notable changes to OpenWebRX Remote for iOS. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

Version 1.0 (build 1) in `project.yml`; nothing has been released yet.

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
- Privacy manifest: no tracking, no data collection.
- `owrx-probe`, which checks a receiver from the command line.
- `tools/demo_receiver.py`, a pretend receiver, and `tools/screenshots.sh`,
  which takes the App Store screenshots with it.
