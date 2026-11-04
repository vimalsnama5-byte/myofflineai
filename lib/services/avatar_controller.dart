import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'app_settings.dart';
import 'viseme_track.dart';

/// Drives the GLB avatar inside a [ViewerWidget]: loads the model,
/// discovers morph targets for lip sync + blinking, and plays an idle
/// skeletal animation when the model ships one.
class AvatarController {
  ThermionViewer? _viewer;
  ThermionAsset? _asset;

  /// child entity -> (all morph names, index of mouth target, L/R blink idx)
  final Map<ThermionEntity, _MorphInfo> _morphEntities = {};

  List<double> _envelope = const [];
  List<VisemeSegment>? _track;
  int _envIndex = 0;
  Timer? _lipTimer;
  Timer? _blinkTimer;
  Timer? _swayTimer;
  final _rng = Random();
  bool _speaking = false;

  // Procedural head sway (idle head movement for animation-less models).
  int _headBone = -1;
  vm.Matrix4? _headRest;
  vm.Vector3 _headPivot = vm.Vector3.zero();
  List<ThermionEntity> _boneTargets = const [];

  bool get hasAvatar => _asset != null;

  /// Diagnostic sink (wired to the app's Debug logs).
  void Function(String message)? onLog;

  Future<void> attach(ThermionViewer viewer, String glbPath) async {
    _viewer = viewer;
    try {
      // Transparent viewport: alpha from Filament composits over Flutter.
      await viewer.view.setBlendMode(BlendMode.transparent);
    } catch (e) {
      onLog?.call('blend mode failed: $e');
    }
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
    await _findHeadBone();
    if (_idleAnim == null) {
      await _relaxArms();
      _startHeadSway();
    }
    try {
      await _frameCamera();
    } catch (e) {
      onLog?.call('camera failed: $e');
    }
    _startBlinkLoop();
  }

  /// Locates the head bone, captures its rest world transform and the
  /// renderable entities that skinning writes go to (reused by the arm
  /// relax pass and the idle sway).
  Future<void> _findHeadBone() async {
    final asset = _asset;
    if (asset == null) return;
    try {
      _boneTargets = <ThermionEntity>[
        asset.entity,
        ...await asset.getChildEntities(),
      ];
      final names =
          (await asset.getBoneNames()).map((n) => n.toLowerCase()).toList();
      if (names.isEmpty) return;
      var i = names.indexWhere((n) =>
          n == 'head' ||
          n.endsWith(':head') ||
          n.endsWith('_head') ||
          n.endsWith('.head'));
      if (i < 0) {
        i = names.indexWhere((n) =>
            n.contains('head') && !n.contains('top') && !n.contains('end'));
      }
      if (i < 0) return;
      final bones = await asset.getBones();
      if (i >= bones.length) return;
      _headBone = i;
      _headRest = await asset.getWorldTransform(entity: bones[i]);
      _headPivot = _headRest!.getTranslation();
      onLog?.call('head bone: ${names[i]}');
    } catch (e) {
      onLog?.call('head bone failed: $e');
    }
  }

  /// Slow sine-driven head tilt/yaw so the avatar isn't statue-still.
  /// Writes the head bone's skinning matrix ~25×/s; skipped entirely
  /// for models with their own skeletal animation.
  void _startHeadSway() {
    if (_headBone < 0 || _headRest == null || _asset == null) return;
    var t = 0.0;
    _swayTimer?.cancel();
    _swayTimer = Timer.periodic(const Duration(milliseconds: 40), (_) async {
      final asset = _asset;
      final rest = _headRest;
      if (asset == null || rest == null) return;
      t += 0.04;
      final q = vm.Quaternion.euler(
        0.030 * sin(t * 1.1),
        0.055 * sin(t * 0.7 + 1.3),
        0.040 * sin(t * 0.9 + 0.5),
      );
      final delta = vm.Matrix4.identity()
        ..multiply(vm.Matrix4.translationValues(
            _headPivot.x, _headPivot.y, _headPivot.z))
        ..multiply(vm.Matrix4.compose(
            vm.Vector3.zero(), q, vm.Vector3.all(1.0)))
        ..multiply(vm.Matrix4.translationValues(
            -_headPivot.x, -_headPivot.y, -_headPivot.z));
      final posed = delta * rest;
      for (final target in _boneTargets) {
        try {
          await asset.setBoneTransform(_headBone, posed, entity: target);
        } catch (_) {}
      }
    });
  }

