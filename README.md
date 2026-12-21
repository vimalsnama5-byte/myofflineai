<p align="center">
  <img src="store/feature-graphic-1024x500.png" alt="Packet AI" width="800">
</p>

# Packet AI

**A private AI assistant for Android that runs on your phone, not in the cloud.**

Download a model once, then chat without an internet connection. Packet AI
can listen, talk back through a lip-synced avatar, and answer questions about
your own notes and documents. There are no accounts, ads or tracking.

<p align="center">
  <img src="store/phone-screenshot-1.png" alt="Chat with the talking avatar" width="24%">
  <img src="store/phone-screenshot-2.png" alt="Language support" width="24%">
  <img src="store/phone-screenshot-4.png" alt="Notes and memory" width="24%">
  <img src="store/phone-screenshot-5.png" alt="Questions about documents" width="24%">
</p>

<p align="center"><sub>Store artwork; the current app may look slightly different.</sub></p>

## Features

- **On-device chat.** Runs Qwen2.5 0.5B, Llama 3.2 1B or SmolLM2 360M through
  llama.cpp.
- **Voice in and out.** Use the phone's built-in speech services, or download
  Whisper, IndicConformer and Piper models.
- **19 languages.** English, Tamil, Hindi, Malayalam, Telugu, Kannada, Bengali,
  Marathi, Gujarati, Punjabi, Urdu, Arabic, Chinese, Spanish, French, German,
  Portuguese, Russian and Indonesian. Voice support and reply quality vary by
  language and model.
- **Talking avatar.** A 2D avatar drawn in Flutter, or a downloadable 3D one.
  You can also import your own `.glb` file.
- **Notes and memory.** Save notes, tasks and facts, and ask about them in chat.
- **Document questions.** Import PDF, DOCX, TXT or MD files to search,
  summarise and compare.
- **Voice notes.** Record, transcribe, and pull out tasks.

## How it works

```mermaid
flowchart LR
    Mic([Microphone]) --> STT[Speech to text]
    Text([Typed message]) --> Search
    STT --> Search[Search notes and documents]
    DB[(SQLite)] --> Search
    Search --> LLM[Language model<br/>llama.cpp]
    LLM --> Reply([Reply])
    LLM --> TTS[Text to speech]
    TTS --> Avatar([Lip-synced avatar])
```

| Part | Built with |
|---|---|
| App | Flutter and Dart |
| Language model | [llama.cpp](https://github.com/ggml-org/llama.cpp) through [llamadart](https://pub.dev/packages/llamadart) |
| Speech recognition | Android on-device recognition, or Whisper and [AI4Bharat](https://ai4bharat.iitm.ac.in/) IndicConformer through [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) |
| Speech output | Android text-to-speech, or [Piper](https://github.com/rhasspy/piper) voices through sherpa-onnx |
| 3D avatar | [Thermion](https://pub.dev/packages/thermion_flutter) |
| Storage and search | SQLite, with TF-IDF ranking for notes and documents |

## Getting started

You need:

- Flutter 3.47.2 (the version used by the release build) and the Android SDK
- JDK 17 or later
- A phone with Android 8.0 (API 26) or later. The built-in on-device speech
  recognition needs Android 12 or later; older phones can use a downloaded model.

```bash
git clone https://github.com/vimalsnama5-byte/myofflineai.git
cd myofflineai
flutter pub get
flutter run
```

On first launch, choose a language model to download:

| Model | Download | Good for |
|---|---|---|
| SmolLM2 360M | about 390 MB | Simple answers |
| Qwen2.5 0.5B | about 400 MB | Phones with less memory |
| Llama 3.2 1B | about 810 MB | Better answers; needs about 2 GB of free RAM |

These are small models. They can make mistakes, so check anything important.

## Project structure

```text
lib/
  i18n/       App text for each language
  models/     Model catalog and supported languages
  services/   Chat, speech, documents, storage and downloads
  ui/         Screens, avatar and animations
android/      Android project and native speech recognition
store/        Play Store artwork and its sources
test/         Unit tests
```

A good place to start reading is
[`assistant_controller.dart`](lib/services/assistant_controller.dart), which
connects voice, search, the language model and the avatar.

## Release pipeline

Each push to `main` runs a
[GitHub Actions workflow](.github/workflows/play-release.yml) that builds a
signed app bundle and uploads it to Google Play's closed testing track.
Signing keys are stored in GitHub secrets, never in this repository. See
[PLAY_STORE.md](PLAY_STORE.md) for the setup.

## Privacy

Chats, notes and imported documents are stored on the device. The app goes
online to download models and to load the online model catalog when you open
it. If you use the phone's own text-to-speech with an online voice, that
provider may process the reply text. Read the full
[privacy policy](PRIVACY_POLICY.md).

## Contributing

Bug reports and ideas are welcome: please
[open an issue](https://github.com/vimalsnama5-byte/myofflineai/issues).
Checking translations and testing voices in your own language is especially
useful.

## Credits

Packet AI depends on the open-source projects and models listed above. Models
are downloaded separately and keep their own licences. Llama 3.2 is licensed
under the Llama 3.2 Community License, Copyright © Meta Platforms, Inc.
The realistic 3D avatar comes from
[TalkingHead](https://github.com/met4citizen/TalkingHead).

Developed by [vimalsnama5-byte](https://github.com/vimalsnama5-byte), with
Claude Code as an AI pair programmer.
