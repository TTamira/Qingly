import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/repeat.dart';
import '../../core/schema.dart';
import '../../core/tasks.dart';
import '../shared/ui.dart';

/// 今日计划内的完整月视图（PRD §3.4 / FR-C），不做缩略日历。
class CalendarView extends StatefulWidget {
  const CalendarView({
    super.key,
    required this.snapshot,
    required this.initialDate,
    required this.onClose,
    required this.onOpenTask,
    required this.onOpenSchedule,
    required this.onAddSchedule,
  });

  final Snapshot snapshot;
  final String initialDate;
  final VoidCallback onClose;
  final ValueChanged<String> onOpenTask;
  final ValueChanged<String> onOpenSchedule;
  final ValueChanged<String> onAddSchedule;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  late DateTime _cursor;
  late String _selected;

  @override
  void initState() {
    super.initState();
    final DateTime initial =
        DateTime.tryParse(widget.initialDate) ?? DateTime.now();
    _cursor = DateTime(initial.year, initial.month);
    _selected = widget.initialDate;
  }

  @override
  Widget build(BuildContext context) {
    final DateTime first = DateTime(_cursor.year, _cursor.month);
    // 周起始周一：周日 getDay()=0 → 索引 6，与桌面端 (getDay()+6)%7 一致。
    final int startDow = (first.weekday + 6) % 7;
    final String todayIso = isoOf(DateTime.now());

    return Column(
      children: <Widget>[
        PageHeader(
          title: '日历排期',
          showBack: true,
          onBack: widget.onClose,
          actions: <Widget>[
            CircleAction(
              icon: Icons.add,
              filled: true,
              onTap: () => widget.onAddSchedule(_selected),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
            children: <Widget>[
              Row(
                children: <Widget>[
                  IconButton(
                    onPressed: () => _shiftMonth(-1),
                    icon: const Icon(Icons.chevron_left, size: 20),
                    color: QingxuColors.text2,
                  ),
                  Expanded(
                    child: Text(
                      '${_cursor.year}年${_cursor.month}月',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: QingxuColors.text,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => _shiftMonth(1),
                    icon: const Icon(Icons.chevron_right, size: 20),
                    color: QingxuColors.text2,
                  ),
                  GestureDetector(
                    onTap: () {
                      final DateTime now = DateTime.now();
                      setState(() {
                        _cursor = DateTime(now.year, now.month);
                        _selected = isoOf(now);
                      });
                    },
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Text(
                        '回到今天',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: QingxuColors.accent,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  for (final String label in const <String>[
                    '一',
                    '二',
                    '三',
                    '四',
                    '五',
                    '六',
                    '日',
                  ])
                    Expanded(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: QingxuColors.text3,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  childAspectRatio: 0.74,
                  mainAxisSpacing: 3,
                  crossAxisSpacing: 3,
                ),
                itemCount: 42,
                itemBuilder: (BuildContext context, int index) {
                  final DateTime date = first.add(
                    Duration(days: index - startDow),
                  );
                  final String iso = isoOf(date);
                  final bool outside = date.month != _cursor.month;
                  final List<Map<String, dynamic>> list = schedulesOn(
                    widget.snapshot,
                    iso,
                  );
                  final String group = topGroup(list);
                  final Map<String, dynamic>? highlight = group.isEmpty
                      ? null
                      : list.firstWhere(
                          (Map<String, dynamic> item) =>
                              '${item['group'] ?? '其他'}' == group,
                          orElse: () => list.first,
                        );
                  final bool isToday = iso == todayIso;
                  final bool selected = iso == _selected;
                  return _cell(
                    date: date,
                    iso: iso,
                    outside: outside,
                    isToday: isToday,
                    selected: selected,
                    group: group,
                    highlight: highlight,
                    count: list.length,
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                '点击日期查看当天全部任务与排期',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: QingxuColors.text3),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cell({
    required DateTime date,
    required String iso,
    required bool outside,
    required bool isToday,
    required bool selected,
    required String group,
    required Map<String, dynamic>? highlight,
    required int count,
  }) {
    final Color color = group.isEmpty ? QingxuColors.surface : groupTint(group);
    return GestureDetector(
      onTap: () async {
        setState(() => _selected = iso);
        final DayAction? action = await showDaySheet(
          context,
          snapshot: widget.snapshot,
          iso: iso,
          fromCalendar: true,
        );
        if (!mounted || action == null) return;
        if (action.type == 'task') widget.onOpenTask(action.id);
        if (action.type == 'schedule') widget.onOpenSchedule(action.id);
        if (action.type == 'addSchedule') widget.onAddSchedule(iso);
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 3, 4, 2),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected
                ? QingxuColors.accent
                : isToday
                ? QingxuColors.accent.withValues(alpha: 0.45)
                : Colors.transparent,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '${date.day}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
                color: outside
                    ? QingxuColors.text3.withValues(alpha: 0.5)
                    : isToday
                    ? QingxuColors.accent
                    : QingxuColors.text2,
              ),
            ),
            const Spacer(),
            if (highlight != null)
              Text(
                '${highlight['title'] ?? '排期'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 8.5, color: groupColor(group)),
              ),
            if (count > 1)
              Text(
                '+${count - 1}',
                style: TextStyle(fontSize: 8, color: QingxuColors.text3),
              ),
          ],
        ),
      ),
    );
  }

  void _shiftMonth(int delta) {
    setState(() {
      _cursor = DateTime(_cursor.year, _cursor.month + delta);
    });
  }
}

class DayAction {
  const DayAction(this.type, [this.id = '']);

  final String type;
  final String id;
}

/// 点击日期的弹层：展示当天全部任务与排期（PRD FR-C11）。
Future<DayAction?> showDaySheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String iso,
  bool fromCalendar = false,
}) {
  final String todayIso = isoOf(DateTime.now());
  final List<Map<String, dynamic>> tasks = planTasksForList(
    snapshot.records('todo'),
    iso,
    todayIso,
  );
  final List<Map<String, dynamic>> schedules = schedulesOn(snapshot, iso);
  final DateTime date = DateTime.tryParse(iso) ?? DateTime.now();

  return showQingxuSheet<DayAction>(
    context,
    builder: (BuildContext sheetContext) {
      return SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 20),
          children: <Widget>[
            SheetHead(
              title: fromCalendar ? '日历排期' : '本周日历',
              subtitle:
                  '${formatMonthDay(iso)} 周${kWeekdayShort[date.weekday % 7]}',
            ),
            const _SectionLabel('任务'),
            if (tasks.isEmpty)
              const _SheetNote('这天没有任务')
            else
              for (final Map<String, dynamic> task in tasks)
                _SheetRow(
                  leading: Icon(
                    taskDone(task, iso)
                        ? Icons.check_circle
                        : Icons.circle_outlined,
                    size: 16,
                    color: taskDone(task, iso)
                        ? QingxuColors.green
                        : QingxuColors.text3,
                  ),
                  title: '${task['title'] ?? '未命名任务'}',
                  meta: <String>[
                    '${task['priority'] ?? 'P2'}',
                    '${task['group'] ?? '工作'}',
                  ],
                  onTap: () =>
                      Navigator.of(sheetContext)
                          .pop(DayAction('task', idOf(task))),
                ),
            const _SectionLabel('排期'),
            if (schedules.isEmpty)
              const _SheetNote('这天没有排期')
            else
              for (final Map<String, dynamic> item in schedules)
                _SheetRow(
                  leading: Container(
                    width: 3,
                    height: 26,
                    decoration: BoxDecoration(
                      color: groupColor('${item['group'] ?? '其他'}'),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  title: '${item['title'] ?? '未命名排期'}',
                  meta: <String>[
                    '${item['group'] ?? '其他'}',
                    scheduleRange(item),
                  ],
                  onTap: () =>
                      Navigator.of(sheetContext)
                          .pop(DayAction('schedule', idOf(item))),
                ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: OutlinedButton.icon(
                onPressed: () =>
                    Navigator.of(sheetContext)
                        .pop(const DayAction('addSchedule')),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('新增排期'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: QingxuColors.text2,
                  side: BorderSide(color: QingxuColors.line),
                  minimumSize: const Size.fromHeight(40),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: QingxuColors.text2,
        ),
      ),
    );
  }
}

class _SheetNote extends StatelessWidget {
  const _SheetNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: QingxuColors.text3),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.leading,
    required this.title,
    required this.meta,
    required this.onTap,
  });

  final Widget leading;
  final String title;
  final List<String> meta;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        child: Row(
          children: <Widget>[
            leading,
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: QingxuColors.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta.join(' · '),
                    style: TextStyle(fontSize: 10.5, color: QingxuColors.text3),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: QingxuColors.text3),
          ],
        ),
      ),
    );
  }
}

/// 当天全部排期；跨天记录覆盖 from..to，兼容旧 `date` 字段（PRD FR-C6）。
List<Map<String, dynamic>> schedulesOn(Snapshot snapshot, String iso) {
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
  for (final Map<String, dynamic> item in snapshot.records('schedule')) {
    final String from = '${item['from'] ?? item['date'] ?? ''}';
    final String to = '${item['to'] ?? item['date'] ?? item['from'] ?? ''}';
    if (from.isEmpty) continue;
    if (iso.compareTo(from) >= 0 && iso.compareTo(to) <= 0) out.add(item);
  }
  return out;
}

/// 整格颜色按类型优先级取最高一种：工作 > 生活 > 学习 > 其他（PRD FR-C2）。
String topGroup(List<Map<String, dynamic>> schedules) {
  const List<String> order = <String>['工作', '生活', '学习', '其他'];
  for (final String group in order) {
    if (schedules.any(
      (Map<String, dynamic> item) => '${item['group'] ?? '其他'}' == group,
    )) {
      return group;
    }
  }
  return '';
}

String scheduleRange(Map<String, dynamic> item) {
  final String from = '${item['from'] ?? item['date'] ?? ''}';
  final String to = '${item['to'] ?? item['date'] ?? item['from'] ?? ''}';
  if (from.isEmpty) return '';
  if (to.isEmpty || from == to) return formatMonthDay(from);
  return '${formatMonthDay(from)} – ${formatMonthDay(to)}';
}

String weekdayLabel(String iso) {
  final DateTime? date = RepeatRule.parseDate(iso);
  if (date == null) return '';
  return kWeekdayShort[date.weekday % 7];
}
