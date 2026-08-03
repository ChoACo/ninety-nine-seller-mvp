import 'dart:async';

import 'package:flutter/material.dart';

import 'config/app_config.dart';
import 'config/app_theme.dart';
import 'models/seller_work_mode.dart';
import 'screens/app_shell.dart';
import 'services/image_processing/image_worker_pool.dart';
import 'services/theme_preference_store.dart';
import 'services/work_mode_preference_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final themePreferenceStore = SharedPreferencesThemePreferenceStore();
  final workModePreferenceStore = SharedPreferencesWorkModePreferenceStore();
  final darkModeEnabled = await themePreferenceStore.loadDarkMode();
  final workMode = await workModePreferenceStore.loadWorkMode();
  runApp(
    NinetyNineSellerApp(
      initialDarkModeEnabled: darkModeEnabled,
      initialWorkMode: workMode,
      themePreferenceStore: themePreferenceStore,
      workModePreferenceStore: workModePreferenceStore,
    ),
  );
}

class NinetyNineSellerApp extends StatefulWidget {
  const NinetyNineSellerApp({
    super.key,
    this.initialDarkModeEnabled = false,
    this.initialWorkMode = SellerWorkMode.band,
    this.themePreferenceStore,
    this.workModePreferenceStore,
    this.imageWorkerPool,
  });

  final bool initialDarkModeEnabled;
  final SellerWorkMode initialWorkMode;
  final ThemePreferenceStore? themePreferenceStore;
  final WorkModePreferenceStore? workModePreferenceStore;
  final ImageWorkerPool? imageWorkerPool;

  @override
  State<NinetyNineSellerApp> createState() => _NinetyNineSellerAppState();
}

class _NinetyNineSellerAppState extends State<NinetyNineSellerApp>
    with WidgetsBindingObserver {
  late final ThemePreferenceStore _themePreferenceStore;
  late final WorkModePreferenceStore _workModePreferenceStore;
  late bool _darkModeEnabled;
  late SellerWorkMode _workMode;
  late final ImageWorkerPool _imageWorkerPool;

  @override
  void initState() {
    super.initState();
    _themePreferenceStore =
        widget.themePreferenceStore ?? SharedPreferencesThemePreferenceStore();
    _workModePreferenceStore =
        widget.workModePreferenceStore ??
        SharedPreferencesWorkModePreferenceStore();
    _darkModeEnabled = widget.initialDarkModeEnabled;
    _workMode = widget.initialWorkMode;
    _imageWorkerPool = widget.imageWorkerPool ?? ImageWorkerPool();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(_imageWorkerPool.close());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_imageWorkerPool.close());
    super.dispose();
  }

  void _setDarkMode(bool enabled) {
    if (_darkModeEnabled == enabled) return;
    setState(() => _darkModeEnabled = enabled);
    unawaited(_themePreferenceStore.saveDarkMode(enabled));
  }

  void _setWorkMode(SellerWorkMode mode) {
    if (_workMode == mode) return;
    setState(() => _workMode = mode);
    unawaited(_workModePreferenceStore.saveWorkMode(mode));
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
        workMode: _workMode,
        onWorkModeChanged: _setWorkMode,
        imageWorkerPool: _imageWorkerPool,
      ),
    );
  }
}