  /// Drops T-posed arms to the model's sides: finds each arm's bone
  /// chain by name, measures the arm direction in world space and
  /// rigidly rotates the chain about the shoulder pivot toward a
  /// mostly-down target. Skipped when a skeletal idle animation plays
  /// (it would overwrite the pose every frame).
  Future<void> _relaxArms() async {
    final asset = _asset;
    if (asset == null) return;
    try {
      final names =
          (await asset.getBoneNames()).map((n) => n.toLowerCase()).toList();
      final bones = await asset.getBones();
      if (bones.isEmpty || names.length != bones.length) {
        onLog?.call('arms: no usable bone list');
        return;
      }
      const parts = [
        'arm', 'hand', 'wrist', 'elbow', 'thumb', 'index',
        'middle', 'ring', 'pinky', 'little', 'finger'
      ];
      bool onSide(String n, bool left) => left
          ? n.contains('left') ||
              n.contains('_l_') ||
              n.endsWith('_l') ||
              n.endsWith('.l')
          : n.contains('right') ||
              n.contains('_r_') ||
              n.endsWith('_r') ||
              n.endsWith('.r');
      bool isArm(String n) =>
          parts.any(n.contains) &&
          !n.contains('clavicle') &&
          !n.contains('shoulder');
      bool isUpper(String n) =>
          (n.contains('upperarm') || n.contains('upper_arm')) ||
          (n.contains('arm') &&
              !n.contains('fore') &&
              !n.contains('lower') &&
              !n.contains('hand') &&
              !n.contains('wrist'));

      var done = 0;
      for (final left in [true, false]) {
        final chain = <int>[
          for (var i = 0; i < names.length; i++)
            if (isArm(names[i]) && onSide(names[i], left)) i,
        ];
        final root = chain.indexWhere((i) => isUpper(names[i]));
        final hand =
            chain.indexWhere((i) => names[i].contains('hand'));
        if (root < 0 || hand < 0) continue;
        final pivot =
            (await asset.getWorldTransform(entity: bones[chain[root]]))
                .getTranslation();
        final handPos =
            (await asset.getWorldTransform(entity: bones[chain[hand]]))
                .getTranslation();
        final dir = handPos - pivot;
        if (dir.length < 1e-4) continue;
        dir.normalize();
        if (dir.y < -0.5) continue; // arms already relaxed
        // Target: mostly straight down, slightly out to the same side.
        final target = vm.Vector3(dir.x * 0.35, -1, dir.z).normalized();
        final axis = dir.cross(target)..normalize();
        final angle =
            acos(dir.dot(target).clamp(-1.0, 1.0)).clamp(0.0, 1.4);
        final delta = vm.Matrix4.identity()
          ..multiply(
              vm.Matrix4.translationValues(pivot.x, pivot.y, pivot.z))
          ..multiply(vm.Matrix4.compose(vm.Vector3.zero(),
              vm.Quaternion.axisAngle(axis, angle), vm.Vector3.all(1.0)))
          ..multiply(vm.Matrix4.translationValues(
              -pivot.x, -pivot.y, -pivot.z));
        for (final i in chain) {
          final world = await asset.getWorldTransform(entity: bones[i]);
          final posed = delta * world;
          for (final t in _boneTargets) {
            try {
              await asset.setBoneTransform(i, posed, entity: t);
            } catch (_) {}
          }
        }
        done++;
      }
      onLog?.call('arms relaxed: $done');
    } catch (e) {
      onLog?.call('arms failed: $e');
    }
  }

  /// After transformToUnitCube the asset fits a 1×1×1 box at the origin
  /// (feet ≈ y -0.5, head ≈ y +0.45). Fixed framings — measured head-bone
  /// positions proved unreliable across rigs and could land the camera
  /// inside the model.
  Future<void> _frameCamera() async {
    final viewer = _viewer;
    if (viewer == null) return;
    final camera = await viewer.getActiveCamera();
    final skeleton = await _hasSkeleton();
    final (cam, focus) =
        framing(hasMouth: _hasMouth, hasSkeleton: skeleton);
    await camera.lookAt(cam, focus: focus);
    onLog?.call('camera: ${!skeleton ? 'whole model' : _hasMouth ? 'head & shoulders' : 'upper body'}');
  }

  /// Camera pose for the avatar panel. Base frames: lip-sync models get
  /// head & shoulders, gesture models get upper body, headless models
  /// get the whole unit cube. AppSettings zoom (× distance⁻¹) and focus
  /// pan (-1 … 1 → ±0.35 in model space) shift it.
  static (vm.Vector3 cam, vm.Vector3 focus) framing({
    required bool hasMouth,
    required bool hasSkeleton,
  }) {
    final s = AppSettings.instance;
    final zoom = s.avatarZoom.clamp(0.5, 3.0);
    final px = s.avatarDx * 0.35;
    final py = s.avatarDy * 0.35;
    if (!hasSkeleton) {
      return (vm.Vector3(px, 0.05 + py, 1.55 / zoom),
          vm.Vector3(px, py, 0));
    }
    final focusY = (hasMouth ? 0.30 : 0.24) + py;
    return (
      vm.Vector3(px, focusY + (hasMouth ? 0.08 : 0.06),
          (hasMouth ? 1.10 : 1.35) / zoom),
      vm.Vector3(px, focusY, 0),
    );
  }

