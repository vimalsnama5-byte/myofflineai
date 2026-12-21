import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:thermion_flutter/thermion_flutter.dart'
    show
        AndroidTextureSource,
        NativeOptions,
        ThermionFlutterOptions,
        ThermionFlutterPlugin;

import 'services/app_licenses.dart';
import 'services/app_settings.dart';
import 'services/memory_service.dart';
import 'services/model_manager.dart';
import 'services/strings.dart';
import 'ui/animated_backdrop.dart';
import 'models/app_language.dart';
import 'ui/app_shell.dart';
import 'ui/crash_screen.dart';
import 'ui/setup_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLicenses.register();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  sherpa.initBindings();
  // Alpha-preserving Android texture path so the avatar viewport can be
  // truly transparent (avatar floats over the chat background).
  ThermionFlutterPlugin.instance.setOptions(const ThermionFlutterOptions(
      nativeOptions: NativeOptions(
          androidTextureSource: AndroidTextureSource.surfaceProducer)));
  await MemoryService.instance.init();
  await AppSettings.instance.load();
  Strings.setLang(await MemoryService.instance.getPref('language') ?? 'en');
  runApp(const PacketAiApp());
}

/// Ivory: warm cream surfaces with fresh sage-teal accents.
const _seed = Color(0xFF7FA48A);
const _ivorySurface = Color(0xFFFDFBF2);

ThemeData _theme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: b);
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    // Transparent: every page paints the shared animated backdrop
    // (ui/animated_backdrop.dart) behind its scaffold.
    scaffoldBackgroundColor: Colors.transparent,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: BackdropPageTransitionsBuilder(),
      TargetPlatform.iOS: BackdropPageTransitionsBuilder(),
      TargetPlatform.windows: BackdropPageTransitionsBuilder(),
      TargetPlatform.linux: BackdropPageTransitionsBuilder(),
      TargetPlatform.macOS: BackdropPageTransitionsBuilder(),
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
          fontSize: 18, fontWeight: FontWeight.w600, color: scheme.onSurface),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor:
          b == Brightness.light ? _ivorySurface : scheme.surfaceContainer,
      indicatorColor: scheme.primaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

typedef _Boot = ({bool installed, bool crashed, File marker, File? log});

class PacketAiApp extends StatefulWidget {
  const PacketAiApp({super.key});

  @override
  State<PacketAiApp> createState() => _PacketAiAppState();
}

class _PacketAiAppState extends State<PacketAiApp> {
  // Created once — theme/language rebuilds must not re-run startup (that
  // would recreate the shell and unload the models).
  late final Future<_Boot> _boot = () async {
    final (marker, log) = await CrashScreen.detect();
    return (
      installed: await ModelManager.instance.allInstalled,
      crashed: await marker.exists(),
      marker: marker,
      log: log,
    );
  }();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (context, _) => MaterialApp(
        title: 'Packet AI',
        locale: Locale(Strings.lang),
        supportedLocales: AppLanguages.all.map((l) => Locale(l.code)),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: AppSettings.instance.themeMode,
        // Edge-to-edge: transparent nav bar (no grey scrim) with icons that
        // match the theme; screens pad themselves above the buttons.
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: (dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness:
                  dark ? Brightness.light : Brightness.dark,
            ),
            child: child!,
          );
        },
        home: FutureBuilder<_Boot>(
          future: _boot,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done ||
                snap.data == null) {
              return const Scaffold(
                  body: Center(child: CircularProgressIndicator()));
            }
            final d = snap.data!;
            if (d.installed && d.crashed) {
              return CrashScreen(markerFile: d.marker, logFile: d.log);
            }
            return d.installed ? const AppShell() : const SetupScreen();
          },
        ),
      ),
    );
  }
}
