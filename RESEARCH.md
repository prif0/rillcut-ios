# Rillcut design and implementation review

The starting point was [UltraCut’s public site](https://useultracut.com/) and [App Store listing](https://apps.apple.com/us/app/ultracut-ai-video-editor/id6837671383). I studied the home, new edit, timeline, assistant, caption, brand and export views. The target was a familiar workflow with original branding. The 75% request is a design direction. There is no objective pixel-match score.

## Closest matches

| Public project | What I compared | Decision for Rillcut |
| --- | --- | --- |
| [Shorts](https://github.com/MarioRodrigues10/shorts) | Speech-driven short edits, retake detection, captions and subtitle output | Put cut-by-word and word correction in the same transcript. Preserve SRT timings after edits. |
| [OpenCut](https://github.com/opencutvideo/Opencut) | Local project organization and multitrack editing | Use a reusable local asset library and save edits separately from imported media. |
| [VideoEditorKit](https://github.com/didisouzacosta/VideoEditorKit) | SwiftUI trim, framing, color controls and serializable edit state | Keep editable settings for each clip, plus a separately rendered file. |
| [TimelineKit](https://github.com/tuxi/TimelineKit) | Segments, compositing, undo and redo | Keep bounded undo snapshots and pass the same project to player and exporter. |
| [Cut Clean](https://github.com/dennisrongo/cut-clean) and [Auto-Editor](https://github.com/WyattBlue/auto-editor) | Removing dead air and filler words | Separate signal level from transcript rules, keep short margins and protect against deleting the entire timeline. |
| [tscaps](https://github.com/francozanardi/tscaps) and [Snip](https://github.com/AbyvargheseMandapathel/snip) | Animated type, caption styles and mobile track controls | Make caption timing and color editable, keep an all-layers list and support music ducking. |

## Native implementation

- [AuralKit](https://github.com/rryam/AuralKit) and [Scriptpath](https://github.com/jutsuhq/scriptpath) illustrate the use of Apple’s on-device speech frameworks. Rillcut uses timed runs from [SpeechTranscriber](https://developer.apple.com/documentation/speech/speechtranscriber/resultattributeoption/audiotimerange) with local dictation as a fallback.
- [FDWaveformView](https://github.com/fulldecent/FDWaveformView) and [PryntTrimmerView](https://github.com/HHK1/PryntTrimmerView) informed the waveform and trimming review. The timeline uses stored audio levels, a thumbnail cache and binary search to limit drawing to visible content.
- [Cabbage](https://github.com/VideoFlint/Cabbage) and [NextLevelSessionExporter](https://github.com/NextLevel/NextLevelSessionExporter) informed the composition and export review. Apple’s [AVFoundation export guide](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/AVFoundationPG/Articles/05_Export.html) covers interleaving reader outputs and writer inputs.
- A public [AVPlayer reproduction](https://github.com/BugorBN/avplayer-custom-compositor-repro) motivated separate checks for player readiness, the first visible frame, and rendered video output. These Apple-runtime tests are in `Tests/RenderTests.swift`.
- The public [ChatGPT sign-in DevKit](https://github.com/openai/sign-in-with-chatgpt-devkit), [registration guide](https://developers.openai.com/siwc/token-sharing-open-source/sign-in), [inference requirements](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) and [recovery guidance](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery) informed sign-in, permission validation, model listing, and error handling.

No external editor code, developer credentials, sample conversations or reference screenshots are bundled in the IPA. The app links against Apple frameworks and the Swift runtime. The generated template photo sheet and the vector mark are project assets.

## Differences to expect

The reference-video option estimates framing, color and pace. It does not reconstruct an exact edit. A prompt can change supported timeline settings and remove source ranges. ChatGPT receives text and optional word timings. It cannot watch raw footage through this integration. Added soundtracks and B-roll come from your own files. There is no built-in licensed music library, hosted asset generation or cloud project sync.
