import 'package:flutter/material.dart';

import '../services/assistant_controller.dart';
import '../services/memory_service.dart';
import '../services/strings.dart';
import 'result_sheet.dart';

/// Offline voice notes: record → Whisper transcript → organize / extract
/// tasks / search. Also a hands-free entry point to voice chat.
class VoicePage extends StatefulWidget {
  final AssistantController controller;
  const VoicePage({super.key, required this.controller});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  String _query = '';
  String _key = '';
  Future<List<NoteRecord>>? _notes;
  DateTime? _startedAt;

  AssistantController get c => widget.controller;

  Future<void> _toggleRecord() async {
    if (c.recordingNote) {
      final text = await c.stopVoiceNote();
      _startedAt = null;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(text == null || text.isEmpty
              ? Strings.t('didnt_catch')
              : Strings.t('voice_saved'))));
    } else if (await c.startVoiceNote()) {
      if (mounted) setState(() => _startedAt = DateTime.now());
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = '${c.dataVersion}|$_query';
    if (key != _key) {
      _key = key;
      _notes = MemoryService.instance.listNotes(kinds: ['voice'], query: _query);
    }
    final scheme = Theme.of(context).colorScheme;
    final rec = c.recordingNote;
    final transcribing =
        c.taskRunning && !rec && c.status == Strings.t('transcribing');
    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('voice_notes'))),
      body: Column(
        children: [
          const SizedBox(height: 16),
          GestureDetector(
            onTap: (c.canSend || rec) ? _toggleRecord : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 110 + (rec ? c.micLevel.clamp(0.0, 1.0) * 30 : 0),
              height: 110 + (rec ? c.micLevel.clamp(0.0, 1.0) * 30 : 0),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: rec
                    ? scheme.error
                    : (c.canSend ? scheme.primary : scheme.surfaceContainerHighest),
                boxShadow: [
                  BoxShadow(
                      color: (rec ? scheme.error : scheme.primary)
                          .withValues(alpha: 0.3),
                      blurRadius: 24),
                ],
              ),
              child: Icon(rec ? Icons.stop : Icons.mic,
                  size: 48, color: rec ? scheme.onError : scheme.onPrimary),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            rec
                ? Strings.t('recording')
                : (transcribing
                    ? Strings.t('transcribing')
                    : (c.error ?? (c.status == Strings.t('mic_denied')
                        ? c.status
                        : (c.canSend ? Strings.t('tap_record') : c.status)))),
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          if (rec && _startedAt != null)
            StreamBuilder(
              stream: Stream.periodic(const Duration(seconds: 1)),
              builder: (_, _) {
                final s = DateTime.now().difference(_startedAt!).inSeconds;
                return Text(
                    '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}',
                    style: Theme.of(context).textTheme.titleMedium);
              },
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: TextField(
              onChanged: (q) => setState(() => _query = q),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                hintText: Strings.t('search_voice'),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<NoteRecord>>(
              future: _notes,
              builder: (context, snap) {
                final notes = snap.data ?? const [];
                if (snap.connectionState == ConnectionState.done &&
                    notes.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(Strings.t('no_voice'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: notes.length,
                  itemBuilder: (context, i) => _voiceCard(notes[i], scheme),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _voiceCard(NoteRecord n, ColorScheme scheme) => Card(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        margin: const EdgeInsets.only(bottom: 8),
        child: ExpansionTile(
          leading: Icon(Icons.graphic_eq, color: scheme.primary),
          title: Text(n.title),
          subtitle:
              Text(n.body, maxLines: 1, overflow: TextOverflow.ellipsis),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(n.body),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.notes, size: 18),
                  label: Text(Strings.t('convert_notes')),
                  onPressed: c.canSend
                      ? () => showResultSheet(context,
                          controller: c,
                          title: Strings.t('organized_notes'),
                          stream: c.notesFromText(n.body))
                      : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.checklist, size: 18),
                  label: Text(Strings.t('extract_tasks')),
                  onPressed: c.canSend
                      ? () async {
                          final tasks =
                              await c.extractTasks(n.body, noteId: n.id);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(tasks.isEmpty
                                  ? Strings.t('no_tasks_found')
                                  : '${tasks.length} ${Strings.t('tasks_added')}')));
                        }
                      : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.delete_outline, size: 18),
                  label: Text(Strings.t('delete')),
                  onPressed: () => c.deleteNote(n.id),
                ),
              ],
            ),
          ],
        ),
      );
}
