import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/assistant_controller.dart';
import '../services/strings.dart';

/// Bottom sheet that streams a cumulative LLM task result and offers
/// copy / save-as-note. Progress lines are prefixed with U+200B.
Future<void> showResultSheet(
  BuildContext context, {
  required AssistantController controller,
  required String title,
  required Stream<String> stream,
  String saveKind = 'note',
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _ResultSheet(
        controller: controller,
        title: title,
        stream: stream,
        saveKind: saveKind),
  );
}

class _ResultSheet extends StatefulWidget {
  final AssistantController controller;
  final String title;
  final Stream<String> stream;
  final String saveKind;
  const _ResultSheet(
      {required this.controller,
      required this.title,
      required this.stream,
      required this.saveKind});

  @override
  State<_ResultSheet> createState() => _ResultSheetState();
}

class _ResultSheetState extends State<_ResultSheet> {
  String _text = '';
  String? _progress;
  bool _done = false;
  bool _saved = false;
  Object? _error;
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen(
      (s) {
        if (!mounted) return;
        setState(() {
          if (s.startsWith('\u200B')) {
            _progress = s.substring(1);
          } else {
            _progress = null;
            _text = s;
          }
        });
      },
      onError: (Object e) {
        if (mounted) {
          setState(() {
            _error = e;
            _done = true;
          });
        }
      },
      onDone: () {
        if (mounted) setState(() => _done = true);
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder: (context, scroll) => Padding(
        // Keep the buttons above the system navigation bar.
        padding: EdgeInsets.fromLTRB(
            20, 0, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.title,
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                if (!_done)
                  const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
            if (_progress != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_progress!,
                    style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
            const SizedBox(height: 12),
            Expanded(
              child: SingleChildScrollView(
                controller: scroll,
                child: SelectableText(
                  _error != null
                      ? '${Strings.t('error')}: $_error'
                      : (_text.isEmpty && !_done
                          ? Strings.t('thinking')
                          : _text),
                  style: const TextStyle(fontSize: 15, height: 1.45),
                ),
              ),
            ),
            if (_done && _error == null && _text.isNotEmpty)
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: _text)),
                    icon: const Icon(Icons.copy, size: 18),
                    label: Text(Strings.t('copy')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saved
                          ? null
                          : () async {
                              await widget.controller.saveNote(_text,
                                  kind: widget.saveKind,
                                  title: widget.title);
                              setState(() => _saved = true);
                            },
                      icon: Icon(_saved ? Icons.check : Icons.bookmark_add,
                          size: 18),
                      label: Text(_saved
                          ? Strings.t('saved')
                          : Strings.t('save_note')),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
