/// In-app localization: key → per-language string maps under `lib/i18n/`.
/// `Strings.lang` mirrors the assistant language pref; `Strings.t(k)`
/// falls back to English when a string is missing in the current
/// language (partial translations degrade gracefully).
library;

import '../i18n/lang_ar.dart';
import '../i18n/lang_bn.dart';
import '../i18n/lang_de.dart';
import '../i18n/lang_en.dart';
import '../i18n/lang_es.dart';
import '../i18n/lang_fr.dart';
import '../i18n/lang_gu.dart';
import '../i18n/lang_hi.dart';
import '../i18n/lang_id.dart';
import '../i18n/lang_kn.dart';
import '../i18n/lang_ml.dart';
import '../i18n/lang_mr.dart';
import '../i18n/lang_pt.dart';
import '../i18n/lang_pa.dart';
import '../i18n/lang_ru.dart';
import '../i18n/lang_ta.dart';
import '../i18n/lang_te.dart';
import '../i18n/lang_ur.dart';
import '../i18n/lang_zh.dart';
import '../models/app_language.dart';

class Strings {
  static String lang = 'en';

  /// Validates [code] against the registry (unknown codes → 'en').
  static void setLang(String code) =>
      lang = AppLanguages.isSupported(code) ? code : 'en';

  static String t(String key) =>
      _s[lang]?[key] ?? kStringsEn[key] ?? key;

  static const _s = <String, Map<String, String>>{
    'en': kStringsEn,
    'ta': kStringsTa,
    'hi': kStringsHi,
    'gu': kStringsGu,
    'pa': kStringsPa,
    'ml': kStringsMl,
    'te': kStringsTe,
    'kn': kStringsKn,
    'bn': kStringsBn,
    'mr': kStringsMr,
    'ur': kStringsUr,
    'ar': kStringsAr,
    'zh': kStringsZh,
    'es': kStringsEs,
    'fr': kStringsFr,
    'de': kStringsDe,
    'pt': kStringsPt,
    'ru': kStringsRu,
    'id': kStringsId,
  };
}
