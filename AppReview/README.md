# App Review package

OWRX+ Remote 1.0 has been on the [App Store](https://apps.apple.com/us/app/owrx-remote/id6851023848)
since December 26, 2026. These files are for the next submission.

| File | Use |
|---|---|
| [metadata.md](metadata.md) | Text for the App Store page |
| [review-notes.md](review-notes.md) | Text for App Review Information > Notes |
| [privacy.md](privacy.md) | App Privacy answers and a draft privacy policy |
| [compliance.md](compliance.md) | Export compliance, permissions and age rating |
| [screenshots/](screenshots) | One folder per display size |

## Before the next submission

- [ ] **The old name.** The store name is now OWRX+ Remote, but
      `CFBundleDisplayName` in `project.yml` (app and widgets) is still
      "OpenWebRX", and other app text uses the old name too.
- [ ] **A privacy policy link in the app.** Guideline 5.1.1(i) asks for one
      inside the app as well as in App Store Connect. The policy is online, but
      Settings doesn't link to it yet.
- [ ] **A receiver the reviewer can reach**, online during review. Fill in its
      address in `review-notes.md`.
- [ ] **Test on a device** with a Release build: background audio, the Live
      Activity, and the local network prompt.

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
