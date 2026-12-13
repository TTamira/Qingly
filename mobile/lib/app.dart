import 'package:flutter/material.dart';

import 'core/palette.dart';
import 'core/schema.dart';
import 'core/store.dart';
import 'shell.dart';

/// 全局颜色入口：保留原有 `QingxuColors.xxx` 的调用方式，取值转发到当前色板。
///
/// 主题切换时由 [QingxuApp] 调用 [apply] 替换色板，随后整棵界面重建，
/// 因此页面代码不需要感知主题，也不会残留旧色值。
class QingxuColors {
  static QxPalette _palette = QxPalette(QxTheme.lavender);

  static QxPalette get palette => _palette;

  static void apply(QxPalette palette) => _palette = palette;

  static Color get accent => _palette.accent;
  static Color get accentSoft => _palette.accentSoft;
  static Color get screen => _palette.screen;
  static Color get surface => _palette.surface;
  static Color get line => _palette.line;
  static Color get text => _palette.text;
  static Color get text2 => _palette.text2;
  static Color get text3 => _palette.text3;
  static Color get green => _palette.green;

  /// 分类色沿用桌面端主题模块变量（PRD FR-C3 / R4）。
  static Color get work => _palette.work;
  static Color get life => _palette.life;
  static Color get learn => _palette.learn;
  static Color get other => _palette.other;

  static Color get tintWork => _palette.tintWork;
  static Color get tintLife => _palette.tintLife;
  static Color get tintLearn => _palette.tintLearn;
  static Color get tintOther => _palette.tintOther;

  /// 首页 / 底栏沿用原型 :root 变量，保证与原型逐像素对齐。
  static Color get accent3 => _palette.accent3;
  static Color get accentLine => _palette.accentLine;
  static Color get heroText => _palette.heroText;
  static Color get heroSub => _palette.heroSub;
  static Color get heroBorder => _palette.heroBorder;
  static Color get weekBg => _palette.weekBg;
  static Color get text4 => _palette.text4;
  static Color get hair => _palette.lineHair;
  static Color get green3 => _palette.green3;
  static Color get greenSoft => _palette.greenSoft;
  static Color get doneText => _palette.doneText;
  static Color get sepDot => _palette.sepDot;
  static Color get toneRed => _palette.toneRed;
  static Color get priP1 => _palette.priP1;
  static Color get priP2 => _palette.priP2;
  static Color get tabIdle => _palette.tabIdle;
  static Color get tabActiveBg => _palette.tabActiveBg;
}

/// 分类四选一（PRD §4.4）。
const List<String> kGroups = <String>['工作', '生活', '学习', '其他'];

Color groupColor(String group) {
  switch (group) {
    case '工作':
      return QingxuColors.work;
    case '生活':
      return QingxuColors.life;
    case '学习':
      return QingxuColors.learn;
    default:
      return QingxuColors.other;
  }
}

Color groupTint(String group) {
  switch (group) {
    case '工作':
      return QingxuColors.tintWork;
    case '生活':
      return QingxuColors.tintLife;
    case '学习':
      return QingxuColors.tintLearn;
    default:
      return QingxuColors.tintOther;
  }
}

class QingxuApp extends StatelessWidget {
  const QingxuApp({
    super.key,
    required this.themeController,
    required this.initialSnapshot,
    this.initialProfile = const LocalProfile(),
    this.store,
    this.deviceId = 'local',
  });

  final QxThemeController themeController;
  final Snapshot initialSnapshot;
  final LocalProfile initialProfile;
  final LocalStore? store;
  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeController,
      builder: (BuildContext context, Widget? _) {
        final QxPalette palette = QxPalette(themeController.current);
        QingxuColors.apply(palette);
        final bool dark = palette.theme.brightness == Brightness.dark;
        return MaterialApp(
          title: '青序',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            brightness: dark ? Brightness.dark : Brightness.light,
            scaffoldBackgroundColor: palette.screen,
            colorSchemeSeed: palette.accent,
            fontFamilyFallback: const <String>['Noto Sans SC', 'PingFang SC'],
            navigationBarTheme: NavigationBarThemeData(
              backgroundColor: palette.surface,
              indicatorColor: palette.accentSoft,
              height: 62,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            ),
          ),
          home: Shell(
            themeController: themeController,
            initialSnapshot: initialSnapshot,
            initialProfile: initialProfile,
            store: store,
            deviceId: deviceId,
          ),
        );
      },
    );
  }
}
