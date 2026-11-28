import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:packet_ai/services/phone_capture.dart';

void main() {
  Future<void> skipDelay(Duration _) async {}

  test('early empty device result does not end the mic tap', () async {
    var calls = 0;
    final text = await PhoneCapture().run(
      'ta-IN',
      (_) async => ++calls == 1 ? '' : 'வணக்கம்',
      pause: skipDelay,
    );
    expect(text, 'வணக்கம்');
    expect(calls, 2);
  });

  test(
    'missing regional pack retries the same language, never English',
    () async {
      final locales = <String>[];
      final text = await PhoneCapture().run('ta-IN', (locale) async {
        locales.add(locale);
        if (locale == 'ta-IN') {
          throw const PhoneInputFailure('not installed', 13);
        }
        return 'வணக்கம்';
      }, pause: skipDelay);
      expect(locales, ['ta-IN', 'ta']);
      expect(text, 'வணக்கம்');
    },
  );

  test(
    'repeated early failures are bounded so local fallback can run',
    () async {
      var calls = 0;
      await expectLater(
        PhoneCapture().run('en', (_) async {
          calls++;
          return '';
        }, pause: skipDelay),
        throwsA(isA<PhoneInputFailure>()),
      );
      expect(calls, 3);
    },
  );

  test('an explicit stop during retry never reopens the microphone', () async {
    final capture = PhoneCapture();
    var calls = 0;
    final text = await capture.run('en', (_) async {
      calls++;
      return '';
    }, pause: (_) async => capture.stop());
    expect(text, isEmpty);
    expect(calls, 1);
  });

  test('manual stop preserves a final transcript already in flight', () async {
    final capture = PhoneCapture();
    final result = Completer<String>();
    final text = capture.run('en', (_) => result.future);
    capture.stop();
    result.complete('hello');
    expect(await text, 'hello');
  });
}
