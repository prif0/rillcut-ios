# Rillcut for iPhone

Rillcut is a native, local video editor for short talking videos. Its interface and workflow take cues from [UltraCut](https://useultracut.com/). The branding, illustrations, cover art and Swift implementation are original to this project.

## Install

Download the Rillcut archive from a successful iOS build. The ARM64 IPA is unsigned. Sign it with your normal iPhone sideloading tool before installing. It targets iOS 17.4 and later. The signed bundle identifier should stay consistent across updates so that iOS keeps the app's local files.

## First edit

1. Open **New edit**, import clips from Photos or Files, and tap them in playback order. The app copies them to its own library. Assets remain available across projects.
2. Start with one of eight templates, choose a brand, or use a reference movie. The local reference analysis estimates aspect ratio, color and pace from a short sample. You can adjust all three.
3. Give your edit a name, choose the speech language and ask for a change. Try “Cut pauses, remove retakes, add neon captions and zoom in.” Simple commands work offline.
4. Drag the timeline under the playhead and pinch to change scale. Use the scissors to split. Tap a clip for precise trim, position, speed, volume, framing and duplication. Hold a clip to expose the edge handles.
5. In **Captions**, transcribe, correct words and set a style. Swipe left on a word in **Correct words** to cut that moment from the video. A blank correction hides only the caption.
6. Use **Add** for a title, sticker, music file or B-roll. **All layers** gives access to overlapping items. Set B-roll to inset, split or full frame. Under **Looks**, adjust the color, punch-ins, transitions and audio levels.
7. Use **Export** to save or share an MP4 or MOV, export a mixed M4A file, or share corrected SRT subtitles. Keep the app open while it renders. Available codecs and frame sizes depend on the device. Start with 1080p H.264 at 30 fps.

The editor keeps up to 45 undo states while the project is open. Changes are saved on the phone. Project deletion leaves the source clips in Assets. Imported files and edit data are excluded from backup. Export important work before removing Rillcut.

## ChatGPT

Open **Settings → Continue with ChatGPT**. Approve access in the system browser. Pick an available model and keep **Use ChatGPT for prompts** on. The account and workspace must permit ChatGPT plan usage. See [OpenAI's sign-in guide for local apps](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) and [Manage usage](https://chatgpt.com/settings/usage).

- The app uses public-client registration, PKCE, a one-time local callback and signature-checked OpenID Connect identity. There is no embedded API key, server secret or developer account. The system browser handles sign-in.
- Tokens stay in memory unless you explicitly choose **Remember on this iPhone**. That option uses a device-only Keychain item. A stable host identifier and the account's registration identifier are retained to reconnect. Sign out clears the local session and requests revocation.
- With ChatGPT enabled, the prompt and timeline settings go to the OpenAI Responses API. **Include transcript** is off by default. Enabling it includes up to 2,200 timed words per request. Audio and video are never uploaded by Rillcut. A response must finish and parse as an allowed edit before changes are applied.
- Speech analysis runs locally. Apple may need to download a model. Supported hardware and languages vary. The app prefers SpeechAnalyzer on iOS 26 or later and can fall back to on-device dictation. Recognition may miss fillers or misunderstand repeated phrases. Review the result and use Undo if necessary.

## Rebuild locally

With Swift 6.4, xtool's installed iPhoneOS 27 Darwin SDK and the corresponding clang 21 runtime, run these commands at the repository root.

```sh
bash Tools/local-build.sh
python3 Tools/package.py
```

The package script checks the executable, bundle identifier, target architecture, runtime libraries and icon dimensions. It writes the unsigned IPA under `out/`. Keep this directory out of source control.

On macOS with Xcode and XcodeGen, run `xcodegen generate` and open the Rillcut scheme. The XCTest suite includes synthetic video creation, overlay rendering, player readiness, a cancellation test and a first-launch capture. It never uses personal footage or a live ChatGPT account. The workflow template requires an authorized GitHub repository.

## Portable checks

```sh
mkdir -p .build/local
swiftc -swift-version 5 -parse-as-library Rillcut/Project.swift Rillcut/AutoCut.swift Rillcut/Phrase.swift Rillcut/AudioEnvelope.swift Rillcut/ProtocolChecks.swift Tools/EngineCheck.swift -o .build/local/EngineCheck
.build/local/EngineCheck
```

These run the same editing algorithms, callback validation and stream reader as the app. They cover overlapping cuts, duration and timing invariants, caption grouping, SRT output, safe response handling, volume automation and visible timeline ranges.

## Verification boundaries

The Windows build uses the local Darwin cross-toolchain. Its linker emits a general warning about iOS support. The Mach-O checks independently verify the ARM64 target, iOS load commands and app entry point. Native player and encoder behavior, Photos permissions, language downloads and real account sign-in require an Apple runtime. No live key or personal media is needed for the automated checks.
