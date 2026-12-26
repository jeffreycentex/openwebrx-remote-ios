# Notes for App Review

Paste the block into App Review Information > Notes (limit 4000 bytes) after
replacing each `TODO`. The app has no login, so leave "Sign-in required" off.

```
WHAT THE APP DOES
OpenWebRX Remote is a client for OpenWebRX+, open-source software that people run to share a radio receiver over the network. The app plays the audio and shows the spectrum the receiver sends. It only receives; it can't transmit.

The app has no account and no servers of its own. It connects only to the address the user enters.

TEST RECEIVER
Address: TODO
Magic key: none needed
More public receivers: https://www.receiverbook.de
It will stay online during review.

HOW TO TEST
1. Tap Connect. Settings opens because no address is set yet.
2. Enter the address above, then tap Connect. Allow local network access if asked.
3. The dot turns green, audio starts, and the waterfall scrolls.
4. Tap a signal in the waterfall, or a Quick Tune preset, to tune. If the receiver has no profile for that frequency, the app says so.
5. Tap Record, wait a few seconds, and tap the button again. The list button at the top right opens Recordings.
6. Lock the device: audio continues, with Now Playing controls and a Live Activity.

HD Radio is silent for 10 to 30 seconds while the receiver syncs. That is normal.

BACKGROUND AUDIO
The audio background mode keeps the live radio audio playing when the app is not in front, like any internet radio app. The app does not use the microphone.

LOCAL NETWORK
Many receivers are on the user's own network, often a Raspberry Pi at home.

APP TRANSPORT SECURITY (NSAllowsArbitraryLoads)
Users enter the address of their own receiver. OpenWebRX+ serves plain ws:// by default, on home networks and public addresses that can't be known in advance, so domain exceptions aren't possible. The app uses wss:// when the user enters an https:// address.

ENCRYPTION
Only Apple's own implementations: TLS for wss://, and CryptoKit and CommonCrypto to read MeshCore channel messages.

SCREENSHOTS
They show the app connected to a demo receiver with invented stations, callsigns and messages.
```
