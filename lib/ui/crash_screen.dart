import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../services/strings.dart';
import 'app_shell.dart';

/// Shown when the previous run left an `.init_in_progress` marker —
/// meaning the app died during startup. Displays the persisted log so
/// the crash can be diagnosed, plus a retry button.
class CrashScreen extends StatelessWidget {
  final File markerFile;
  final File? logFile;
  const CrashScreen({super.key, required this.markerFile, this.logFile});

  /// Opens the app on the Settings tab in safe mode — the TTS load is
  /// skipped so the voice that killed the previous init can't crash it
  /// again; the user can switch voice and trigger a reload from Settings.
  Future<void> _retry(BuildContext context) async {
    try {
      await markerFile.delete();
    } catch (_) {}
    if (!context.mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => const AppShell(initialTab: 4, safeMode: true)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('crash_title'))),
      body: SafeArea(
        top: false,
        minimum: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              Strings.t('crash_msg'),
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                ),
                child: logFile == null
                    ? Text(Strings.t('no_log'))
                    : FutureBuilder<String>(
                        future: logFile!.readAsString(),
                        builder: (context, snap) => SingleChildScrollView(
                          child: Text(
                            snap.data ?? 'Reading…',
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 11),
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final text = logFile != null && await logFile!.exists()
                          ? await logFile!.readAsString()
                          : 'no log';
                      await Clipboard.setData(ClipboardData(text: text));
                    },
                    icon: const Icon(Icons.copy),
                    label: Text(Strings.t('copy_log')),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _retry(context),
                    icon: const Icon(Icons.refresh),
                    label: Text(Strings.t('retry')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Resolves the marker/log files used to detect a previous crash.
  static Future<(File, File?)> detect() async {
    final docs = await getApplicationDocumentsDirectory();
    final marker = File('${docs.path}/.init_in_progress');
    final log = File('${docs.path}/packet_ai.log');
    return (marker, await log.exists() ? log : null);
  }
}
