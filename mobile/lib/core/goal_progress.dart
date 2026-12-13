import 'repeat.dart';

/// 目标进度与「子目标达成」，口径沿用桌面端 `nodePct` / `weekDoneCount()`
/// （PRD §3.2 今日概览、§4.5 目标进度算法）。
///
/// 移动端不另设规则：自身任务逐条一票、直接子节点整块一票，
/// 循环任务按本周已打卡 / 应打卡折算，空节点与归档节点不入分母。
class GoalProgress {
  const GoalProgress({required this.todos, required this.weekStart});

  /// 工作区 `todo` 记录（含 `goalId`）。
  final List<Map<String, dynamic>> todos;

  /// 本周起始日 00:00（周一，同桌面端 `(getDay()+6)%7`），用于循环任务折算。
  final DateTime weekStart;

  /// 子目标达成数：`lv:"week"`、未被归档隐藏、节点进度 100%。
  int weekDoneCount(List<Map<String, dynamic>> goals) {
    int count = 0;

    void walk(Map<dynamic, dynamic> node, bool hidden) {
      final bool archived = hidden || node['archived'] == true;
      if (!archived && node['lv'] == 'week') {
        final double? pct = nodePct(node);
        if (pct != null && pct >= 100) count++;
      }
      final Object? children = node['children'];
      if (children is List) {
        for (final Object? child in children) {
          if (child is Map) walk(child, archived);
        }
      }
    }

    for (final Map<String, dynamic> goal in goals) {
      walk(goal, false);
    }
    return count;
  }

  /// 节点进度；返回 null 表示空节点，不进入父级分母。
  double? nodePct(Map<dynamic, dynamic> node) {
    if (node['archived'] == true) return null;
    final Object? mode = node['pMode'];
    if (mode == 'manual') {
      final num manual = node['pManual'] is num ? node['pManual'] as num : 0;
      return manual.round().clamp(0, 100).toDouble();
    }
    if (mode == 'check') return node['pDone'] == true ? 100 : 0;

    final List<double> votes = <double>[];
    final Object? rawId = node['id'];
    if (rawId != null) {
      final String id = '$rawId';
      for (final Map<String, dynamic> task in todos) {
        final Object? goalId = task['goalId'];
        if (goalId == null || '$goalId' != id) continue;
        final double? pct = taskPct(task);
        if (pct != null) votes.add(pct);
      }
    }
    final Object? children = node['children'];
    if (children is List) {
      for (final Object? child in children) {
        if (child is! Map) continue;
        final double? pct = nodePct(child);
        if (pct != null) votes.add(pct);
      }
    }
    if (votes.isEmpty) return null;
    return votes.reduce((double a, double b) => a + b) / votes.length;
  }

  /// 单条任务对进度的贡献；null 表示本周无可统计安排，不进入分母。
  double? taskPct(Map<String, dynamic> task) {
    if (!RepeatRule.isRepeating(task)) {
      return task['done'] == true ? 100 : 0;
    }
    final Set<String> doneOn = <String>{
      if (task['doneOn'] is List)
        for (final Object? day in task['doneOn'] as List)
          if (day != null) '$day',
    };

    int expected = 0;
    int done = 0;
    for (int i = 0; i < 7; i++) {
      final DateTime day = DateTime(
        weekStart.year,
        weekStart.month,
        weekStart.day + i,
      );
      if (!RepeatRule.activeOn(task, day)) continue;
      expected++;
      if (doneOn.contains(RepeatRule.iso(day))) done++;
    }
    if (expected == 0) return null;
    return done * 100 / expected;
  }
}
