import 'dart:async';

import 'package:android_intent_plus/android_intent.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/model_catalog.dart';
import '../services/download_service.dart';
import '../services/model_manager.dart';
import '../services/strings.dart';
import 'app_shell.dart';

/// First-run screen: pick one spec per model kind and download it.
class SetupScreen extends StatefulWidget {
  /// Opened from Settings: "Launch" pops back (models reload in place)
  /// instead of starting a second app shell.
  final bool fromSettings;
  const SetupScreen({super.key, this.fromSettings = false});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _download = DownloadService();
  final Map<String, double> _progress = {};
  final Map<String, String> _status = {};
  final Map<String, bool> _installed = {};
  final Map<ModelKind, String> _picked = {};
  StreamSubscription? _sub;
  bool _busy = false;
  bool _externalOk = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _checkStorage() async {
    _externalOk = await ModelManager.canUseExternalStorage();
    if (_externalOk) ModelManager.instance.invalidateRoot();
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    _externalOk = await ModelManager.canUseExternalStorage();
    final sel = await ModelManager.instance.selection();
    for (final kind in ModelKind.values) {
      _picked[kind] = sel[kind] ?? specsFor(kind).first.id;
      for (final spec in specsFor(kind)) {
        _installed[spec.id] = await ModelManager.instance.isInstalled(spec);
      }
    }
    _installed[kCustomAvatarSpec.id] =
        await (await ModelManager.instance.payloadFile(kCustomAvatarSpec))
            .exists();
    if (mounted) setState(() {});
  }

  /// Picked spec if installed, otherwise the first installed one.
  String? _usableFor(ModelKind kind) {
    if (_installed[_picked[kind]] == true) return _picked[kind];
    final ids = [
      ...specsFor(kind).map((s) => s.id),
      if (kind == ModelKind.avatar) kCustomAvatarSpec.id,
    ];
    for (final id in ids) {
      if (_installed[id] == true) return id;
    }
    return null;
  }

  /// Ready when every part has at least one installed model — the selected
  /// radio doesn't have to be the downloaded one.
  bool get _allReady =>
      ModelManager.requiredKinds.every((k) => _usableFor(k) != null);

  Future<void> _launch() async {
    for (final kind in ModelKind.values) {
      final id = _usableFor(kind);
      if (id != null) await ModelManager.instance.select(kind, id);
    }
    if (!mounted) return;
    if (widget.fromSettings) {
      Navigator.of(context).pop(true);
      return;
    }
    Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const AppShell()));
  }

  Future<void> _startDownload(ModelSpec spec) async {
    setState(() {
      _busy = true;
      _status[spec.id] = 'Starting…';
    });
    _sub = _download.download(spec).listen(
      (p) {
        setState(() {
          _progress[spec.id] = p.fraction;
          _status[spec.id] = p.status;
        });
      },
      onError: (e) {
        setState(() {
          _busy = false;
          _status[spec.id] = 'Failed: $e';
        });
      },
      onDone: () async {
        await _refresh();
        setState(() {
          _busy = false;
          _picked[spec.kind] = spec.id;
        });
      },
    );
  }

  Future<void> _pickCustomGlb() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['glb', 'vrm'],
    );
    if (result.isEmpty) return;
    final path = result.single.path;
    if (path == null) return;
    await ModelManager.instance.installCustomAvatar(path);
    await _refresh();
    setState(() => _picked[ModelKind.avatar] = kCustomAvatarSpec.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('setup_title'))),
      body: SafeArea(
        child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Text(
            Strings.t('setup_intro'),
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          if (!_externalOk)
            Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              margin: const EdgeInsets.only(top: 12),
              child: ListTile(
                leading: const Icon(Icons.sd_card),
                title: Text(Strings.t('keep_models')),
                subtitle: Text(Strings.t('keep_models_sub')),
                trailing: TextButton(
                  onPressed: () async {
                    const intent = AndroidIntent(
                      action:
                          'android.settings.MANAGE_APP_ALL_FILES_ACCESS_PERMISSION',
                      data: 'package:dev.packetai.packet_ai',
                    );
                    await intent.launch();
                    // Re-check when the user returns from Settings.
                    await Future.delayed(const Duration(seconds: 1));
                    await _checkStorage();
                  },
                  child: Text(Strings.t('grant')),
                ),
              ),
            ),
          const SizedBox(height: 16),
          _kindSection(Strings.t('brain'),
            ModelKind.llm,
          ),
          _kindSection(Strings.t('ears'), ModelKind.stt),
          _kindSection(Strings.t('voice'), ModelKind.tts),
          _kindSection(Strings.t('avatar'), ModelKind.avatar,
              trailing: TextButton.icon(
                onPressed: _busy ? null : _pickCustomGlb,
                icon: const Icon(Icons.upload_file),
                label: Text(Strings.t('import_glb')),
              )),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _allReady && !_busy ? _launch : null,
            icon: const Icon(Icons.rocket_launch),
            label: Text(!_allReady
                ? Strings.t('download_all')
                : (widget.fromSettings
                    ? Strings.t('apply')
                    : Strings.t('launch'))),
          ),
        ],
        ),
      ),
    );
  }

  Widget _kindSection(String title, ModelKind kind, {Widget? trailing}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 4),
            RadioGroup<String>(
              groupValue: _picked[kind],
              onChanged: (v) {
                if (v != null && !_busy) {
                  setState(() => _picked[kind] = v);
                }
              },
              child: Column(
                children: specsFor(kind).map((spec) => _specTile(spec)).toList(),
              ),
            ),
            if (kind == ModelKind.avatar &&
                _picked[kind] == kCustomAvatarSpec.id)
              ListTile(
                dense: true,
                leading: const Icon(Icons.check_circle, color: Colors.green),
                title: Text(Strings.t('custom_glb')),
                subtitle: Text(Strings.t('custom_glb_sel')),
              ),
          ],
        ),
      ),
    );
  }

  Widget _specTile(ModelSpec spec) {
    final installed = _installed[spec.id] == true;
    final progress = _progress[spec.id];
    final status = _status[spec.id];
    final picked = _picked[spec.kind] == spec.id;

    return Column(
      children: [
        RadioListTile<String>(
          dense: true,
          value: spec.id,
          title: Text(spec.name),
          subtitle: Text('${spec.description}  •  ${spec.sizeLabel}'),
          secondary: installed
              ? const Icon(Icons.check_circle, color: Colors.green)
              : null,
        ),
        if (picked && !installed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (progress != null)
                  LinearProgressIndicator(value: progress),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(status ?? '',
                          style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant)),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _startDownload(spec),
                      child: Text(_installed[spec.id] == true
                          ? Strings.t('installed')
                          : Strings.t('download')),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _download.dispose();
    super.dispose();
  }
}
