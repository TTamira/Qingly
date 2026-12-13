/// 今日计划的任务口径（PRD §4.4 / §5.1，同桌面端 `inPlan` / `planTasks`）。
library;

import 'repeat.dart';
import 'schema.dart';

String isoDate(DateTime date) => RepeatRule.iso(date);

DateTime? parseIso(String? text) => RepeatRule.parseDate(text);

/// `sched` 缺省按 `true` 兼容旧数据。
bool inPlan(Map<String, dynamic> task) => task['sched'] != false;

/// 循环任务按当前查看日期判定打卡，普通任务读永久完成状态。
bool taskDone(Map<String, dynamic> task, String iso) {
  if (RepeatRule.isRepeating(task)) {
    final Object? doneOn = task['doneOn'];
    return doneOn is List &&
        doneOn.any((Object? day) => day != null && '$day' == iso);
  }
  return task['done'] == true;
}

/// 当天出现于今日计划的任务（PRD §5.1）。
///
/// 普通任务只认 `date`；缺少 `date` 的旧任务仅在今天展示。
/// 循环任务按 `repActive` 判定，暂停、未开始、已结束、非排期日均不出现。
List<Map<String, dynamic>> planTasks(
  List<Map<String, dynamic>> todos,
  String iso,
  String todayIso,
) {
  final DateTime? day = parseIso(iso);
  return todos.where((Map<String, dynamic> task) {
    if (!inPlan(task)) return false;
    if (!RepeatRule.isRepeating(task)) {
      final String date = '${task['date'] ?? ''}';
      return date.isNotEmpty ? date == iso : iso == todayIso;
    }
    return day != null && RepeatRule.activeOn(task, day);
  }).toList();
}

/// 列表顺序：未完成保持原顺序在前，已完成沉底（稳定排序，不改动数据）。
List<Map<String, dynamic>> planTasksForList(
  List<Map<String, dynamic>> todos,
  String iso,
  String todayIso,
) {
  final List<Map<String, dynamic>> list = planTasks(todos, iso, todayIso);
  final List<Map<String, dynamic>> open = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> done = <Map<String, dynamic>>[];
  for (final Map<String, dynamic> task in list) {
    (taskDone(task, iso) ? done : open).add(task);
  }
  return <Map<String, dynamic>>[...open, ...done];
}

/// 循环规则展示文本，同桌面端 `repText`。
String repText(Map<String, dynamic> task, String todayIso) {
  final Map<dynamic, dynamic>? repeat = RepeatRule.repeatOf(task);
  if (repeat == null) return '';
  if (repeat['paused'] == true) return '已暂停';
  final String until = '${repeat['until'] ?? ''}';
  if (until.isNotEmpty && todayIso.compareTo(until) > 0) return '已结束';
  final Object? kind = repeat['kind'];
  if (kind == 'daily') return '每天';
  if (kind == 'weekday') return '工作日';
  final Object? days = repeat['days'];
  if (days is! List || days.isEmpty) return '未设日期';
  const List<String> names = <String>['日', '一', '二', '三', '四', '五', '六'];
  final List<String> labels = <String>[];
  for (int i = 0; i < 7; i++) {
    if (days.any((Object? day) => '$day' == '$i')) labels.add(names[i]);
  }
  return '每周${labels.join()}';
}

/// 勾选/取消完成任务；返回是否发生修改。
///
/// 循环任务只增删当日 `doneOn`（同日幂等、可取消），不改 `done` 与历史打卡；
/// 非排期日不可打卡（PRD FR-T3）。
bool toggleTaskDone(Map<String, dynamic> task, String iso) {
  if (RepeatRule.isRepeating(task)) {
    final DateTime? day = parseIso(iso);
    if (day == null || !RepeatRule.activeOn(task, day)) return false;
    final List<dynamic> doneOn = <dynamic>[
      if (task['doneOn'] is List) ...(task['doneOn'] as List),
    ];
    final int index = doneOn.indexWhere((Object? value) => '$value' == iso);
    if (index >= 0) {
      doneOn.removeAt(index);
    } else {
      doneOn.add(iso);
    }
    task['doneOn'] = doneOn;
  } else {
    final bool done = task['done'] != true;
    task['done'] = done;
    if (done && '${task['date'] ?? ''}'.isEmpty) task['date'] = iso;
  }
  task['updatedAt'] = nowIso();
  return true;
}
