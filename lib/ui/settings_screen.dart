import 'package:flutter/material.dart';

import '../models/model_catalog.dart';
import '../services/assistant_controller.dart';
import '../services/model_manager.dart';
import '../services/strings.dart';
import 'setup_screen.dart';

/// Model management + memory + language controls.
class SettingsScreen extends StatefulWidget {
  final AssistantController controller;
  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<ModelKind, String> _sel = {};
  final Map<String, bool> _installed = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _sel = await ModelManager.instance.selection();
    for (final kind in ModelKind.values) {
      for (final spec in specsFor(kind)) {
        _installed[spec.id] =
            await ModelManager.instance.isInstalled(spec);
      }
    }
    if (mounted) setState(() {});
  }

  String _kindLabel(ModelKind k) => switch (k) {
        ModelKind.llm => Strings.t('llm_label'),
        ModelKind.stt => Strings.t('stt_label'),
        ModelKind.tts => Strings.t('tts_label'),
        ModelKind.avatar => Strings.t('avatar_label'),
      };

  Future<void> _selectSpec(ModelKind kind, String id) async {
    if (_installed[id] != true) {
      // Not downloaded yet — send them to the setup screen.
      await ModelManager.instance.select(kind, id);
      if (!mounted) return;
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SetupScreen()));
      return;
    }
    await ModelManager.instance.select(kind, id);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(Strings.t('switched_restart'))));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('settings'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(Strings.t('language'),
              style: const TextStyle(fontWeight: FontWeight.bold)),
          DropdownButton<String>(
            value: widget.controller.language,
            isExpanded: true,
            items: const [
              DropdownMenuItem(value: 'en', child: Text('English')),
              DropdownMenuItem(value: 'ta', child: Text('தமிழ் (Tamil)')),
            ],
            onChanged: (v) async {
              if (v != null) await widget.controller.setLanguage(v);
              setState(() {});
            },
          ),
          const SizedBox(height: 8),
          Text(
            Strings.t('tamil_hint'),
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const Divider(height: 32),
          SwitchListTile(
            title: Text(Strings.t('voice_replies')),
            subtitle: Text(Strings.t('voice_replies_sub')),
            value: widget.controller.voiceOutput,
            onChanged: (v) => widget.controller.setVoiceOutput(v),
          ),
          const Divider(height: 32),
          for (final kind in ModelKind.values) ...[
            Text(_kindLabel(kind),
                style: const TextStyle(fontWeight: FontWeight.bold)),
            DropdownButton<String>(
              value: _sel[kind],
              isExpanded: true,
              items: [
                for (final spec in specsFor(kind))
                  DropdownMenuItem(
                    value: spec.id,
                    child: Text(
                        '${spec.name}${_installed[spec.id] == true ? '' : '  (${Strings.t('not_downloaded')})'}'),
                  ),
                if (kind == ModelKind.avatar &&
                    _sel[kind] == kCustomAvatarSpec.id)
                  DropdownMenuItem(
                      value: kCustomAvatarSpec.id,
                      child: const Text('Custom GLB')),
              ],
              onChanged: (v) {
                if (v != null) _selectSpec(kind, v);
              },
            ),
            const SizedBox(height: 12),
          ],
          const Divider(height: 32),
          ListTile(
            leading: const Icon(Icons.cleaning_services),
            title: Text(Strings.t('clear_memory')),
            subtitle: Text(Strings.t('clear_memory_sub')),
            onTap: () async {
              await widget.controller.clearMemory();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(Strings.t('memory_cleared'))));
            },
          ),
          ListTile(
            leading: const Icon(Icons.download),
            title: Text(Strings.t('model_setup')),
            subtitle: Text(Strings.t('model_setup_sub')),
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SetupScreen())),
          ),
          ListTile(
            leading: const Icon(Icons.bug_report),
            title: Text(Strings.t('debug_logs')),
            subtitle: Text(
                '${widget.controller.logs.length} ${Strings.t('entries')}'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => _LogsScreen(logs: widget.controller.logs),
            )),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              Strings.t('about'),
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _LogsScreen extends StatelessWidget {
  final List<String> logs;
  const _LogsScreen({required this.logs});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('debug_logs'))),
      body: logs.isEmpty
          ? const Center(child: Text('No log entries yet'))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: logs.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  logs[logs.length - 1 - i],
                  style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            ),
    );
  }
}
