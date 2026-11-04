import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';

import '../models/app_language.dart';
import '../models/model_catalog.dart';
import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/model_manager.dart';
import '../services/strings.dart';
import 'avatar_view_page.dart';
import 'setup_screen.dart';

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

  String _kindLabel(ModelKind k) => switch (k) {
        ModelKind.llm => Strings.t('llm_label'),
        ModelKind.stt => Strings.t('stt_label'),
        ModelKind.tts => Strings.t('tts_label'),
        ModelKind.avatar => Strings.t('avatar_label'),
      };

  Future<void> _openSetup() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => const SetupScreen(fromSettings: true)));
    await _load();
    if (changed == true) await c.reloadModels();
  }

  Future<void> _selectSpec(ModelKind kind, String id) async {
    if (_installed[id] != true && id != kCustomAvatarSpec.id) {
      // Not downloaded yet — download from the setup screen.
      await _openSetup();
      return;
    }
    await ModelManager.instance.select(kind, id);
    await _load();
    if (kind == ModelKind.avatar) {
      c.avatar.detach();
      _snack(Strings.t('avatar_reopen'));
    } else {
      await c.reloadModels();
    }
  }

  /// Per-language voice/STT readiness note under the language picker:
  /// no voice exists / none downloaded / multilingual Whisper needed.
  Widget _languageHint(ColorScheme scheme) {
    final parts = <String>[];
    if (AppLanguages.voices(c.language).isEmpty) {
      parts.add(Strings.t('no_offline_voice'));
    } else {
      final selSpec = specsFor(ModelKind.tts)
          .where((s) => s.id == _sel[ModelKind.tts])
          .firstOrNull;
      if (selSpec?.lang != c.language) {
        parts.add(Strings.t('voice_not_downloaded'));
      }
    }
    if (c.language != 'en' && _sel[ModelKind.stt] == 'whisper-tiny-en') {
      parts.add(Strings.t('stt_needs_multi'));
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(parts.join(' '),
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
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
          ListTile(
            leading: const Icon(Icons.face_retouching_natural),
            title: Text(Strings.t('avatar_style')),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment(
                      value: '2d', label: Text(Strings.t('avatar_style_2d'))),
                  ButtonSegment(
                      value: '3d', label: Text(Strings.t('avatar_style_3d'))),
                ],
                selected: {s.avatarStyle},
                onSelectionChanged: (v) {
                  // The chat panel swaps renderers; drop the old 3D viewer.
                  c.avatar.detach();
                  s.setAvatarStyle(v.first);
                },
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.center_focus_strong),
            title: Text(Strings.t('avatar_view')),
            subtitle: Text(Strings.t('avatar_view_sub')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => AvatarViewPage(controller: c))),
          ),
          _header(Strings.t('language')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButton<String>(
              value: AppLanguages.isSupported(c.language) ? c.language : 'en',
              isExpanded: true,
              underline: const SizedBox(),
              items: [
                for (final l in AppLanguages.all)
                  DropdownMenuItem(
                    value: l.code,
                    child: Text(
                      AppLanguages.voices(l.code).isEmpty
                          ? '${l.nativeName} — ${l.name}  ·  ${Strings.t('text_only')}'
                          : '${l.nativeName} — ${l.name}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) async {
                if (v == null) return;
                await c.setLanguage(v);
                await _load();
              },
            ),
          ),
          _languageHint(scheme),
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
            title: Text(Strings.t('phone_voice')),
            subtitle: Text(Strings.t('phone_voice_sub')),
            value: s.preferDeviceVoice,
            onChanged: (v) async {
              await s.setPreferDeviceVoice(v);
              await c.refreshVoice();
            },
          ),
          ListTile(
            leading: Icon(
                c.deviceVoiceMissing
                    ? Icons.warning_amber_rounded
                    : Icons.record_voice_over_outlined,
                color: c.deviceVoiceMissing
                    ? Theme.of(context).colorScheme.error
                    : null),
            title: Text(Strings.t('install_voices')),
            subtitle: Text(c.deviceVoiceMissing
                ? Strings.t('install_voices_missing')
                : Strings.t('install_voices_sub')),
            trailing: const Icon(Icons.open_in_new),
            onTap: () async {
              // Android's text-to-speech settings: "Install voice data"
              // lists Hindi, Tamil, Telugu, Kannada, Malayalam, Bengali…
              for (final action in [
                'com.android.settings.TTS_SETTINGS',
                'android.speech.tts.engine.INSTALL_TTS_DATA',
              ]) {
                try {
                  await AndroidIntent(action: action).launch();
                  break;
                } catch (_) {}
              }
            },
          ),
          _header(Strings.t('models')),
          for (final kind in ModelKind.values)
            ListTile(
              title: Text(_kindLabel(kind)),
              subtitle: DropdownButton<String>(
                // Selection may point at a removed catalog entry.
                value: (specsFor(kind).any((s) => s.id == _sel[kind]) ||
                        _sel[kind] == kCustomAvatarSpec.id)
                    ? _sel[kind]
                    : null,
                isExpanded: true,
                underline: const SizedBox(),
                items: [
                  for (final spec in specsFor(kind))
                    DropdownMenuItem(
                      value: spec.id,
                      child: Text(
                        '${spec.name}${_installed[spec.id] == true ? '' : '  (${Strings.t('not_downloaded')})'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (kind == ModelKind.avatar &&
                      _sel[kind] == kCustomAvatarSpec.id)
                    DropdownMenuItem(
                        value: kCustomAvatarSpec.id,
                        child: Text(Strings.t('custom_glb'))),
                ],
                onChanged: (v) {
                  if (v != null && v != _sel[kind]) _selectSpec(kind, v);
                },
              ),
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
