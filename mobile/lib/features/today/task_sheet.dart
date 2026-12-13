import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/goals.dart';
import '../../core/records.dart';
import '../../core/repeat.dart';
import '../../core/schema.dart';
import '../shared/ui.dart';
import 'goal_picker.dart';

/// 新建/编辑任务（PRD FR-T4 ~ FR-T6、FR-T9）。
Future<bool> showTaskSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required String initialDate,
  required Future<void> Function(Snapshot next) onChanged,
  Map<String, dynamic>? editing,
  String? presetGoalId,
  bool? presetSched,
}) async {
  final bool? changed = await showQingxuSheet<bool>(
    context,
    builder: (BuildContext context) => TaskSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      initialDate: initialDate,
      onChanged: onChanged,
      editing: editing,
      presetGoalId: presetGoalId,
      presetSched: presetSched,
    ),
  );
  return changed == true;
}

class TaskSheet extends StatefulWidget {
  const TaskSheet({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.initialDate,
    required this.onChanged,
    this.editing,
    this.presetGoalId,
    this.presetSched,
  });

  final Snapshot snapshot;
  final String deviceId;
  final String initialDate;
  final Future<void> Function(Snapshot next) onChanged;
  final Map<String, dynamic>? editing;
  final String? presetGoalId;
  final bool? presetSched;

