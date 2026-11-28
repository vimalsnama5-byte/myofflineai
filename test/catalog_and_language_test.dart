import 'package:flutter_test/flutter_test.dart';
import 'package:packet_ai/models/app_language.dart';
import 'package:packet_ai/services/strings.dart';
import 'package:packet_ai/ui/online_models_page.dart';

void main() {
  test('name, provider and parameter range filters intersect', () {
    final model = ApiModel('meta-llama/llama-3.1-8b', 'Llama 3.1', '', 128000);
    expect(model.matches(' LLAMA ', 'meta-llama', 1), isTrue);
    expect(model.matches('', null, 2), isFalse);
    expect(model.matches('', 'another-provider', 1), isFalse);
    expect(model.matches('Gemini', null, 1), isFalse);
    expect(
      ApiModel('org/example-32b', '', '', null).matches('', null, 2),
      isTrue,
    );
    expect(
      ApiModel('org/example-70b', '', '', null).matches('', null, 3),
      isTrue,
    );
  });

  test(
    'context, version numbers and individual experts are not model sizes',
    () {
      for (final id in ['gpt-4.1', 'mixtral-8x7b']) {
        final model = ApiModel('vendor/$id', id, '', 8192);
        expect(model.billions, isNull);
        expect(model.matches('', null, 4), isTrue);
      }
    },
  );

  test(
    'language changes update learning and speech settings for every locale',
    () {
      addTearDown(() => Strings.setLang('en'));
      for (final key in [
        'learn_language',
        'phone_input',
        'learn_subject',
        'msg_hint',
      ]) {
        Strings.setLang('en');
        final english = Strings.t(key);
        for (final l in AppLanguages.all.where((l) => l.code != 'en')) {
          Strings.setLang(l.code);
          expect(
            Strings.t(key),
            isNot(anyOf(key, english)),
            reason: '${l.code}: $key',
          );
        }
      }
    },
  );
}
