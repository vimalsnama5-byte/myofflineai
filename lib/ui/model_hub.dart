import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/app_language.dart';
import '../models/model_catalog.dart';
import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/model_downloads.dart';
import '../services/model_manager.dart';
import '../services/strings.dart';

/// One tile on the hub: icon, title, which model kind it opens.
class _Part {
  final ModelKind kind;
  final IconData icon;
  final String titleKey;
  const _Part(this.kind, this.icon, this.titleKey);
}

const _brain = _Part(ModelKind.llm, Icons.psychology_outlined, 'part_brain');
const _ear = _Part(ModelKind.stt, Icons.hearing, 'part_ear');
const _speech = _Part(
  ModelKind.tts,
  Icons.record_voice_over_outlined,
  'part_speech',
);
const _avatar = _Part(
  ModelKind.avatar,
  Icons.co_present_outlined,
  'part_avatar',
);

/// Model hub: Brain · Ear · Speech · Avatar tiles. Each opens its model
/// list. With built-in phone voice on, Ear and Speech are hidden — the
/// phone's own speech recognition and voices are used instead.
class ModelHubPage extends StatefulWidget {
  /// Null on first run (no assistant yet); set when opened from Settings
  /// so changes apply immediately.
  final AssistantController? controller;

  /// First run: shows the Launch button and continues to [onLaunch].
  final VoidCallback? onLaunch;

  const ModelHubPage({super.key, this.controller, this.onLaunch});

  @override
  State<ModelHubPage> createState() => _ModelHubPageState();
}

