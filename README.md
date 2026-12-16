# Zoom Prompter

Zoom Prompter is a visible macOS and Windows app for live interview transcription.
It shows a running transcript and can draft answers for interviewees or suggest
follow-up questions for interviewers.

## Windows x64 preview

Download the ZIP from the [Windows release](https://github.com/yalin-alagul/zoom-prompter/releases/tag/v0.2.0-windows).
Use **Extract All** and run **ZoomPrompter.exe** from the extracted folder. Keep
the other files and the model folder beside the executable. No separate .NET
installation is needed. This preview is unsigned and Windows may warn on launch.

- Choose the **Windows default playback device** as the Zoom speaker. **Start
  listening** captures everything playing on that device, including other apps.
  It does not record a separate microphone input. Stop and restart after changing devices.
- Offline English transcription uses the bundled Vosk small US English model.
  To stream audio to Deepgram instead, choose **Settings → Speech**, select
  Nova-3 and enter your key. Stop and restart listening to apply changes.
- In **Settings → Assistant**, select a provider, set the model and key, or use
  a local OpenAI-compatible endpoint. Confirm model access and paid Fast mode
  availability with your provider. Changing the endpoint clears its key.
- Set background information under **Interview context**. Import documents
  under **Library**. Files with matching names replace prior imports. **References**
  shows the passages for the last draft separately from the answer.
- Select **Interviewee → Answer** or **Interviewer → Suggest**. Use **Save**
  to keep a draft. **Compact** summarizes finalized speech. **Clear chat**
  resets the current conversation and leaves saved drafts and settings intact.
- Closing or minimizing the panel keeps it in the notification area. Double-click
  the tray icon to restore it. Right-click and choose **Quit** to exit.
- Settings, indexed text and saved drafts live in
  `%LOCALAPPDATA%\ZoomPrompter\settings.json`. API keys use Windows DPAPI
  for the current user. Other saved text is plain text. Live transcripts are
  held in memory. Obtain consent before capturing or sharing meeting content.

To build on Windows x64 with the .NET 10 SDK and PowerShell 7, run
`./scripts/package-windows.ps1`. The script publishes a self-contained app,
verifies the model download, runs the packaged self-test and writes the ZIP and
SHA-256 file under `build/`. The Windows source is in `Windows/`.

## macOS features

- Captures your **system audio** (the candidate's voice from Zoom) via ScreenCaptureKit.
- Transcribes it **on-device** with Apple's `SFSpeechRecognizer` — the audio never
  leaves your Mac unless you opt into cloud transcription. Deepgram Nova-3 is
  available for streaming English transcription with optional vocabulary hints.
- Shows a floating, always-on-top panel (works over full-screen Zoom) with:
  - the live transcript
  - optional **draft answers or follow-up questions** from your own LLM
- Lives in the menu bar; no Dock icon.

## Install on macOS

Download the universal DMG from the [v0.1.0 preview release](https://github.com/yalin-alagul/zoom-prompter/releases/tag/v0.1.0).
Open the disk image and drag **ZoomPrompter.app** into **Applications**.
Open the app from Applications and look for its captions icon in the menu bar.

The preview has an ad hoc signature and has not been notarized by Apple.
macOS may block its first launch. If you trust this build, attempt to open it,
then review the app under **System Settings → Privacy & Security** and use
**Open Anyway** if that option is available.

## Requirements

- macOS 14 or later. The package includes Apple Silicon and Intel binaries. It was built on macOS 27 on Apple Silicon.
- To build from source, use Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) to regenerate the project.

## Permissions (prompted on first run)

- **Screen Recording** — required to capture Zoom's audio output. macOS shows a
  recording indicator while capture is active; that's expected.
- **Speech Recognition** — required when using Apple Speech.

## Build & run

```bash
xcodegen generate
xcodebuild -project ZoomPrompter.xcodeproj -scheme ZoomPrompter \
  -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/ZoomPrompter.app
```

Or open `ZoomPrompter.xcodeproj` in Xcode and hit Run. To build the universal
DMG and its SHA-256 checksum, run `./scripts/package-macos.sh`. The files are
written to `build/release/`.

## Using it

1. Click the captions icon in the menu bar → **Start listening**.
2. Grant Screen Recording and, when using Apple Speech, Speech Recognition.
3. The floating prompter opens over Zoom. Talk; the candidate's answers appear.
4. Choose **Interviewee** and click **Answer** for a draft reply to the latest
   substantive question, or choose **Interviewer** and click **Suggest** for
   follow-up questions.

**Clear Chat** deletes the current transcript, summary, and current drafts.
Saved prompts and interview context are kept. **Compact** sends the finalized
conversation to the configured suggestion provider and replaces those lines with
cleaned notes. Speech that arrives during compaction stays in the transcript.
The request readout shows the character counts for the most recent operation.

## Optional: Deepgram Nova-3 transcription

In **Settings → Transcription**, choose **Deepgram Nova-3** and enter a Deepgram
API key. The key is stored in the Keychain. Stop and restart listening to apply
the setting. Nova-3 sends system audio to Deepgram and may incur API charges.
The suggestion provider is configured independently.

For names or terminology, add up to 20 hints, one per line, such as
`Caitlin Clark`, `Indiana Fever`, or `road lift`. Use short terms.
Apple Speech with **Require on-device recognition** keeps transcription local.

## Optional: AI interview assistance

In **Settings**, choose **Anthropic (Claude)** or **OpenAI-compatible** and enter
the endpoint, model, and API key for that provider. Local OpenAI-compatible
servers can work without a key. Keys are stored in the macOS Keychain.

Click **Answer** or **Suggest** as soon as speech appears in the transcript. Each request
sends recent transcript text and any interview context to the selected endpoint.
Automatic suggestions are opt-in for new installations.

In **Model presets**, select **Claude Haiku 5.5** or **GPT-5.4 mini** for
quick live follow-ups. **Claude Sonnet 5.5** is a more capable Claude option.
To opt into paid API **Fast mode**, select **Claude Opus 5.5** or **GPT-6.2 Sol**
on the official provider endpoint, then turn on the toggle. Fast mode depends
on provider availability and uses premium pricing.

## Reference library

Open **Settings → Reference library → Import Files or Folder** to index searchable
PDFs, plain text, Markdown, CSV, TSV, and supported source files. For this project,
select the `_data_WNBA` folder to make the report, R script, research notes, and
tables available together. Folder import includes supported files directly inside
the selected folder. Each file can be up to 20 MB. Scanned PDFs need a text layer.

The app ranks excerpts on this Mac using recent transcript terms, with more
weight on the latest question. **Answer** and **Suggest** send up to five matching
excerpts to the configured model. The **References** button shows the exact
excerpts included, their character count, and page or line locations. Drafts use
the facts in those excerpts. Retrieval can look up documented results and
matching table rows. It does not run scripts or calculate new statistics over
the full dataset. Turn off reference lookup in Settings to pause it.

## Layout

```
Sources/
  ZoomPrompterApp.swift        app entry, menu-bar extra
  AppModel.swift               coordinator: capture + transcribe + suggest
  AudioCapturer.swift          ScreenCaptureKit system-audio capture
  SpeechTranscriber.swift      Apple Speech and transcription protocol
  DeepgramTranscriber.swift    Nova-3 streaming transcription
  LLMClient.swift              AI request and streaming response client
  ReferenceLibrary.swift       local reference index and retrieval
  SettingsStore.swift          persisted settings
  Keychain.swift               API key storage
  PrompterPanelController.swift floating panel
  PrompterPanelView.swift      transcript + suggestions UI
  SettingsView.swift           settings form
project.yml                    XcodeGen spec
```
