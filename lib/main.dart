import 'dart:async';

import 'package:flutter/material.dart';

import 'config/app_config.dart';
import 'config/app_theme.dart';
import 'screens/app_shell.dart';
import 'services/theme_preference_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final themePreferenceStore = SharedPreferencesThemePreferenceStore();
  final darkModeEnabled = await themePreferenceStore.loadDarkMode();
  runApp(
    NinetyNineSellerApp(
      initialDarkModeEnabled: darkModeEnabled,
      themePreferenceStore: themePreferenceStore,
    ),
  );
}

class NinetyNineSellerApp extends StatefulWidget {
  const NinetyNineSellerApp({
    super.key,
    this.initialDarkModeEnabled = false,
    this.themePreferenceStore,
  });

  final bool initialDarkModeEnabled;
  final ThemePreferenceStore? themePreferenceStore;

  @override
  State<NinetyNineSellerApp> createState() => _NinetyNineSellerAppState();
}

class _NinetyNineSellerAppState extends State<NinetyNineSellerApp> {
  late final ThemePreferenceStore _themePreferenceStore;
  late bool _darkModeEnabled;

  @override
  void initState() {
    super.initState();
    _themePreferenceStore =
        widget.themePreferenceStore ?? SharedPreferencesThemePreferenceStore();
    _darkModeEnabled = widget.initialDarkModeEnabled;
  }

  void _setDarkMode(bool enabled) {
    if (_darkModeEnabled == enabled) return;
    setState(() => _darkModeEnabled = enabled);
    unawaited(_themePreferenceStore.saveDarkMode(enabled));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _darkModeEnabled ? ThemeMode.dark : ThemeMode.light,
      home: AppShell(
        darkModeEnabled: _darkModeEnabled,
        onDarkModeChanged: _setDarkMode,
      ),
    );
  }
}
