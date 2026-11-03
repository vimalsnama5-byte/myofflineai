import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Drives the GLB avatar inside a [ViewerWidget]: loads the model,
/// discovers morph targets for lip sync + blinking, and plays an idle
/// skeletal animation when the model ships one.
class AvatarController {
  ThermionViewer? _viewer;
  ThermionAsset? _asset;

  /// child entity -> (all morph names, index of mouth target, L/R blink idx)
  final Map<ThermionEntity, _MorphInfo> _morphEntities = {};

  List<double> _envelope = const [];
  int _envIndex = 0;
  Timer? _lipTimer;
  Timer? _blinkTimer;
  final _rng = Random();
  bool _speaking = false;

  bool get hasAvatar => _asset != null;

  /// Diagnostic sink (wired to the app's Debug logs).
  void Function(String message)? onLog;

  Future<void> attach(ThermionViewer viewer, String glbPath) async {
    _viewer = viewer;
    final bytes = await File(glbPath).readAsBytes();
    _asset = await viewer.loadGltfFromBuffer(bytes);
    await _asset!.transformToUnitCube();
    try {
      await _scanMorphs();
    } catch (e) {
      // No usable morph targets — avatar still renders, just no lip sync.
      onLog?.call('morph scan failed: $e');
    }
    onLog?.call('mouth=${_hasMouth ? 'yes' : 'no'} '
        'faces=${_morphEntities.length}');
    try {
      await _startIdleAnimation();
    } catch (e) {
      onLog?.call('animation failed: $e');
    }
    onLog?.call('idle=$_idleAnim talk=$_talkAnim');
    try {
      await _frameCamera();
    } catch (e) {
      onLog?.call('camera failed: $e');
    }
    _startBlinkLoop();
  }

  /// After transformToUnitCube the asset fits a 1×1×1 box at the origin.
  /// Characters with a head bone get a close-up (face for lip-sync models,
  /// upper body for gesture-only ones); others get the whole-model view.
  Future<void> _frameCamera() async {
    final viewer = _viewer;
    if (viewer == null) return;
    final camera = await viewer.getActiveCamera();
    final hasSkeleton = await _hasSkeleton();
    if (!hasSkeleton) {
      // Head-only / prop models: show the whole unit cube.
      await camera.lookAt(vm.Vector3(0, 0.05, 1.5), focus: vm.Vector3(0, 0, 0));
      onLog?.call('camera: whole model');
      return;
    }
    // Full-body character: the head sits near the top of the unit cube.
    // Use the real head bone when it looks plausible, else a safe estimate.
    var head = await _headPosition();
    if (head == null || head.y < 0.1 || head.y > 0.55 || head.x.abs() > 0.2) {
      head = vm.Vector3(0, 0.38, 0);
    }
    final face = _hasMouth;
    final focus = vm.Vector3(head.x, head.y - (face ? 0.03 : 0.15), head.z);
    await camera.lookAt(
        vm.Vector3(focus.x, focus.y + 0.02, focus.z + (face ? 0.6 : 1.1)),
        focus: focus);
    onLog?.call('camera: ${face ? 'face' : 'upper body'} at '
        '${head.y.toStringAsFixed(2)}');
  }

  Future<bool> _hasSkeleton() async {
    try {
      return (await _asset!.getBoneCount()) > 0;
    } catch (_) {
      return false;
    }
  }

  /// World position of the skeleton's head bone, if the model has one.
  Future<vm.Vector3?> _headPosition() async {
    final asset = _asset;
    if (asset == null) return null;
    try {
      final names = await asset.getBoneNames();
      if (names.isEmpty) return null;
      final lower = names.map((n) => n.toLowerCase()).toList();
      var i = lower.indexWhere((n) =>
          n == 'head' ||
          n.endsWith(':head') ||
          n.endsWith('_head') ||
          n.endsWith('.head'));
      if (i < 0) {
        i = lower.indexWhere((n) =>
            n.contains('head') && !n.contains('top') && !n.contains('end'));
      }
      if (i < 0) return null;
      final bones = await asset.getBones();
      if (i >= bones.length) return null;
      return (await asset.getWorldTransform(entity: bones[i])).getTranslation();
    } catch (_) {
      return null;
    }
  }

