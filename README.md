# LiveSub

Live bilingual captions for any audio playing on an iPhone or iPad, in a floating window over apps such as Twitch. The spoken language is on top and the translation below: English to Simplified Chinese, or Chinese to English.

Speech recognition and translation both run on the device. No audio is uploaded and no API key is needed.

> Status: early prototype. The first build ran on an iPad with an A14 chip. Long sessions and iPhone are not tested yet.

## How it works

```mermaid
flowchart LR
    A[Twitch or any app] -->|system audio| B[Broadcast extension<br/>mono 16 kHz PCM]
    B -->|TCP on 127.0.0.1| C[LiveSub app]
    C --> D[SpeechTranscriber<br/>English or Chinese]
    D --> E[TranslationSession<br/>the other language]
    D --> F[Picture in Picture window]
    E --> F
```

| Problem | Approach |
| --- | --- |
| iOS apps cannot listen to each other | A ReplayKit broadcast extension receives system audio. Video frames are discarded. |
| The extension has a memory limit of about 50 MB | It only converts audio. The app does the recognition. |
| Re-signing tools may rewrite App Groups | The two processes talk over a loopback socket, which needs no entitlement. |
| Apps cannot draw over other apps | Captions are drawn into video frames and shown with Picture in Picture. |
| Live text changes many times a second | A scheduler translates the newest text at most every 0.4 s, and finished phrases straight away. |

### Security notes

- The listener is bound to `127.0.0.1`, so other devices cannot connect. It is open only while captions may be needed.
- **Known weakness:** the link between the extension and the app has no authentication yet. Another app on the same device could inject fake audio. If it takes the port before LiveSub does, it could also receive the audio being captured. LiveSub shows a warning when it finds the port taken.
- Input from the link is limited in size and rate, and is cleaned before it reaches the log.
- The debug log holds events and timings. LiveSub does not write caption text to it.

The full [security and privacy review](docs/security-review.md) covers the data flow, the threats and what has not been tested.

## Requirements

- iOS or iPadOS 26.4 or later, on a device that supports Apple's on-device `SpeechTranscriber`
- High-quality translation also needs Apple Intelligence. The default fast mode does not.

## Build and install from Windows

No Mac is needed. GitHub Actions builds an unsigned `LiveSub.ipa`.

1. Open the latest successful run under **Actions** and download `LiveSub.ipa`.
2. Connect the phone by cable and open the file in [Sideloadly](https://sideloadly.io). Keep app extensions enabled, because the audio capture is one.
3. Sign in with an Apple ID and install. With a free account the app must be reinstalled every 7 days. The top right corner shows how many days are left.
4. On the phone, turn on **Settings > Privacy & Security > Developer Mode**, then trust the developer profile under **Settings > General > VPN & Device Management**.

## Use

1. Choose the language spoken in the video. Download the language pack if the app asks.
2. Open the caption window.
3. Tap **开始抓取** and start the broadcast.
4. Switch to Twitch. Keep it full screen, because iOS allows only one Picture in Picture window. If another app replaces the captions, a notification brings them back.

## Known limits

- The spoken language is chosen by hand. It is not detected automatically.
- iOS decides where a Picture in Picture window can rest and how small it can be.
- Apps with copy protection may provide no audio.
- Fast speech and slang cause recognition and translation errors.

## Layout

- `CaptionCore/`: packet format, caption state and translation scheduling, with unit tests
- `Broadcast/`: the broadcast extension
- `App/`: the app
