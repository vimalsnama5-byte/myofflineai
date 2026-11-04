import 'model_catalog.dart';

/// A supported assistant language. Adding a language = one entry here
/// plus a `lib/i18n/lang_<code>.dart` UI-string file (English fallback
/// covers any missing keys).
class AppLanguage {
  /// ISO 639-1 code — the persisted pref value and Strings map key.
  final String code;

  /// English display name, used in the LLM reply-language instruction.
  final String name;

  /// Self-name shown in the picker, e.g. 'தமிழ்'.
  final String nativeName;

  /// sherpa-onnx Whisper language code (usually == [code]).
  final String whisperCode;

  const AppLanguage({
    required this.code,
    required this.name,
    required this.nativeName,
    this.whisperCode = '',
  });

  String get whisper => whisperCode.isEmpty ? code : whisperCode;
}

/// Central registry of supported languages.
class AppLanguages {
  /// Order = picker order: English/Tamil first, then Indian languages,
  /// then global ones.
  static const all = <AppLanguage>[
    AppLanguage(code: 'en', name: 'English', nativeName: 'English'),
    AppLanguage(code: 'ta', name: 'Tamil', nativeName: 'தமிழ்'),
    AppLanguage(code: 'hi', name: 'Hindi', nativeName: 'हिन्दी'),
    AppLanguage(code: 'ml', name: 'Malayalam', nativeName: 'മലയാളം'),
    AppLanguage(code: 'te', name: 'Telugu', nativeName: 'తెలుగు'),
    AppLanguage(code: 'kn', name: 'Kannada', nativeName: 'ಕನ್ನಡ'),
    AppLanguage(code: 'bn', name: 'Bengali', nativeName: 'বাংলা'),
    AppLanguage(code: 'mr', name: 'Marathi', nativeName: 'मराठी'),
    AppLanguage(code: 'gu', name: 'Gujarati', nativeName: 'ગુજરાતી'),
    AppLanguage(code: 'pa', name: 'Punjabi', nativeName: 'ਪੰਜਾਬੀ'),
    AppLanguage(code: 'ur', name: 'Urdu', nativeName: 'اردو'),
    AppLanguage(code: 'ar', name: 'Arabic', nativeName: 'العربية'),
    AppLanguage(code: 'zh', name: 'Chinese (Mandarin)', nativeName: '中文'),
    AppLanguage(code: 'es', name: 'Spanish', nativeName: 'Español'),
    AppLanguage(code: 'fr', name: 'French', nativeName: 'Français'),
    AppLanguage(code: 'de', name: 'German', nativeName: 'Deutsch'),
    AppLanguage(code: 'pt', name: 'Portuguese', nativeName: 'Português'),
    AppLanguage(code: 'ru', name: 'Russian', nativeName: 'Русский'),
    AppLanguage(code: 'id', name: 'Indonesian', nativeName: 'Bahasa Indonesia'),
  ];

  static bool isSupported(String code) => all.any((l) => l.code == code);

  /// Falls back to English for unknown/removed codes.
  static AppLanguage byCode(String code) =>
      all.firstWhere((l) => l.code == code, orElse: () => all.first);

  /// TTS voices in the catalog that speak [code]. Empty = text/STT only.
  static List<ModelSpec> voices(String code) =>
      specsFor(ModelKind.tts).where((s) => s.lang == code).toList();
}
