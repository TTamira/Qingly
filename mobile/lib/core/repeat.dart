/// 循环任务规则判定（PRD §4.4，口径同桌面端 `repActive`）。
class RepeatRule {
  const RepeatRule._();

  static Map<dynamic, dynamic>? repeatOf(Map<String, dynamic> task) {
    final Object? repeat = task['repeat'];
    return repeat is Map ? repeat : null;
  }

  /// `repeat.kind !== "none"` 表示循环任务。
  static bool isRepeating(Map<String, dynamic> task) {
    final Object? kind = repeatOf(task)?['kind'];
    return kind != null && kind != 'none';
  }

  /// 该日是否属于有效排期：未暂停、在 start / until 之间、且命中星期规则。
  static bool activeOn(Map<String, dynamic> task, DateTime day) {
    final Map<dynamic, dynamic>? repeat = repeatOf(task);
    if (repeat == null || repeat['paused'] == true) return false;
    final DateTime? start = parseDate(repeat['start']);
    final DateTime? until = parseDate(repeat['until']);
    if (start != null && day.isBefore(start)) return false;
    if (until != null && day.isAfter(until)) return false;
    return scheduledOn('${repeat['kind'] ?? 'none'}', repeat, day);
  }

  /// `weekday` 为周一至周五；`custom` 的 `days` 中 0 表示周日。
  static bool scheduledOn(
    String kind,
    Map<dynamic, dynamic> repeat,
    DateTime day,
  ) {
    switch (kind) {
      case 'daily':
        return true;
      case 'weekday':
        return day.weekday <= DateTime.friday;
      case 'custom':
        final Object? days = repeat['days'];
        if (days is! List) return false;
        final String index = '${day.weekday % 7}';
        return days.any((Object? value) => value != null && '$value' == index);
      default:
        return true;
    }
  }

  static DateTime? parseDate(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    final String text = value.trim();
    return DateTime.tryParse(text.length > 10 ? text.substring(0, 10) : text);
  }

  static String iso(DateTime date) =>
      '${date.year}-${_two(date.month)}-${_two(date.day)}';

  static String _two(int value) => value < 10 ? '0$value' : '$value';
}
