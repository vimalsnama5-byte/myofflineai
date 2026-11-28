import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/assistant_controller.dart';
import '../services/strings.dart';
import 'chat_page.dart';
import 'docs_page.dart';
import 'dashboard_page.dart';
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
    (Icons.dashboard_outlined, Icons.dashboard, 'dashboard'),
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
            DashboardPage(controller: _controller, onChat: _goToChat),
          ],
        ),
        bottomNavigationBar: _GooNavBar(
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
class _GooNavBar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  const _GooNavBar({required this.selectedIndex, required this.onSelect});

  @override
  State<_GooNavBar> createState() => _GooNavBarState();
}

/// Gooey bottom bar: a floating dark pill with a white blob indicator
/// that stretches into a liquid bridge while it travels between tabs
/// (two lobes — the trailing one chases the leading one elastically).
class _GooNavBarState extends State<_GooNavBar>
    with TickerProviderStateMixin {
  static const _barH = 64.0;
  static const _blobR = 23.0;
  static const _barColor = Color(0xFF17171B);
  static const _gooColor = Color(0xFFFBF7EC);

  /// Leading edge of the blob (smooth slide).
  late final AnimationController _lead = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 430),
    lowerBound: 0,
    upperBound: (_AppShellState._dests.length - 1).toDouble(),
  )..value = widget.selectedIndex.toDouble();

  /// Trailing edge (elastic — lags, overshoots, snaps). The gap between
  /// the two controllers is what stretches the blob.
  late final AnimationController _trail = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 780),
    lowerBound: 0,
    upperBound: (_AppShellState._dests.length - 1).toDouble(),
  )..value = widget.selectedIndex.toDouble();

  @override
  void didUpdateWidget(covariant _GooNavBar old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) {
      final t = widget.selectedIndex.toDouble();
      _lead.animateTo(t, curve: Curves.easeInOutCubic);
      _trail.animateTo(t, curve: Curves.elasticOut);
    }
  }

  @override
  void dispose() {
    _lead.dispose();
    _trail.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: SizedBox(
          height: _barH,
          child: AnimatedBuilder(
            animation: Listenable.merge([_lead, _trail]),
            builder: (context, _) => Stack(children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _GooPainter(
                    lead: _lead.value,
                    trail: _trail.value,
                    count: _AppShellState._dests.length,
                    bar: _barColor,
                    goo: _gooColor,
                    radius: _blobR,
                    rtl: Directionality.of(context) == TextDirection.rtl,
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _AppShellState._dests.length; i++)
                    Expanded(child: _item(i)),
                ],
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _item(int i) {
    final d = _AppShellState._dests[i];
    // 1.0 when the blob is exactly on this tab → 0.0 a full tab away.
    final t = 1 - (_lead.value - i).abs().clamp(0.0, 1.0);
    final selected = t > 0.5;
    final color = Color.lerp(
        Colors.white.withValues(alpha: 0.72), const Color(0xFF1B1B1F), t)!;
    return Tooltip(
      message: Strings.t(d.$3),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelect(i),
        child: Center(child: _NavIcon(selected ? d.$2 : d.$1, selected, color)),
      ),
    );
  }
}

/// Paints the dark pill plus the metaball: two white lobes joined by a
/// bridge that thins as they separate (the gooey neck in the reference).
class _GooPainter extends CustomPainter {
  final double lead, trail;
  final int count;
  final Color bar, goo;
  final double radius;
  final bool rtl;
  const _GooPainter({
    required this.lead,
    required this.trail,
    required this.count,
    required this.bar,
    required this.goo,
    required this.radius,
    required this.rtl,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final itemW = size.width / count;
    double cxFor(double pos) {
      var x = (pos + 0.5) * itemW;
      if (rtl) x = size.width - x;
      return x.clamp(radius + 6, size.width - radius - 6);
    }

    final barR =
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(30));
    canvas.drawShadow(
        Path()..addRRect(barR), Colors.black38, 10, true);
    canvas.drawRRect(barR, Paint()..color = bar);

    final cy = size.height / 2;
    final a = cxFor(lead);
    final b = cxFor(trail);
    final minX = min(a, b);
    final maxX = max(a, b);
    final dist = maxX - minX;
    final gooPaint = Paint()..color = goo;
    if (dist > 1) {
      // The neck thins as the lobes pull apart — metaball effect.
      final neckH =
          (radius * 2 * (1 - (dist / itemW * 1.4).clamp(0.0, 0.82)))
              .clamp(8.0, radius * 2);
      canvas.drawRect(
          Rect.fromLTRB(minX, cy - neckH / 2, maxX, cy + neckH / 2), gooPaint);
    }
    canvas.drawCircle(Offset(minX, cy), radius, gooPaint);
    canvas.drawCircle(Offset(maxX, cy), radius, gooPaint);
  }

  @override
  bool shouldRepaint(_GooPainter old) =>
      old.lead != lead ||
      old.trail != trail ||
      old.bar != bar ||
      old.goo != goo ||
      old.count != count ||
      old.rtl != rtl;
}
