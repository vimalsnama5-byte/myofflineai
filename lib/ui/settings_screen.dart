import 'package:flutter/material.dart';

import '../models/app_language.dart';
import '../models/model_catalog.dart';
import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/model_manager.dart';
import '../services/strings.dart';
import 'model_list_page.dart';
import 'setup_screen.dart';
import 'language_page.dart';
import 'licenses_page.dart';

/// Settings tab: appearance, language, assistant behaviour, models, data.
class SettingsPage extends StatefulWidget {
  final AssistantController controller;
  const SettingsPage({super.key, required this.controller});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Map<ModelKind, String> _sel = {};
  final Map<String, bool> _installed = {};
  late final TextEditingController _instructions;

  AssistantController get c => widget.controller;
  AppSettings get s => AppSettings.instance;

  @override
  void initState() {
    super.initState();
    _instructions = TextEditingController(text: s.customInstructions);
    _load();
  }

  @override
  void dispose() {
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _sel = await ModelManager.instance.selection();
    for (final kind in ModelKind.values) {
      for (final spec in specsFor(kind)) {
        _installed[spec.id] = await ModelManager.instance.isInstalled(spec);
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _openSetup() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => const SetupScreen(fromSettings: true)));
    await _load();
    if (changed == true) await c.reloadModels();
  }

  Future<void> _openModels(ModelKind kind) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ModelListPage(kind: kind, controller: c)));
    await _load();
  }

  /// Name of the active model for [kind] (or why there is none).
  String _currentName(ModelKind kind) {
    if ((kind == ModelKind.stt || kind == ModelKind.tts) && s.builtInVoice) {
      return Strings.t('phone_builtin');
    }
    if (kind == ModelKind.avatar && !s.avatar3d) {
      return Strings.t('avatar_style_2d');
    }
    final id = _sel[kind];
    if (kind == ModelKind.avatar && id == kCustomAvatarSpec.id) {
      return Strings.t('custom_glb');
    }
    final spec = specsFor(kind).where((x) => x.id == id).firstOrNull;
    if (spec == null || _installed[spec.id] != true) {
      return kind == ModelKind.tts
          ? Strings.t('phone_builtin')
          : Strings.t('none_selected');
    }
    return spec.name;
  }

  /// Brain / Ears / Speech / Avatar cards. Ears + Speech are hidden while
  /// the phone's built-in voice handles input and output.
  Widget _modelGrid(ColorScheme scheme) {
    final kinds = [
      ModelKind.llm,
      if (!s.builtInVoice) ModelKind.stt,
      if (!s.builtInVoice) ModelKind.tts,
      ModelKind.avatar,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.05,
        children: [
          for (final k in kinds)
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openModels(k),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(modelKindIcon(k), size: 52, color: scheme.primary),
                      const SizedBox(height: 8),
                      Text(modelKindTitle(k),
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 16)),
                      const SizedBox(height: 4),
                      Text(_currentName(k),
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        child: Text(text,
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.primary)),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('settings'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _header(Strings.t('appearance')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(
                    value: ThemeMode.system,
                    icon: const Icon(Icons.brightness_auto),
                    label: Text(Strings.t('theme_system'))),
                ButtonSegment(
                    value: ThemeMode.light,
                    icon: const Icon(Icons.light_mode),
                    label: Text(Strings.t('theme_light'))),
                ButtonSegment(
                    value: ThemeMode.dark,
                    icon: const Icon(Icons.dark_mode),
                    label: Text(Strings.t('theme_dark'))),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) => s.setThemeMode(v.first),
            ),
          ),
          SwitchListTile(
            title: Text(Strings.t('show_avatar')),
            subtitle: Text(Strings.t('show_avatar_sub')),
            value: s.showAvatar,
            onChanged: (v) {
              if (!v) c.avatar.detach();
              s.setShowAvatar(v);
            },
          ),
          SwitchListTile(
            title: Text(Strings.t('animated_bg')),
            subtitle: Text(Strings.t('animated_bg_sub')),
            value: s.animatedBackground,
            onChanged: s.setAnimatedBackground,
          ),
          ListTile(
            leading: const Icon(Icons.translate),
            title: Text(Strings.t('language')),
            subtitle: Text(AppLanguages.byCode(c.language).nativeName),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(
                  builder: (_) => LanguagePage(controller: c)));
              if (mounted) await _load();
            },
          ),
          _header(Strings.t('assistant')),
          ListTile(
            title: Text(Strings.t('response_style')),
            trailing: DropdownButton<String>(
              value: s.responseStyle,
              underline: const SizedBox(),
              items: [
                for (final v in ['concise', 'balanced', 'detailed', 'friendly'])
                  DropdownMenuItem(value: v, child: Text(Strings.t('style_$v'))),
              ],
              onChanged: (v) {
                if (v != null) s.setResponseStyle(v);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _instructions,
              minLines: 2,
              maxLines: 4,
              onChanged: s.setCustomInstructions,
              decoration: InputDecoration(
                labelText: Strings.t('custom_instructions'),
                hintText: Strings.t('custom_instructions_hint'),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          SwitchListTile(
            title: Text(Strings.t('use_knowledge')),
            subtitle: Text(Strings.t('use_knowledge_sub')),
            value: s.useKnowledge,
            onChanged: s.setUseKnowledge,
          ),
          SwitchListTile(
            title: Text(Strings.t('voice_replies')),
            subtitle: Text(Strings.t('voice_replies_sub')),
            value: c.voiceOutput,
            onChanged: c.setVoiceOutput,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.phone_android),
            title: Text(Strings.t('builtin_voice')),
            subtitle: Text(Strings.t('builtin_voice_sub')),
            value: s.builtInVoice,
            onChanged: (v) async {
              await s.setBuiltInVoice(v);
              await c.refreshVoice();
              await _load();
            },
          ),
          _header(Strings.t('models')),
          _modelGrid(scheme),
          if (s.builtInVoice)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(Strings.t('builtin_voice_note'),
                  style:
                      TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            ),
          ListTile(
            leading: const Icon(Icons.download),
            title: Text(Strings.t('model_setup')),
            subtitle: Text(Strings.t('model_setup_sub')),
            onTap: _openSetup,
          ),
          _header(Strings.t('data')),
          ListTile(
            leading: const Icon(Icons.cleaning_services),
            title: Text(Strings.t('clear_memory')),
            subtitle: Text(Strings.t('clear_memory_sub')),
            onTap: () async {
              await c.clearMemory();
              _snack(Strings.t('memory_cleared'));
            },
          ),
          ListTile(
            leading: const Icon(Icons.bug_report),
            title: Text(Strings.t('debug_logs')),
            subtitle: Text('${c.logs.length} ${Strings.t('entries')}'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => _LogsScreen(logs: c.logs),
            )),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(Strings.t('licences')),
            subtitle: Text(Strings.t('licences_sub')),
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const OpenSourcePage())),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(Strings.t('about'),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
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
          ? Center(child: Text(Strings.t('no_log')))
          : ListView.builder(
              padding: EdgeInsets.fromLTRB(
                  12, 12, 12, 12 + MediaQuery.viewPaddingOf(context).bottom),
              itemCount: logs.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  logs[logs.length - 1 - i],
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            ),
    );
  }
}
