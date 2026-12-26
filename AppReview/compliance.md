# Compliance answers

Suggested answers based on the code. You make the declarations, so check them.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false` in `project.yml`, so App Store Connect
doesn't ask at each upload. The app contains no encryption code of its own:

- TLS through URLSession, for `wss://`.
- SHA-256 and HMAC (CryptoKit) and AES decryption (CommonCrypto), to read
  MeshCore's Public and hashtag channels. The Public key is published, and a
  hashtag channel's key comes from its name. The app never encrypts messages.

## Permissions and capabilities

| Item | Why |
|---|---|
| Background mode: audio | Live radio keeps playing |
| `NSLocalNetworkUsageDescription` | Receivers on the user's network |
| `NSAllowsArbitraryLoads` | Receivers use plain `ws://` at addresses the user enters |
| `NSSupportsLiveActivities` | Frequency, signal and recording on the Lock Screen |
| `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace` | Recordings in Files |

The app does not ask for the microphone, location, contacts, photos,
notifications or tracking.

## Age rating

The app itself has no objectionable content, but it plays live radio and shows
messages from strangers, over the air, and nobody filters them. Mention that
wherever the questionnaire asks about unfiltered or user-generated content.

## Content rights

The app shows third-party content: broadcasts, and song art and logos sent by HD
Radio stations. It comes from the receiver the user chose; the app includes none
of it. App Store Connect asks whether you have the rights to such content.

Some places restrict listening to certain transmissions, or sharing what was
heard. That depends on the user's location and receiver.
