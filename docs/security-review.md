# LiveSub security and privacy review

**Reviewed:** commit `4959327` (build 10), 24 December 2026. **Method:** AI-assisted reading of the source, git history, CI log and Apple's documentation. This was not a penetration test: no attack below has been run on a device. The findings and their line numbers describe that commit. [Changes since the review](#changes-since-the-review) lists what was fixed afterwards.

**Summary.** The code has no upload path for audio or captions, and screen frames are dropped. The main weakness is the local socket between the two processes. Neither side checks who the other is, so another app on the same device could feed LiveSub fake audio or, in the worst case, receive the real audio.

## Data flow

```mermaid
flowchart LR
    S[System broadcast] -->|frames and mic: dropped| X((discarded))
    S -->|app audio| E[Broadcast extension]
    E ==>|"PCM and status text<br/>TCP 127.0.0.1:47821, no authentication"| A[LiveSub app]
    A --> R[Apple speech and translation<br/>on device] --> P[PiP captions<br/>memory only]
    A -->|events and timings| L[livesub-log.txt]
    M[Apple servers] -.->|model downloads| R
```

| Data | What happens to it | Evidence |
| --- | --- | --- |
| Screen frames, microphone | Ignored on arrival | `Broadcast/SampleHandler.swift:30` |
| App audio | Memory only. At most 96 KB queued in the extension, 500 buffers in the app | `AudioSender.swift:9`, `SpeechEngine.swift:70` |
| Captions, translations | Memory only. At most 6 phrases, cleared after 10 s without new text | `CaptionStore.swift:20`, `AppModel.swift:232` |
| Settings | Language, shape, font size and two switches, kept in `UserDefaults` | `CaptionSettings.swift:49-65` |
| Log | One file, emptied at each launch | `DebugLog.swift:22` |

**Shown by the code:** the only networking code is the loopback listener and its client (`AudioReceiver.swift:27`, `AudioSender.swift:54-56`).

