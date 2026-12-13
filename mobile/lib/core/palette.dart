/// 四套主题色板，token 值取自原型 `index.html` 的 CSS 变量（:root / .theme-mist /
/// .theme-sand / .theme-ink）。
///
/// 覆盖方式与 CSS 层叠一致：薰衣草为基底，其余三套只覆盖自身定义过的 token，
/// 未覆盖的沿用基底值。切换主题时只需替换 [QxPalette] 实例，页面代码不感知。
library;

import 'package:flutter/material.dart';

enum QxTheme {
  lavender('light', '薰衣草', '浅色', Brightness.light),
  mist('mist', '雾青', '灰绿', Brightness.light),
  sand('sand', '暖砂', '暖杏', Brightness.light),
  ink('ink', '墨色', '深色', Brightness.dark);

  const QxTheme(this.id, this.name, this.sub, this.brightness);

  /// 持久化用的稳定标识，与原型 `THEMES[].id` 一致。
  final String id;
  final String name;
  final String sub;
  final Brightness brightness;

  static QxTheme fromId(String? id) {
    for (final QxTheme theme in QxTheme.values) {
      if (theme.id == id) return theme;
    }
    return QxTheme.lavender;
  }
}

/// 一整套颜色 token。按 token 名取色，取不到的回落薰衣草基底。
class QxPalette {
  QxPalette(this.theme)
    : _values = <String, Color>{..._base, ...?_overrides[theme]};

  final QxTheme theme;
  final Map<String, Color> _values;

  Color _c(String key) => _values[key] ?? _base[key]!;

  // 主色与强调
  Color get accent => _c('accent');
  Color get accent2 => _c('accent2');
  Color get accent3 => _c('accent3');
  Color get accentSoft => _c('accentSoft');
  Color get accentLine => _c('accentLine');
  Color get onAccent => _c('onAccent');

  // 绿系
  Color get green => _c('green');
  Color get green3 => _c('green3');
  Color get greenSoft => _c('greenSoft');

  // 背景与分隔
  Color get screen => _c('screen');
  Color get surface => _c('surface');
  Color get surface2 => _c('surface2');
  Color get surface3 => _c('surface3');
  Color get line => _c('line');
  Color get lineSoft => _c('lineSoft');
  Color get lineHair => _c('lineHair');
  Color get controlLine => _c('controlLine');

  // 文字
  Color get text => _c('text');
  Color get text2 => _c('text2');
  Color get text3 => _c('text3');
  Color get text4 => _c('text4');
  Color get placeholder => _c('placeholder');

  // 分类
  Color get work => _c('work');
  Color get life => _c('life');
  Color get learn => _c('learn');
  Color get other => _c('other');
  Color get tintWork => _c('tintWork');
  Color get tintLife => _c('tintLife');
  Color get tintLearn => _c('tintLearn');
  Color get tintOther => _c('tintOther');

  // 底栏
  Color get tabIdle => _c('tabIdle');
  Color get tabActiveBg => _c('tabActiveBg');

  // 首页问候块
  Color get hero1 => _c('hero1');
  Color get hero2 => _c('hero2');
  Color get hero3 => _c('hero3');
  Color get heroBorder => _c('heroBorder');
  Color get heroText => _c('heroText');
  Color get heroSub => _c('heroSub');
  Color get weekBg => _c('weekBg');

  // 进度与状态
  Color get track => _c('track');
  Color get sepDot => _c('sepDot');
  Color get doneText => _c('doneText');
  Color get doneLine => _c('doneLine');
  Color get chevron => _c('chevron');
  Color get caret => _c('caret');
  Color get dateWarm => _c('dateWarm');
  Color get danger => _c('danger');

  // 语气色（复盘 / 灵感标签）
  Color get toneRed => _c('toneRed');
  Color get toneBlue => _c('toneBlue');
  Color get toneGreen => _c('toneGreen');
  Color get toneAmber => _c('toneAmber');
  Color get toneViolet => _c('toneViolet');
  Color get toneCyan => _c('toneCyan');

  // 优先级
  Color get priP1 => _c('priP1');
  Color get priP2 => _c('priP2');

  // 控件
  Color get switchOff => _c('switchOff');
  Color get switchKnob => _c('switchKnob');
  Color get calSelBg => _c('calSelBg');
  Color get inputFocusBg => _c('inputFocusBg');

