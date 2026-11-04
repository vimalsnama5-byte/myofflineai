import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:math' as math;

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
  final _clock = Stopwatch();
  bool _applying = false;
  int _weightErrors = 0;

  /// Measured world-space bounds used to fit the camera to the panel.
  AvatarBounds? _bounds;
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
      _bounds = await measure(asset: _asset!, hasMouth: _hasMouth);
      onLog?.call('bounds: ${_bounds!.describe()}');
    } catch (e) {
      onLog?.call('bounds failed: $e');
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
      // Only skinned renderables accept bone writes — writing to every
      // child entity threw for each node and flooded the render thread,
      // starving the lip-sync updates.
      final app = FilamentApp.instance;
      final targets = <ThermionEntity>[];
      for (final e in [asset.entity, ...await asset.getChildEntities()]) {
        if (app == null || await app.isRenderable(e)) targets.add(e);
      }
      _boneTargets = targets;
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

  /// Points the camera so the avatar fills the panel (see [fitCamera]).
  Future<void> _frameCamera() async {
    final viewer = _viewer;
    if (viewer == null) return;
    final b = _bounds ??
        AvatarBounds.fallback(
            hasMouth: _hasMouth, hasSkeleton: await _hasSkeleton());
    await fitCamera(viewer, b);
    onLog?.call('camera: ${b.region.name}');
  }

  /// Measures the asset's real world-space bounding box (after
  /// transformToUnitCube) and its head position.
  ///
  /// thermion's own asset bounding box hulls each mesh's *local* box and
  /// ignores node transforms, so models with scaled/offset nodes (facecap,
  /// VRM, centimetre rigs) ended up off-centre or cropped by the fixed
  /// camera. Skinned meshes render at root × bind-pose position, unskinned
  /// ones at their node's world transform.
  static Future<AvatarBounds> measure({
    required ThermionAsset asset,
    required bool hasMouth,
  }) async {
    final app = FilamentApp.instance;
    var boneCount = 0;
    try {
      boneCount = await asset.getBoneCount();
    } catch (_) {}
    final skinned = boneCount > 0;
    final root = await asset.getWorldTransform();
    vm.Vector3? lo, hi;
    void grow(vm.Vector3 p) {
      if (!p.x.isFinite || !p.y.isFinite || !p.z.isFinite) return;
      if (lo == null) {
        lo = p.clone();
        hi = p.clone();
        return;
      }
      lo!.setValues(min(lo!.x, p.x), min(lo!.y, p.y), min(lo!.z, p.z));
      hi!.setValues(max(hi!.x, p.x), max(hi!.y, p.y), max(hi!.z, p.z));
    }

    if (app != null) {
      for (final e in [asset.entity, ...await asset.getChildEntities()]) {
        if (!await app.isRenderable(e)) continue;
        final box = await app.getBoundingBox(e);
        final ext = box.max - box.min;
        if (ext.length2 < 1e-12) continue;
        final m = skinned ? root : await asset.getWorldTransform(entity: e);
        for (var i = 0; i < 8; i++) {
          grow(m.transformed3(vm.Vector3(
            i & 1 == 0 ? box.min.x : box.max.x,
            i & 2 == 0 ? box.min.y : box.max.y,
            i & 4 == 0 ? box.min.z : box.max.z,
          )));
        }
      }
    }

    vm.Vector3? head;
    if (skinned) {
      try {
        final names =
            (await asset.getBoneNames()).map((n) => n.toLowerCase()).toList();
        var i = names.indexWhere((n) =>
            n == 'head' ||
            n.endsWith(':head') ||
            n.endsWith('_head') ||
            n.endsWith('.head') ||
            n == 'j_bip_c_head');
        if (i < 0) {
          i = names.indexWhere((n) =>
              n.contains('head') && !n.contains('top') && !n.contains('end'));
        }
        final bones = await asset.getBones();
        if (i >= 0 && i < bones.length) {
          head = (await asset.getWorldTransform(entity: bones[i]))
              .getTranslation();
        }
      } catch (_) {}
    }

    final region = !skinned
        ? AvatarRegion.whole
        : hasMouth
            ? AvatarRegion.headAndShoulders
            : AvatarRegion.upperBody;
    if (lo == null || (hi!.y - lo!.y) < 1e-3) {
      return AvatarBounds.fallback(hasMouth: hasMouth, hasSkeleton: skinned);
    }
    return AvatarBounds(lo!, hi!, head: head, region: region);
  }

  /// Fits [b]'s region into the viewport using the camera's real field of
  /// view (so any panel aspect works), then applies the user's zoom and
  /// pan from [AppSettings].
  static Future<void> fitCamera(ThermionViewer viewer, AvatarBounds b) async {
    final camera = await viewer.getActiveCamera();
    var vfov = 46.4, hfov = 70.0;
    try {
      vfov = await camera.getVerticalFieldOfView();
      hfov = await camera.getHorizontalFieldOfView();
    } catch (_) {}
    if (!vfov.isFinite || vfov < 5 || vfov > 170) vfov = 46.4;
    if (!hfov.isFinite || hfov < 5 || hfov > 170) hfov = vfov;
    final (cam, focus) = framingFor(b, vfovDeg: vfov, hfovDeg: hfov);
    await camera.lookAt(cam, focus: focus);
  }

  /// Pure framing math, shared by the chat panel and the preview page.
  static (vm.Vector3 cam, vm.Vector3 focus) framingFor(
    AvatarBounds b, {
    required double vfovDeg,
    required double hfovDeg,
  }) {
    final s = AppSettings.instance;
    final zoom = s.avatarZoom.clamp(0.5, 3.0);
    final (top, bottom, width) = b.regionExtent();
    final h = top - bottom;
    final cx = b.head?.x ?? (b.min.x + b.max.x) / 2;
    final cy = (top + bottom) / 2;
    final cz = b.head?.z ?? (b.min.z + b.max.z) / 2;
    final tanV = tan(vfovDeg * pi / 360);
    final tanH = tan(hfovDeg * pi / 360);
    // 12% breathing room around the region.
    var dist = max(h / 2 / tanV, width / 2 / tanH) * 1.12;
    // Measure from the face/front of the region, not its centre.
    final front = max(b.max.z - cz, 0.0);
    dist = dist / zoom + front;
    // Never put the camera inside the model.
    dist = max(dist, front + (b.max.y - b.min.y) * 0.04);
    final px = s.avatarDx * h * 0.6;
    final py = s.avatarDy * h * 0.6;
    final focus = vm.Vector3(cx + px, cy + py, cz);
    return (vm.Vector3(cx + px, cy + py, cz + dist), focus);
  }

  /// Re-applies the framing — call after the user changes avatar view
  /// settings or the panel is resized so the chat panel updates live.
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

      // Each shape is a list of alternative groups, best first; the first
      // group with any match wins and *all* its matches are driven
      // together (so left/right ARKit pairs move symmetrically).
      List<int> pick(List<List<String>> groups) {
        for (final g in groups) {
          final hits = [
            for (var i = 0; i < lower.length; i++)
              if (g.contains(lower[i])) i,
          ];
          if (hits.isNotEmpty) return hits;
        }
        return const [];
      }

      // Jaw / generic open-mouth shape — ordered by quality.
      final jaw = pick([
        ['jawopen'], ['mouthopen'], ['fcl_mth_a'], ['mth_a'],
        ['viseme_aa'], ['vrc.v_aa'], ['aa'], ['a'],
      ]);
      var mouth = jaw.isEmpty ? -1 : jaw.first;
      if (mouth < 0) {
        mouth = lower.indexWhere((n) => n.contains('surprised'));
      }
      List<int> notJaw(List<int> l) => l.where((i) => i != mouth).toList();
      // Vowel / lip shapes in [A, E, I, O, U, closed] order.
      final visemes = <List<int>>[
        notJaw(pick([['viseme_aa'], ['fcl_mth_a'], ['mth_a'], ['aa']])),
        notJaw(pick([
          ['viseme_e'], ['fcl_mth_e'], ['mth_e'],
          ['mouthstretch_l', 'mouthstretch_r'],
          ['mouthstretchleft', 'mouthstretchright'], ['ee'], ['e'],
        ])),
        notJaw(pick([
          ['viseme_i'], ['fcl_mth_i'], ['mth_i'],
          ['mouthsmile_l', 'mouthsmile_r'],
          ['mouthsmileleft', 'mouthsmileright'], ['ih'], ['i'],
        ])),
        notJaw(pick([
          ['viseme_o'], ['fcl_mth_o'], ['mth_o'], ['mouthfunnel'], ['oh'],
          ['o'],
        ])),
        notJaw(pick([
          ['viseme_u'], ['fcl_mth_u'], ['mth_u'], ['mouthpucker'], ['ou'],
          ['u'],
        ])),
        notJaw(pick([
          ['viseme_pp'], ['mouthpress_l', 'mouthpress_r'],
          ['mouthpressleft', 'mouthpressright'], ['mouthrolllower'],
        ])),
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
      // Both smile sides (a single side read as a smirk), but not the
      // VRM "all"/"mouth" joy shapes that open the mouth.
      final smile = [
        for (var i = 0; i < lower.length; i++)
          if (lower[i].contains('smile') && !visemes[2].contains(i)) i,
      ];
      final hasMouth = mouth >= 0 || visemes.any((v) => v.isNotEmpty);
      if (hasMouth || blinkL >= 0) {
        _morphEntities[entity] = _MorphInfo(
          count: names.length,
          mouth: mouth,
          jawIsViseme: mouth >= 0 &&
              (lower[mouth].contains('mth') ||
                  lower[mouth].contains('viseme') ||
                  lower[mouth].length <= 2),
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

  /// (jaw, viseme) weight factors per mouth shape. With a dedicated
  /// viseme the jaw only assists; without one the jaw alone carries the
  /// shape so the mouth still visibly opens.
  static const _shapeWeights = <MouthShape, (double, double, double)>{
    // shape: (jaw with viseme, viseme, jaw without viseme)
    MouthShape.a: (0.70, 0.90, 1.00),
    MouthShape.e: (0.40, 0.85, 0.65),
    MouthShape.i: (0.28, 0.85, 0.50),
    MouthShape.o: (0.50, 1.00, 0.80),
    MouthShape.u: (0.25, 1.00, 0.55),
    MouthShape.closed: (0.00, 0.70, 0.04),
    MouthShape.rest: (0.12, 0.00, 0.12),
  };

  /// Writes the full weight array (eyes + mouth) — morph APIs replace all
  /// weights at once, so every writer must include every channel.
  Future<void> _applyWeights() async {
    final asset = _asset;
    if (asset == null) return;
    for (final entry in _morphEntities.entries) {
      final info = entry.value;
      final w = List<double>.filled(info.count, 0);
      for (final i in info.smile) {
        w[i] = 0.12;
      }
      if (_eyesClosed) {
        if (info.blinkL >= 0) w[info.blinkL] = 1;
        if (info.blinkR >= 0) w[info.blinkR] = 1;
      }
      // The spoken text picks the viseme (Papagayo-style); the audio
      // envelope decides how wide it opens.
      final m = _mouth;
      if (m > 0.001) {
        final slot = switch (_shape) {
          MouthShape.a => 0,
          MouthShape.e => 1,
          MouthShape.i => 2,
          MouthShape.o => 3,
          MouthShape.u => 4,
          MouthShape.closed => 5,
          MouthShape.rest => -1,
        };
        final (jawWith, vis, jawAlone) = _shapeWeights[_shape]!;
        final shapes = slot >= 0 ? info.visemes[slot] : const <int>[];
        if (shapes.isNotEmpty) {
          for (final i in shapes) {
            // Closed lips press regardless of loudness.
            w[i] = _shape == MouthShape.closed ? vis : vis * m;
          }
          if (info.mouth >= 0) {
            // A VRM "A" shape used as jaw would fight the vowel shape.
            w[info.mouth] = jawWith * m * (info.jawIsViseme ? 0.4 : 1.0);
          }
        } else if (info.mouth >= 0) {
          w[info.mouth] = jawAlone * m;
        }
      }
      try {
        await asset.setMorphTargetWeights(entry.key, w);
      } catch (e) {
        // Was silently killing the lip timer; log the first few.
        if (_weightErrors++ < 3) onLog?.call('morph weights failed: $e');
      }
    }
  }

  /// Start lip-syncing to a playback envelope (values 0..1 per ~50 ms tick).
  /// Call it the moment audio playback actually starts: the mouth follows
  /// a wall clock from here, so it stays in step with the voice even when
  /// timer ticks are late. [text] is the sentence being spoken — used to
  /// build a Papagayo-style viseme track so mouth shapes match the words.
  /// Models without mouth shapes play a talking gesture instead.
  void startSpeaking(List<double> envelope, {String text = ''}) {
    final asset = _asset;
    if (asset == null) return;
    _speaking = true;
    _track = text.trim().isEmpty ? null : buildVisemeTrack(text);
    onLog?.call('speak: env=${envelope.length} vis=${_track?.length ?? 0} '
        'mouth=$_hasMouth');
    _envelope = envelope;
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
    _clock
      ..reset()
      ..start();
    _lipTimer =
        Timer.periodic(const Duration(milliseconds: 40), (_) => _lipTick());
  }

  Future<void> _lipTick() async {
    // Skip ticks while the previous write is still on the render thread —
    // queuing them made the mouth lag further and further behind.
    if (_applying) return;
    final env = _envelope;
    final idx = _clock.elapsedMilliseconds ~/ 50;
    if (idx >= env.length) {
      _lipTimer?.cancel();
      _lipTimer = null;
      _speaking = false;
      _mouth = 0;
      _shape = MouthShape.rest;
      await _applyWeights();
      return;
    }
    // Normalised RMS sits well below 1 for most speech: lift it so normal
    // talking opens the mouth clearly, then smooth (fast open, slower
    // close) so it doesn't flicker.
    final target = (pow(env[idx], 0.5) * 1.35).clamp(0.0, 1.0).toDouble();
    final k = target > _mouth ? 0.75 : 0.45;
    _mouth += (target - _mouth) * k;
    final track = _track;
    if (track != null && track.isNotEmpty) {
      _shape = track.shapeAt((idx + 0.5) / env.length);
    } else if (idx % 3 == 0) {
      // No text track — fall back to cycling vowel shapes.
      _shape = switch (_rng.nextInt(6)) {
        0 => MouthShape.o,
        1 => MouthShape.e,
        2 => MouthShape.i,
        3 => MouthShape.u,
        _ => MouthShape.a,
      };
    }
    _applying = true;
    try {
      await _applyWeights();
    } finally {
      _applying = false;
    }
  }

  bool _talkPlaying = false;

  Future<void> stopSpeaking() async {
    _speaking = false;
    _lipTimer?.cancel();
    _lipTimer = null;
    _clock.stop();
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
    _bounds = null;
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
  final bool jawIsViseme;
  final int blinkL;
  final int blinkR;
  final List<int> smile;

  /// Indices per shape in [A, E, I, O, U, closed] order (empty = absent).
  final List<List<int>> visemes;
  const _MorphInfo({
    required this.count,
    required this.mouth,
    required this.jawIsViseme,
    required this.blinkL,
    required this.blinkR,
    required this.smile,
    required this.visemes,
  });
}

/// Which part of the avatar the panel frames.
enum AvatarRegion { whole, headAndShoulders, upperBody }

/// World-space bounds of a loaded avatar plus its head position.
class AvatarBounds {
  final vm.Vector3 min;
  final vm.Vector3 max;
  final vm.Vector3? head;
  final AvatarRegion region;
  const AvatarBounds(this.min, this.max, {this.head, required this.region});

  /// Unit-cube guess used when measuring fails.
  factory AvatarBounds.fallback(
          {required bool hasMouth, required bool hasSkeleton}) =>
      AvatarBounds(vm.Vector3.all(-0.5), vm.Vector3.all(0.5),
          region: !hasSkeleton
              ? AvatarRegion.whole
              : hasMouth
                  ? AvatarRegion.headAndShoulders
                  : AvatarRegion.upperBody);

  /// (top, bottom, min width) of the region to show.
  (double, double, double) regionExtent() {
    final height = max.y - min.y;
    final width = max.x - min.x;
    final top = max.y;
    switch (region) {
      case AvatarRegion.whole:
        return (top, min.y, width);
      case AvatarRegion.upperBody:
        final h = height * 0.55;
        return (top, top - h, math.min(width, h * 1.1));
      case AvatarRegion.headAndShoulders:
        final hd = head;
        var h = height * 0.30;
        if (hd != null && hd.y < top && hd.y > min.y) {
          final above = top - hd.y; // head bone → crown
          if (above > height * 0.30) {
            // Bust / head-only rig: the whole model is head & shoulders.
            return (top, min.y, width);
          }
          if (above > height * 0.04) h = above * 2.5;
        }
        return (top, top - h, math.min(width, h * 1.15));
    }
  }

  String describe() =>
      'h=${(max.y - min.y).toStringAsFixed(2)} '
      'w=${(max.x - min.x).toStringAsFixed(2)} '
      'y=${min.y.toStringAsFixed(2)}..${max.y.toStringAsFixed(2)} '
      'head=${head == null ? '-' : head!.y.toStringAsFixed(2)} '
      '${region.name}';
}
