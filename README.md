![LiveSub: the caption window floating over another app, with the original on top and the translation below](docs/images/hero.png)

**English** | [简体中文](README.zh-CN.md)

LiveSub shows live bilingual captions for the audio playing on an iPad or iPhone, in a small window that floats over apps such as Twitch. It translates English to Simplified Chinese, or Chinese to English.

- **On the device.** Speech recognition and translation run locally. No audio is uploaded, and there is no account or API key.
- **Works across apps.** It listens to the system audio, so the video app needs no support for captions.
- **Installs from Windows.** GitHub builds the app, so no Mac is needed.

<sub>The pictures of LiveSub are screenshots of the app running in Apple's simulator, with labels added. The one above shows its caption window over the Settings app, before any speech arrives. Account details were removed from the Sideloadly picture.</sub>

## Use it

The interface is available in English and Chinese. The **EN / 中文** button at the top switches it.

![The main screen with English labels for each step](docs/images/steps-en.png)

1. **Pick the language** spoken in the video. If the status section shows **Download language**, tap it to download the translation pack.
2. **Tap Start captions.** The caption window opens by itself. In the system dialog, choose to share the whole screen. iOS shows its recording indicator while LiveSub listens, but LiveSub only reads the sound.
3. **Play your video.** The captions stay on top.

On iOS 26 the dialog says **Start Broadcast** instead, counts down 3 seconds, and closes when you tap outside it.

To finish, tap **Captions on (tap to stop)** and swipe LiveSub away in the app switcher. Until you do that, it keeps running in the background and uses some battery.

You can change the window shape, text size, **Translation only** (about half the height, for clear speech), and how speech is recognised under **Settings**, at the bottom of the same screen.

**Or watch inside LiveSub** opens Twitch, YouTube or Bilibili in the app itself. There the captions can float on the video without a box and be dragged anywhere, or sit in a strip below it. Captions on this page work on an iPad. Logins there are separate from Safari, and **Clear website logins** in the settings removes them.

![The bar at the top of the viewing page, with a label for each button](docs/images/watch-en.png)

**Recognition** has three choices. **Fast** shows words soonest. **Accurate** is a little slower. **Word list** knows streamer and game terms and accepts your own words, for English only. Which one is most accurate on real streams has not been measured yet.

### If something goes wrong

| Problem | Try this |
| --- | --- |
| The button opens no dialog (iOS 26) | Tap the grey icon beside it. Or open Control Center, hold the screen recording button and choose LiveSub. |
| The preview still says "Captions will appear here" | No audio is arriving. Stop the capture and start it again. This was seen once, right after installing. |
| The captions vanish when you change apps | Another app opened its own Picture in Picture window, and iOS allows only one. On iPad, turn off **Settings > Multitasking & Gestures > Start PiP Automatically**. |
| The app no longer opens | The 7 days are over. Install it again. |

## Install it

You need:

- an iPad or iPhone with iOS or iPadOS 26.4 or later that supports Apple's on-device `SpeechTranscriber`
- a Windows PC, a cable and an Apple ID
- [Sideloadly](https://sideloadly.io), with iTunes and iCloud from Apple's website. The Microsoft Store versions do not work with it.

**1. Download the app.** Sign in to GitHub, open the latest green run on the [Build page](https://github.com/Jmc0123/livesub/actions/workflows/build.yml) and download `LiveSub.ipa` under **Artifacts**. Builds are kept for 30 days. If there is none, fork this repository and run the workflow in your fork.

**2. Install it with Sideloadly.** Connect the device by cable and unlock it.

![Sideloadly with the five things to check](docs/images/install-en.png)

Keep app extensions enabled in the advanced options, because the audio capture is one.

**3. Allow it on the device.** Turn on **Settings > Privacy & Security > Developer Mode**. If iOS says the developer is not trusted, open **Settings > General > VPN & Device Management** and trust your Apple ID.

### Keep it working after 7 days

Apple limits apps signed with a free account to 7 days. The top right corner of LiveSub shows the days left. Sideloadly can renew the app by itself:

1. Leave the automatic refresh button blue when you install.
2. In iTunes, open the device's **Summary** page and turn on **Sync with this iPad over Wi-Fi**.
3. Keep Sideloadly's background program running, with the PC and the device on the same Wi-Fi.

If the number returns to 7, the renewal worked. I have not yet confirmed this over a full week. Otherwise, install again by cable.

## Status

A personal project, tested by one person on an iPad with an A14 chip (iPadOS 27) and an iPhone 14 Pro Max. In one test on the iPad, captions appeared about 1 second after the speech, and each translation took 0.05 to 0.16 seconds.

Known limits:

- You choose the spoken language by hand. It is not detected.
- iOS decides where the window can rest and how large it can be. It also puts a black backing behind it, so the captions cannot float on their own.
- Apps with copy protection may provide no audio.
- Fast speech and slang cause mistakes.
- High-quality translation needs Apple Intelligence, and its switch only appears on devices that support it.

## How it works

```mermaid
flowchart LR
    A[Twitch or any app] -->|iOS 27: ScreenCaptureKit| C[LiveSub app]
    A -->|iOS 26: system audio| B[Broadcast extension<br/>mono 16 kHz PCM]
    B -->|TCP on 127.0.0.1| C
    C --> D[Apple speech recognition<br/>English or Chinese]
    D --> E[TranslationSession<br/>the other language]
    D --> F[Picture in Picture window]
    E --> F
```

| Problem | Approach |
| --- | --- |
| iOS apps cannot listen to each other | On iOS 27, ScreenCaptureKit delivers the system audio. Before that, a ReplayKit broadcast extension does. No video is used. |
| The extension has a memory limit of about 50 MB | It only converts audio. The app does the recognition. |
| Re-signing tools may rewrite App Groups | The two processes talk over a loopback socket, which needs no entitlement. |
| Apps cannot draw over other apps | Captions are drawn into video frames and shown with Picture in Picture. |
| The translator takes slang literally | Common slang is replaced with plain English before translation. |
| Live text changes many times a second | A scheduler translates the newest text at most every 0.4 s, and finished phrases straight away. |

### Security notes

- The listener is bound to `127.0.0.1`, so other devices cannot connect. It is open only while captions may be needed, and the iOS 27 capture does not use it.
- **Known weakness:** the link between the extension and the app has no authentication yet. Another app on the same device could inject fake audio. If it takes the port before LiveSub does, it could also receive the audio being captured. LiveSub shows a warning when it finds the port taken.
- Input from the link is limited in size and rate, and is cleaned before it reaches the log.
- The debug log holds events and timings. LiveSub does not write caption text to it.

The full [security and privacy review](docs/security-review.md) covers the data flow, the threats and what has not been tested.

The [development log](docs/DEVLOG.md) tells how the app came about and why it works this way.

## Code layout

- `CaptionCore/`: packet format, caption state and translation scheduling, with unit tests
- `Broadcast/`: the broadcast extension
- `App/`: the app
