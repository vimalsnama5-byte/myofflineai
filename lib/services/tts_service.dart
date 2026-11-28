import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../models/app_language.dart';
import 'model_manager.dart';

/// Result of a TTS synthesis: playable WAV plus the raw PCM used to
/// drive avatar lip-sync envelopes.
class SpeechResult {
  final String wavPath;
  final String text;
  final Float32List samples;
  final int sampleRate;
  final Duration duration;
  const SpeechResult({
    required this.wavPath,
    required this.text,
    required this.samples,
    required this.sampleRate,
    required this.duration,
  });
}

/// Which speech engine produces the audio.
enum TtsEngine {
  /// Downloaded sherpa-onnx Piper/VITS voice.
  piper,

  /// The phone's own text-to-speech (Google Speech Services on most
  /// Android phones): voices for every major Indian language — Hindi,
  /// Tamil, Telugu, Kannada, Malayalam, Bengali, Marathi, Gujarati,
  /// Punjabi, Urdu… — offline once the voice data is installed.
  device,
}

/// Text-to-speech rendered to a WAV file and played through audioplayers.
/// Both engines produce PCM samples, so avatar lip sync works the same
/// way for downloaded voices and for the phone's built-in voices.
class TtsService {
  sherpa.OfflineTts? _tts;
  final AudioPlayer _player = AudioPlayer();

  TtsEngine engine = TtsEngine.piper;
  FlutterTts? _device;
  String? _deviceLocale;

  /// BCP-47 locale used for the phone's voices, per app language.
  static String localeFor(String code) => switch (code) {
        'en' => 'en-IN',
        'zh' => 'zh-CN',
        'es' => 'es-ES',
        'fr' => 'fr-FR',
        'de' => 'de-DE',
        'pt' => 'pt-BR',
        'ru' => 'ru-RU',
        'id' => 'id-ID',
        'ar' => 'ar',
        _ => '$code-IN', // Indian languages
      };

  /// Switches to the phone's voice for [languageCode]. Returns false when
  /// the phone has no voice for it (the user can install one from the
  /// system text-to-speech settings).
  Future<bool> useDeviceVoice(String languageCode) async {
    final t = _device ??= FlutterTts();
    await t.awaitSynthCompletion(true);
    final locale = localeFor(languageCode);
    _deviceLocale = null;
    var ok = await t.isLanguageAvailable(locale) == true;
    if (!ok && locale.contains('-')) {
      // Some engines only know the bare language ("ta").
      final bare = locale.split('-').first;
      if (await t.isLanguageAvailable(bare) == true) {
        ok = true;
        _deviceLocale = bare;
      }
    } else {
      _deviceLocale = locale;
    }
    if (ok) {
      await t.setLanguage(_deviceLocale!);
      await t.setSpeechRate(0.5); // Android's normal pace
      await t.setPitch(1.0);
    }
    engine = TtsEngine.device;
    return ok;
  }

  /// Whether the phone reports a voice for [languageCode].
  Future<bool> deviceHasVoice(String languageCode) async {
    final t = _device ??= FlutterTts();
    final locale = localeFor(languageCode);
    return await t.isLanguageAvailable(locale) == true ||
        await t.isLanguageAvailable(locale.split('-').first) == true;
  }

  AudioPlayer get player => _player;
  Stream<void> get onComplete => _player.onPlayerComplete;