  // 浮层
  Color get scrim => _c('scrim');
  Color get toastBg => _c('toastBg');
  Color get toastText => _c('toastText');
  Color get toastAction => _c('toastAction');
}

/// 主题控制器：区分「已保存主题」与「预览主题」。
///
/// 设置页点卡片只改 [current]（全站实时预览）；保存时 [commit]，
/// 取消 / 关闭抽屉时 [revert] 回到已保存主题。
class QxThemeController extends ChangeNotifier {
  QxThemeController(this._saved) : _current = _saved;

  QxTheme _saved;
  QxTheme _current;

  QxTheme get saved => _saved;
  QxTheme get current => _current;

  void preview(QxTheme theme) {
    if (_current == theme) return;
    _current = theme;
    notifyListeners();
  }

  void commit(QxTheme theme) {
    _saved = theme;
    _current = theme;
    notifyListeners();
  }

  void revert() {
    if (_current == _saved) return;
    _current = _saved;
    notifyListeners();
  }
}

const Map<String, Color> _base = <String, Color>{
  'accent': Color(0xFF8B78C5),
  'accent2': Color(0xFFA896D6),
  'accent3': Color(0xFF5F4E9E),
  'accentSoft': Color(0xFFEFEBF8),
  'accentLine': Color(0xFFDBD3EC),
  'onAccent': Color(0xFFFFFFFF),
  'green': Color(0xFF78977D),
  'green3': Color(0xFF5C7A62),
  'greenSoft': Color(0xFFEEF3EE),
  'screen': Color(0xFFF7F6F9),
  'surface': Color(0xFFFFFFFF),
  'surface2': Color(0xFFFAF9FB),
  'surface3': Color(0xFFF1EFF4),
  'line': Color(0xFFE5E2EA),
  'lineSoft': Color(0xFFEEF0F2),
  'lineHair': Color(0xFFE9E6EE),
  'controlLine': Color(0xFFCFC9DB),
  'text': Color(0xFF2B2833),
  'text2': Color(0xFF575162),
  'text3': Color(0xFF827C8D),
  'text4': Color(0xFFA8A2B2),
  'placeholder': Color(0xFFB5AFBE),
  'work': Color(0xFF5F7A99),
  'life': Color(0xFF6F8F6A),
  'learn': Color(0xFFBD8A4E),
  'other': Color(0xFFB5715A),
  'tintWork': Color(0xFFEDF2F7),
  'tintLife': Color(0xFFEEF4ED),
  'tintLearn': Color(0xFFFBF3E7),
  'tintOther': Color(0xFFFBF0EC),
  'tabIdle': Color(0xFF9B95A9),
  'tabActiveBg': Color(0xFFEDE7F9),
  'hero1': Color(0xFFE9E2F6),
  'hero2': Color(0xFFF1ECF9),
  'hero3': Color(0xFFF7F4FB),
  'heroBorder': Color(0x248B78C5),
  'heroText': Color(0xFF3A3350),
  'heroSub': Color(0xFF776E86),
  'weekBg': Color(0xFFFCFBFD),
  'track': Color(0xFFE7E4EC),
  'sepDot': Color(0xFFC9C3D6),
  'doneText': Color(0xFF6D7D70),
  'doneLine': Color(0xFFA9BFAC),
  'chevron': Color(0xFFC6C0CF),
  'caret': Color(0xFFB6B0C2),
  'dateWarm': Color(0xFFA9713F),
  'danger': Color(0xFFB24E5C),
  'toneRed': Color(0xFFA9445C),
  'toneBlue': Color(0xFF53708F),
  'toneGreen': Color(0xFF5C7A57),
  'toneAmber': Color(0xFF9A6B34),
  'toneViolet': Color(0xFF655A80),
  'toneCyan': Color(0xFF2C7380),
  'priP1': Color(0xFF9A6413),
  'priP2': Color(0xFF7B8494),
  'switchOff': Color(0xFFDEDAE8),
  'switchKnob': Color(0xFFFFFFFF),
  'calSelBg': Color(0xFFF2F0F5),
  'inputFocusBg': Color(0xFFFFFFFF),
  'scrim': Color(0x571E1A2A),
  'toastBg': Color(0xFF2B2733),
  'toastText': Color(0xFFFFFFFF),
  'toastAction': Color(0xFFC9BEF8),
};

