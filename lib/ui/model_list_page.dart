import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/app_language.dart';
import '../models/model_catalog.dart';
import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/download_service.dart';
import '../services/model_manager.dart';
import '../services/strings.dart';
import 'avatar_view_page.dart';

/// Icon + label for each model kind (Brain / Ears / Speech / Avatar).
IconData modelKindIcon(ModelKind k) => switch (k) {
      ModelKind.llm => Icons.psychology_outlined,
      ModelKind.stt => Icons.hearing,
      ModelKind.tts => Icons.record_voice_over,
      ModelKind.avatar => Icons.co_present,
    };

String modelKindTitle(ModelKind k) => switch (k) {
      ModelKind.llm => Strings.t('model_brain'),
      ModelKind.stt => Strings.t('model_ears'),
      ModelKind.tts => Strings.t('model_speech'),
      ModelKind.avatar => Strings.t('model_avatar'),
    };

enum _Filter { all, downloaded, small, large, myLang }

/// Every model of one [kind]: download, delete, filter, and the
/// currently selected one marked with an active tick.
class ModelListPage extends StatefulWidget {
  final ModelKind kind;
  final AssistantController controller;
  const ModelListPage(
      {super.key, required this.kind, required this.controller});

  @override
  State<ModelListPage> createState() => _ModelListPageState();
}

class _ModelListPageState extends State<ModelListPage> {
  final _download = DownloadService();
  final Map<String, bool> _installed = {};
  final Map<String, double> _progress = {};
  final Map<String, String> _status = {};
  String? _selected;
  String? _downloading;
  StreamSubscription<DownloadProgress>? _sub;
  _Filter _filter = _Filter.all;
  String _query = '';

  ModelKind get kind => widget.kind;
  AssistantController get c => widget.controller;
  AppSettings get s => AppSettings.instance;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _download.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final sel = await ModelManager.instance.selection();
    _selected = sel[kind];
    for (final spec in specsFor(kind)) {
      _installed[spec.id] = await ModelManager.instance.isInstalled(spec);
    }
    if (kind == ModelKind.avatar) {
      _installed[kCustomAvatarSpec.id] =
          await (await ModelManager.instance.payloadFile(kCustomAvatarSpec))
              .exists();
    }
    if (mounted) setState(() {});
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Applies the new selection to the running assistant.
  Future<void> _apply(ModelSpec spec) async {
    switch (kind) {
      case ModelKind.avatar:
        c.avatar.detach();
        _snack(Strings.t('avatar_reopen'));
      case ModelKind.llm:
        await c.reloadModels();
      case ModelKind.stt:
      case ModelKind.tts:
        // A language-specific model (Tamil voice, IndicConformer Tamil…)
        // means the user wants that language: switch the whole assistant
        // (UI, speech input, replies, voice) — otherwise the controller
        // treats the model as wrong-language and swaps it back out.
        final lang = spec.lang;
        if (lang != null &&
            lang != c.language &&
            AppLanguages.isSupported(lang)) {
          await c.setLanguage(lang);
          _snack('${Strings.t('language')}: '
              '${AppLanguages.byCode(lang).nativeName}');
          return;
        }
        // A model-loading failure left the assistant in error — a full
        // reload brings it back; otherwise just re-pick the voice.
        if (c.isReady) {
          await c.refreshVoice();
        } else {
          await c.reloadModels();
        }
    }
  }

  Future<void> _use(ModelSpec spec) async {
    if (_downloading != null) return;
    await ModelManager.instance.select(kind, spec.id);
    setState(() => _selected = spec.id);
    await _apply(spec);
    await _refresh();
  }

  void _startDownload(ModelSpec spec) {
    if (_downloading != null) return;
    setState(() {
      _downloading = spec.id;
      _progress[spec.id] = 0;
      _status[spec.id] = '…';
    });
    _sub = _download.download(spec).listen(
      (p) => setState(() {
        _progress[spec.id] = p.fraction;
        _status[spec.id] = p.status;
      }),
      onError: (Object e) => setState(() {
        _downloading = null;
        _progress.remove(spec.id);
        _status[spec.id] = 'Failed: $e';
      }),
      onDone: () async {
        // DownloadService selects the spec once it is installed.
        setState(() {
          _downloading = null;
          _progress.remove(spec.id);
          _status.remove(spec.id);
        });
        await _refresh();
        if (_installed[spec.id] == true) await _apply(spec);
      },
      cancelOnError: true,
    );
  }