  /// Re-applies the framing — call after the user changes avatar
  /// view settings so the chat panel updates live.
  Future<void> reframe() async {
    if (_viewer == null || _asset == null) return;
    try {
      await _frameCamera();
    } catch (_) {}
  }

  /// Whether the loaded avatar has a usable mouth blend shape.
  bool get hasMouthShapes => _hasMouth;

  /// True if any morph name looks like an open-mouth/viseme shape —
  /// used by the avatar-view preview, which loads the asset separately.
  static bool looksLikeMouth(List<String> names) {
    const mouths = {
      'jawopen', 'mouthopen', 'viseme_aa', 'fcl_mth_a',
      'mth_a', 'vrc.v_aa', 'a', 'aa',
    };
    for (final n in names) {
      final k = n.toLowerCase().split('.').last.split('/').last;
      if (mouths.contains(k) || k.contains('surprised')) return true;
    }
    return false;
  }

  Future<bool> _hasSkeleton() async {
    try {
      return (await _asset!.getBoneCount()) > 0;
    } catch (_) {
      return false;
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
      // Log the raw names so lip-sync misses are diagnosable in Debug logs.
      onLog?.call('morphs: ${names.take(16).join(',')}');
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
      // Extra mouth shapes for variety while talking, in fixed order
      // [O, E, I, U] with -1 where a shape is absent.
      final visemes = [
        find(['fcl_mth_o', 'viseme_o', 'mouthfunnel', 'o', 'oh']),
        find(['fcl_mth_e', 'viseme_e', 'mouthstretch_l', 'e', 'ee']),
        find(['fcl_mth_i', 'viseme_i', 'mouthsmile_l', 'i', 'ih']),
        find(['fcl_mth_u', 'viseme_u', 'mouthpucker', 'u', 'ou']),
      ];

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
  MouthShape _shape = MouthShape.rest;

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
        // The spoken text picks the viseme (Papagayo-style); the audio
        // envelope decides how wide it opens.
        final slot = switch (_shape) {
          MouthShape.o => 0,
          MouthShape.e => 1,
          MouthShape.i => 2,
          MouthShape.u => 3,
          _ => -1,
        };
        if (_shape == MouthShape.closed) {
          w[info.mouth] = _mouth * 0.1; // lips pressed (m/b/p)
        } else if (_shape == MouthShape.rest) {
          w[info.mouth] = _mouth * 0.35;
        } else if (slot >= 0 && info.visemes[slot] >= 0) {
          w[info.mouth] = _mouth * 0.35; // jaw helps the vowel shape
          w[info.visemes[slot]] = _mouth * 0.9;
        } else {
          w[info.mouth] = _mouth; // generic "A"
        }
      }
      await _asset?.setMorphTargetWeights(entry.key, w);
    }
  }

  /// Start lip-syncing to a playback envelope (values 0..1 per ~50 ms tick).
  /// [text] is the sentence being spoken — used to build a Papagayo-style
  /// viseme track so mouth shapes match the actual words, not just volume.
  /// Models without mouth shapes play a talking gesture instead.
  void startSpeaking(List<double> envelope, {String text = ''}) {
    final asset = _asset;
    if (asset == null) return;
    _speaking = true;
    _track =
        text.trim().isEmpty ? null : buildVisemeTrack(text);
    onLog?.call('speak: env=${envelope.length} vis=${_track?.length ?? 0} '
        'mouth=$_hasMouth');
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
      final track = _track;
      if (track != null && track.isNotEmpty) {
        _shape = track.shapeAt(_envIndex / _envelope.length);
      } else if (_envIndex % 3 == 0) {
        // No text track — fall back to cycling vowel shapes.
        _shape = switch (_rng.nextInt(6)) {
          0 => MouthShape.o,
          1 => MouthShape.e,
          2 => MouthShape.i,
          3 => MouthShape.u,
          _ => MouthShape.a,
        };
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
    _shape = MouthShape.rest;
    _track = null;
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
    _mouth = 0.2;
    _shape = MouthShape.a;
    await _applyWeights();
    await Future.delayed(const Duration(milliseconds: 180));
    if (!_speaking) {
      _mouth = 0;
      _shape = MouthShape.rest;
      await _applyWeights();
    }
  }

  static vm.Vector3 cameraPosition() => vm.Vector3(0, 0, 1.9);

  /// Forget the current viewer without touching it (its widget is gone).
  void detach() {
    _lipTimer?.cancel();
    _blinkTimer?.cancel();
    _swayTimer?.cancel();
    _lipTimer = null;
    _speaking = false;
    _talkPlaying = false;
    _idleAnim = null;
    _talkAnim = null;
    _headBone = -1;
    _headRest = null;
    _asset = null;
    _viewer = null;
    _morphEntities.clear();
  }

  Future<void> dispose() async {
    _lipTimer?.cancel();
    _blinkTimer?.cancel();
    _swayTimer?.cancel();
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
