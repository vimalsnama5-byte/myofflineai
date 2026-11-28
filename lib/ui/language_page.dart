import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';

import '../models/app_language.dart';
import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/strings.dart';

class LanguagePage extends StatefulWidget {
  const LanguagePage({super.key, required this.controller});
  final AssistantController controller;
  @override
  State<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<LanguagePage> {
  bool busy = false;
  Future<void> change(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = AppSettings.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([s, c]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: Text(Strings.t('language'))),
        body: AbsorbPointer(
          absorbing:
              busy ||
              c.taskRunning ||
              c.recordingNote ||
              !(c.isReady || c.state == AssistantState.error),
          child: ListView(
            children: [
              if (busy) const LinearProgressIndicator(),
              ListTile(
                title: Text(Strings.t('language')),
                subtitle: DropdownButton<String>(
                  isExpanded: true,
                  value: c.language,
                  items: [
                    for (final l in AppLanguages.all)
                      DropdownMenuItem(
                        value: l.code,
                        child: Text(l.nativeName),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) change(() => c.setLanguage(v));
                  },
                ),
              ),
              SwitchListTile(
                title: Text(Strings.t('phone_input')),
                value: s.preferDeviceInput,
                onChanged: (v) => change(() => s.setPreferDeviceInput(v)),
              ),
              SwitchListTile(
                title: Text(Strings.t('phone_voice')),
                subtitle: Text(Strings.t('phone_voice_sub')),
                value: s.preferDeviceVoice,
                onChanged: (v) => change(() async {
                  await s.setPreferDeviceVoice(v);
                  await c.refreshVoice();
                }),
              ),
              ListTile(
                leading: Icon(
                  c.deviceVoiceMissing
                      ? Icons.warning_amber_rounded
                      : Icons.record_voice_over_outlined,
                  color: c.deviceVoiceMissing
                      ? Theme.of(context).colorScheme.error
                      : null,
                ),
                title: Text(Strings.t('install_voices')),
                subtitle: Text(
                  c.deviceVoiceMissing
                      ? Strings.t('install_voices_missing')
                      : Strings.t('install_voices_sub'),
                ),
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
            ],
          ),
        ),
      ),
    );
  }
}
