# Zoom Prompter

A native macOS menu-bar app for **interviewers**: it transcribes your Zoom call
live (on-device) and shows a floating prompter with the running transcript and
optional AI-suggested follow-up questions, so you can interview better.

It is **not** an answer-feeder and it doesn't try to hide from anyone — it's a
visible note-taking and questioning aid for the person *conducting* the call.

## What it does

- Captures your **system audio** (the candidate's voice from Zoom) via ScreenCaptureKit.
- Transcribes it **on-device** with Apple's `SFSpeechRecognizer` — the audio never
  leaves your Mac unless you opt into cloud transcription.
- Shows a floating, always-on-top panel (works over full-screen Zoom) with:
  - the live transcript
  - optional **follow-up question suggestions** from your own LLM
- Lives in the menu bar; no Dock icon.

## Requirements

- macOS 14 or later (tested on macOS 27 / Apple Silicon).
- Xcode command line tools + [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) to regenerate the project.

## Permissions (prompted on first run)

- **Screen Recording** — required to capture Zoom's audio output. macOS shows a
  recording indicator while capture is active; that's expected.
- **Speech Recognition** — required for transcription.

## Build & run

```bash
xcodegen generate
xcodebuild -project ZoomPrompter.xcodeproj -scheme ZoomPrompter \
  -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/ZoomPrompter.app
```

Or open `ZoomPrompter.xcodeproj` in Xcode and hit Run.

## Using it

1. Click the captions icon in the menu bar → **Start listening**.
2. Grant Screen Recording and Speech Recognition when asked.
3. The floating prompter opens over Zoom. Talk; the candidate's answers appear.
4. Click **Suggest** (or enable auto-suggest) for follow-up questions.

## Optional: AI follow-up suggestions

In **Settings** (menu bar → Settings…), paste an OpenAI-compatible API key and
endpoint. Defaults to OpenAI, but any `/v1/chat/completions` server works
(LM Studio, Ollama, a local llama.cpp server, etc.). The key is stored in the
macOS Keychain, not in plain text. Without a key, transcription still works;
suggestions are simply off.

## Layout

```
Sources/
  ZoomPrompterApp.swift        app entry, menu-bar extra
  AppModel.swift               coordinator: capture + transcribe + suggest
  AudioCapturer.swift          ScreenCaptureKit system-audio capture
  SpeechTranscriber.swift      SFSpeechRecognizer wrapper
  LLMClient.swift              OpenAI-compatible chat client
  SettingsStore.swift          persisted settings
  Keychain.swift               API key storage
  PrompterPanelController.swift floating panel
  PrompterPanelView.swift      transcript + suggestions UI
  SettingsView.swift           settings form
project.yml                    XcodeGen spec
```
