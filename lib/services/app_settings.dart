import 'package:flutter/material.dart';

import 'memory_service.dart';

/// App-wide UI/behaviour preferences persisted in SQLite prefs.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  ThemeMode themeMode = ThemeMode.system;
  bool showAvatar = false;

  /// Phone speech output / input (Google voices and recognizer) instead
  /// of downloaded Piper / Whisper models.
  bool preferDeviceVoice = true;
  bool preferDeviceInput = true;

  /// Built-in voice = phone input AND output. When on, the downloadable
  /// Ears/Speech model options are hidden.
  bool get builtInVoice => preferDeviceVoice && preferDeviceInput;

  /// Animated vector background behind every page.
  bool animatedBackground = true;

  /// '2d' = drawn green assistant (default), '3d' = downloaded GLB/VRM.
  String avatarStyle = '2d';
  bool get avatar3d => avatarStyle == '3d';
  bool useKnowledge = true;

  /// Avatar panel framing: zoom factor (1 = default) and focus pan
  /// (-1 … 1 each axis).
  double avatarZoom = 1.0;
  double avatarDx = 0.0;
  double avatarDy = 0.0;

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
    avatarStyle = (await _m.getPref('avatarStyle')) == '3d' ? '3d' : '2d';
    preferDeviceVoice = (await _m.getPref('preferDeviceVoice')) != '0';
    preferDeviceInput = (await _m.getPref('preferDeviceInput')) != '0';
    animatedBackground = (await _m.getPref('animatedBackground')) != '0';
    useKnowledge = (await _m.getPref('useKnowledge')) != '0';
    avatarZoom =
        double.tryParse(await _m.getPref('avatarZoom') ?? '') ?? 1.0;
    avatarDx = double.tryParse(await _m.getPref('avatarDx') ?? '') ?? 0.0;
    avatarDy = double.tryParse(await _m.getPref('avatarDy') ?? '') ?? 0.0;
    responseStyle = await _m.getPref('responseStyle') ?? 'balanced';
    customInstructions = await _m.getPref('customInstructions') ?? '';
    await _adoptGreenAssistant();
  }

  /// One time per install: moves phones that saved the 3D avatar (and its
  /// framing) to the green assistant. Choosing 3D again afterwards sticks.
  Future<void> _adoptGreenAssistant() async {
    if (await _m.getPref('greenAssistant') == '1') return;
    await setAvatarStyle('2d');
    await setAvatarZoom(1);
    await setAvatarOffset(0, 0);
    await _m.setPref('greenAssistant', '1');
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

  /// Switches both phone input and phone output together.
  Future<void> setBuiltInVoice(bool v) async {
    preferDeviceVoice = v;
    preferDeviceInput = v;
    await _m.setPref('preferDeviceVoice', v ? '1' : '0');
    await _m.setPref('preferDeviceInput', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setAnimatedBackground(bool v) async {
    animatedBackground = v;
    await _m.setPref('animatedBackground', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setPreferDeviceVoice(bool v) async {
    preferDeviceVoice = v;
    await _m.setPref('preferDeviceVoice', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setPreferDeviceInput(bool v) async {
    preferDeviceInput = v;
    await _m.setPref('preferDeviceInput', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setAvatarStyle(String v) async {
    avatarStyle = v;
    await _m.setPref('avatarStyle', v);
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

  Future<void> setAvatarZoom(double v) async {
    avatarZoom = v;
    await _m.setPref('avatarZoom', v.toStringAsFixed(2));
    notifyListeners();
  }

  Future<void> setAvatarOffset(double dx, double dy) async {
    avatarDx = dx;
    avatarDy = dy;
    await _m.setPref('avatarDx', dx.toStringAsFixed(2));
    await _m.setPref('avatarDy', dy.toStringAsFixed(2));
    notifyListeners();
  }

  /// Lets non-settings changes (e.g. language) rebuild the app shell.
  void refresh() => notifyListeners();
}
