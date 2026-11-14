import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/goal_progress.dart';
import '../../core/schema.dart';
import '../../core/store.dart';
import '../../core/today_stats.dart';

/// 首页：问候/日期、今日概览、本周日历、今日计划摘要（PRD §3.2 / 原型 homeHTML）。
///
/// 当前为静态结构，统计与列表直接读取本地快照；视觉与交互随后对齐原型。
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.snapshot,
    required this.profile,
    required this.onOpenSettings,
    required this.onRefresh,
    required this.onGoToday,
  });

  final Snapshot snapshot;
  final LocalProfile profile;
  final VoidCallback onOpenSettings;
  final Future<bool> Function() onRefresh;
  final VoidCallback onGoToday;

  @override
  Widget build(BuildContext context) {
    final DateTime today = DateTime.now();
    final String todayIso = _iso(today);
    final List<Map<String, dynamic>> tasks = snapshot
        .records('todo')
        .where((Map<String, dynamic> task) =>
            task['date'] == todayIso && task['sched'] != false)
        .toList();
    // 今日完成 / 今日任务总数：不过滤 sched，循环任务按 repActive 计入（PRD §3.2）。
    final ({int done, int total}) todayStats = TodayStats(
      todos: snapshot.records('todo'),
      today: today,
    ).compute();
    final int done = todayStats.done;
    final int total = todayStats.total;
    // 周起始为周一：桌面端 weekDates() / weekRange() 均按 (getDay()+6)%7 计算。
    final DateTime weekStart = today.subtract(Duration(days: today.weekday - 1));
    // 子目标达成沿用桌面端 weekDoneCount()（PRD §3.2）。
    final int weekDone = GoalProgress(
      todos: snapshot.records('todo'),
      weekStart: weekStart,
    ).weekDoneCount(snapshot.records('goal'));

    final List<DateTime> week = <DateTime>[
      for (int i = 0; i < 7; i++) weekStart.add(Duration(days: i)),
    ];
    const List<String> weekLabels = <String>['一', '二', '三', '四', '五', '六', '日'];

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: QingxuColors.accent,
        onRefresh: () async {
          final bool ok = await onRefresh();
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? '已刷新' : '刷新失败，保留当前数据')),
          );
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          children: <Widget>[
            Row(
              children: <Widget>[
                GestureDetector(
                  onTap: onOpenSettings,
                  child: Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: QingxuColors.accentSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      profile.initial,
                      style: const TextStyle(
                        color: QingxuColors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      profile.greeting,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: QingxuColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _fullDate(today),
                      style: const TextStyle(
                        fontSize: 12,
                        color: QingxuColors.text3,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            _card(
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _stat('$done / $total', '今日完成'),
                  ),
                  Container(
                    width: 1,
                    height: 38,
                    color: QingxuColors.line,
                  ),
                  Expanded(
                    child: _stat('$weekDone 个', '子目标达成',
                        color: QingxuColors.green),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _card(
              child: Column(
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        '${week.first.month}月${week.first.day}日 – ${week.last.month}月${week.last.day}日',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: QingxuColors.text2,
                        ),
                      ),
                      Row(
                        children: <Widget>[
                          Icon(Icons.chevron_left,
                              size: 18, color: QingxuColors.text3),
                          const SizedBox(width: 10),
                          Icon(Icons.chevron_right,
                              size: 18, color: QingxuColors.text3),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      for (int i = 0; i < week.length; i++)
                        Expanded(
                          child: Column(
                            children: <Widget>[
                              Text(
                                weekLabels[i],
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: QingxuColors.text3,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 28,
                                height: 28,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _sameDay(week[i], today)
                                      ? QingxuColors.accentSoft
                                      : Colors.transparent,
                                  shape: BoxShape.circle,
                                ),
                                child: Text(
                                  '${week[i].day}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: _sameDay(week[i], today)
                                        ? QingxuColors.accent
                                        : QingxuColors.text2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text(
                  '今日计划',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: QingxuColors.text,
                  ),
                ),
                GestureDetector(
                  onTap: onGoToday,
                  child: const Text(
                    '查看全部',
                    style: TextStyle(fontSize: 12, color: QingxuColors.text3),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _card(
              child: tasks.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        '0 任务',
                        style: TextStyle(fontSize: 12.5, color: QingxuColors.text3),
                      ),
                    )
                  : Column(
                      children: <Widget>[
                        for (final Map<String, dynamic> task in tasks.take(3))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  task['done'] == true
                                      ? Icons.check_circle
                                      : Icons.circle_outlined,
                                  size: 15,
                                  color: task['done'] == true
                                      ? QingxuColors.green
                                      : QingxuColors.text3,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${task['title'] ?? '未命名任务'}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: QingxuColors.text2,
                                    ),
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
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: QingxuColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: QingxuColors.line),
      ),
      child: child,
    );
  }

  Widget _stat(String value, String label, {Color? color}) {
    return Column(
      children: <Widget>[
        Text(
          value,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w600,
            color: color ?? QingxuColors.text,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: QingxuColors.text3),
        ),
      ],
    );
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
