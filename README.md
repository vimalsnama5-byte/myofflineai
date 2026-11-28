# Packet AI

A private personal AI assistant for Android that runs fully offline:
llama.cpp for chat, on-device speech recognition and text-to-speech, local
notes / documents / memory, and a talking avatar with Papagayo lip sync.

- Publishing on Google Play: [PLAY_STORE.md](PLAY_STORE.md)
- Privacy policy: [PRIVACY_POLICY.md](PRIVACY_POLICY.md)

## Build

Test APK for your phone (64-bit ARM):

```bash
flutter pub get
flutter build apk --release --split-per-abi --target-platform android-arm64
```

Install `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.

Google Play upload:

```bash
flutter build appbundle --release   # needs android/key.properties, see PLAY_STORE.md
```
