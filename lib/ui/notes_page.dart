import 'package:flutter/material.dart';

import '../services/assistant_controller.dart';
import '../services/ist_time.dart';
import '../services/memory_service.dart';
import '../services/strings.dart';
import 'result_sheet.dart';

/// Personal memory: notes (incl. "remember …" facts), tasks, summaries.
class NotesPage extends StatefulWidget {
  final AssistantController controller;
  const NotesPage({super.key, required this.controller});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  int _segment = 0; // 0 notes, 1 tasks, 2 summaries
  String _query = '';
  int _local = 0;
  String _key = '';
  Future<List<NoteRecord>>? _notes;
  Future<List<TaskRecord>>? _tasks;

  AssistantController get c => widget.controller;
  MemoryService get _m => MemoryService.instance;

  /// Refetch only when data, filter or segment actually changed.
  void _refreshIfNeeded() {
    final key = '${c.dataVersion}|$_local|$_segment|$_query';
    if (key == _key) return;
    _key = key;
    _notes = _m.listNotes(
        kinds: _segment == 2 ? ['summary'] : ['note', 'memory'],
        query: _query);
    _tasks = _m.listTasks();
  }

  void _reload() => setState(() => _local++);

  @override
  Widget build(BuildContext context) {
    _refreshIfNeeded();
    return Scaffold(
      appBar: AppBar(
        title: Text(Strings.t('tab_notes')),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 0, label: Text(Strings.t('notes'))),
                ButtonSegment(value: 1, label: Text(Strings.t('tasks'))),
                ButtonSegment(value: 2, label: Text(Strings.t('summaries'))),
              ],
              selected: {_segment},
              onSelectionChanged: (s) => setState(() => _segment = s.first),
            ),
          ),
        ),
      ),
      floatingActionButton: _segment == 2
          ? FloatingActionButton.extended(
              onPressed: c.canSend ? _dailySummary : null,
              icon: const Icon(Icons.today),
              label: Text(Strings.t('daily_summary')),
            )
          : FloatingActionButton(
              onPressed: _segment == 0 ? () => _editNote() : _addTask,
              child: const Icon(Icons.add),
            ),
      body: _segment == 1 ? _tasksList() : _notesList(isSummary: _segment == 2),
    );
  }

  Future<void> _dailySummary() => showResultSheet(context,
      controller: c,
      title: Strings.t('daily_summary'),
      stream: c.dailySummary(),
      saveKind: 'summary');

  Widget _searchField() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: TextField(
          onChanged: (q) => setState(() => _query = q),
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            hintText: Strings.t('search_notes'),
          ),
        ),
      );

  Widget _notesList({required bool isSummary}) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        _searchField(),
        Expanded(
          child: FutureBuilder<List<NoteRecord>>(
            future: _notes,
            builder: (context, snap) {
              final notes = snap.data ?? const [];
              if (snap.connectionState == ConnectionState.done &&
                  notes.isEmpty) {
                return _empty(isSummary
                    ? Strings.t('no_summaries')
                    : Strings.t('no_notes'));
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                itemCount: notes.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final n = notes[i];
                  return Card(
                    elevation: 0,
                    color: scheme.surfaceContainerLow,
                    child: ListTile(
                      leading: Icon(switch (n.kind) {
                        'memory' => Icons.psychology_alt_outlined,
                        'summary' => Icons.today_outlined,
                        _ => Icons.sticky_note_2_outlined,
                      }, color: scheme.primary),
                      title: Text(n.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${IstTime.short(n.created)} · ${n.body}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      onTap: () => _editNote(n),
                      trailing: _noteMenu(n),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _noteMenu(NoteRecord n) => PopupMenuButton<String>(
        onSelected: (a) async {
          switch (a) {
            case 'notes':
              await showResultSheet(context,
                  controller: c,
                  title: Strings.t('organized_notes'),
                  stream: c.notesFromText(n.body));
            case 'tasks':
              final tasks = await c.extractTasks(n.body, noteId: n.id);
              _snack(tasks.isEmpty
                  ? Strings.t('no_tasks_found')
                  : '${tasks.length} ${Strings.t('tasks_added')}');
            case 'delete':
              await c.deleteNote(n.id);
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
              value: 'notes',
              enabled: c.canSend,
              child: Text(Strings.t('convert_notes'))),
          PopupMenuItem(
              value: 'tasks',
              enabled: c.canSend,
              child: Text(Strings.t('extract_tasks'))),
          PopupMenuItem(value: 'delete', child: Text(Strings.t('delete'))),
        ],
      );

  Widget _tasksList() {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<List<TaskRecord>>(
      future: _tasks,
      builder: (context, snap) {
        final tasks = snap.data ?? const [];
        if (snap.connectionState == ConnectionState.done && tasks.isEmpty) {
          return _empty(Strings.t('no_tasks'));
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          children: [
            for (final t in tasks)
              Dismissible(
                key: ValueKey('task-${t.id}'),
                direction: DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 20),
                  color: scheme.errorContainer,
                  child: Icon(Icons.delete, color: scheme.onErrorContainer),
                ),
                onDismissed: (_) async {
                  await _m.deleteTask(t.id);
                  _reload();
                },
                child: CheckboxListTile(
                  value: t.done,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(t.text,
                      style: TextStyle(
                          decoration:
                              t.done ? TextDecoration.lineThrough : null,
                          color: t.done ? scheme.onSurfaceVariant : null)),
                  onChanged: (v) async {
                    await _m.setTaskDone(t.id, v ?? false);
                    _reload();
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _empty(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      );

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _addTask() async {
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Strings.t('new_task')),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(Strings.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(Strings.t('save'))),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) {
      await _m.addTask(text);
      _reload();
    }
  }

  Future<void> _editNote([NoteRecord? note]) async {
    final title = TextEditingController(text: note?.title ?? '');
    final body = TextEditingController(text: note?.body ?? '');
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (ctx) => Scaffold(
        appBar: AppBar(
          title: Text(note == null ? Strings.t('new_note') : Strings.t('edit_note')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(Strings.t('save')),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TextField(
                controller: title,
                decoration: InputDecoration(hintText: Strings.t('title')),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  controller: body,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  decoration:
                      InputDecoration(hintText: Strings.t('note_hint')),
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    ));
    if (saved != true || body.text.trim().isEmpty) return;
    final t = title.text.trim();
    if (note == null) {
      await c.saveNote(body.text.trim(), title: t.isEmpty ? null : t);
    } else {
      await c.updateNote(
          note.id, t.isEmpty ? note.title : t, body.text.trim());
    }
  }
}
