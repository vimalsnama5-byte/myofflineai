import 'dart:async';

class PhoneInputFailure implements Exception {
  final String message;
  final int? androidCode;
  const PhoneInputFailure(this.message, [this.androidCode]);

  @override
  String toString() => message;
}

/// One mic tap may span multiple short Android recognition sessions. Never
/// reopen the microphone after the caller has explicitly stopped or cancelled.
class PhoneCapture {
  bool _stopped = false;
  void stop() => _stopped = true;

  Future<String> run(
    String locale,
    Future<String> Function(String) listen, {
    Future<void> Function(Duration) pause = Future<void>.delayed,
  }) async {
    final elapsed = Stopwatch()..start();
    var attempts = 0;
    var language = locale;
    while (!_stopped) {
      attempts++;
      try {
        final text = (await listen(language)).trim();
        if (text.isNotEmpty || _stopped) return text;
        // A normal period of silence is not an engine failure.
        if (elapsed.elapsed >= const Duration(seconds: 6)) return '';
        if (attempts >= 3) {
          throw const PhoneInputFailure(
            'Phone recognition ended before it heard speech.',
          );
        }
      } on PhoneInputFailure catch (e) {
        if (_stopped) return '';
        // Android may have the base language installed but not its region.
        if ((e.androidCode == 12 || e.androidCode == 13) &&
            language.contains('-')) {
          language = language.split('-').first;
        } else if (e.androidCode != 8 || attempts >= 3) {
          rethrow;
        }
      }
      await pause(const Duration(milliseconds: 450));
    }
    return '';
  }
}
