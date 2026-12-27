# Privacy

## App Privacy answers

**Do you or your third-party partners collect data from this app?** No, so the
label is "Data Not Collected".

Why, from the code:

- There are no analytics, ads, crash reporters or third-party SDKs.
- The only connection the app opens is to the receiver the user enters
  (`OwrxKit/Sources/OwrxKit/Session.swift`). The developer gets nothing from it.
- Settings stay in UserDefaults, magic keys in the Keychain, and recordings in
  the app's Documents folder.
- Tapping a map button opens Apple Maps with that message's position.

`OwrxRemote/PrivacyInfo.xcprivacy` declares the APIs that need a reason:

| API | Reason | Use |
|---|---|---|
| User defaults | CA92.1 | The app's own settings |
| File timestamps | C617.1 | Dates in the Recordings list |
| System boot time | 35F9.1 | Time between messages and profile switches |

## Draft privacy policy

The published policy is at <https://jeffreyrandow.org/projects/openwebrx-remote-ios/>.
Its wording differs from this earlier draft.

> **OWRX+ Remote privacy policy**
>
> Effective TODO
>
> OWRX+ Remote does not collect, sell or share personal data. It has no
> accounts, ads, analytics or tracking.
>
> **On your device.** The app keeps your settings, saved receivers, presets and
> recordings on your device. Receiver keys are kept in the Keychain. Your device
> backups may include this data. Decoded messages and logs are kept only until
> you close the app, unless you export them.
>
> **Receivers you connect to.** The app connects directly to the receiver whose
> address you enter. Like any server, it sees your IP address, and it receives
> what you tune to and, when you change its profile, the key you saved for it.
> Receivers are run by other people, and their own practices apply. Unless you
> use an https:// address, the connection is not encrypted.
>
> **Apple Maps.** If you tap the map button on a message, the position in that
> message opens in Apple Maps.
>
> **Contact.** TODO
