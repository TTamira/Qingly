import 'package:flutter/material.dart';

import 'core/schema.dart';
import 'core/store.dart';
import 'shell.dart';

class QingxuColors {
  static const Color accent = Color(0xFF8B78C5);
  static const Color accentSoft = Color(0xFFEFEBF8);
  static const Color screen = Color(0xFFF7F6F9);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color line = Color(0xFFE5E2EA);
  static const Color text = Color(0xFF2B2833);
  static const Color text2 = Color(0xFF575162);
  static const Color text3 = Color(0xFF827C8D);
  static const Color green = Color(0xFF78977D);
}

class QingxuApp extends StatelessWidget {
  const QingxuApp({
    super.key,
    required this.initialSnapshot,
    this.initialProfile = const LocalProfile(),
    this.store,
  });

  final Snapshot initialSnapshot;
  final LocalProfile initialProfile;
  final LocalStore? store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '青序',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: QingxuColors.screen,
        colorSchemeSeed: QingxuColors.accent,
        fontFamilyFallback: const <String>['Noto Sans SC', 'PingFang SC'],
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: QingxuColors.surface,
          indicatorColor: QingxuColors.accentSoft,
          height: 62,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        ),
      ),
      home: Shell(
        initialSnapshot: initialSnapshot,
        initialProfile: initialProfile,
        store: store,
      ),
    );
  }
}
