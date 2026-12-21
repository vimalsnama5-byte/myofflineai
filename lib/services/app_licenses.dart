import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Licence texts for the app and for native libraries that Flutter cannot
/// find by itself (it only collects the LICENSE files of Dart packages).
class AppLicenses {
  AppLicenses._();

  static const gplAsset = 'assets/licenses/gpl-3.0.txt';

  static const _bundled = <String, List<String>>{
    // sherpa-onnx builds eSpeak NG and piper-phonemize into its library.
    gplAsset: ['Packet AI', 'eSpeak NG', 'piper-phonemize'],
    'assets/licenses/piper_phonemize.txt': ['piper-phonemize'],
    'assets/licenses/llama_cpp.txt': ['llama.cpp'],
    'assets/licenses/onnxruntime.txt': ['ONNX Runtime'],
    'assets/licenses/litert_lm.txt': ['LiteRT-LM'],
    'assets/licenses/filament.txt': ['Filament'],
    'assets/licenses/pdfium.txt': ['PDFium'],
  };

  static bool _registered = false;

  /// Adds the bundled texts to Flutter's licence list. Texts are read only
  /// when that list is opened.
  static void register() {
    if (_registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() async* {
      for (final e in _bundled.entries) {
        yield LicenseEntryWithLineBreaks(
            e.value, await rootBundle.loadString(e.key));
      }
    });
  }
}