  Future<void> loadModel(Directory modelDir) async {
    final model =
        await ModelManager.instance.findFile(modelDir, r'\.onnx$');
    var tokens =
        await ModelManager.instance.findFile(modelDir, r'tokens\.txt$');
    final dataDir =
        await ModelManager.instance.findDir(modelDir, r'espeak');
    if (model == null) {
      throw StateError('TTS model files missing in ${modelDir.path}');
    }
    // Community Piper voices ship no tokens.txt — synthesize it from the
    // phoneme_id_map inside the model's .onnx.json (same mapping sherpa
    // expects: one "<token> <id>" per line). A file we generated in an
    // earlier run is regenerated every load — older builds wrote
    // multi-codepoint keys that make sherpa exit() the whole app, and
    // those stale files persist on disk.
    final genFlag = File(p.join(modelDir.path, '.generated_tokens'));
    if (await genFlag.exists()) {
      try {
        await tokens?.delete();
      } catch (_) {}
      tokens = null;
    }
    tokens ??= await _generateTokensFile(modelDir);
    if (tokens == null) {
      throw StateError('TTS tokens.txt missing and cannot be generated');
    }
    if (dataDir == null) {
      throw StateError('TTS espeak-ng-data missing — re-download the voice');
    }
    await _ensurePiperMetadata(modelDir, model);
    _tts?.free();
    engine = TtsEngine.piper;
    _tts = sherpa.OfflineTts(
      sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          vits: sherpa.OfflineTtsVitsModelConfig(
            model: model.path,
            tokens: tokens.path,
            dataDir: dataDir.path,
          ),
          numThreads: 2,
          debug: false,
          provider: 'cpu',
        ),
      ),
    );
  }

  bool get isLoaded =>
      engine == TtsEngine.device ? _deviceLocale != null : _tts != null;

  /// Synthesizes [text] to a WAV file on disk. Returns null for empty text.
  /// [slot] picks the file name so the next sentence can be prepared while
  /// the current one is still playing.
  Future<SpeechResult?> synthesize(String text, {int slot = 0}) async {
    if (engine == TtsEngine.device) return _synthesizeDevice(text, slot);
    final tts = _tts;
    final trimmed = text.trim();
    if (tts == null || trimmed.isEmpty) return null;
    final audio = tts.generate(text: trimmed, sid: 0, speed: 1.0);
    if (audio.sampleRate <= 0 || audio.samples.isEmpty) return null;

    final tmp = await getTemporaryDirectory();
    final wavPath = p.join(tmp.path, 'packet_tts_$slot.wav');
    sherpa.writeWave(
      filename: wavPath,
      samples: audio.samples,
      sampleRate: audio.sampleRate,
    );
    return SpeechResult(
      wavPath: wavPath,
      text: trimmed,
      samples: audio.samples,
      sampleRate: audio.sampleRate,
      duration: Duration(
        microseconds:
            (audio.samples.length / audio.sampleRate * 1e6).round(),
      ),
    );
  }

  Future<SpeechResult?> _synthesizeDevice(String text, int slot) async {
    final t = _device;
    final trimmed = text.trim();
    if (t == null || _deviceLocale == null || trimmed.isEmpty) return null;
    final tmp = await getTemporaryDirectory();
    final wavPath = p.join(tmp.path, 'packet_tts_dev_$slot.wav');
    final file = File(wavPath);
    if (await file.exists()) await file.delete();
    // The plugin never completes the call when the engine reports an
    // error, so bound it.
    final done = await Future.any([
      t.synthesizeToFile(trimmed, wavPath, true).then((r) => r == 1),
      Future.delayed(const Duration(seconds: 25), () => false),
    ]);
    if (!done || !await file.exists()) return null;
    final wav = _readWav(await file.readAsBytes());
    if (wav == null) return null;
    final (samples, rate) = wav;
    return SpeechResult(
      wavPath: wavPath,
      text: trimmed,
      samples: samples,
      sampleRate: rate,
      duration:
          Duration(microseconds: (samples.length / rate * 1e6).round()),
    );
  }

  /// Decodes a PCM WAV (8/16-bit, any channel count) to mono floats.
  static (Float32List, int)? _readWav(Uint8List bytes) {
    if (bytes.length < 44) return null;
    final b = ByteData.sublistView(bytes);
    String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
    if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
    var rate = 0, channels = 1, bits = 16, format = 1;
    var o = 12;
    while (o + 8 <= bytes.length) {
      final id = tag(o);
      var size = b.getUint32(o + 4, Endian.little);
      final body = o + 8;
      if (id == 'fmt ') {
        format = b.getUint16(body, Endian.little);
        channels = max(1, b.getUint16(body + 2, Endian.little));
        rate = b.getUint32(body + 4, Endian.little);
        bits = b.getUint16(body + 14, Endian.little);
      } else if (id == 'data') {
        // Streamed files may leave the size unset.
        if (size == 0 || body + size > bytes.length) {
          size = bytes.length - body;
        }
        if (format != 1 || rate <= 0 || (bits != 16 && bits != 8)) {
          return null;
        }
        final frameBytes = channels * bits ~/ 8;
        final n = size ~/ frameBytes;
        final out = Float32List(n);
        for (var i = 0; i < n; i++) {
          final at = body + i * frameBytes;
          out[i] = bits == 16
              ? b.getInt16(at, Endian.little) / 32768.0
              : (bytes[at] - 128) / 128.0;
        }
        return n == 0 ? null : (out, rate);
      }
      o = body + size + (size & 1);
    }
    return null;
  }

  /// Per-[windowMs] RMS envelope of [samples], normalized 0..1.
  /// Used to drive mouth morph weights in sync with playback.
  List<double> amplitudeEnvelope(Float32List samples, int sampleRate,
      {int windowMs = 50}) {
    final window = max(1, sampleRate * windowMs ~/ 1000);
    final out = <double>[];
    var peak = 1e-6;
    for (var i = 0; i < samples.length; i += window) {
      var sum = 0.0;
      final end = min(i + window, samples.length);
      for (var j = i; j < end; j++) {
        sum += samples[j] * samples[j];
      }
      final rms = sqrt(sum / (end - i));
      if (rms > peak) peak = rms;
      out.add(rms);
    }
    return out.map((v) => (v / peak).clamp(0.0, 1.0)).toList();
  }

  Future<void> play(SpeechResult result) =>
      _player.play(DeviceFileSource(result.wavPath));

  /// Plays and completes when playback ends (or is stopped). The duration
  /// fallback covers players that never report completion after stop().
  /// [onStarted] fires once playback has actually begun — the avatar
  /// starts its lip-sync clock there so the mouth matches the voice.
  Future<void> playAndWait(SpeechResult result,
      {void Function()? onStarted}) async {
    final done = _player.onPlayerComplete.first;
    await _player.play(DeviceFileSource(result.wavPath));
    onStarted?.call();
    await Future.any([
      done,
      Future<void>.delayed(result.duration + const Duration(milliseconds: 700)),
    ]);
  }

  Future<void> stop() => _player.stop();

  /// Official rhasspy (and community) Piper .onnx files carry no
  /// sherpa-onnx metadata. Without `comment=piper` + the espeak `voice`,
  /// sherpa can't pick the espeak phonemizer and the voice fails to
  /// load or speaks garbage. ONNX files are protobuf `ModelProto`
  /// messages, so `metadata_props` (field 14) entries can simply be
  /// appended to the end of the file — exactly how the sherpa mirrors
  /// were made. Done once per install (marker file).
  ///
  /// `language` must be non-empty: sherpa reads it as a required field and
  /// calls exit() (silently killing the app) when it is missing or empty.
  Future<void> _ensurePiperMetadata(Directory modelDir, File model) async {
    final marker = File(p.join(modelDir.path, '.sherpa_meta'));
    final state = await marker.exists() ? await marker.readAsString() : '';
    if (state == 'present' || state == 'v2') return;
    if (state == 'patched') {
      // Patched by an earlier build that could leave `language` empty —
      // append a fixed entry (ONNX Runtime keeps the last duplicate key).
      final cfg = await _piperConfig(modelDir);
      await model.writeAsBytes(
          _metaBytes({'language': _languageName(cfg)}),
          mode: FileMode.append,
          flush: true);
      await marker.writeAsString('v2');
      return;
    }
    // Already has it (sherpa mirror)? The props sit at the file's end.
    final raf = await model.open();
    List<int> tail;
    try {
      final len = await raf.length();
      final n = min(len, 4096);
      await raf.setPosition(len - n);
      tail = await raf.read(n);
    } finally {
      await raf.close();
    }
    final tailStr = latin1.decode(tail, allowInvalid: true);
    if (tailStr.contains('has_espeak') && tailStr.contains('comment')) {
      await marker.writeAsString('present');
      return;
    }
    final cfg = await _piperConfig(modelDir);
    if (cfg == null) return; // not a Piper voice
    final espeak = (cfg['espeak'] as Map?)?['voice'] as String?;
    if (espeak == null || espeak.isEmpty) return;
    final meta = <String, String>{
      'model_type': 'vits',
      'comment': 'piper',
      'language': _languageName(cfg),
      'voice': espeak,
      'has_espeak': '1',
      'n_speakers': '${cfg['num_speakers'] ?? 1}',
      'sample_rate': '${(cfg['audio'] as Map?)?['sample_rate'] ?? 22050}',
    };
    await model.writeAsBytes(_metaBytes(meta),
        mode: FileMode.append, flush: true);
    await marker.writeAsString('v2');
  }

  Future<Map<String, dynamic>?> _piperConfig(Directory modelDir) async {
    final f = await ModelManager.instance.findFile(modelDir, r'\.onnx\.json$');
    if (f == null) return null;
    try {
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// English language name for sherpa's required `language` field. Some
  /// community voices (e.g. Tamil Rasa) omit `name_english`.
  static String _languageName(Map<String, dynamic>? cfg) {
    final lang = cfg?['language'] as Map?;
    final english = lang?['name_english'] as String?;
    if (english != null && english.trim().isNotEmpty) return english;
    final code = ((lang?['code'] as String?) ??
            ((cfg?['espeak'] as Map?)?['voice'] as String?) ??
            '')
        .split(RegExp('[-_]'))
        .first;
    if (AppLanguages.isSupported(code)) return AppLanguages.byCode(code).name;
    return code.isEmpty ? 'Unknown' : code;
  }

  /// ModelProto.metadata_props (field 14) entries, ready to append.
  static List<int> _metaBytes(Map<String, String> meta) {
    final out = BytesBuilder();
    for (final e in meta.entries) {
      final entry = BytesBuilder()
        ..add(_pbString(1, e.key))
        ..add(_pbString(2, e.value));
      final bytes = entry.toBytes();
      out
        ..addByte((14 << 3) | 2) // length-delimited field 14
        ..add(_varint(bytes.length))
        ..add(bytes);
    }
    return out.toBytes();
  }

  static List<int> _pbString(int field, String value) {
    final b = utf8.encode(value);
    return [(field << 3) | 2, ..._varint(b.length), ...b];
  }

  static List<int> _varint(int v) {
    final out = <int>[];
    while (v >= 0x80) {
      out.add((v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.add(v);
    return out;
  }

  /// Builds a sherpa `tokens.txt` (`<token> <id>` per line) from the
  /// `phoneme_id_map` inside the Piper model's `.onnx.json` sidecar.
  Future<File?> _generateTokensFile(Directory modelDir) async {
    final cfg =
        await ModelManager.instance.findFile(modelDir, r'\.onnx\.json$');
    if (cfg == null) return null;
    try {
      final json =
          jsonDecode(await cfg.readAsString()) as Map<String, dynamic>;
      final map = json['phoneme_id_map'] as Map<String, dynamic>?;
      if (map == null || map.isEmpty) return null;
      final buf = StringBuffer();
      for (final entry in map.entries) {
        // sherpa's Piper frontend maps one char32 per token — a
        // multi-codepoint key makes it exit() the whole app, so
        // anything that can't fit one codepoint must be skipped.
        if (entry.key.runes.length != 1) continue;
        final ids = entry.value;
        final id = ids is List ? ids.first : ids;
        buf.writeln('${entry.key}\t$id');
      }
      final out = File('${modelDir.path}${Platform.pathSeparator}tokens.txt');
      await out.writeAsString(buf.toString());
      // Mark as generated (vs. shipped) so the next load regenerates it.
      await File('${modelDir.path}${Platform.pathSeparator}.generated_tokens')
          .writeAsString('1');
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<void> dispose() async {
    await _device?.stop();
    await _player.dispose();
  }
}
