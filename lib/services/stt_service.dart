import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:speech_to_text/speech_to_text.dart';

import 'model_manager.dart';

/// Offline speech-to-text over sherpa-onnx Whisper + `record` mic capture.
///
/// Push-to-talk flow: [startListening] opens the mic stream and feeds
/// samples into an [sherpa.OfflineStream]; [stopAndTranscribe] decodes.
/// A lightweight energy VAD auto-finishes after ~1.4 s of trailing silence.
class SttService {
  sherpa.OfflineRecognizer? _recognizer;
  bool _isNemo = false;
  AudioRecorder? _recorder;
  bool _autoStop = true;
  StreamSubscription<Uint8List>? _micSub;
  final _pending = <Float32List>[];

  // Silence detection state.
  double _noiseFloor = 0.008;
  double _silenceMs = 0;
  bool _heardSpeech = false;
  void Function()? onSilenceTimeout;
  void Function(double level)? onLevel;

  bool get isListening => _deviceMode ? _deviceActive : _micSub != null;

  static const _silenceLimitMs = 1400;
  static const _sampleRate = 16000;

  // ---- phone (built-in) speech recognition --------------------------------

  /// True when the phone's own recognizer is used instead of a model.
  bool _deviceMode = false;
  bool get usesDevice => _deviceMode;
  final SpeechToText _device = SpeechToText();
  bool _deviceInit = false;
  String _deviceLocale = 'en_IN';
  bool _deviceActive = false; // a take is in progress (may span sessions)
  final _deviceDone = <String>[]; // final text of finished sessions
  String _devicePartial = '';
  Completer<void>? _deviceFinal;

  /// Android locale ids per app language (underscore form).
  static String deviceLocaleFor(String code) => switch (code) {
        'en' => 'en_IN',
        'zh' => 'zh_CN',
        'es' => 'es_ES',
        'fr' => 'fr_FR',
        'de' => 'de_DE',
        'pt' => 'pt_BR',
        'ru' => 'ru_RU',
        'id' => 'id_ID',
        'ar' => 'ar_SA',
        'ur' => 'ur_PK',
        _ => '${code}_IN', // Indian languages
      };

  /// Switches to the phone's built-in speech recognizer for [languageCode]
  /// and frees any loaded model.
  Future<void> useDevice(String languageCode) async {
    await cancel();
    _recognizer?.free();
    _recognizer = null;
    _deviceMode = true;
    _deviceLocale = deviceLocaleFor(languageCode);
  }

  Future<bool> _ensureDeviceInit() async {
    if (_deviceInit) return true;
    _deviceInit = await _device.initialize(
      onStatus: _onDeviceStatus,
      onError: (e) {
        // "no match"/"speech timeout" just end the session.
        _deviceFinal?.complete();
        _deviceFinal = null;
        if (_deviceActive && _autoStop) onSilenceTimeout?.call();
      },
    );
    return _deviceInit;
  }

  void _onDeviceStatus(String status) {
    if (status != SpeechToText.doneStatus &&
        status != SpeechToText.notListeningStatus) {
      return;
    }
    if (status == SpeechToText.doneStatus) {
      _deviceFinal?.complete();
      _deviceFinal = null;
    }
    if (!_deviceActive || status != SpeechToText.doneStatus) return;
    final heard = _sessionHeard;
    _commitPartial();
    if (_autoStop) {
      // The recognizer ended the utterance on silence — same as our VAD.
      onSilenceTimeout?.call();
    } else {
      // Long dictation (voice notes): Android stops after a pause, so
      // keep listening until the user presses stop — but not forever if
      // the recognizer keeps ending with nothing (e.g. language missing).
      _emptyRestarts = heard ? 0 : _emptyRestarts + 1;
      if (_emptyRestarts <= 4) unawaited(_listenDevice());
    }
  }

  int _emptyRestarts = 0;
  bool _sessionHeard = false;

