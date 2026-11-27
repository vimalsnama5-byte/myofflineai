import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:speech_to_text/speech_recognition_result.dart';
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

  bool get isListening => _micSub != null || _deviceListening;

  // ---- built-in phone recogniser (Android SpeechRecognizer) ---------------
  //
  // The phone's own speech recognition (Google voice typing on most
  // phones) understands Hindi, Tamil, Telugu, Kannada, Malayalam, Bengali,
  // Marathi, Gujarati, Punjabi, Urdu and more without any download in the
  // app. It runs offline once the phone's offline speech packs for that
  // language are installed; otherwise the phone's speech service may use
  // the network.
  SpeechToText? _speech;
  bool _device = false;
  bool _deviceListening = false;
  bool _userStopped = false;
  String? _deviceLocale;
  String _heard = '';
  Completer<String>? _deviceFinal;

  /// True when the phone's recogniser is the active engine.
  bool get usingDevice => _device;

  /// Switches to the phone's recogniser for [languageCode]. Returns false
  /// when the phone has no speech recognition service.
  Future<bool> useDeviceRecognizer(String languageCode) async {
    final s = _speech ??= SpeechToText();
    final ok = await s.initialize(
      onStatus: _onDeviceStatus,
      onError: (_) => _endDeviceTake(),
    );
    _device = true;
    if (!ok) return false;
    // Prefer the Indian variant ("ta_IN"), else any variant of the
    // language, else let the phone pick.
    try {
      final locales = await s.locales();
      String norm(String id) => id.replaceAll('-', '_').toLowerCase();
      final want = norm('${languageCode}_IN');
      _deviceLocale =
          locales
              .where((l) => norm(l.localeId) == want)
              .firstOrNull
              ?.localeId ??
          locales
              .where((l) => norm(l.localeId).startsWith('${languageCode}_'))
              .firstOrNull
              ?.localeId ??
          (languageCode == 'en' ? null : '${languageCode}_IN');
    } catch (_) {
      _deviceLocale = '${languageCode}_IN';
    }
    return true;
  }

  void _onDeviceStatus(String status) {
    if (status != SpeechToText.doneStatus &&
        status != SpeechToText.notListeningStatus) {
      return;
    }
    final wasListening = _deviceListening;
    _deviceListening = false;
    // The recogniser ended the take on its own (pause in speech).
    if (wasListening && _autoStop && !_userStopped) onSilenceTimeout?.call();
  }

  void _endDeviceTake() {
    _deviceListening = false;
    final f = _deviceFinal;
    if (f != null && !f.isCompleted) f.complete(_heard);
  }

  Future<bool> _startDevice({required bool autoStop}) async {
    final s = _speech;
    if (s == null || !s.isAvailable) return false;
    _autoStop = autoStop;
    _userStopped = false;
    _heard = '';
    _deviceFinal = Completer<String>();
    _deviceListening = true;
    await s.listen(
      onResult: (SpeechRecognitionResult r) {
        _heard = r.recognizedWords;
        if (r.finalResult) _endDeviceTake();
      },
      onSoundLevelChange: (db) =>
          onLevel?.call(((db + 2) / 12).clamp(0.0, 1.0)),
      listenOptions: SpeechListenOptions(
        localeId: _deviceLocale,
        partialResults: true,
        cancelOnError: true,
        listenMode: autoStop ? ListenMode.confirmation : ListenMode.dictation,
        // Chat ends after a short pause; voice notes keep going.
        pauseFor: Duration(seconds: autoStop ? 2 : 30),
        listenFor: Duration(minutes: autoStop ? 1 : 5),
      ),
    );
    return true;
  }

  Future<String> _stopDevice() async {
    _userStopped = true;
    final s = _speech;
    if (s != null && _deviceListening) await s.stop();
    final f = _deviceFinal;
    final text = f == null
        ? _heard
        : await f.future.timeout(
            const Duration(seconds: 3),
            onTimeout: () => _heard,
          );
    _deviceListening = false;
    return text.trim();
  }

  static const _silenceLimitMs = 1400;
  static const _sampleRate = 16000;

  /// [language] is a Whisper language code ('en', 'ta', 'hi', 'zh', …);
  /// empty string lets Whisper auto-detect. Ignored by .en models and by
  /// NeMo-CTC models (IndicConformer — language baked into the weights).
  Future<void> loadModel(Directory modelDir, {String language = 'en'}) async {
    final encoder = await ModelManager.instance.findFile(
      modelDir,
      r'encoder.*\.onnx$',
    );
    final decoder = await ModelManager.instance.findFile(
      modelDir,
      r'decoder.*\.onnx$',
    );
    final tokens = await ModelManager.instance.findFile(
      modelDir,
      r'tokens\.txt$',
    );
    _recognizer?.free();
    _recognizer = null;
    _device = false;
    if (encoder == null) {
      // Single-file model: AI4Bharat IndicConformer (NeMo EncDec CTC).
      final nemo = await ModelManager.instance.findFile(
        modelDir,
        r'model.*\.onnx$',
      );
      if (nemo == null || tokens == null) {
        throw StateError('STT model files missing in ${modelDir.path}');
      }
      _recognizer = sherpa.OfflineRecognizer(
        sherpa.OfflineRecognizerConfig(
          model: sherpa.OfflineModelConfig(
            nemoCtc: sherpa.OfflineNemoEncDecCtcModelConfig(model: nemo.path),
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
    if (_device) return _startDevice(autoStop: autoStop);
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
    if (_device) return _stopDevice();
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
          sampleRate: _sampleRate,
        );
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
    if (_device || _deviceListening) {
      _userStopped = true;
      _deviceListening = false;
      try {
        await _speech?.cancel();
      } catch (_) {}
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
