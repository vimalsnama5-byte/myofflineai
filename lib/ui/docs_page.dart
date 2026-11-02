import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/assistant_controller.dart';
import '../services/knowledge_service.dart';
import '../services/memory_service.dart';
import '../services/strings.dart';
import 'result_sheet.dart';

/// Local document library: import PDF/DOCX/TXT, summarize, extract key
/// info, ask questions, compare. Chat also searches these automatically.
class DocsPage extends StatefulWidget {
  final AssistantController controller;
  final VoidCallback onAskInChat;
  const DocsPage(
      {super.key, required this.controller, required this.onAskInChat});

  @override
  State<DocsPage> createState() => _DocsPageState();
}

class _DocsPageState extends State<DocsPage> {
  bool _importing = false;
  int _version = -1;
  Future<List<DocumentRecord>>? _docs;

  AssistantController get c => widget.controller;

  Future<void> _import() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: KnowledgeService.supportedExtensions,
    );
    final paths = result.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;
    setState(() => _importing = true);
    var ok = 0;
    for (final path in paths) {
      try {
        await c.importDocument(path);
        ok++;
      } catch (e) {
        _snack('${Strings.t('error')}: $e');
      }
    }
    if (!mounted) return;
    setState(() => _importing = false);
    if (ok > 0) _snack('$ok ${Strings.t('docs_imported')}');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _ask(DocumentRecord d) async {
    final ctl = TextEditingController();
    final q = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Strings.t('ask_doc')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(hintText: Strings.t('your_question')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(Strings.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(Strings.t('ask'))),
        ],
      ),
    );
    if (q == null || q.isEmpty || !mounted) return;
    await showResultSheet(context,
        controller: c, title: q, stream: c.askDocument(d.id, q));
  }

  Future<void> _compare(List<DocumentRecord> docs) async {
    final picked = <int>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(Strings.t('pick_two')),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final d in docs)
                  CheckboxListTile(
                    value: picked.contains(d.id),
                    title: Text(d.name, overflow: TextOverflow.ellipsis),
                    onChanged: (v) => set(() {
                      if (v == true && picked.length < 2) {
                        picked.add(d.id);
                      } else {
                        picked.remove(d.id);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(Strings.t('cancel'))),
            FilledButton(
                onPressed:
                    picked.length == 2 ? () => Navigator.pop(ctx, true) : null,
                child: Text(Strings.t('compare'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final [a, b] = picked.toList();
    final da = docs.firstWhere((d) => d.id == a);
    final db = docs.firstWhere((d) => d.id == b);
    await showResultSheet(context,
        controller: c,
        title: '${Strings.t('compare')}: ${da.name} ↔ ${db.name}',
        stream: c.compareDocuments(a, b, da.name, db.name));
  }

  @override
  Widget build(BuildContext context) {
    if (_version != c.dataVersion) {
      _version = c.dataVersion;
      _docs = MemoryService.instance.listDocuments();
    }
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<List<DocumentRecord>>(
      future: _docs,
      builder: (context, snap) {
        final docs = snap.data ?? const <DocumentRecord>[];
        return Scaffold(
          appBar: AppBar(
            title: Text(Strings.t('tab_docs')),
            actions: [
              IconButton(
                tooltip: Strings.t('compare'),
                onPressed:
                    docs.length >= 2 && c.canSend ? () => _compare(docs) : null,
                icon: const Icon(Icons.compare_arrows),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _importing ? null : _import,
            icon: _importing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.upload_file),
            label: Text(Strings.t('import_docs')),
          ),
          body: docs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.folder_open,
                            size: 56, color: scheme.primary),
                        const SizedBox(height: 12),
                        Text(Strings.t('no_docs'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(Strings.t('docs_hint'),
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant)),
                    ),
                    for (final d in docs) _docCard(d, scheme),
                  ],
                ),
        );
      },
    );
  }

  Widget _docCard(DocumentRecord d, ColorScheme scheme) {
    final ext = d.name.split('.').last.toLowerCase();
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: Icon(
                  ext == 'pdf'
                      ? Icons.picture_as_pdf_outlined
                      : (ext == 'docx'
                          ? Icons.article_outlined
                          : Icons.text_snippet_outlined),
                  color: scheme.primary),
              title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${(d.chars / 1000).toStringAsFixed(1)}k ${Strings.t('characters')}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => c.deleteDocument(d.id),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.summarize_outlined, size: 18),
                  label: Text(Strings.t('summarize')),
                  onPressed: c.canSend
                      ? () => showResultSheet(context,
                          controller: c,
                          title: '${Strings.t('summary')}: ${d.name}',
                          stream: c.summarizeDocument(d.id))
                      : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.key_outlined, size: 18),
                  label: Text(Strings.t('key_info')),
                  onPressed: c.canSend
                      ? () => showResultSheet(context,
                          controller: c,
                          title: '${Strings.t('key_info')}: ${d.name}',
                          stream: c.extractKeyInfo(d.id))
                      : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.question_answer_outlined, size: 18),
                  label: Text(Strings.t('ask')),
                  onPressed: c.canSend ? () => _ask(d) : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
