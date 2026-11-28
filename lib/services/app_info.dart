/// Public app / developer details shown to users and Google Play.
class AppInfo {
  AppInfo._();

  static const name = 'Packet AI';

  /// Shown in Settings so testers can tell which build is installed.
  /// Keep in step with `version:` in pubspec.yaml.
  static const version = '1.1.0 (build 3)';

  /// Developer support address: receives in-app reports about AI
  /// responses (required by Google Play's AI-generated content policy).
  /// Must match the contact email on the Play Store listing.
  static const supportEmail = 'vimalsnama5@gmail.com';
}
