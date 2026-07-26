import 'package:flutter/material.dart';

import 'config/app_config.dart';
import 'screens/settings_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NinetyNineSellerApp());
}

class NinetyNineSellerApp extends StatelessWidget {
  const NinetyNineSellerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff1f7a5a)),
        useMaterial3: true,
      ),
      home: const SettingsScreen(),
    );
  }
}
