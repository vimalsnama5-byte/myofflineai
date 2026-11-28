import 'dart:async';
import 'dart:ui' as ui;

import 'package:android_intent_plus/android_intent.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:thermion_flutter/thermion_flutter.dart' hide Material;
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/app_info.dart';
import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/ist_time.dart';
import '../services/knowledge_service.dart';
import '../services/memory_service.dart';
import '../services/strings.dart';
import 'papagayo_avatar.dart';
import 'result_sheet.dart';

final _cameraStart = vm.Vector3(0, 0, 1.9);
final _sun = DirectLight.sun(
  intensity: 90000,
  direction: vm.Vector3(-0.3, -0.6, -0.8),
  castShadows: false,
);

/// Minimal markdown for model replies: **bold** spans, "# " headings bold,
/// "* " bullets shown as "• ". Everything else stays plain text.
TextSpan _formatReply(String text) {
  final spans = <InlineSpan>[];
  final lines = text.split('\n');
  for (var li = 0; li < lines.length; li++) {
    var line = lines[li];
    var heading = false;
    final h = RegExp(r'^\s*#{1,6}\s+').firstMatch(line);
    if (h != null) {
      heading = true;
      line = line.substring(h.end);
    }
    line = line.replaceFirstMapped(
        RegExp(r'^(\s*)[*-]\s+'), (m) => '${m.group(1)}• ');
    final parts = line.split('**');
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isEmpty) continue;
      final bold = heading || i.isOdd;
      spans.add(TextSpan(
          text: parts[i],
          style: bold ? const TextStyle(fontWeight: FontWeight.w700) : null));
    }
    if (li < lines.length - 1) spans.add(const TextSpan(text: '\n'));
  }
  return TextSpan(children: spans);
}

class ChatPage extends StatefulWidget {
  final AssistantController controller;
  const ChatPage({super.key, required this.controller});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  bool _avatarRequested = false;
  bool _importing = false;
  int _lastCount = -1;

  AssistantController get c => widget.controller;