  Future<void> _scanMorphs() async {
    final asset = _asset;
    if (asset == null) return;
    _morphEntities.clear();
    final children = await asset.getChildEntities();
    for (final entity in children) {
      final names = await asset.getMorphTargetNames(entity: entity);
      if (names.isEmpty) continue;
      // Names may be prefixed, e.g. "Face_Blendshape.Fcl_MTH_A" (VRM).
      final lower = names
          .map((n) => n.toLowerCase().split('.').last.split('/').last)
          .toList();
      int find(List<String> exact) {
        for (final e in exact) {
          final i = lower.indexOf(e);
          if (i >= 0) return i;
        }
        return -1;
      }

      // Ordered by quality: real jaw/viseme shapes first, expression last.
      var mouthIdx = find([
        'jawopen', 'mouthopen', 'viseme_aa', 'fcl_mth_a', 'mth_a', 'vrc.v_aa',
        'a', 'aa',
      ]);
      if (mouthIdx < 0) mouthIdx = lower.indexWhere((n) => n.contains('surprised'));
      // Extra mouth shapes for variety while talking (O, E/I, U).
      final visemes = [
        find(['fcl_mth_o', 'viseme_o', 'mouthfunnel', 'o', 'oh']),
        find(['fcl_mth_e', 'viseme_e', 'mouthstretch_l', 'e', 'ee']),
        find(['fcl_mth_i', 'viseme_i', 'mouthsmile_l', 'i', 'ih']),
        find(['fcl_mth_u', 'viseme_u', 'mouthpucker', 'u', 'ou']),
      ].where((i) => i >= 0 && i != mouthIdx).toList();

      bool isClose(String n) =>
          n.contains('blink') ||
          n.contains('eye_close') ||
          n.contains('eyesclosed') ||
          n.contains('eyeclose');
      bool side(String n, String s) =>
          n.endsWith('_$s') || n.endsWith(s == 'l' ? 'left' : 'right');
      var blinkL = lower.indexWhere((n) => isClose(n) && side(n, 'l'));
      final blinkR = lower.indexWhere((n) => isClose(n) && side(n, 'r'));
      // Single combined blink shape (e.g. "Fcl_EYE_Close").
      if (blinkL < 0 && blinkR < 0) blinkL = lower.indexWhere(isClose);
      final smile = lower.indexWhere((n) => n.contains('smile'));
      if (mouthIdx >= 0 || blinkL >= 0) {
        _morphEntities[entity] = _MorphInfo(
          count: names.length,
          mouth: mouthIdx,
          blinkL: blinkL,
          blinkR: blinkR,
          smile: smile,
          visemes: visemes,
        );
      }
    }
  }

  String? _idleAnim;
  String? _talkAnim;

  static String? _findAnim(List<String> names, List<String> keywords) {
    for (final k in keywords) {
      for (final n in names) {
        if (n.toLowerCase().contains(k)) return n;
      }
    }
    return null;
  }

  /// Only plays a genuine idle clip — never "first animation" (that made
  /// Michelle dance and facecap's baked face-capture clip override lip sync).
  Future<void> _startIdleAnimation() async {
    final asset = _asset;
    if (asset == null) return;
    final names = await asset.getGltfAnimationNames();
    _idleAnim = _findAnim(names, ['idle', 'breath', 'standing', 'wait']);
    // Gesture used while speaking when the model has no mouth shapes.
    _talkAnim =
        _findAnim(names, ['talk', 'speak', 'agree', 'yes', 'nod', 'wave']);
    if (_idleAnim != null) {
      await asset.playGltfAnimationByName(_idleAnim!,
          loop: true, crossfade: 0.3);
    }
  }

  bool get _hasMouth => _morphEntities.values.any((i) => i.mouth >= 0);

