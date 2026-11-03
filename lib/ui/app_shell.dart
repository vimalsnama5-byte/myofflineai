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
  /// Tab to open on start (0=Chat … 4=Settings).
  final int initialTab;

  /// Skips the TTS load in init() — used after a mid-init crash so the
  /// voice model that killed the app isn't loaded again.
  final bool safeMode;

  const AppShell({super.key, this.initialTab = 0, this.safeMode = false});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _controller = AssistantController();
  late int _tab = widget.initialTab;

  /// (outline icon, filled icon, label key) per tab.
  static const _dests = [
    (Icons.chat_bubble_outline, Icons.chat_bubble, 'tab_chat'),
    (Icons.sticky_note_2_outlined, Icons.sticky_note_2, 'tab_notes'),
    (Icons.description_outlined, Icons.description, 'tab_docs'),
    (Icons.mic_none, Icons.mic, 'tab_voice'),
    (Icons.settings_outlined, Icons.settings, 'tab_settings'),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_controller.init(safeMode: widget.safeMode));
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
          animationDuration: const Duration(milliseconds: 400),
          destinations: [
            for (final d in _dests)
              NavigationDestination(
                // icon and selectedIcon are the same widget type so the
                // element is reused and _NavIcon animates on the swap.
                icon: _NavIcon(d.$1, false),
                selectedIcon: _NavIcon(d.$2, true),
                label: Strings.t(d.$3),
              ),
          ],
        ),
      ),
    );
  }
}

/// Nav icon that pops (scale) and cross-fades between the outline and
/// filled glyph when its tab is selected.
class _NavIcon extends StatelessWidget {
  final IconData icon;
  final bool selected;
  const _NavIcon(this.icon, this.selected);

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: selected ? 1.2 : 1.0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutBack,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(scale: anim, child: child),
        ),
        child: Icon(icon, key: ValueKey(icon)),
      ),
    );
  }
}