  Future<void> _delete(ModelSpec spec) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(spec.name),
        content: Text(Strings.t('delete_model_q')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(Strings.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(Strings.t('delete'))),
        ],
      ),
    );
    if (ok != true) return;
    final wasActive = _selected == spec.id;
    if (wasActive && kind != ModelKind.avatar) {
      // Free native handles before their files disappear.
      await c.interrupt();
    }
    await ModelManager.instance.delete(spec);
    await _refresh();
    if (wasActive) {
      if (kind == ModelKind.avatar) {
        c.avatar.detach();
      } else {
        await c.reloadModels();
      }
    }
  }

  Future<void> _importGlb() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['glb', 'vrm'],
    );
    if (result.isEmpty) return;
    final path = result.single.path;
    if (path == null) return;
    await ModelManager.instance.installCustomAvatar(path);
    c.avatar.detach();
    await _refresh();
  }

  List<_Filter> get _filters => switch (kind) {
        ModelKind.llm => const [
            _Filter.all,
            _Filter.downloaded,
            _Filter.small,
            _Filter.large
          ],
        ModelKind.stt || ModelKind.tts => const [
            _Filter.all,
            _Filter.downloaded,
            _Filter.myLang
          ],
        ModelKind.avatar => const [_Filter.all, _Filter.downloaded],
      };

  String _filterLabel(_Filter f) => switch (f) {
        _Filter.all => Strings.t('filter_all'),
        _Filter.downloaded => Strings.t('filter_downloaded'),
        _Filter.small => Strings.t('filter_small'),
        _Filter.large => Strings.t('filter_large'),
        _Filter.myLang => Strings.t('filter_my_lang'),
      };

  bool _matches(ModelSpec spec) {
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty &&
        !spec.name.toLowerCase().contains(q) &&
        !spec.description.toLowerCase().contains(q)) {
      return false;
    }
    return switch (_filter) {
      _Filter.all => true,
      _Filter.downloaded => _installed[spec.id] == true,
      _Filter.small => spec.sizeBytes < 500 * (1 << 20),
      _Filter.large => spec.sizeBytes >= 500 * (1 << 20),
      _Filter.myLang => _speaksLanguage(spec, c.language),
    };
  }

  static bool _speaksLanguage(ModelSpec spec, String code) {
    if (spec.lang != null) return spec.lang == code;
    // Whisper: multilingual understands everything, .en only English.
    if (spec.id == 'whisper-tiny-en') return code == 'en';
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final specs = specsFor(kind).where(_matches).toList();
    final builtInHidden =
        s.builtInVoice && (kind == ModelKind.stt || kind == ModelKind.tts);
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Icon(modelKindIcon(kind), color: scheme.primary),
          const SizedBox(width: 10),
          Text(modelKindTitle(kind)),
        ]),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            12, 4, 12, 24 + MediaQuery.viewPaddingOf(context).bottom),
        children: [
          if (builtInHidden)
            Card(
              child: ListTile(
                leading: const Icon(Icons.phone_android),
                title: Text(Strings.t('phone_builtin')),
                subtitle: Text(Strings.t('builtin_voice_note')),
              ),
            ),
          if (kind == ModelKind.avatar) ..._avatarHeader(),
          if (kind == ModelKind.llm)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: TextField(
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: Strings.t('search_models'),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              for (final f in _filters)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(_filterLabel(f)),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          if (specs.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                  child: Text(Strings.t('no_models_match'),
                      style: TextStyle(color: scheme.onSurfaceVariant))),
            ),
          for (final spec in specs) _tile(spec, scheme),
          if (kind == ModelKind.avatar && _installed[kCustomAvatarSpec.id] == true)
            _tile(kCustomAvatarSpec, scheme),
        ],
      ),
    );
  }

  List<Widget> _avatarHeader() => [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(Strings.t('avatar_style'),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                          value: '2d',
                          icon: const Icon(Icons.animation),
                          label: Text(Strings.t('avatar_style_2d'))),
                      ButtonSegment(
                          value: '3d',
                          icon: const Icon(Icons.view_in_ar),
                          label: Text(Strings.t('avatar_style_3d'))),
                    ],
                    selected: {s.avatarStyle},
                    onSelectionChanged: (v) {
                      c.avatar.detach();
                      s.setAvatarStyle(v.first);
                      setState(() {});
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.center_focus_strong),
            title: Text(Strings.t('avatar_view')),
            subtitle: Text(Strings.t('avatar_view_sub')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => AvatarViewPage(controller: c))),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 4, 4),
          child: Row(children: [
            Expanded(
              child: Text(Strings.t('avatar_models_3d'),
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary)),
            ),
            TextButton.icon(
              onPressed: _downloading == null ? _importGlb : null,
              icon: const Icon(Icons.upload_file),
              label: Text(Strings.t('import_glb')),
            ),
          ]),
        ),
      ];

  Widget _tile(ModelSpec spec, ColorScheme scheme) {
    final installed = _installed[spec.id] == true;
    final active = _selected == spec.id && installed;
    final progress = _progress[spec.id];
    final status = _status[spec.id];
    final isCustom = spec.id == kCustomAvatarSpec.id;
    final langName = spec.lang == null
        ? null
        : AppLanguages.byCode(spec.lang!).nativeName;

    Widget trailing;
    if (active) {
      trailing = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, color: Colors.green),
          Text(Strings.t('active'),
              style: const TextStyle(fontSize: 11, color: Colors.green)),
        ],
      );
    } else if (installed) {
      trailing = OutlinedButton(
        onPressed: _downloading == null ? () => _use(spec) : null,
        child: Text(Strings.t('use')),
      );
    } else if (_downloading == spec.id) {
      trailing = const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2.5));
    } else {
      trailing = IconButton.filledTonal(
        tooltip: Strings.t('download'),
        onPressed: _downloading == null ? () => _startDownload(spec) : null,
        icon: const Icon(Icons.download),
      );
    }

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: active
            ? const BorderSide(color: Colors.green, width: 1.5)
            : BorderSide.none,
      ),
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
            leading: CircleAvatar(
              backgroundColor: active
                  ? Colors.green.withValues(alpha: 0.15)
                  : scheme.primaryContainer,
              child: Icon(modelKindIcon(kind),
                  color: active ? Colors.green : scheme.onPrimaryContainer),
            ),
            title: Text(isCustom ? Strings.t('custom_glb') : spec.name),
            subtitle: Text([
              if (!isCustom) spec.description,
              ?langName,
              if (!isCustom) spec.sizeLabel,
            ].join('  •  ')),
            trailing: trailing,
            onTap: installed && !active && _downloading == null
                ? () => _use(spec)
                : null,
            onLongPress:
                installed && !isCustom && _downloading == null
                    ? () => _delete(spec)
                    : null,
          ),
          if (progress != null || (status != null && status.isNotEmpty))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (progress != null)
                    LinearProgressIndicator(
                        value: progress, borderRadius: BorderRadius.circular(4)),
                  const SizedBox(height: 4),
                  Text(status ?? '',
                      style: TextStyle(
                          fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
