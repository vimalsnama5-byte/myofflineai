import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/strings.dart';
import 'chat_page.dart';
import 'docs_page.dart';
import 'notes_page.dart';
import 'settings_screen.dart';
import 'voice_page.dart';

/// Root screen: bottom navigation across Chat / Notes / Docs / Voice /
/// Settings. Owns the single [AssistantController].
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _controller = AssistantController();
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.init());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goToChat() => setState(() => _tab = 0);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, AppSettings.instance]),
      builder: (context, _) => Scaffold(
        body: IndexedStack(
          index: _tab,
          children: [
            ChatPage(controller: _controller),
            NotesPage(controller: _controller),
            DocsPage(controller: _controller, onAskInChat: _goToChat),
            VoicePage(controller: _controller),
            SettingsPage(controller: _controller),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            NavigationDestination(
                icon: const Icon(Icons.chat_bubble_outline),
                selectedIcon: const Icon(Icons.chat_bubble),
                label: Strings.t('tab_chat')),
            NavigationDestination(
                icon: const Icon(Icons.sticky_note_2_outlined),
                selectedIcon: const Icon(Icons.sticky_note_2),
                label: Strings.t('tab_notes')),
            NavigationDestination(
                icon: const Icon(Icons.description_outlined),
                selectedIcon: const Icon(Icons.description),
                label: Strings.t('tab_docs')),
            NavigationDestination(
                icon: const Icon(Icons.mic_none),
                selectedIcon: const Icon(Icons.mic),
                label: Strings.t('tab_voice')),
            NavigationDestination(
                icon: const Icon(Icons.settings_outlined),
                selectedIcon: const Icon(Icons.settings),
                label: Strings.t('tab_settings')),
          ],
        ),
      ),
    );
  }
}
