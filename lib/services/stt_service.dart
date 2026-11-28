import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:record/record.dart';
import 'package:flutter/services.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'model_manager.dart';
import 'phone_capture.dart';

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
  double _voicedMs = 0;
  bool _heardSpeech = false;
  void Function()? onSilenceTimeout;
  void Function(double level)? onLevel;

  static const _phone = MethodChannel('packet/on_device_stt');
  Future<String>? _phoneResult;
  PhoneCapture? _capture;
  Object? _phoneError;
  bool get isListening => _micSub != null || _phoneResult != null;

  Future<bool> get systemAvailable async => Platform.isAndroid &&
      (await _phone.invokeMethod<bool>('available') ?? false);

  Future<bool> startSystem(String locale) async {
    _recorder ??= AudioRecorder();
    if (!await _recorder!.hasPermission()) return false;
    _phoneError = null;
    final capture = _capture = PhoneCapture();
    final result = capture.run(locale, (language) async {
      try {
        return await _phone.invokeMethod<String>('listen', language) ?? '';
      } on PlatformException catch (e) {
        throw PhoneInputFailure(e.message ?? e.code,
            e.details is int ? e.details as int : null);
      }
    }).then(
      (text) => text,
      onError: (Object e) {
        if (identical(_capture, capture)) _phoneError = e;
        return '';
      },
    );
    _phoneResult = result;
    unawaited(result.then((_) => Timer.run(() {
      if (identical(result, _phoneResult)) onSilenceTimeout?.call();
    })));
    return true;
  }

  static const _silenceLimitMs = 1400;
  static const _sampleRate = 16000;

  /// [language] is a Whisper language code ('en', 'ta', 'hi', 'zh', …);
  /// empty string lets Whisper auto-detect. Ignored by .en models and by
  /// NeMo-CTC models (IndicConformer — language baked into the weights).
  Future<void> loadModel(Directory modelDir, {String language = 'en'}) async {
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
    final recognizer = _recognizer;
    if (recognizer == null) throw StateError('STT model not loaded');
    _recorder ??= AudioRecorder();
    if (!await _recorder!.hasPermission()) return false;

    _autoStop = autoStop;
    _pending.clear();
    _silenceMs = 0;
    _voicedMs = 0;
    _noiseFloor = 0.008;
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
      // A mic-open click alone must not arm the trailing-silence timer.
      _voicedMs += ms;
      if (_voicedMs >= 100) _heardSpeech = true;
      _silenceMs = 0;
    } else if (_heardSpeech) {
      _silenceMs += ms;
      if (_autoStop && _silenceMs > _silenceLimitMs) {
        _silenceMs = 0;
        _heardSpeech = false;
        onSilenceTimeout?.call();
      }
    } else {
      _voicedMs = 0;
      // Adapt the noise floor slowly while no speech is present.
      _noiseFloor = _noiseFloor * 0.98 + rms * 0.02;
    }
  }

  /// Whisper only handles ~30 s per pass, so long takes are decoded in
  /// segments and joined. NeMo CTC takes much longer chunks.
  static const _segmentSamples = _sampleRate * 28;
  static const _nemoSegmentSamples = _sampleRate * 120;

  Future<String> stopAndTranscribe() async {
    final phone = _phoneResult;
    if (phone != null) {
      _capture?.stop();
      try {
        await _phone.invokeMethod<void>('stop');
        final text = await phone.timeout(const Duration(seconds: 5),
            onTimeout: () async {
          await _phone.invokeMethod<void>('cancel');
          throw const PhoneInputFailure('Phone recognition did not finish.');
        });
        final error = _phoneError;
        if (error != null) throw error;
        return text;
      } finally {
        if (identical(phone, _phoneResult)) {
          _phoneResult = null;
          _capture = null;
        }
      }
    }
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
    if (_phoneResult != null) {
      _capture?.stop();
      _capture = null;
      _phoneResult = null;
      await _phone.invokeMethod<void>('cancel');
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
