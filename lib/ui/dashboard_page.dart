import 'dart:async';

import 'package:flutter/material.dart';

import '../models/app_language.dart';
import '../services/assistant_controller.dart';
import '../services/strings.dart';
import 'online_models_page.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({
    super.key,
    required this.controller,
    required this.onChat,
  });
  final AssistantController controller;
  final VoidCallback onChat;

  Future<void> lesson(BuildContext context, bool language) async {
    final title = Strings.t(language ? 'learn_language' : 'learn_subject');
    String topic = language
        ? AppLanguages.byCode(controller.language).name
        : '';
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(title),
          content: language
              ? DropdownButton<String>(
                  value: topic,
                  isExpanded: true,
                  items: [
                    for (final l in AppLanguages.all)
                      DropdownMenuItem(
                        value: l.name,
                        child: Text(l.nativeName),
                      ),
                  ],
                  onChanged: (s) => update(() => topic = s ?? topic),
                )
              : TextField(
                  autofocus: true,
                  maxLength: 120,
                  decoration: InputDecoration(labelText: Strings.t('subject')),
                  onChanged: (s) => update(() => topic = s.trim()),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(Strings.t('cancel')),
            ),
            FilledButton(
              onPressed: topic.isEmpty ? null : () => Navigator.pop(ctx, topic),
              child: Text(Strings.t('start_lesson')),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted || !controller.canSend) return;
    controller.newConversation();
    onChat();
    unawaited(
      controller.sendText(
        language
            ? 'Teach me a beginner lesson in $choice. Give three everyday phrases with meanings in ${AppLanguages.byCode(controller.language).name}, then ask me one practice question.'
            : 'Teach me about $choice. Explain the main idea, give a worked example, then ask me one question and wait for my answer.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(Strings.t('dashboard'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final (language, key, icon) in [
          (true, 'learn_language', Icons.translate),
          (false, 'learn_subject', Icons.school_outlined),
        ])
          Card(
            child: ListTile(
              leading: Icon(icon),
              title: Text(Strings.t(key)),
              trailing: const Icon(Icons.chevron_right),
              enabled: controller.canSend,
              onTap: () => lesson(context, language),
            ),
          ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.grid_view),
            title: Text(Strings.t('online_models')),
            subtitle: const Text('OpenRouter'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const OnlineModelsPage()),
            ),
          ),
        ),
      ],
    ),
  );
}