  void _commitPartial() {
    final t = _devicePartial.trim();
    if (t.isNotEmpty) _deviceDone.add(t);
    _devicePartial = '';
  }

  Future<void> _listenDevice() async {
    if (!_deviceActive) return;
    _deviceFinal = Completer<void>();
    _sessionHeard = false;
    await _device.listen(
      onResult: (r) {
        _devicePartial = r.recognizedWords;
        if (r.recognizedWords.trim().isNotEmpty) _sessionHeard = true;
        if (r.finalResult) {
          _commitPartial();
          _deviceFinal?.complete();
          _deviceFinal = null;
        }
      },
      onSoundLevelChange: (db) =>
          onLevel?.call(((db + 2) / 12).clamp(0.0, 1.0).toDouble()),
      listenOptions: SpeechListenOptions(
        listenMode: ListenMode.dictation,
        partialResults: true,
        cancelOnError: false,
        localeId: _deviceLocale,
        pauseFor: Duration(seconds: _autoStop ? 3 : 20),
        listenFor: Duration(minutes: _autoStop ? 1 : 5),
      ),
    );
  }

  Future<bool> _startDevice() async {
    if (!await _ensureDeviceInit()) return false;
    _deviceDone.clear();
    _devicePartial = '';
    _emptyRestarts = 0;
    _deviceActive = true;
    try {
      await _listenDevice();
    } catch (_) {
      _deviceActive = false;
      rethrow;
    }
    return true;
  }

  Future<String> _stopDevice() async {
    final wasActive = _deviceActive;
    _deviceActive = false;
    if (wasActive && _device.isListening) {
      final pending = _deviceFinal;
      await _device.stop();
      // Give the recognizer a moment to deliver its final result.
      if (pending != null) {
        await Future.any([
          pending.future,
          Future<void>.delayed(const Duration(milliseconds: 1500)),
        ]);
      }
    }
    _commitPartial();
    final text = _deviceDone.join(' ').trim();
    _deviceDone.clear();
    return text;
  }

