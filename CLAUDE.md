# Packet AI — notes for Claude

## Building a test APK

Always build local test APKs with exactly:

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64
```

Output: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
Without `android/key.properties` it is signed with the debug key — fine for
installing on a phone, not for Google Play (use `flutter build appbundle
--release` with the upload key for Play; see PLAY_STORE.md).

When handing an APK to the user, check it is fresh (file time) and bump
`version:` in pubspec.yaml plus `AppInfo.version` in
`lib/services/app_info.dart` for each new test build, so the version shown at
the bottom of Settings identifies the build. Remind them to uninstall an older
copy first (a different signing key blocks the update).
