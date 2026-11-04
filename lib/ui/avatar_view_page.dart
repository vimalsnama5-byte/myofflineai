import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:thermion_flutter/thermion_flutter.dart' hide Material;
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/avatar_controller.dart';
import '../services/strings.dart';
import 'papagayo_avatar.dart';

/// Framing editor for the chat-page avatar: a live preview of the
/// selected model plus zoom / pan controls. Values persist in
/// [AppSettings] and the chat avatar reframes instantly via
/// [AssistantController.avatar.reframe].
class AvatarViewPage extends StatefulWidget {
  final AssistantController controller;
  const AvatarViewPage({super.key, required this.controller});

  @override
  State<AvatarViewPage> createState() => _AvatarViewPageState();
}

class _AvatarViewPageState extends State<AvatarViewPage> {
  static final _sun = DirectLight.sun(
    intensity: 90000,
    direction: vm.Vector3(-0.3, -0.6, -0.8),
    castShadows: false,
  );
  static final _camStart = vm.Vector3(0, 0, 1.9);

  ThermionViewer? _viewer;
  AvatarBounds? _bounds;
  Size? _previewSize;
  String? _error;

  Future<void> _init(ThermionViewer viewer) async {
    if (_viewer != null) return;
    _viewer = viewer;
    try {
      final path = await widget.controller.avatarGlbPath();
      if (path == null) {
        _error = Strings.t('no_avatar');
        if (mounted) setState(() {});
        return;
      }
      try {
        await viewer.view.setBlendMode(BlendMode.transparent);
      } catch (_) {}
      final bytes = await File(path).readAsBytes();
      final asset = await viewer.loadGltfFromBuffer(bytes);
      await asset.transformToUnitCube();
      var hasMouth = false;
      for (final e in await asset.getChildEntities()) {
        final names = await asset.getMorphTargetNames(entity: e);
        if (AvatarController.looksLikeMouth(names)) {
          hasMouth = true;
          break;
        }
      }
      _bounds = await AvatarController.measure(
        asset: asset,
        hasMouth: hasMouth,
      );
      if (!mounted) return;
      setState(() {});
      await _apply();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _apply() async {
    final viewer = _viewer;
    if (viewer == null) return;
    final bounds = _bounds;
    if (bounds == null) return;
    try {
      await AvatarController.fitCamera(viewer, bounds);
    } catch (_) {}
  }

  void _onChanged() {
    setState(() {});
    unawaited(_apply());
    unawaited(widget.controller.avatar.reframe());
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(Strings.t('avatar_view')),
        actions: [
          TextButton(
            onPressed: () {
              s.avatarZoom = 1.0;
              unawaited(s.setAvatarZoom(1.0));
              s.avatarDx = 0;
              s.avatarDy = 0;
              unawaited(s.setAvatarOffset(0, 0));
              _onChanged();
            },
            child: Text(Strings.t('reset')),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 5,
            child: Container(
              margin: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: scheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: !s.avatar3d
                  ? PapagayoAvatar(controller: widget.controller.avatar)
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          '${Strings.t('avatar_err')}\n$_error',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, box) {
                        if (box.biggest != _previewSize) {
                          _previewSize = box.biggest;
                          Future.delayed(
                            const Duration(milliseconds: 150),
                            _apply,
                          );
                        }
                        return ViewerWidget(
                          key: const Key('avatar_view_preview'),
                          initialCameraPosition: _camStart,
                          background: Colors.transparent,
                          manipulatorType: ManipulatorType.NONE,
                          directLight: _sun,
                          initial: const Center(
                            child: CircularProgressIndicator(),
                          ),
                          onViewerAvailable: _init,
                        );
                      },
                    ),
            ),
          ),
          Expanded(
            flex: 4,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                _slider(
                  label: Strings.t('avatar_zoom'),
                  value: s.avatarZoom,
                  min: 0.6,
                  max: 2.5,
                  onChanged: (v) {
                    s.avatarZoom = v;
                    unawaited(s.setAvatarZoom(v));
                    _onChanged();
                  },
                ),
                _slider(
                  label: Strings.t('avatar_shift_ud'),
                  value: s.avatarDy,
                  min: -1,
                  max: 1,
                  onChanged: (v) {
                    s.avatarDy = v;
                    unawaited(s.setAvatarOffset(s.avatarDx, v));
                    _onChanged();
                  },
                ),
                _slider(
                  label: Strings.t('avatar_shift_lr'),
                  value: s.avatarDx,
                  min: -1,
                  max: 1,
                  onChanged: (v) {
                    s.avatarDx = v;
                    unawaited(s.setAvatarOffset(v, s.avatarDy));
                    _onChanged();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return ListTile(
      title: Text(label),
      subtitle: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        onChanged: onChanged,
      ),
      trailing: SizedBox(
        width: 44,
        child: Text(
          value.toStringAsFixed(2),
          textAlign: TextAlign.end,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    );
  }
}