  /// [language] is a Whisper language code ('en', 'ta', 'hi', 'zh', …);
  /// empty string lets Whisper auto-detect. Ignored by .en models and by
  /// NeMo-CTC models (IndicConformer — language baked into the weights).
  Future<void> loadModel(Directory modelDir, {String language = 'en'}) async {
    if (_deviceMode) {
      await _device.cancel();
      _deviceActive = false;
      _deviceMode = false;
    }
    final encoder = await ModelManager.instance
        .findFile(modelDir, r'encoder.*\.onnx$');
    final decoder = await ModelManager.instance
        .findFile(modelDir, r'decoder.*\.onnx$');
    final tokens = await ModelManager.instance
        .findFile(modelDir, r'tokens\.txt$');
    _recognizer?.free();
    _recognizer = null;
    if (encoder == null) {
      // Single-file model: AI4Bharat IndicConformer (NeMo EncDec CTC).
      final nemo = await ModelManager.instance
          .findFile(modelDir, r'model.*\.onnx$');
      if (nemo == null || tokens == null) {
        throw StateError('STT model files missing in ${modelDir.path}');
      }
      _recognizer = sherpa.OfflineRecognizer(
        sherpa.OfflineRecognizerConfig(
          model: sherpa.OfflineModelConfig(
            nemoCtc: sherpa.OfflineNemoEncDecCtcModelConfig(
                model: nemo.path),
            tokens: tokens.path,
            numThreads: 2,
            provider: 'cpu',
          ),
        ),
      );
      _isNemo = true;
      return;
    }
    if (decoder == null || tokens == null) {
      throw StateError('STT model files missing in ${modelDir.path}');
    }
    _recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: encoder.path,
            decoder: decoder.path,
            language: language,
          ),
          tokens: tokens.path,
          numThreads: 2,
          debug: false,
          provider: 'cpu',
        ),
      ),
    );
    _isNemo = false;
  }

  /// [autoStop] ends the take after trailing silence (chat); voice notes
  /// pass false and stop explicitly.
  Future<bool> startListening({bool autoStop = true}) async {
    if (_deviceMode) {
      _autoStop = autoStop;
      return _startDevice();
    }
    final recognizer = _recognizer;
    if (recognizer == null) throw StateError('STT model not loaded');
    _recorder ??= AudioRecorder();
    if (!await _recorder!.hasPermission()) return false;

    _autoStop = autoStop;
    _pending.clear();
    _silenceMs = 0;
    _heardSpeech = false;

    final audioStream = await _recorder!.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
        autoGain: true,
        echoCancel: true,
        noiseSuppress: true,
      ),
    );
    _micSub = audioStream.listen(_onMicData);
    return true;
  }

  void _onMicData(Uint8List chunk) {
    final samples = _pcm16ToFloat(chunk);
    _pending.add(samples);

    // RMS of this chunk for VAD + mic level UI.
    var sum = 0.0;
    for (final s in samples) {
      sum += s * s;
    }
    final rms = samples.isEmpty ? 0.0 : (sum / samples.length);
    onLevel?.call(rms.clamp(0.0, 0.4) * 2.5);

    final ms = chunk.length / 2 / _sampleRate * 1000;
    if (rms > _noiseFloor * 2.5) {
      _heardSpeech = true;
      _silenceMs = 0;
    } else if (_heardSpeech) {
      _silenceMs += ms;
      if (_autoStop && _silenceMs > _silenceLimitMs) {
        _silenceMs = 0;
        _heardSpeech = false;
        onSilenceTimeout?.call();
      }
    } else {
      // Adapt the noise floor slowly while no speech is present.
      _noiseFloor = _noiseFloor * 0.98 + rms * 0.02;
    }
  }

  /// Whisper only handles ~30 s per pass, so long takes are decoded in
  /// segments and joined. NeMo CTC takes much longer chunks.
  static const _segmentSamples = _sampleRate * 28;
  static const _nemoSegmentSamples = _sampleRate * 120;

  Future<String> stopAndTranscribe() async {
    if (_deviceMode) return _stopDevice();
    await _micSub?.cancel();
    _micSub = null;
    await _recorder?.stop();
    final recognizer = _recognizer;
    if (recognizer == null) return '';
    final total = _pending.fold<int>(0, (n, s) => n + s.length);
    final all = Float32List(total);
    var o = 0;
    for (final s in _pending) {
      all.setAll(o, s);
      o += s.length;
    }
    _pending.clear();

    final parts = <String>[];
    final segSize = _isNemo ? _nemoSegmentSamples : _segmentSamples;
    for (var start = 0; start < total; start += segSize) {
      final end = start + segSize > total ? total : start + segSize;
      if (end - start < _sampleRate ~/ 2) break; // skip <0.5 s tails
      final stream = recognizer.createStream();
      try {
        stream.acceptWaveform(
            samples: Float32List.sublistView(all, start, end),
            sampleRate: _sampleRate);
        recognizer.decode(stream);
        final t = recognizer.getResult(stream).text.trim();
        if (t.isNotEmpty) parts.add(t);
      } finally {
        stream.free();
      }
      // Let the UI breathe between segments.
      await Future<void>.delayed(Duration.zero);
    }
    return parts.join(' ');
  }

  Future<void> cancel() async {
    if (_deviceActive) {
      _deviceActive = false;
      _deviceDone.clear();
      _devicePartial = '';
      await _device.cancel();
    }
    await _micSub?.cancel();
    _micSub = null;
    await _recorder?.stop();
    _pending.clear();
  }

  Future<void> dispose() async {
    await cancel();
    _recognizer?.free();
    _recognizer = null;
    await _recorder?.dispose();
    _recorder = null;
  }

  static Float32List _pcm16ToFloat(Uint8List bytes) {
    final n = bytes.lengthInBytes ~/ 2;
    final out = Float32List(n);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }
}
