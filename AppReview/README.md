# App Review package

For submitting OpenWebRX Remote 1.0 (build 1) to the App Store.

| File | Use |
|---|---|
| [metadata.md](metadata.md) | Text for the App Store page |
| [review-notes.md](review-notes.md) | Text for App Review Information > Notes |
| [privacy.md](privacy.md) | App Privacy answers and a draft privacy policy |
| [compliance.md](compliance.md) | Export compliance, permissions and age rating |
| [screenshots/](screenshots) | One folder per display size |

## Before you submit

These need you; the package can't settle them.

- [ ] **A receiver the reviewer can reach.** The app has no built-in receivers
      or demo mode, so without one a reviewer sees an empty app. Guideline 2.1
      asks for whatever is needed to review it. Use your own receiver, or one
      whose owner agrees, that is reachable from the internet and stays up
      during review. Then fill in `review-notes.md`.
- [ ] **A privacy policy, online and linked in the app.** Guideline 5.1.1(i)
      asks for a link both in App Store Connect and inside the app. **The app
      has no such link yet.** Publish the draft in `privacy.md`, then add the
      link to Settings.
- [ ] **A support URL** with a way to contact you (guideline 1.5).
- [ ] **The name.** The icon's label is "OpenWebRX", another project's name, and
      guideline 5.2.1 covers names used without permission. Ask the OpenWebRX
      and OpenWebRX+ developers, or change `CFBundleDisplayName` in
      `project.yml` and the name in `metadata.md`.
- [ ] **Review contact.** Name, phone and email, in App Store Connect only.
- [ ] **Test on a device** with a Release build: background audio, the Live
      Activity, and the local network prompt. The screenshots only exercised a
      Debug build in the simulator.

## Screenshots

| Folder | App Store Connect display | Pixels |
|---|---|---|
| `iphone-large` | iPhone, Dynamic Island (large) | 1320 × 2868 |
| `iphone-medium` | iPhone, Dynamic Island (medium) | 1206 × 2622 |
| `iphone-duo-inner` | iPhone Duo (inner display) | 2853 × 2007 |
| `iphone-duo-outer` | iPhone Duo (outer display) | 1398 × 2034 |
| `ipad-13` | iPad 13" | 2752 × 2064 |

Sizes are from Apple's [screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications/),
read on December 24, 2026. The page says iPhone Duo screenshots become required
in April 2027 for apps built with the iOS 27.1 SDK or later.

They show the real app connected to `tools/demo_receiver.py`. Its stations,
callsigns, aircraft and cover art are invented. To take them again:

```sh
tools/screenshots.sh                  # every size
tools/screenshots.sh "iPhone Duo"     # one device
```

## Upload

```sh
xcodegen generate
xcodebuild archive -project OwrxRemote.xcodeproj -scheme OwrxRemote \
    -destination "generic/platform=iOS" -archivePath build/OwrxRemote.xcarchive
open build/OwrxRemote.xcarchive       # Organizer: Validate, then Distribute
```

Raise `CURRENT_PROJECT_VERSION` for both the app and the widgets in
`project.yml` before each further upload.