  @override
  void dispose() {
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _text.clear();
    unawaited(c.sendText(t));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      }
    });
  }

  Future<void> _attach() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: KnowledgeService.supportedExtensions,
    );
    final path = result.isEmpty ? null : result.single.path;
    if (path == null) return;
    setState(() => _importing = true);
    try {
      await KnowledgeService.instance.importFile(path);
      _snack(Strings.t('doc_added'));
    } catch (e) {
      _snack('${Strings.t('error')}: $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  void _toggleAvatar() {
    final on = !AppSettings.instance.showAvatar;
    if (!on) {
      c.avatar.detach();
      _avatarRequested = false;
    }
    unawaited(AppSettings.instance.setShowAvatar(on));
  }

  Future<void> _menu(String action) async {
    switch (action) {
      case 'notes':
        if (c.transcript.isEmpty) return;
        await showResultSheet(context,
            controller: c,
            title: Strings.t('chat_notes_title'),
            stream: c.notesFromText(c.conversationText));
      case 'tasks':
        if (c.transcript.isEmpty) return;
        final tasks = await c.extractTasks(c.conversationText);
        _snack(tasks.isEmpty
            ? Strings.t('no_tasks_found')
            : '${tasks.length} ${Strings.t('tasks_added')}');
      case 'summary':
        await showResultSheet(context,
            controller: c,
            title: Strings.t('daily_summary'),
            stream: c.dailySummary(),
            saveKind: 'summary');
      case 'delete':
        if (c.conversationId != null) {
          await c.deleteConversation(c.conversationId!);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = c.transcript.length + (c.partialReply?.length ?? 0);
    if (count != _lastCount) {
      _lastCount = count;
      _scrollToBottom();
    }
    final showAvatar = AppSettings.instance.showAvatar;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: _ChatDrawer(controller: c),
      appBar: AppBar(
        leading: Builder(
          builder: (context) => Padding(
            padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8),
            child: Material(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Scaffold.of(context).openDrawer(),
                child: const Icon(Icons.menu_rounded),
              ),
            ),
          ),
        ),
        title: Text(
          c.conversationTitle.isEmpty
              ? Strings.t('new_chat')
              : c.conversationTitle,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: Strings.t('avatar_label'),
            onPressed: _toggleAvatar,
            icon: Icon(showAvatar ? Icons.face : Icons.face_outlined),
          ),
          _StatusChip(controller: c),
          PopupMenuButton<String>(
            onSelected: _menu,
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'notes', child: Text(Strings.t('chat_to_notes'))),
              PopupMenuItem(
                  value: 'tasks', child: Text(Strings.t('extract_tasks'))),
              PopupMenuItem(
                  value: 'summary', child: Text(Strings.t('daily_summary'))),
              PopupMenuItem(
                  value: 'delete', child: Text(Strings.t('delete_chat'))),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (showAvatar)
            SizedBox(
              // Scales with the screen so the avatar isn't a thin strip on
              // tall phones or a wall on tablets / landscape.
              height: (MediaQuery.sizeOf(context).height * 0.30)
                  .clamp(190.0, 340.0),
              // Bottom 10% fades out so the avatar melts into the chat.
              child: ShaderMask(
                blendMode: ui.BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white, Colors.white, Colors.transparent],
                  stops: [0.0, 0.9, 1.0],
                ).createShader(rect),
                child: _avatarArea(),
              ),
            ),
          if (c.state == AssistantState.initializing ||
              c.state == AssistantState.error ||
              c.status == Strings.t('didnt_catch') ||
              c.taskRunning ||
              c.state == AssistantState.listening)
            _statusBanner(),
          Expanded(child: _messages()),
          _inputBar(),
        ],
      ),
    );
  }

  Size? _avatarSize;

  String? _avatarStyleShown;

  Widget _avatarArea() {
    final scheme = Theme.of(context).colorScheme;
    final style = AppSettings.instance.avatarStyle;
    if (style != _avatarStyleShown) {
      // Switching renderer: a new 3D viewer must load the model again.
      _avatarStyleShown = style;
      _avatarRequested = false;
    }
    if (!AppSettings.instance.avatar3d) {
      // Drawn Papagayo avatar: always fits, no download needed.
      return PapagayoAvatar(controller: c.avatar);
    }
    return LayoutBuilder(builder: (context, box) {
      // The camera fit depends on the panel's aspect ratio: refit once the
      // viewer has picked up a new size (rotation, split screen, resize).
      final size = box.biggest;
      if (size != _avatarSize) {
        _avatarSize = size;
        Future.delayed(const Duration(milliseconds: 150), c.avatar.reframe);
      }
      return _avatarStack(scheme);
    });
  }

  Widget _avatarStack(ColorScheme scheme) {
    return Stack(
      children: [
        ViewerWidget(
          // Must be the same instances on every rebuild: ViewerWidget throws
          // if directLight/initialCameraPosition "change", and DirectLight
          // has no value equality (that error rendered as a grey box).
          initialCameraPosition: _cameraStart,
          // Transparent: the avatar floats over the ivory chat background
          // (alpha needs the surfaceProducer texture path set in main()).
          background: Colors.transparent,
          manipulatorType: ManipulatorType.NONE,
          directLight: _sun,
          initial: const Center(child: CircularProgressIndicator()),
          onViewerAvailable: (viewer) async {
            if (_avatarRequested) return;
            _avatarRequested = true;
            await c.loadAvatarInto(viewer);
          },
        ),
        if (c.avatarError != null)
          Positioned.fill(
            child: Container(
              color: scheme.errorContainer,
              padding: const EdgeInsets.all(16),
              alignment: Alignment.center,
              child: Text('${Strings.t('avatar_err')}\n${c.avatarError}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onErrorContainer)),
            ),
          ),
      ],
    );
  }

  Widget _statusBanner() {
    final scheme = Theme.of(context).colorScheme;
    final isError = c.state == AssistantState.error;
    return Container(
      width: double.infinity,
      color: isError ? scheme.errorContainer : scheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          if (c.state == AssistantState.listening)
            Icon(Icons.mic, size: 18, color: scheme.error)
          else if (c.status == Strings.t('didnt_catch'))
            const Icon(Icons.mic_none, size: 18)
          else if (!isError)
            const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
          else
            Icon(Icons.error_outline, size: 18, color: scheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isError && c.error != null
                  ? c.error!
                  : (c.taskRunning ? Strings.t('working') : c.status),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (c.state == AssistantState.listening)
            SizedBox(
              width: 70,
              child: LinearProgressIndicator(
                  value: c.micLevel.clamp(0.0, 1.0), minHeight: 4),
            ),
        ],
      ),
    );
  }

  Widget _messages() {
    final items = c.transcript;
    final partial = c.partialReply;
    if (items.isEmpty && partial == null) return _emptyState();
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: items.length + (partial != null ? 1 : 0),
      itemBuilder: (context, i) {
        final streaming = i >= items.length;
        final m = streaming ? TranscriptEntry('assistant', partial!) : items[i];
        return m.role == 'user'
            ? _userBubble(m.text)
            : _assistantMessage(m.text, streaming: streaming);
      },
    );
  }

  Widget _userBubble(String text) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 8, left: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text, style: const TextStyle(fontSize: 15)),
      ),
    );
  }

  Widget _assistantMessage(String text, {required bool streaming}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12, right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText.rich(
            _formatReply(text.isEmpty ? '…' : text),
            style: const TextStyle(fontSize: 15, height: 1.45),
          ),
          if (!streaming)
            Row(
              children: [
                _miniAction(Icons.copy_outlined, Strings.t('copy'),
                    () => Clipboard.setData(ClipboardData(text: text))),
                _miniAction(Icons.volume_up_outlined, Strings.t('speak'),
                    c.isReady ? () => unawaited(c.speak(text)) : null),
                _miniAction(Icons.bookmark_add_outlined, Strings.t('save_note'),
                    () async {
                  await c.saveNote(text);
                  _snack(Strings.t('saved'));
                }),
                _miniAction(Icons.flag_outlined, Strings.t('report'),
                    () => _report(text)),
              ],
            ),
          if (streaming)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SizedBox(
                width: 40,
                child: LinearProgressIndicator(
                    minHeight: 2, color: scheme.primary),
              ),
            ),
        ],
      ),
    );
  }

  /// Lets the user flag an AI response (Google Play AI-content policy).
  /// Everything runs offline, so the report is sent as an email the user
  /// reviews in their mail app before sending.
  Future<void> _report(String text) async {
    final reasons = [
      Strings.t('report_offensive'),
      Strings.t('report_wrong'),
      Strings.t('report_other'),
    ];
    final reason = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(Strings.t('report_title'),
                  style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(Strings.t('report_sub')),
            ),
            for (final r in reasons)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(r),
                onTap: () => Navigator.pop(context, r),
              ),
          ],
        ),
      ),
    );
    if (reason == null || !mounted) return;
    final clipped =
        text.length > 1500 ? '${text.substring(0, 1500)}…' : text;
    final body = 'Reason: $reason\n\nAI response:\n$clipped\n\n'
        'Comments:\n';
    final uri = Uri(
      scheme: 'mailto',
      path: AppInfo.supportEmail,
      query: 'subject=${Uri.encodeComponent('${AppInfo.name} — reported response')}'
          '&body=${Uri.encodeComponent(body)}',
    );
    try {
      final intent = AndroidIntent(
        action: 'android.intent.action.SENDTO',
        data: uri.toString(),
      );
      if (await intent.canResolveActivity() != true) {
        throw StateError('no mail app');
      }
      await intent.launch();
    } catch (_) {
      // No mail app — keep the report so the user can paste it anywhere.
      await Clipboard.setData(
          ClipboardData(text: 'To: ${AppInfo.supportEmail}\n$body'));
      _snack(Strings.t('report_copied'));
    }
  }

  Widget _miniAction(IconData icon, String tip, VoidCallback? onTap) =>
      IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        onPressed: onTap,
        icon: Icon(icon),
      );

  Widget _emptyState() {
    final scheme = Theme.of(context).colorScheme;
    Widget chip(IconData icon, String label, VoidCallback onTap) =>
        ActionChip(avatar: Icon(icon, size: 18), label: Text(label), onPressed: onTap);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 40),
        Icon(Icons.auto_awesome, size: 48, color: scheme.primary),
        const SizedBox(height: 16),
        Text(Strings.t('how_help'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(Strings.t('offline_private'),
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            chip(Icons.psychology_alt_outlined, Strings.t('chip_remember'), () {
              _text.text = Strings.t('remember_prefix');
              _text.selection =
                  TextSelection.collapsed(offset: _text.text.length);
            }),
            chip(Icons.upload_file, Strings.t('chip_import'), _attach),
            chip(Icons.today_outlined, Strings.t('daily_summary'),
                () => _menu('summary')),
          ],
        ),
      ],
    );
  }

  Widget _inputBar() {
    final scheme = Theme.of(context).colorScheme;
    final listening = c.state == AssistantState.listening;
    final speaking = c.state == AssistantState.speaking;
    final canType = c.canSend;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _importing
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)))
                : IconButton.outlined(
                    tooltip: Strings.t('chip_import'),
                    onPressed: _attach,
                    icon: const Icon(Icons.add),
                  ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: _text,
                enabled: canType || listening,
                readOnly: listening,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: listening
                      ? Strings.t('listening')
                      : Strings.t('msg_hint'),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  suffixIcon: IconButton(
                    tooltip: Strings.t('tab_voice'),
                    onPressed: (canType || listening)
                        ? () => unawaited(c.toggleMic())
                        : null,
                    icon: Icon(listening ? Icons.stop_circle : Icons.mic_none,
                        color: listening ? scheme.error : null),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              style: IconButton.styleFrom(
                minimumSize: const Size(48, 48),
                backgroundColor: speaking ? scheme.error : scheme.primary,
                foregroundColor: speaking ? scheme.onError : scheme.onPrimary,
              ),
              onPressed: speaking
                  ? () => unawaited(c.interrupt())
                  : (canType ? _send : null),
              icon: Icon(speaking ? Icons.stop : Icons.arrow_upward),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final AssistantController controller;
  const _StatusChip({required this.controller});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = controller.isReady;
    final busy = controller.state == AssistantState.thinking ||
        controller.state == AssistantState.initializing ||
        controller.taskRunning;
    return Tooltip(
      message: controller.status,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(
                ready ? Icons.memory : Icons.error_outline,
                size: 18,
                color: ready ? scheme.primary : scheme.error,
              ),
      ),
    );
  }
}

