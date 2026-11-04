# Packet AI

A private personal AI assistant for Android that runs fully offline:
llama.cpp for chat, on-device speech recognition and text-to-speech, local
notes / documents / memory, and a talking avatar with Papagayo lip sync.

- Publishing on Google Play: [PLAY_STORE.md](PLAY_STORE.md)
- Privacy policy: [PRIVACY_POLICY.md](PRIVACY_POLICY.md)

## Build

```bash
flutter pub get
flutter build appbundle --release   # needs android/key.properties, see PLAY_STORE.md
```