  void _startBlinkLoop() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer.periodic(
      Duration(milliseconds: 2200 + _rng.nextInt(2600)),
      (_) => _blink(),
    );
  }

  bool _eyesClosed = false;
  double _mouth = 0;
  int _viseme = -1; // index into _MorphInfo.visemes, -1 = plain "A"

  Future<void> _blink() async {
    _eyesClosed = true;
    await _applyWeights();
    await Future.delayed(const Duration(milliseconds: 130));
    _eyesClosed = false;
    // While speaking, the lip timer re-applies weights on its next tick.
    if (!_speaking) await _applyWeights();
  }

  /// Writes the full weight array (eyes + mouth) — morph APIs replace all
  /// weights at once, so every writer must include every channel.
  Future<void> _applyWeights() async {
    for (final entry in _morphEntities.entries) {
      final info = entry.value;
      final w = List<double>.filled(info.count, 0);
      if (info.smile >= 0) w[info.smile] = 0.2;
      if (_eyesClosed) {
        if (info.blinkL >= 0) w[info.blinkL] = 1;
        if (info.blinkR >= 0) w[info.blinkR] = 1;
      }
      if (info.mouth >= 0) {
        final v = info.visemes.isEmpty ? -1 : _viseme % info.visemes.length;
        if (_viseme < 0 || v < 0) {
          w[info.mouth] = _mouth;
        } else {
          w[info.mouth] = _mouth * 0.45;
          w[info.visemes[v]] = _mouth * 0.85;
        }
      }
      await _asset?.setMorphTargetWeights(entry.key, w);
    }
  }

  /// Start lip-syncing to a playback envelope (values 0..1 per ~50 ms tick).
  /// Models without mouth shapes play a talking gesture instead.
  void startSpeaking(List<double> envelope) {
    final asset = _asset;
    if (asset == null) return;
    _speaking = true;
    _envelope = envelope;
    _envIndex = 0;
    _lipTimer?.cancel();
    if (!_hasMouth) {
      // Keep one continuous gesture across sentences; the controller calls
      // stopSpeaking() when the whole reply has been spoken.
      if (_talkAnim != null && !_talkPlaying) {
        _talkPlaying = true;
        unawaited(asset.playGltfAnimationByName(_talkAnim!,
            loop: true, crossfade: 0.25));
      }
      return;
    }
    _lipTimer = Timer.periodic(const Duration(milliseconds: 50), (t) async {
      if (_envIndex >= _envelope.length) {
        await stopSpeaking();
        return;
      }
      // Shape the curve so quiet speech still reads as mouth movement.
      final v = _envelope[_envIndex++];
      _mouth = pow(v, 0.6).clamp(0.0, 1.0).toDouble();
      // New "syllable" shape every ~150 ms: plain A or a random O/E/I/U.
      if (_envIndex % 3 == 0) {
        _viseme = _rng.nextDouble() < 0.4 ? -1 : _rng.nextInt(4);
      }
      await _applyWeights();
    });
  }

  bool _talkPlaying = false;

  Future<void> stopSpeaking() async {
    _speaking = false;
    _lipTimer?.cancel();
    _lipTimer = null;
    _mouth = 0;
    _viseme = -1;
    await _applyWeights();
    final asset = _asset;
    if (!_talkPlaying || asset == null || _talkAnim == null) return;
    _talkPlaying = false;
    // Return from the talking gesture to idle (or rest pose).
    if (_idleAnim != null) {
      await asset.playGltfAnimationByName(_idleAnim!,
          loop: true, crossfade: 0.3);
    } else {
      await asset.stopGltfAnimationByName(_talkAnim!);
    }
  }

  /// Small "listening" cue — nod via a subtle smile weight bump.
  Future<void> poke() async {
    if (_speaking) return;
    _mouth = 0.15;
    await _applyWeights();
    await Future.delayed(const Duration(milliseconds: 180));
    if (!_speaking) {
      _mouth = 0;
      await _applyWeights();
    }
  }

  static vm.Vector3 cameraPosition() => vm.Vector3(0, 0, 1.9);

  /// Forget the current viewer without touching it (its widget is gone).
  void detach() {
    _lipTimer?.cancel();
    _blinkTimer?.cancel();
    _lipTimer = null;
    _speaking = false;
    _talkPlaying = false;
    _idleAnim = null;
    _talkAnim = null;
    _asset = null;
    _viewer = null;
    _morphEntities.clear();
  }

  Future<void> dispose() async {
    _lipTimer?.cancel();
    _blinkTimer?.cancel();
    final asset = _asset;
    _asset = null;
    _morphEntities.clear();
    if (asset != null) await _viewer?.destroyAsset(asset);
    _viewer = null;
  }
}

class _MorphInfo {
  final int count;
  final int mouth;
  final int blinkL;
  final int blinkR;
  final int smile;
  final List<int> visemes;
  const _MorphInfo({
    required this.count,
    required this.mouth,
    required this.blinkL,
    required this.blinkR,
    required this.smile,
    required this.visemes,
  });
}
