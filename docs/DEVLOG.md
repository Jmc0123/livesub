**English** | [简体中文](DEVLOG.zh-CN.md)

# LiveSub development log

Why this app exists, how it was built, what went wrong and the reason behind each decision. New entries go at the end of the timeline.

## Why

Watching English streams on Twitch, such as xQC, called for live captions with English on top and Chinese below. The captions built into iOS have no translation, and their window is hard to adjust. The app is for personal use first, which set three conditions: free, no audio uploaded, and possible to build and install with only a Windows PC.

## What it does today

| Feature | Notes |
| --- | --- |
| Bilingual caption window | Floats over other apps, original on top, translation below |
| English to Chinese, Chinese to English | The spoken language is chosen by hand |
| One start button | Opens the window and captures the sound. Tapping again stops both |
| Capture without a countdown | ScreenCaptureKit on iOS 27. Older systems use a screen broadcast automatically |
| Translation only | Makes the window about half as high |
| Three kinds of recognition | Fast, Accurate, and Word list, which knows streamer and game terms and accepts your own |
| Slang handling | Common slang becomes plain English before translation. The screen still shows the original words |
| Window shape and font | Four shapes and an adjustable font size |
| English and Chinese interface | Switched at the top right |
| Days left | Shows how long the free signature still works |
| Notice when the window closes | If another app takes over Picture in Picture, a notification brings the window back |

## Watching inside LiveSub

The floating window can only rest where iOS allows, and it is always black. A page inside the app has neither limit, so it opens Twitch, YouTube and Bilibili with two caption layouts: on the video without a box, or in a strip below it. The look is described in the [design brief](design-watch-page.md).

The hard part is full screen. A site's own full screen button opens the video above everything in the app, captions included. A [small script](../App/FillPage.js) replaces that function, so the video fills the page instead and the captions stay on top.

## Technology

| Part | Technology | Reason |
| --- | --- | --- |
| Interface | SwiftUI, Observation | Little code, and the state updates by itself |
| Capture | ScreenCaptureKit (iOS 27), ReplayKit extension (iOS 26) | iOS apps cannot hear each other directly |
| Between the processes | Loopback TCP with its own packet format | Re-signing tools may rewrite App Groups |
| Speech recognition | SpeechAnalyzer with SpeechTranscriber or DictationTranscriber | Runs on the device and shows words while listening |
| Translation | Translation framework | Runs on the device, about 0.1 s each on an A14 |
| Floating window | Picture in Picture with AVSampleBufferDisplayLayer | iOS does not let apps draw over other apps |
| Builds | XcodeGen, macOS runners on GitHub Actions | No Mac available |
| Tests | Unit tests, iPhone and iPad simulator tests | Most problems show up without installing on a device |
| Installation | Sideloadly with a free Apple ID | Costs nothing, but lasts 7 days at a time |

## Timeline

- **23 December 2026:** Built the shortest complete path first: capture, recognition, translation, window. The biggest risk was iOS stopping the app in the background, and a test on the iPad showed that it keeps running. Chinese speech, a one-line window and a fix for a dead start button followed the same day.
- **24 December:** Added the icon and the days-left number. A security and privacy review led to limits on the local connection's input, and to opening its port only when needed.
- **26 December:** Rewrote the README as an illustrated guide, with a Chinese version.
- **28 December:** Added the English interface and a trial of ScreenCaptureKit. On the iPad, sound arrived about 1.2 seconds after the tap, without the 3-second countdown.
- **29 December:** Tried three ways to make the window transparent. All failed, so the option was removed. Added the translation-only layout instead, which lowers the window from 71 to 39 points in the iPad simulator.
- **1 January 2027:** After some days of real use, merged the two start buttons, fixed the false "download language" message, added the word list and slang handling, and started this log.

  The page for watching inside LiveSub followed the same day. Its biggest risk was that iOS might not capture the app's own sound. A test on the iPad showed that it does.

## Problems and what they taught

**The start button did nothing.** iOS only allows its own button to start a broadcast. It was first laid invisibly over the large button, but on iPadOS 27.3 taps then had no effect. The large button now triggers the system one, and the small icon stays as a fallback.

**The corners cut off letters.** The system rounds the window's corners, and the lower the window, the further the curve reaches into the text. Thin windows need wider side margins.

**The window cannot be transparent.** Every layer inside the app was clear, yet the window stayed black, because iOS adds its own backing. Simulator screenshots and a log of the layers confirmed it.

**The app kept asking to download an installed language.** The log showed the same iPad answering "installed" and, 7 minutes later, "not downloaded". The app asked only once per launch, so a wrong answer stayed. Now, when the system says a language is missing, the app first tries to translate a sentence. If that works, the language counts as installed.

**The newer speech model ignores word lists.** Apple's SpeechTranscriber does not use custom words, only DictationTranscriber does. That is why the word list is its own kind of recognition and not an extra switch.

## Ideas that were not used

| Idea | Reason |
| --- | --- |
| Cloud recognition or translation | Costs money, and sound or text would leave the device |
| High-quality translation with Apple Intelligence | Neither test device supports it |
| Publishing on the App Store | 99 USD a year, set aside for now |

## Open questions

- Whether the word list and slang handling make real streams more accurate. This has not been measured.
- The local connection has no authentication yet. Only the older capture method uses it. See the [security and privacy review](security-review.md).
- Whether logging in to each site works inside LiveSub. iOS keeps those logins apart from Safari, so each site needs its own.
- Whether a Safari extension could show the captions on the page in Safari, where the user is already logged in. This is only an idea so far.
