import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/goals.dart';
import '../../core/repeat.dart';
import '../../core/schema.dart';
import '../../core/tasks.dart';
import '../shared/ui.dart';
import 'calendar_view.dart';
import 'schedule_sheet.dart';
import 'task_sheet.dart';

/// 从首页日格弹层跳到今日计划的定位请求；seq 用于区分重复的同一请求。
class TodayNavRequest {
  const TodayNavRequest({
    required this.seq,
    required this.iso,
    required this.kind,
    this.id = '',
  });

  final int seq;
  final String iso;
  final String kind;
  final String id;
}

/// 今日计划：按日期展示当天任务，提供任务增删改与日历入口（PRD §5.1）。
class TodayPage extends StatefulWidget {
  const TodayPage({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
    this.request,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;
  final TodayNavRequest? request;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  late String _viewDate = isoOf(DateTime.now());
  bool _showCalendar = false;

  @override
  void didUpdateWidget(covariant TodayPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final TodayNavRequest? request = widget.request;
    if (request == null || request.seq == oldWidget.request?.seq) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _applyNavRequest(request);
    });
  }

  /// 首页日格弹层选中某条记录后的定位：切到该日期并打开对应弹层。
  Future<void> _applyNavRequest(TodayNavRequest request) async {
    setState(() {
      _viewDate = request.iso;
      _showCalendar = false;
    });
    switch (request.kind) {
      case 'task':
        await _openTaskById(request.id);
      case 'schedule':
        await _openScheduleById(request.id);
      case 'addSchedule':
        await _addSchedule(request.iso);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String todayIso = isoOf(DateTime.now());
    if (_showCalendar) {
      return SafeArea(
        bottom: false,
        child: CalendarView(
          snapshot: widget.snapshot,
          initialDate: _viewDate,
          onClose: () => setState(() => _showCalendar = false),
          onOpenTask: _openTaskById,
          onOpenSchedule: _openScheduleById,
          onAddSchedule: (String iso) => _addSchedule(iso),
        ),
      );
    }

    final List<Map<String, dynamic>> tasks = planTasksForList(
      widget.snapshot.records('todo'),
      _viewDate,
      todayIso,
    );
    final int done = tasks
        .where((Map<String, dynamic> task) => taskDone(task, _viewDate))
        .length;
    final bool isToday = _viewDate == todayIso;
    final DateTime date = DateTime.tryParse(_viewDate) ?? DateTime.now();
    final String meta =
        '${formatMonthDay(_viewDate)} 周${kWeekdayShort[date.weekday % 7]}'
        '${isToday ? ' · 今天' : ''}'
        '${tasks.isNotEmpty ? ' · 已完成 $done / ${tasks.length}' : ''}';

    return SafeArea(
      bottom: false,
      child: Column(
        children: <Widget>[
          PageHeader(
            title: '今日计划',
            subtitle: meta,
            actions: <Widget>[
              CircleAction(
                icon: Icons.calendar_month_outlined,
                tooltip: '日历排期',
                onTap: () => setState(() => _showCalendar = true),
              ),
              const SizedBox(width: 8),
              CircleAction(
                icon: Icons.add,
                filled: true,
                tooltip: '新建任务',
                onTap: _addTask,
              ),
            ],
          ),
          if (!isToday)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _viewDate = todayIso),
                  icon: const Icon(Icons.chevron_left, size: 14),
                  label: const Text('回到今天'),
                  style: TextButton.styleFrom(
                    foregroundColor: QingxuColors.text3,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                ),
              ),
            ),
          Expanded(
            child: tasks.isEmpty
                ? ListView(
                    children: <Widget>[
                      EmptyState(
                        icon: Icons.today_outlined,
                        title: '今天没有安排',
                        description: '新建一条任务，或从目标树里安排一条执行任务进来。',
                        actionText: '新建任务',
                        onAction: _addTask,
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
                    children: <Widget>[
                      QingxuCard(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: <Widget>[
                            for (int i = 0; i < tasks.length; i++) ...<Widget>[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  indent: 14,
                                  endIndent: 14,
                                  color: QingxuColors.line,
                                ),
                              _TaskRow(
                                task: tasks[i],
                                iso: _viewDate,
                                todayIso: todayIso,
                                goalTitle: goalPath(
                                  widget.snapshot.records('goal'),
                                  tasks[i]['goalId'],
                                ),
                                onToggle: () => _toggle(tasks[i]),
                                onOpen: () => _editTask(tasks[i]),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _addTask() async {
    await showTaskSheet(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      initialDate: _viewDate,
      onChanged: widget.onChanged,
    );
  }

  Future<void> _editTask(Map<String, dynamic> task) async {
    await showTaskSheet(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      initialDate: _viewDate,
      onChanged: widget.onChanged,
      editing: task,
    );
  }

  Future<void> _toggle(Map<String, dynamic> task) async {
    final Snapshot next = widget.snapshot.copy();
    final Map<String, dynamic>? target = next
        .records('todo')
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (Map<String, dynamic>? item) =>
              item != null && idOf(item) == idOf(task),
          orElse: () => null,
        );
    if (target == null) return;
    if (!toggleTaskDone(target, _viewDate)) {
      showToast(context, '这条循环任务今天不安排');
      return;
    }
    await widget.onChanged(next);
  }

  Future<void> _openTaskById(String id) async {
    final Map<String, dynamic>? task = widget.snapshot
        .records('todo')
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (Map<String, dynamic>? item) => item != null && idOf(item) == id,
          orElse: () => null,
        );
    if (task == null) return;
    await _editTask(task);
  }

  Future<void> _openScheduleById(String id) async {
    final Map<String, dynamic>? item = widget.snapshot
        .records('schedule')
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (Map<String, dynamic>? value) => value != null && idOf(value) == id,
          orElse: () => null,
        );
    if (item == null) return;
    await showScheduleSheet(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      presetDate: _viewDate,
      onChanged: widget.onChanged,
      editing: item,
    );
  }

  Future<void> _addSchedule(String iso) async {
    await showScheduleSheet(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      presetDate: iso,
      onChanged: widget.onChanged,
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.iso,
    required this.todayIso,
    required this.goalTitle,
    required this.onToggle,
    required this.onOpen,
  });

  final Map<String, dynamic> task;
  final String iso;
  final String todayIso;
  final String goalTitle;
  final VoidCallback onToggle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final bool done = taskDone(task, iso);
    final bool repeating = RepeatRule.isRepeating(task);
    final String group = '${task['group'] ?? '工作'}';
    final bool paused = RepeatRule.repeatOf(task)?['paused'] == true;

    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            GestureDetector(
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  done ? Icons.check_circle : Icons.circle_outlined,
                  size: 19,
                  color: done ? QingxuColors.green : QingxuColors.text3,
                ),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${task['title'] ?? '未命名任务'}',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: done ? QingxuColors.text3 : QingxuColors.text,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Pill(
                        text: '${task['priority'] ?? 'P2'}',
                        color: QingxuColors.text2,
                        background: QingxuColors.screen,
                      ),
                      Pill(
                        text: group,
                        color: groupColor(group),
                        background: groupTint(group),
                      ),
                      if (goalTitle.isNotEmpty)
                        Pill(
                          text: goalTitle,
                          color: QingxuColors.accent,
                          background: QingxuColors.accentSoft,
                        )
                      else
                        const Pill(text: '临时'),
                      if (repeating)
                        Pill(
                          text: repText(task, todayIso),
                          icon: Icons.schedule,
                          color: paused
                              ? QingxuColors.text3
                              : QingxuColors.accent,
                          background: paused
                              ? QingxuColors.screen
                              : QingxuColors.accentSoft,
                        ),
                    ],
                  ),
                  if (repeating) ...<Widget>[
                    const SizedBox(height: 7),
                    _WeekDots(task: task, todayIso: todayIso),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 4),
            Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.edit_outlined,
                size: 15,
                color: QingxuColors.text3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 循环任务本周打卡圆点，同桌面端 `weekDots`。
class _WeekDots extends StatelessWidget {
  const _WeekDots({required this.task, required this.todayIso});

  final Map<String, dynamic> task;
  final String todayIso;

  @override
  Widget build(BuildContext context) {
    final DateTime today = DateTime.tryParse(todayIso) ?? DateTime.now();
    final DateTime monday = today.subtract(Duration(days: today.weekday - 1));
    final List<DateTime> days = <DateTime>[
      for (int i = 0; i < 7; i++) monday.add(Duration(days: i)),
    ];
    final Object? doneOn = task['doneOn'];
    int total = 0;
    int done = 0;
    for (final DateTime day in days) {
      if (!RepeatRule.activeOn(task, day)) continue;
      total++;
      final String iso = isoOf(day);
      if (doneOn is List && doneOn.any((Object? value) => '$value' == iso)) {
        done++;
      }
    }

    return Row(
      children: <Widget>[
        for (int i = 0; i < 7; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 4),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _dotColor(days[i]),
            ),
          ),
        ],
        const SizedBox(width: 7),
        Text(
          '$done/$total',
          style: TextStyle(fontSize: 9.5, color: QingxuColors.text3),
        ),
      ],
    );
  }

  Color _dotColor(DateTime day) {
    final Object? doneOn = task['doneOn'];
    final String iso = isoOf(day);
    final bool isDone =
        doneOn is List && doneOn.any((Object? value) => '$value' == iso);
    if (isDone) return QingxuColors.green;
    if (RepeatRule.activeOn(task, day)) return QingxuColors.accentSoft;
    return QingxuColors.line;
  }
}
