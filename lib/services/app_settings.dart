import 'package:flutter/material.dart';

import 'memory_service.dart';

/// App-wide UI/behaviour preferences persisted in SQLite prefs.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  ThemeMode themeMode = ThemeMode.system;
  bool showAvatar = false;
  bool useKnowledge = true;

  /// concise | balanced | detailed | friendly
  String responseStyle = 'balanced';
  String customInstructions = '';

  MemoryService get _m => MemoryService.instance;

  Future<void> load() async {
    themeMode = switch (await _m.getPref('themeMode')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    showAvatar = (await _m.getPref('showAvatar')) == '1';
    useKnowledge = (await _m.getPref('useKnowledge')) != '0';
    responseStyle = await _m.getPref('responseStyle') ?? 'balanced';
    customInstructions = await _m.getPref('customInstructions') ?? '';
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await _m.setPref('themeMode', mode.name);
    notifyListeners();
  }

  Future<void> setShowAvatar(bool v) async {
    showAvatar = v;
    await _m.setPref('showAvatar', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setUseKnowledge(bool v) async {
    useKnowledge = v;
    await _m.setPref('useKnowledge', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setResponseStyle(String v) async {
    responseStyle = v;
    await _m.setPref('responseStyle', v);
    notifyListeners();
  }

  Future<void> setCustomInstructions(String v) async {
    customInstructions = v;
    await _m.setPref('customInstructions', v);
    notifyListeners();
  }

  /// Lets non-settings changes (e.g. language) rebuild the app shell.
  void refresh() => notifyListeners();
}
