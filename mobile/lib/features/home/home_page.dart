import 'package:flutter/material.dart';

import 'dart:typed_data';

import '../../app.dart';
import '../../core/avatar.dart';
import '../../core/goal_progress.dart';
import '../../core/schema.dart';
import '../../core/store.dart';
import '../../core/sync.dart';
import '../../core/tasks.dart';
import '../../core/today_stats.dart';
import '../shared/ui.dart';
import '../today/calendar_view.dart' show DayAction, schedulesOn, showDaySheet;

/// 首页：问候/日期、今日概览、本周日历、今日计划摘要（PRD §3.2 / 原型 homeHTML）。
///
/// 版式逐项对齐原型 index.html（hero 渐变、无卡片概览、四类色点周条、计划行类别色条）。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.snapshot,
    required this.profile,
    required this.onOpenSettings,
    required this.onRefresh,
    required this.onGoToday,
    required this.onOpenDay,
    this.syncHealth = SyncHealth.unknown,
    this.syncHint = '',
  });

  final Snapshot snapshot;
  final LocalProfile profile;

  /// 首页顶部的同步状态点：绿=正常，红=上次失败（点一下进设置看详情）。
  final SyncHealth syncHealth;
  final String syncHint;
  final VoidCallback onOpenSettings;
  final Future<bool> Function() onRefresh;
  final VoidCallback onGoToday;

  /// 日格弹层里选中任务/排期后交回外层定位（PRD §3.2）。
  final void Function(String iso, DayAction action) onOpenDay;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const String _displayFont = 'serif';

  /// 周条偏移：0 为本周。只影响周条显示的 7 天，概览统计始终按真实今天（PRD §3.2）。
  int _weekOffset = 0;

  @override
  Widget build(BuildContext context) {
    final DateTime today = DateTime.now();
    final String todayIso = _iso(today);
    final List<Map<String, dynamic>> tasks = widget.snapshot
        .records('todo')
        .where(
          (Map<String, dynamic> task) =>
              task['date'] == todayIso && task['sched'] != false,
        )
        .toList();
    // 今日完成 / 今日任务总数：不过滤 sched，循环任务按 repActive 计入（PRD §3.2）。
    final ({int done, int total}) todayStats = TodayStats(
      todos: widget.snapshot.records('todo'),
      today: today,
    ).compute();
    final int done = todayStats.done;
    final int total = todayStats.total;
    // 周起始为周一：桌面端 weekDates() / weekRange() 均按 (getDay()+6)%7 计算。
    final DateTime weekStart = today.subtract(
      Duration(days: today.weekday - 1),
    );
    // 子目标达成沿用桌面端 weekDoneCount()（PRD §3.2）。
    final int weekDone = GoalProgress(
      todos: widget.snapshot.records('todo'),
      weekStart: weekStart,
    ).weekDoneCount(widget.snapshot.records('goal'));

    final List<DateTime> week = <DateTime>[
      for (int i = 0; i < 7; i++)
        weekStart.add(Duration(days: i + _weekOffset * 7)),
    ];

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: QingxuColors.accent,
        onRefresh: () async {
          final bool ok = await widget.onRefresh();
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(ok ? '已刷新' : '刷新失败，保留当前数据')));
        },
        child: ListView(
          padding: EdgeInsets.zero,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: _hero(today),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _overview(done, total, weekDone),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: _weekCard(week, today),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
              child: _todaySection(tasks, todayIso),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  /// 问候区：薰衣草单色系浅渐变 + 发丝描边（原型 .home-head）。
  Widget _hero(DateTime today) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 19, 18, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: QingxuColors.heroBorder),
        gradient: LinearGradient(
          begin: const Alignment(-0.9, -1),
          end: const Alignment(0.9, 1),
          colors: <Color>[
            QingxuColors.palette.hero1,
            QingxuColors.palette.hero2,
            QingxuColors.palette.hero3,
          ],
          stops: const <double>[0, 0.52, 1],
        ),
      ),
      child: Row(
        children: <Widget>[
          GestureDetector(
            onTap: widget.onOpenSettings,
            child: Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: QingxuColors.accentSoft,
                shape: BoxShape.circle,
                border: Border.all(color: QingxuColors.accentLine),
              ),
              child: _avatar(widget.profile),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _greeting(widget.profile.greeting),
                const SizedBox(height: 9),
                Text(
                  _fullDate(today),
                  style: TextStyle(
                    fontSize: 9.5,
                    letterSpacing: 1.2,
                    color: QingxuColors.heroSub,
                  ),
                ),
              ],
            ),
          ),
          SyncDot(
            health: widget.syncHealth,
            hint: widget.syncHint,
            onTap: widget.onOpenSettings,
          ),
        ],
      ),
    );
  }

  /// 问候语：按可用宽度自适应字号，最多两行；最小字号仍放不下时不再裁字，允许继续换行。
  ///
  /// 真机窄屏上长问候语（含长称呼）原先单行 ellipsis 会被截断，这里改为整段完整可见。
  Widget _greeting(String text) {
    const List<double> sizes = <double>[26, 24, 22, 20, 18, 16, 14];
    final TextStyle base = TextStyle(
      fontFamily: _displayFont,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.4,
      height: 1.25,
      color: QingxuColors.heroText,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final TextScaler scaler = MediaQuery.textScalerOf(context);
        final TextDirection direction = Directionality.of(context);
        for (final double size in sizes) {
          final TextPainter painter = TextPainter(
            text: TextSpan(text: text, style: base.copyWith(fontSize: size)),
            maxLines: 2,
            textDirection: direction,
            textScaler: scaler,
          )..layout(maxWidth: constraints.maxWidth);
          final bool fits = !painter.didExceedMaxLines;
          painter.dispose();
          if (fits) {
            return Text(
              text,
              softWrap: true,
              maxLines: 2,
              style: base.copyWith(fontSize: size),
            );
          }
        }
        return Text(
          text,
          softWrap: true,
          style: base.copyWith(fontSize: sizes.last),
        );
      },
    );
  }

  /// 头像优先显示保存的图片，未设置时显示称呼首字（无称呼则「青」）。
  Widget _avatar(LocalProfile profile) {
    final Uint8List? bytes = avatarBytesFromDataUrl(profile.avatar);
    if (bytes == null) {
      return Text(
        profile.initial,
        style: TextStyle(
          fontFamily: _displayFont,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: QingxuColors.accent3,
        ),
      );
    }
    return ClipOval(
      child: Image.memory(
        bytes,
        width: 46,
        height: 46,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      ),
    );
  }

  /// 概览：无卡片，靠一条底部发丝线与下方分隔；完成数品牌紫、目标数灰绿。
  Widget _overview(int done, int total, int weekDone) {
    return Container(
      padding: const EdgeInsets.only(top: 20, bottom: 15),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: QingxuColors.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: _overviewItem(
              '$done',
              '/ $total',
              '今日完成',
              QingxuColors.accent3,
            ),
          ),
          Container(
            width: 1,
            margin: const EdgeInsets.symmetric(vertical: 2),
            color: QingxuColors.line,
          ),
          Expanded(
            child: _overviewItem(
              '$weekDone',
              '个',
              '子目标达成',
              QingxuColors.green3,
            ),
          ),
        ],
      ),
    );
  }

  Widget _overviewItem(String value, String suffix, String label, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Text(
              value,
              style: TextStyle(
                fontFamily: _displayFont,
                fontSize: 33,
                fontWeight: FontWeight.w400,
                letterSpacing: -0.5,
                height: 1,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              suffix,
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.2,
                color: QingxuColors.text3,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            letterSpacing: 1,
            color: QingxuColors.text3,
          ),
        ),
      ],
    );
  }

  /// 周条：左右翻周按钮贴在两侧，非本周时右上出现「回到本周」
  /// （原型 .week-card / .week-body / .wbtn.wside / .wthis）。
  Widget _weekCard(List<DateTime> week, DateTime today) {
    const List<String> labels = <String>['一', '二', '三', '四', '五', '六', '日'];
    final DateTime first = week.first;
    final DateTime last = week.last;
    final bool isThisWeek = _weekOffset == 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 12, 6, 7),
      decoration: BoxDecoration(
        color: QingxuColors.weekBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: QingxuColors.line),
      ),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Row(
              children: <Widget>[
                Text.rich(
                  TextSpan(
                    children: <InlineSpan>[
                      TextSpan(
                        text:
                            '${first.month}月${first.day}日 – '
                            '${last.month}月${last.day}日',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.8,
                          color: QingxuColors.text2,
                        ),
                      ),
                      if (isThisWeek)
                        TextSpan(
                          text: '  本周',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.3,
                            color: QingxuColors.text4,
                          ),
                        ),
                    ],
                  ),
                ),
                const Spacer(),
                if (!isThisWeek)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _weekOffset = 0),
                    child: Container(
                      height: 26,
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      alignment: Alignment.center,
                      child: Text(
                        '回到本周',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: QingxuColors.accent3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Row(
            children: <Widget>[
              _weekSideButton(Icons.chevron_left, -1, '上一周'),
              Expanded(
                child: Row(
                  children: <Widget>[
                    for (int i = 0; i < week.length; i++)
                      Expanded(
                        child: _dayCell(
                          week[i],
                          labels[i],
                          _sameDay(week[i], today),
                        ),
                      ),
                  ],
                ),
              ),
              _weekSideButton(Icons.chevron_right, 1, '下一周'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _weekSideButton(IconData icon, int delta, String label) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _weekOffset += delta),
        child: SizedBox(
          width: 20,
          height: 48,
          child: Icon(icon, size: 14, color: QingxuColors.text4),
        ),
      ),
    );
  }

  Widget _dayCell(DateTime day, String label, bool selected) {
    final List<Color> dots = <Color>[];
    for (final Map<String, dynamic> item in schedulesOn(
      widget.snapshot,
      _iso(day),
    )) {
      final String group = '${item['group'] ?? '其他'}';
      final Color color = groupColor(group);
      if (dots.length < 3 && !dots.contains(color)) dots.add(color);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openDaySheet(day),
      child: Container(
        padding: const EdgeInsets.fromLTRB(0, 5, 0, 6),
        decoration: BoxDecoration(
          color: selected ? QingxuColors.accentSoft : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: <Widget>[
            Text(
              label,
              style: TextStyle(
                fontSize: 9,
                height: 1,
                letterSpacing: 0.5,
                color: selected ? QingxuColors.accent3 : QingxuColors.text4,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? QingxuColors.accent : null,
                boxShadow: selected
                    ? <BoxShadow>[
                        BoxShadow(
                          color: QingxuColors.accent.withValues(alpha: 0.45),
                          blurRadius: 12,
                          spreadRadius: -8,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? Colors.white : QingxuColors.text2,
                ),
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 5,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  for (int i = 0; i < dots.length; i++)
                    Container(
                      width: 4,
                      height: 4,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
                      decoration: BoxDecoration(
                        color: dots[i],
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 点日格：弹层展示当天全部任务与排期（PRD §3.2 / FR-C11）。
  Future<void> _openDaySheet(DateTime day) async {
    final String iso = _iso(day);
    final DayAction? action = await showDaySheet(
      context,
      snapshot: widget.snapshot,
      iso: iso,
    );
    if (action != null) widget.onOpenDay(iso, action);
  }

  Widget _todaySection(List<Map<String, dynamic>> tasks, String todayIso) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: QingxuColors.line)),
          ),
          child: Row(
            children: <Widget>[
              Text(
                '今日计划',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                  color: QingxuColors.text2,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: widget.onGoToday,
                child: Text(
                  '查看全部',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                    color: QingxuColors.accent3,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (tasks.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text(
              '0 任务',
              style: TextStyle(fontSize: 11.5, color: QingxuColors.text3),
            ),
          )
        else
          for (int i = 0; i < tasks.length && i < 3; i++)
            _briefRow(
              tasks[i],
              todayIso,
              i == (tasks.length > 3 ? 2 : tasks.length - 1),
            ),
      ],
    );
  }

  /// 今日计划行：左侧类别色条 + 完成态柔和绿；整行可点跳「今日计划」tab
  /// （原型 .brief-row / data-act="goToday"）。
  Widget _briefRow(Map<String, dynamic> task, String todayIso, bool isLast) {
    final bool done = taskDone(task, todayIso);
    final String group = '${task['group'] ?? '工作'}';
    final Color gc = groupColor(group);
    final String priority = '${task['priority'] ?? 'P2'}';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onGoToday,
      child: Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: done ? QingxuColors.greenSoft : null,
        borderRadius: done ? BorderRadius.circular(9) : null,
        border: done || isLast
            ? null
            : Border(bottom: BorderSide(color: QingxuColors.hair)),
      ),
      child: Stack(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
            child: Row(
              children: <Widget>[
                Container(
                  width: 18,
                  height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: done ? QingxuColors.green : Colors.transparent,
                    border: Border.all(
                      color: done ? QingxuColors.green : gc,
                      width: 1.5,
                    ),
                  ),
                  child: done
                      ? const Icon(Icons.check, size: 9, color: Colors.white)
                      : null,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${task['title'] ?? '未命名任务'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          height: 1.4,
                          letterSpacing: -0.1,
                          color: done
                              ? QingxuColors.doneText
                              : QingxuColors.text,
                          decoration: done
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                          decorationColor: QingxuColors.doneText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Opacity(
                        opacity: done ? 0.7 : 1,
                        child: Row(
                          children: <Widget>[
                            Text(
                              group,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                                color: gc,
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '·',
                                style: TextStyle(
                                  fontSize: 9,
                                  color: QingxuColors.sepDot,
                                ),
                              ),
                            ),
                            Text(
                              priority,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: _priorityColor(priority),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: ColoredBox(color: gc),
          ),
        ],
      ),
      ),
    );
  }

  static Color _priorityColor(String priority) {
    switch (priority) {
      case 'P0':
        return QingxuColors.toneRed;
      case 'P1':
        return QingxuColors.priP1;
      default:
        return QingxuColors.priP2;
    }
  }

  static String _iso(DateTime date) =>
      '${date.year}-${_two(date.month)}-${_two(date.day)}';

  static String _two(int value) => value < 10 ? '0$value' : '$value';

  static String _fullDate(DateTime date) =>
      '${date.year}年${date.month}月${date.day}日 ${_weekday(date)}';

  static String _weekday(DateTime date) {
    const List<String> names = <String>[
      '周一',
      '周二',
      '周三',
      '周四',
      '周五',
      '周六',
      '周日',
    ];
    return names[date.weekday - 1];
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