  @override
  State<TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<TaskSheet> {
  late final TextEditingController _title;
  late final TextEditingController _note;
  late String _priority;
  late String _group;
  late String _date;
  late String _goalId;
  late bool _sched;
  late String _repeatKind;
  late List<int> _repeatDays;
  late String _until;
  late bool _paused;
  String _repeatStart = '';

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? editing = widget.editing;
    _title = TextEditingController(text: '${editing?['title'] ?? ''}');
    _note = TextEditingController(text: '${editing?['note'] ?? ''}');
    _priority = '${editing?['priority'] ?? 'P1'}';
    _group = '${editing?['group'] ?? '工作'}';
    _date = '${editing?['date'] ?? widget.initialDate}';
    _goalId = '${editing?['goalId'] ?? widget.presetGoalId ?? ''}';
    _sched = editing != null
        ? editing['sched'] != false
        : (widget.presetSched ?? true);
    final Map<dynamic, dynamic>? repeat = editing == null
        ? null
        : RepeatRule.repeatOf(editing);
    _repeatKind = '${repeat?['kind'] ?? 'none'}';
    _repeatDays = <int>[
      if (repeat?['days'] is List)
        for (final Object? day in repeat!['days'] as List)
          if (int.tryParse('$day') != null) int.parse('$day'),
    ];
    if (_repeatKind == 'custom' && _repeatDays.isEmpty) {
      _repeatDays = <int>[1, 2, 3, 4, 5];
    }
    _until = '${repeat?['until'] ?? ''}';
    _paused = repeat?['paused'] == true;
    _repeatStart = '${repeat?['start'] ?? ''}';
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool editing = widget.editing != null;
    final String goalPathText = _goalId.isEmpty
        ? ''
        : goalPath(widget.snapshot.records('goal'), _goalId);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetHead(
              title: editing ? '编辑任务' : '新建任务',
              subtitle: editing
                  ? '${widget.editing!['title'] ?? '未命名任务'}'
                  : '添加到今日计划',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('标题'),
                  TextField(
                    controller: _title,
                    decoration: _inputDecoration('要做什么？'),
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('优先级'),
                  SegmentedChoice(
                    options: const <String>['P0', 'P1', 'P2'],
                    value: _priority,
                    onChanged: (String value) =>
                        setState(() => _priority = value),
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('分类'),
                  SegmentedChoice(
                    options: kGroups,
                    value: _group,
                    onChanged: (String value) => setState(() => _group = value),
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('日期'),
                  SelectRow(
                    label: '日期',
                    value: formatMonthDay(_date),
                    onTap: () async {
                      final String? picked = await pickIsoDate(
                        context,
                        initial: _date,
                      );
                      if (picked != null) setState(() => _date = picked);
                    },
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('备注', optional: true),
                  TextField(
                    controller: _note,
                    minLines: 2,
                    maxLines: 4,
                    decoration: _inputDecoration('补充说明'),
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('关联目标', optional: true),
                  SelectRow(
                    label: '目标',
                    value: goalPathText.isEmpty ? '未关联' : goalPathText,
                    muted: goalPathText.isEmpty,
                    onTap: () async {
                      final String? picked = await showGoalPicker(
                        context,
                        snapshot: widget.snapshot,
                        current: _goalId,
                      );
                      if (picked == null) return;
                      setState(() {
                        _goalId = picked;
                        if (_goalId.isEmpty) _sched = true;
                      });
                    },
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('循环规则'),
                  SegmentedChoice(
                    options: const <String>[
                      'none',
                      'daily',
                      'weekday',
                      'custom',
                    ],
                    labels: const <String, String>{
                      'none': '不循环',
                      'daily': '每天',
                      'weekday': '工作日',
                      'custom': '自定义',
                    },
                    value: _repeatKind,
                    onChanged: (String value) {
                      setState(() {
                        _repeatKind = value;
                        if (value != 'custom') {
                          _repeatDays = <int>[];
                        } else if (_repeatDays.isEmpty) {
                          _repeatDays = <int>[1, 2, 3, 4, 5];
                        }
                      });
                    },
                  ),
                  if (_repeatKind == 'custom') ...<Widget>[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        for (int i = 0; i < 7; i++)
                          ChipChoice(
                            text:
                                '周${const <String>['日', '一', '二', '三', '四', '五', '六'][i]}',
                            selected: _repeatDays.contains(i),
                            onTap: () {
                              setState(() {
                                if (_repeatDays.contains(i)) {
                                  _repeatDays.remove(i);
                                } else {
                                  _repeatDays.add(i);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                  ],
                  if (_repeatKind != 'none') ...<Widget>[
                    const SizedBox(height: 14),
                    const FieldLabel('结束日期', optional: true),
                    SelectRow(
                      label: '结束日期',
                      value: _until.isEmpty ? '不设置' : formatMonthDay(_until),
                      muted: _until.isEmpty,
                      onTap: () async {
                        final String? picked = await pickIsoDate(
                          context,
                          initial: _until.isEmpty ? _date : _until,
                        );
                        if (picked != null) setState(() => _until = picked);
                      },
                    ),
                    const SizedBox(height: 10),
                    _SwitchRow(
                      title: '暂停循环',
                      subtitle: '暂停后不再出现在今日计划，历史打卡保留，可随时恢复。',
                      value: _paused,
                      onChanged: (bool value) =>
                          setState(() => _paused = value),
                    ),
                  ],
                  if (_goalId.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    _SwitchRow(
                      title: '显示在今日计划',
                      subtitle: '关闭只是移出今日计划，任务仍保留在目标树，也不影响目标进度。',
                      value: _sched,
                      onChanged: (bool value) => setState(() => _sched = value),
                    ),
                  ],
                ],
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(context).pop(false),
              onSave: _save,
              onDelete: editing ? _delete : null,
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(fontSize: 13, color: QingxuColors.text3),
      isDense: true,
      filled: true,
      fillColor: QingxuColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: QingxuColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: QingxuColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: QingxuColors.accent),
      ),
    );
  }

  Future<void> _save() async {
    final String title = _title.text.trim();
    if (title.isEmpty) {
      showToast(context, '请填写任务标题');
      return;
    }
    final Map<String, dynamic> repeat = <String, dynamic>{
      'kind': _repeatKind,
      'days': _repeatKind == 'custom'
          ? (<int>[..._repeatDays]..sort())
          : <int>[],
      'until': _repeatKind == 'none' ? '' : _until,
      'paused': _repeatKind == 'none' ? false : _paused,
      'start': _repeatKind == 'none'
          ? ''
          : (_repeatStart.isNotEmpty ? _repeatStart : _date),
    };

    final Snapshot next = widget.snapshot.copy();
    final bool editing = widget.editing != null;
    if (editing) {
      final Map<String, dynamic>? target = next
          .records('todo')
          .cast<Map<String, dynamic>?>()
          .firstWhere(
            (Map<String, dynamic>? item) =>
                item != null && idOf(item) == idOf(widget.editing!),
            orElse: () => null,
          );
      if (target == null) {
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      target['title'] = title;
      target['priority'] = _priority;
      target['group'] = _group;
      target['date'] = _date;
      target['note'] = _note.text;
      target['goalId'] = _goalId;
      target['repeat'] = repeat;
      target['sched'] = _goalId.isNotEmpty ? _sched : true;
      target['updatedAt'] = nowIso();
      await widget.onChanged(next);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      return;
    }

    final Map<String, dynamic> record = RecordFactory(deviceId: widget.deviceId)
        .create('todo', <String, dynamic>{
          'title': title,
          'done': false,
          'priority': _priority,
          'group': _group,
          'note': _note.text,
          'date': _date,
          'goalId': _goalId,
          'repeat': repeat,
          'sched': _goalId.isNotEmpty ? _sched : true,
          'doneOn': <String>[],
        }, existingIds: allIds(next));
    next.records('todo').add(record);
    await widget.onChanged(next);
    if (!mounted) return;
    final bool unscheduled = _goalId.isNotEmpty && !_sched;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(true);
    if (unscheduled) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('任务已创建，尚未加入今日计划'),
            action: SnackBarAction(
              label: '加入今日计划',
              onPressed: () {
                final Snapshot after = next.copy();
                final Map<String, dynamic>? created = after
                    .records('todo')
                    .cast<Map<String, dynamic>?>()
                    .firstWhere(
                      (Map<String, dynamic>? item) =>
                          item != null && idOf(item) == idOf(record),
                      orElse: () => null,
                    );
                if (created == null) return;
                created['sched'] = true;
                created['updatedAt'] = nowIso();
                widget.onChanged(after);
              },
            ),
          ),
        );
    }
  }

  Future<void> _delete() async {
    final Map<String, dynamic> editing = widget.editing!;
    final bool ok = await confirmAction(
      context,
      title: '删除这条任务？',
      message: '「${editing['title'] ?? '未命名任务'}」将被删除；若它关联了目标，目标进度会重新计算。',
      okText: '删除',
    );
    if (!ok || !mounted) return;
    final Snapshot next = deleteFromSnapshot(
      widget.snapshot,
      'todo',
      idOf(editing),
    );
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: QingxuColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: QingxuColors.text3,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: QingxuColors.accent,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