class _ModelHubPageState extends State<ModelHubPage> {
  ModelDownloads get d => ModelDownloads.instance;
  AppSettings get s => AppSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(d.refresh());
  }

  bool get _ready =>
      ModelManager.requiredKinds.every((k) => d.activeId(k) != null);

  Future<void> _open(_Part part) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ModelListPage(
          kind: part.kind,
          title: Strings.t(part.titleKey),
          controller: widget.controller,
        ),
      ),
    );
    await d.refresh();
  }

  String _subtitle(_Part part) {
    if (part.kind == ModelKind.avatar) {
      if (!s.avatar3d) return Strings.t('avatar_2d_name');
      final id = d.activeId(ModelKind.avatar);
      if (id == kCustomAvatarSpec.id) return Strings.t('custom_glb');
      return specsFor(ModelKind.avatar)
              .where((x) => x.id == id)
              .firstOrNull
              ?.name ??
          Strings.t('none_active');
    }
    final id = d.activeId(part.kind);
    final name = specsFor(part.kind).where((x) => x.id == id).firstOrNull?.name;
    return name ?? Strings.t('none_active');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([d, s]),
      builder: (context, _) {
        final parts = [
          _brain,
          if (!s.builtInVoice) ...[_ear, _speech],
          _avatar,
        ];
        return Scaffold(
          appBar: AppBar(title: Text(Strings.t('models_title'))),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (widget.onLaunch != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      Strings.t('hub_intro'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
                _builtInCard(scheme),
                const SizedBox(height: 12),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.92,
                  children: [
                    for (final p in parts)
                      _PartTile(
                        icon: p.icon,
                        title: Strings.t(p.titleKey),
                        subtitle: _subtitle(p),
                        ok: p.kind == ModelKind.avatar
                            ? true
                            : d.activeId(p.kind) != null,
                        downloads: p.kind == ModelKind.avatar
                            ? null
                            : d.installedCount(p.kind),
                        onTap: () => _open(p),
                      ),
                  ],
                ),
                if (widget.onLaunch != null) ...[
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _ready ? widget.onLaunch : null,
                    icon: const Icon(Icons.rocket_launch),
                    label: Text(
                      _ready
                          ? Strings.t('launch')
                          : d.activeId(ModelKind.llm) == null
                          ? Strings.t('hub_need_brain')
                          : Strings.t('hub_need_ear'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _builtInCard(ColorScheme scheme) {
    return Card(
      elevation: 0,
      color: scheme.secondaryContainer.withValues(alpha: 0.85),
      child: SwitchListTile(
        secondary: Icon(
          Icons.phone_android,
          color: scheme.onSecondaryContainer,
        ),
        title: Text(Strings.t('builtin_voice')),
        subtitle: Text(
          s.builtInVoice
              ? Strings.t('builtin_voice_on')
              : Strings.t('builtin_voice_off'),
        ),
        value: s.builtInVoice,
        onChanged: (v) async {
          await s.setBuiltInVoice(v);
          await widget.controller?.refreshVoice();
        },
      ),
    );
  }
}

class _PartTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool ok;
  final int? downloads;
  final VoidCallback onTap;

  const _PartTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.ok,
    required this.downloads,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface.withValues(alpha: 0.88),
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: scheme.outlineVariant),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          scheme.primaryContainer,
                          scheme.tertiaryContainer,
                        ],
                      ),
                    ),
                    child: Icon(
                      icon,
                      size: 40,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    ok
                        ? Icons.check_circle
                        : Icons.download_for_offline_outlined,
                    color: ok ? Colors.green : scheme.outline,
                  ),
                ],
              ),
              const Spacer(),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (downloads != null) ...[
                const SizedBox(height: 6),
                Text(
                  '$downloads ${Strings.t('downloaded_count')}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Every model of one kind, with filters, download progress and a tick on
/// the active one. Tap a downloaded model to make it active.
class ModelListPage extends StatefulWidget {
  final ModelKind kind;
  final String title;
  final AssistantController? controller;

  const ModelListPage({
    super.key,
    required this.kind,
    required this.title,
    this.controller,
  });

  @override
  State<ModelListPage> createState() => _ModelListPageState();
}

class _ModelListPageState extends State<ModelListPage> {
  ModelDownloads get d => ModelDownloads.instance;
  AppSettings get s => AppSettings.instance;

  /// 'all' | 'downloaded' | 'small' | 'large' | a language code | 'multi'
  late String _filter;

  @override
  void initState() {
    super.initState();
    // Voices / ears open on the current app language when it has models.
    final lang = Strings.lang;
    _filter =
        _hasLanguageFilters && specsFor(widget.kind).any((x) => x.lang == lang)
        ? lang
        : 'all';
  }

  bool get _hasLanguageFilters =>
      widget.kind == ModelKind.stt || widget.kind == ModelKind.tts;

  List<(String, String)> get _filters {
    final f = <(String, String)>[
      ('all', Strings.t('filter_all')),
      ('downloaded', Strings.t('filter_downloaded')),
    ];
    if (widget.kind == ModelKind.llm) {
      f
        ..add(('small', Strings.t('filter_small')))
        ..add(('large', Strings.t('filter_large')));
    }
    if (_hasLanguageFilters) {
      final langs = <String>{
        for (final x in specsFor(widget.kind))
          if (x.lang != null) x.lang!,
      };
      if (specsFor(widget.kind).any((x) => x.lang == null)) {
        f.add(('multi', Strings.t('filter_multi')));
      }
      for (final code in langs) {
        f.add((code, AppLanguages.byCode(code).nativeName));
      }
    }
    return f;
  }

  bool _matches(ModelSpec x) => switch (_filter) {
    'all' => true,
    'downloaded' => d.isInstalled(x.id),
    'small' => x.sizeBytes < 500 * 1024 * 1024,
    'large' => x.sizeBytes >= 500 * 1024 * 1024,
    'multi' => x.lang == null,
    _ => x.lang == _filter,
  };

  bool _isActive(ModelSpec x) {
    if (widget.kind == ModelKind.avatar && !s.avatar3d) return false;
    return d.activeId(widget.kind) == x.id;
  }

  Future<void> _activate(ModelSpec x) async {
    await d.select(widget.kind, x.id);
    final c = widget.controller;
    if (widget.kind == ModelKind.avatar) {
      c?.avatar.detach();
      await s.setAvatarStyle('3d');
    } else if (c != null) {
      await c.reloadModels();
    }
    _snack('${x.name} — ${Strings.t('now_active')}');
  }

  Future<void> _use2d() async {
    widget.controller?.avatar.detach();
    await s.setAvatarStyle('2d');
    _snack('${Strings.t('avatar_2d_name')} — ${Strings.t('now_active')}');
  }

  Future<void> _importGlb() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['glb', 'vrm'],
    );
    final path = result.isEmpty ? null : result.single.path;
    if (path == null) return;
    await ModelManager.instance.installCustomAvatar(path);
    widget.controller?.avatar.detach();
    await s.setAvatarStyle('3d');
    await d.refresh();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([d, s]),
      builder: (context, _) {
        final specs = specsFor(widget.kind).where(_matches).toList()
          // Active first, then downloaded, then the rest.
          ..sort((a, b) {
            int rank(ModelSpec x) =>
                _isActive(x) ? 0 : (d.isInstalled(x.id) ? 1 : 2);
            return rank(a).compareTo(rank(b));
          });
        return Scaffold(
          appBar: AppBar(
            title: Text(widget.title),
            actions: [
              if (widget.kind == ModelKind.avatar)
                IconButton(
                  tooltip: Strings.t('import_glb'),
                  onPressed: _importGlb,
                  icon: const Icon(Icons.upload_file),
                ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final (id, label) in _filters)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          child: FilterChip(
                            label: Text(label),
                            selected: _filter == id,
                            onSelected: (_) => setState(() => _filter = id),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    children: [
                      if (widget.kind == ModelKind.avatar &&
                          (_filter == 'all' || _filter == 'downloaded'))
                        _row(
                          scheme,
                          icon: Icons.face_retouching_natural,
                          title: Strings.t('avatar_2d_name'),
                          subtitle: Strings.t('avatar_2d_desc'),
                          active: !s.avatar3d,
                          installed: true,
                          onUse: _use2d,
                        ),
                      if (widget.kind == ModelKind.avatar &&
                          d.isInstalled(kCustomAvatarSpec.id))
                        _row(
                          scheme,
                          icon: Icons.upload_file,
                          title: Strings.t('custom_glb'),
                          subtitle: Strings.t('custom_glb_sel'),
                          active:
                              s.avatar3d &&
                              d.selection[ModelKind.avatar] ==
                                  kCustomAvatarSpec.id,
                          installed: true,
                          onUse: () => _activate(kCustomAvatarSpec),
                        ),
                      for (final x in specs) _specRow(scheme, x),
                      if (specs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(32),
                          child: Center(
                            child: Text(
                              Strings.t('filter_empty'),
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _specRow(ColorScheme scheme, ModelSpec x) {
    final installed = d.isInstalled(x.id);
    final p = d.progress[x.id];
    final err = d.errors[x.id];
    return _row(
      scheme,
      icon: switch (widget.kind) {
        ModelKind.llm => Icons.psychology_outlined,
        ModelKind.stt => Icons.hearing,
        ModelKind.tts => Icons.record_voice_over_outlined,
        ModelKind.avatar => Icons.view_in_ar,
      },
      title: x.name,
      subtitle: '${x.description} · ${x.sizeLabel}',
      active: _isActive(x),
      installed: installed,
      progress: p?.fraction,
      progressText: p?.status,
      error: err,
      onUse: installed ? () => _activate(x) : null,
      onDownload: installed || p != null ? null : () => d.start(x),
      onCancel: p != null ? () => d.cancel(x.id) : null,
      onDelete: installed && !_isActive(x) ? () => d.delete(x) : null,
    );
  }

  Widget _row(
    ColorScheme scheme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool active,
    required bool installed,
    double? progress,
    String? progressText,
    String? error,
    VoidCallback? onUse,
    VoidCallback? onDownload,
    VoidCallback? onCancel,
    VoidCallback? onDelete,
  }) {
    final Widget trailing;
    if (active) {
      trailing = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, color: Colors.green, size: 28),
          Text(
            Strings.t('active'),
            style: const TextStyle(
              fontSize: 11,
              color: Colors.green,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    } else if (onCancel != null) {
      trailing = IconButton(
        tooltip: Strings.t('cancel'),
        onPressed: onCancel,
        icon: const Icon(Icons.close),
      );
    } else if (installed) {
      trailing = OutlinedButton(
        onPressed: onUse,
        child: Text(Strings.t('use')),
      );
    } else {
      trailing = FilledButton.tonalIcon(
        onPressed: onDownload,
        icon: const Icon(Icons.download, size: 18),
        label: Text(Strings.t('download')),
      );
    }
    return Card(
      elevation: 0,
      color: active
          ? scheme.primaryContainer.withValues(alpha: 0.9)
          : scheme.surface.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: active ? Colors.green : scheme.outlineVariant,
          width: active ? 1.6 : 1,
        ),
      ),
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        child: Column(
          children: [
            ListTile(
              leading: Icon(icon, color: scheme.primary, size: 30),
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(subtitle),
              trailing: trailing,
              onTap: installed && !active ? onUse : null,
              onLongPress: onDelete == null
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(Strings.t('delete_model')),
                          content: Text(title),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: Text(Strings.t('cancel')),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: Text(Strings.t('delete')),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) onDelete();
                    },
            ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 4),
                    Text(
                      '${(progress * 100).toStringAsFixed(0)}% · ${progressText ?? ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  '${Strings.t('download_failed')}: $error',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
