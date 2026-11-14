import 'repeat.dart';

/// 今日概览的「已完成 / 今日任务总数」，口径同桌面端（PRD §3.2）：
/// 不过滤 `sched`；一次性任务按 `date` 为今天计入；循环任务按 `repActive`
/// （暂停、未开始、已结束、非排期日不计入）参与分母，`doneOn` 含今天才算完成。
class TodayStats {
  const TodayStats({required this.todos, required this.today});

  final List<Map<String, dynamic>> todos;
  final DateTime today;

  ({int done, int total}) compute() {
    final String todayIso = RepeatRule.iso(today);
    int total = 0;
    int done = 0;
    for (final Map<String, dynamic> task in todos) {
      if (RepeatRule.isRepeating(task)) {
        if (!RepeatRule.activeOn(task, today)) continue;
        total++;
        final Object? doneOn = task['doneOn'];
        if (doneOn is List &&
            doneOn.any((Object? day) => day != null && '$day' == todayIso)) {
          done++;
        }
        continue;
      }
      if ('${task['date'] ?? ''}' != todayIso) continue;
      total++;
      if (task['done'] == true) done++;
    }
    return (done: done, total: total);
  }
}