**Relies on Apple:** speech models and language packs are downloaded (`SpeechEngine.swift:57-59`, `ContentView.swift:30`). Apple [states](https://developer.apple.com/documentation/translation/translationsession) that translation runs on the device, but that it may collect the app's bundle ID and the language pair, not the text. I have not confirmed any of this with an airplane-mode test or a traffic capture.

## Threats

| # | Threat | Protection when reviewed | Rating | Status now |
| --- | --- | --- | --- | --- |
| 1 | Another app takes the port first and receives the audio | None. The user sees only "not connected" | Medium | Open. Now shows a warning |
| 2 | Another app replaces the extension and injects audio | Message format check only | Medium | Open |
| 3 | A local app floods the link or keeps disconnecting it | 256 KB limit per message, no rate limit | Low | Partly fixed: size and rate limited, but a local app can still disconnect the link |
| 4 | Forged or oversized log entries | None | Low | Fixed for text from the link |
| 5 | A changed build tool or action alters the IPA | Read-only token, no secrets used | Low | Open |
| 6 | Another device connects over the network | Bound to `127.0.0.1` (`AudioReceiver.swift:24-25`) | Low | Mitigated in code, not tested |

Threats 1 to 4 need a hostile app running on the same device while LiveSub is in use. iOS suspends most background apps, which makes this harder but does not rule it out.

## Findings

**1. The extension trusts any listener.** It connects to a fixed port and sends audio with no check (`AudioSender.swift:54-57`), and it retries every second without a time limit (`:80`). If LiveSub is closed or another app already holds the port, that app could receive everything the device plays. LiveSub only logs the failed bind and retries (`AudioReceiver.swift:34-36`). The README said a rogue app "cannot read captions". That is true of the link, but the audio is more sensitive and was not mentioned.

**2. The newest connection always wins.** `accept` cancels the current connection before the new one has sent a byte (`AudioReceiver.swift:54-60`), and the app then reports that it is capturing (`AppModel.swift:93-94`). A valid packet from any local app goes straight to speech recognition (`AppModel.swift:98-100`), so an attacker could choose what the captions say. Even a client that sends invalid data interrupts the real link for about a second.

**3. The decoder is sound, but volume is not limited.** It checks the magic number, compares the length with 256 KB before waiting for the payload, and rejects half samples and unknown types (`Packet.swift:67-87`). I found no out-of-bounds read, and an error only closes the connection (`AudioReceiver.swift:70-72`). Unit tests for garbage, a huge length, half samples and split packets passed in build 10. However, 500 queued buffers of 256 KB could hold about 125 MB, and every packet queues a main-thread task with no limit (`AppModel.swift:90`, `:101`).

**4. Log entries can be forged.** Status text from the socket is written unfiltered (`AppModel.swift:102-103`). It can contain line breaks, so an attacker could fake whole entries (CWE-117). The 400-line limit applies to memory, not to the file (`DebugLog.swift:29-30`).

**5. The log contains no captions, but it does show usage.** No log call passes recognised or translated text. It does record the iOS version, times, the spoken language and whether the screen is being recorded, even by another app (`AppModel.swift:45`, `:210`, `:247`). Apple's error descriptions are logged as they are (`AppModel.swift:173`, `TranslationEngine.swift:77`), and I cannot prove what they contain. The file sharing keys (`project.yml:37-38`) expose the Documents folder, where the log is the only file the app writes, to the Files app and a trusted computer. The app already has a share button for it (`ContentView.swift:176`).

**6. Permissions are few, but the port stays open.** Background audio is needed to keep captions running behind another app, and notifications only report a lost window. There is no microphone request and no entitlement. No code requests speech authorization, but Apple says to include the usage text with the Speech framework. The listener and silent audio start at launch (`AppModel.swift:48-50`) and are never stopped, even when nothing is being captioned.

**7. The build is reasonable but not pinned.** The workflow token is read-only (`build.yml:8-9`), no secrets are used, and pull requests do not trigger builds. However, actions use movable tags (`:21`, `:58`), XcodeGen is installed at its current version (`:34`), and `main` is unprotected. The IPA is unsigned by design, and the install steps do not mention checking its SHA-256. Sideloadly, which handles an Apple ID and re-signs the app, was not reviewed. A pattern search of all commits found no keys, private email addresses or local paths. The commits do carry the author's name.

## Suggested fixes, most valuable first

1. **Authenticate both ends**, for example TLS with a pre-shared key. An App Group is unsuitable because re-signing may remove it, and a key in this public repo would not be secret. One idea to prototype is deriving the key from the extension's own provisioning profile, which both processes may be able to read and other apps should not. This would address threats 1 and 2.
2. **Limit exposure** (done): open the port only while captions may be needed, warn when the port is taken, and end the broadcast after a minute without a connection.
3. **Harden input** (done): smaller limits per message type, a rate limit, no control characters in status text, a maximum log size, and fuzz tests in CI.
4. **Correct the README** (done) about what a rogue local app could receive.
5. **Pin the build:** actions by commit SHA, a fixed XcodeGen version, a published checksum and a protected `main`.
6. **Turn off file sharing** in release builds and keep the share button.

## Changes since the review

Fixes 2 to 4 are in commit `33d6dd7`. They make the attacks harder and easier to notice, but **the link still has no authentication**, so threats 1 and 2 remain open.

- The port opens when the caption window opens, the start button is pressed or a screen recording is detected, and closes when none of these apply.
- Audio messages are limited to 64 KB and status messages to 1 KB, both checked from the header. A sender that goes too fast is slowed down.
- Text from the link is reduced to one line and a limited rate before it is logged. The log file is limited to about 1 MB.
- Seeded fuzz tests send random and damaged streams to the decoder in CI.

The unit tests and a simulator run passed. The simulator has no screen broadcast, so the new port timing, the warning and the one-minute stop have not been checked on a device.

**Not reviewed yet:** on iOS 27 the app now captures sound with ScreenCaptureKit by default. It adds no video output and does not use the loopback link, so threats 1 and 2 concern only the older capture method, but this path has not had its own review.

## Not tested

- Whether iOS lets a second app take or share the port, and how long such an app survives in the background.
- Airplane mode, network traffic, and what Apple's frameworks send.
- Hostile input against the running app. Only the decoder is tested this way.
- Contents of the built IPA, and Sideloadly.
