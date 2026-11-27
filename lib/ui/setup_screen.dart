import 'package:flutter/material.dart';

import 'app_shell.dart';
import 'model_hub.dart';

/// First-run screen: the model hub (Brain · Ear · Speech · Avatar) with a
/// Launch button once the AI brain is downloaded. With built-in phone
/// voice on (the default) the brain is the only required download.
class SetupScreen extends StatelessWidget {
  /// Opened from Settings: no Launch button; back returns to Settings.
  final bool fromSettings;
  const SetupScreen({super.key, this.fromSettings = false});

  @override
  Widget build(BuildContext context) {
    return ModelHubPage(
      onLaunch: fromSettings
          ? null
          : () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const AppShell())),
    );
  }
}
