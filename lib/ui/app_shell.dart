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
        bottomNavigationBar: _BumpNavBar(
          selectedIndex: _tab,
          onSelect: (i) => setState(() => _tab = i),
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
  final Color color;
  const _NavIcon(this.icon, this.selected, this.color);

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: selected ? 1.15 : 1.0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutBack,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(scale: anim, child: child),
        ),
        child: Icon(icon, key: ValueKey(icon), color: color),
      ),
    );
  }
}

/// Liquid bottom bar: a gradient rounded bar whose top edge humps up
/// under the selected item and slides between tabs (Dribbble-style).
/// The active icon/label lift into the hump and turn solid.
class _BumpNavBar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  const _BumpNavBar({required this.selectedIndex, required this.onSelect});

  @override
  State<_BumpNavBar> createState() => _BumpNavBarState();
}

class _BumpNavBarState extends State<_BumpNavBar>
    with SingleTickerProviderStateMixin {
  /// Height of the hump above the bar's flat top edge.
  static const bumpH = 26.0;
  static const _barH = 62.0;
  static const _lift = 17.0;

  /// Continuous visual position of the hump in tab units (0.0 … n-1).
  /// Sliding it across integer values produces the liquid travel motion.
  late final AnimationController _pos = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
    lowerBound: 0,
    upperBound: (_AppShellState._dests.length - 1).toDouble(),
  )..value = widget.selectedIndex.toDouble();

  @override
  void didUpdateWidget(covariant _BumpNavBar old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) {
      _pos.animateTo(widget.selectedIndex.toDouble(),
          curve: Curves.easeInOutCubic);
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: bumpH + _barH,
        child: AnimatedBuilder(
          animation: _pos,
          builder: (context, _) => Stack(children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _BarPainter(
                  position: _pos.value,
                  count: _AppShellState._dests.length,
                  // Sage → amber gradient (fixed tones — scheme primaries
                  // from a seed skew muddy on a wide gradient surface).
                  begin: const Color(0xFF6E9B8A),
                  end: const Color(0xFFB0A56B),
                  rtl: Directionality.of(context) == TextDirection.rtl,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: bumpH,
              bottom: 0,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _AppShellState._dests.length; i++)
                    Expanded(child: _item(i, cs)),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _item(int i, ColorScheme cs) {
    final d = _AppShellState._dests[i];
    // 1.0 when the hump is exactly on this tab → 0.0 a full tab away.
    final t = 1 - (_pos.value - i).abs().clamp(0.0, 1.0);
    final selected = t > 0.5;
    final solid = cs.onPrimary;
    final dim = cs.onPrimary.withValues(alpha: 0.62);
    final color = Color.lerp(dim, solid, t)!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onSelect(i),
      child: Transform.translate(
        offset: Offset(0, -_lift * Curves.easeOut.transform(t)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _NavIcon(selected ? d.$2 : d.$1, selected, color),
            Text(
              Strings.t(d.$3),
              style: TextStyle(
                fontSize: 11,
                fontWeight:
                    FontWeight.lerp(FontWeight.w400, FontWeight.w700, t),
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints the rounded gradient bar with a smooth bezier hump on its top
/// edge centered under the tab at [position].
class _BarPainter extends CustomPainter {
  final double position;
  final int count;
  final Color begin, end;
  final bool rtl;
  const _BarPainter({
    required this.position,
    required this.count,
    required this.begin,
    required this.end,
    required this.rtl,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final itemW = size.width / count;
    const bw = 84.0;
    const top = _BumpNavBarState.bumpH;
    const r = 26.0;
    // Keep the hump fully inside the bar — on the edge tabs its wing
    // would otherwise slide offscreen and clip into a square blob.
    var cx =
        ((position + 0.5) * itemW).clamp(bw / 2 + 10, size.width - bw / 2 - 10);
    if (rtl) cx = size.width - cx;
    final path = Path()
      ..moveTo(0, top + r)
      ..quadraticBezierTo(0, top, r, top)
      ..lineTo(cx - bw / 2, top)
      ..cubicTo(cx - bw * 0.18, top, cx - bw * 0.30, 0, cx, 0)
      ..cubicTo(cx + bw * 0.30, 0, cx + bw * 0.18, top, cx + bw / 2, top)
      ..lineTo(size.width - r, top)
      ..quadraticBezierTo(size.width, top, size.width, top + r)
      ..lineTo(size.width, size.height - r)
      ..quadraticBezierTo(size.width, size.height, size.width - r, size.height)
      ..lineTo(r, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - r)
      ..close();
    canvas.drawShadow(path, Colors.black45, 8, true);
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [begin, end],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.position != position ||
      old.begin != begin ||
      old.end != end ||
      old.count != count ||
      old.rtl != rtl;
}