const Map<QxTheme, Map<String, Color>> _overrides =
    <QxTheme, Map<String, Color>>{
      QxTheme.mist: <String, Color>{
        'accent': Color(0xFF55786E),
        'accent2': Color(0xFF8FAEA4),
        'accent3': Color(0xFF385A50),
        'accentSoft': Color(0xFFE7F0EC),
        'accentLine': Color(0xFFCBDCD6),
        'green': Color(0xFF78977D),
        'green3': Color(0xFF52705A),
        'greenSoft': Color(0xFFEBF2EC),
        'screen': Color(0xFFF4F7F5),
        'surface': Color(0xFFFFFFFF),
        'surface2': Color(0xFFFAFCFB),
        'surface3': Color(0xFFEAF0ED),
        'line': Color(0xFFDDE6E1),
        'lineSoft': Color(0xFFE9F0EC),
        'lineHair': Color(0xFFE3EBE7),
        'controlLine': Color(0xFFC6D4CE),
        'text': Color(0xFF26302C),
        'text2': Color(0xFF4E5C56),
        'text3': Color(0xFF76857F),
        'text4': Color(0xFF9FACA6),
        'placeholder': Color(0xFFAEB9B4),
        'tabIdle': Color(0xFF8E9C96),
        'tabActiveBg': Color(0xFFE4EFEA),
        'hero1': Color(0xFFE2EEE9),
        'hero2': Color(0xFFEDF5F1),
        'hero3': Color(0xFFF5FAF7),
        'heroBorder': Color(0x2955786E),
        'heroText': Color(0xFF2C3E37),
        'heroSub': Color(0xFF687B73),
        'weekBg': Color(0xFFFBFDFC),
        'track': Color(0xFFE2EAE5),
        'sepDot': Color(0xFFBFCDC7),
        'doneText': Color(0xFF5F7563),
        'doneLine': Color(0xFFA5BCA8),
        'chevron': Color(0xFFBCCAC4),
        'caret': Color(0xFFAEBDB6),
        'dateWarm': Color(0xFF96683C),
        'danger': Color(0xFFA9505E),
        'switchOff': Color(0xFFD6E0DB),
        'calSelBg': Color(0xFFEDF3F0),
        'scrim': Color(0x5714201B),
        'toastBg': Color(0xFF26312C),
        'toastAction': Color(0xFFBFE0CE),
        'work': Color(0xFF5C7C96),
        'life': Color(0xFF6C8E6A),
        'learn': Color(0xFFB0874E),
        'other': Color(0xFFB0745C),
        'tintWork': Color(0xFFEAF1F5),
        'tintLife': Color(0xFFEDF3EC),
        'tintLearn': Color(0xFFF7F0E5),
        'tintOther': Color(0xFFF6ECE8),
      },
      QxTheme.sand: <String, Color>{
        'accent': Color(0xFF8F5F30),
        'accent2': Color(0xFFBC9264),
        'accent3': Color(0xFF684119),
        'accentSoft': Color(0xFFF5EBDD),
        'accentLine': Color(0xFFE4D2BA),
        'green': Color(0xFF8A9475),
        'green3': Color(0xFF66704F),
        'greenSoft': Color(0xFFF0F0E6),
        'screen': Color(0xFFFAF7F2),
        'surface': Color(0xFFFFFDFA),
        'surface2': Color(0xFFFBF8F3),
        'surface3': Color(0xFFF2ECE3),
        'line': Color(0xFFE8E0D4),
        'lineSoft': Color(0xFFF0E9DE),
        'lineHair': Color(0xFFEDE6DA),
        'controlLine': Color(0xFFD8CBB9),
        'text': Color(0xFF33291F),
        'text2': Color(0xFF5E5345),
        'text3': Color(0xFF8A7C6A),
        'text4': Color(0xFFB0A394),
        'placeholder': Color(0xFFB9AC9C),
        'tabIdle': Color(0xFFA2968A),
        'tabActiveBg': Color(0xFFF4E8D8),
        'hero1': Color(0xFFF3E5D2),
        'hero2': Color(0xFFF8F0E3),
        'hero3': Color(0xFFFCF7EF),
        'heroBorder': Color(0x298F5F30),
        'heroText': Color(0xFF43331F),
        'heroSub': Color(0xFF82705A),
        'weekBg': Color(0xFFFDFAF5),
        'track': Color(0xFFEDE5D9),
        'sepDot': Color(0xFFCDC1B0),
        'doneText': Color(0xFF6E7458),
        'doneLine': Color(0xFFB6BBA4),
        'chevron': Color(0xFFC9BDAC),
        'caret': Color(0xFFBDB0A0),
        'dateWarm': Color(0xFF90602F),
        'danger': Color(0xFFA9504F),
        'switchOff': Color(0xFFE2D8C8),
        'calSelBg': Color(0xFFF5EDE1),
        'scrim': Color(0x572D2114),
        'toastBg': Color(0xFF33291F),
        'toastAction': Color(0xFFF0D3A6),
        'work': Color(0xFF5F7893),
        'life': Color(0xFF72885F),
        'learn': Color(0xFFA9743A),
        'other': Color(0xFFAE6B52),
        'tintWork': Color(0xFFEEF2F6),
        'tintLife': Color(0xFFF0F3EA),
        'tintLearn': Color(0xFFF8EEE0),
        'tintOther': Color(0xFFF8EAE3),
      },
      QxTheme.ink: <String, Color>{
        'accent': Color(0xFFA18EDD),
        'accent2': Color(0xFFBCAEEA),
        'accent3': Color(0xFFCDBFF5),
        'accentSoft': Color(0xFF2C2740),
        'accentLine': Color(0xFF443C5A),
        'onAccent': Color(0xFF1B1725),
        'green': Color(0xFF8FB394),
        'green3': Color(0xFFB4D0B8),
        'greenSoft': Color(0xFF232E27),
        'screen': Color(0xFF151419),
        'surface': Color(0xFF1E1D24),
        'surface2': Color(0xFF24222B),
        'surface3': Color(0xFF2C2A34),
        'line': Color(0xFF34313D),
        'lineSoft': Color(0xFF2B2933),
        'lineHair': Color(0xFF2A2832),
        'controlLine': Color(0xFF4B4558),
        'text': Color(0xFFECE9F1),
        'text2': Color(0xFFC4BFCE),
        'text3': Color(0xFF9C96A8),
        'text4': Color(0xFF8A8396),
        'placeholder': Color(0xFF8F889C),
        'tabIdle': Color(0xFF8B8598),
        'tabActiveBg': Color(0xFF2C2740),
        'hero1': Color(0xFF262238),
        'hero2': Color(0xFF1E1C28),
        'hero3': Color(0xFF1A1820),
        'heroBorder': Color(0x3DA18EDD),
        'heroText': Color(0xFFF0ECFA),
        'heroSub': Color(0xFFABA3BE),
        'weekBg': Color(0xFF1A191F),
        'track': Color(0xFF302D39),
        'sepDot': Color(0xFF5B5567),
        'doneText': Color(0xFFA9C2AC),
        'doneLine': Color(0xFF4E6A54),
        'chevron': Color(0xFF7A7387),
        'caret': Color(0xFF7A7387),
        'dateWarm': Color(0xFFCDA073),
        'danger': Color(0xFFE08A96),
        'toneRed': Color(0xFFE08A96),
        'toneBlue': Color(0xFF8FA8C4),
        'toneGreen': Color(0xFFA3C0A8),
        'toneAmber': Color(0xFFD8AE72),
        'toneViolet': Color(0xFFB3A6CC),
        'toneCyan': Color(0xFF7FB8C4),
        'priP1': Color(0xFFD9AE6A),
        'priP2': Color(0xFFA5ADBB),
        'switchOff': Color(0xFF3A3644),
        'switchKnob': Color(0xFFEDE9F2),
        'calSelBg': Color(0xFF232130),
        'inputFocusBg': Color(0xFF2A2733),
        'scrim': Color(0x80000000),
        'toastBg': Color(0xFFEFEBF6),
        'toastText': Color(0xFF1E1B25),
        'toastAction': Color(0xFF6B58A8),
        'work': Color(0xFF8FA8C4),
        'life': Color(0xFF9BBE95),
        'learn': Color(0xFFD8AE72),
        'other': Color(0xFFCE9077),
        'tintWork': Color(0xFF1E2833),
        'tintLife': Color(0xFF1F2A20),
        'tintLearn': Color(0xFF2E2618),
        'tintOther': Color(0xFF2E211C),
      },
    };