class _ChatDrawer extends StatefulWidget {
  final AssistantController controller;
  const _ChatDrawer({required this.controller});

  @override
  State<_ChatDrawer> createState() => _ChatDrawerState();
}

class _ChatDrawerState extends State<_ChatDrawer> {
  final _search = TextEditingController();

  AssistantController get c => widget.controller;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _manage(Conversation conv) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(Strings.t('rename')),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(Strings.t('delete_chat')),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'delete') {
      await c.deleteConversation(conv.id);
    } else if (action == 'rename') {
      final ctl = TextEditingController(text: conv.title);
      final title = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Strings.t('rename')),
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
      if (title != null && title.isNotEmpty) {
        await c.renameConversation(conv.id, title);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final todayStart = IstTime.startOfToday;
    final today = c.conversations.where((x) => x.updated >= todayStart);
    final earlier = c.conversations.where((x) => x.updated < todayStart);

    Widget section(String label, Iterable<Conversation> list) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(label.toUpperCase(),
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant)),
            ),
            for (final conv in list)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: ListTile(
                  dense: true,
                  selected: conv.id == c.conversationId,
                  selectedTileColor: scheme.surfaceContainerHighest,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  title: Text(conv.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () async {
                    await c.openConversation(conv.id);
                    if (context.mounted) Navigator.pop(context);
                  },
                  onLongPress: () => _manage(conv),
                ),
              ),
          ],
        );

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome, color: scheme.primary),
                  const SizedBox(width: 10),
                  Text('Packet AI',
                      style: Theme.of(context).textTheme.titleLarge),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    minimumSize: const Size.fromHeight(48)),
                onPressed: () {
                  c.newConversation();
                  Navigator.pop(context);
                },
                icon: const Icon(Icons.add),
                label: Text(Strings.t('new_chat')),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _search,
                onChanged: (q) => c.refreshConversations(query: q),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  hintText: Strings.t('search_chats'),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  if (today.isNotEmpty) section(Strings.t('today'), today),
                  if (earlier.isNotEmpty)
                    section(Strings.t('earlier'), earlier),
                  if (c.conversations.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(Strings.t('no_chats'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.checklist),
              title: Text(Strings.t('manage_chats')),
              subtitle: Text(
                  '${c.conversations.length} ${Strings.t('conversations')}'),
            ),
          ],
        ),
      ),
    );
  }
}
