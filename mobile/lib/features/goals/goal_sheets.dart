import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/goal_mutations.dart';
import '../../core/goal_progress.dart';
import '../../core/goals.dart';
import '../../core/repeat.dart';
import '../../core/schema.dart';
import '../../core/tasks.dart';
import '../shared/ui.dart';
import '../today/task_sheet.dart';

/// 目标节点详情：进度、关联任务与节点管理入口（PRD FR-G4 ~ FR-G9）。
Future<void> showGoalDetailSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required String goalId,
  required Map<String, bool> expanded,
  required VoidCallback onExpandedChanged,
  required Future<void> Function(Snapshot next) onChanged,
}) {
  return showQingxuSheet<void>(
    context,
    builder: (BuildContext context) => GoalDetailSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      goalId: goalId,
      expanded: expanded,
      onExpandedChanged: onExpandedChanged,
      onChanged: onChanged,
    ),
  );
}

class GoalDetailSheet extends StatefulWidget {
  const GoalDetailSheet({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.goalId,
    required this.expanded,
    required this.onExpandedChanged,
    required this.onChanged,
    this.onClose,
  });

  final Snapshot snapshot;
  final String deviceId;
  final String goalId;
  final Map<String, bool> expanded;
  final VoidCallback onExpandedChanged;
  final Future<void> Function(Snapshot next) onChanged;

  /// 平板上详情以常驻栏承载时，关闭/收起改由宿主处理，不能 pop 路由。
  final VoidCallback? onClose;

  @override
  State<GoalDetailSheet> createState() => _GoalDetailSheetState();
}

class _GoalDetailSheetState extends State<GoalDetailSheet> {
  late Snapshot _snap = widget.snapshot;

  @override
  void didUpdateWidget(covariant GoalDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 平板常驻详情栏不会重建 State，宿主快照更新时同步一次。
    if (!identical(oldWidget.snapshot, widget.snapshot)) {
      _snap = widget.snapshot;
    }
  }

  DateTime get _weekStart {
    final DateTime now = DateTime.now();
    final DateTime day = DateTime(now.year, now.month, now.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  Future<void> _apply(Snapshot next) async {
    setState(() => _snap = next);
    await widget.onChanged(next);
  }

  void _expand(Iterable<String> ids) {
    for (final String id in ids) {
      widget.expanded[id] = true;
    }
    widget.onExpandedChanged();
  }

  void _close() {
    final VoidCallback? onClose = widget.onClose;
    if (onClose != null) {
      onClose();
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final GoalEntry? entry = locateGoal(_snap.records('goal'), widget.goalId);
    if (entry == null) return const SizedBox.shrink();

    final Map<String, dynamic> node = entry.node;
    final GoalProgress progress = GoalProgress(
      todos: _snap.records('todo'),
      weekStart: _weekStart,
    );
    final double? pct = progress.nodePct(node);
    final String mode = '${node['pMode'] ?? 'auto'}';
    final List<Map<String, dynamic>> tasks = tasksOf(
      _snap.records('todo'),
      widget.goalId,
    );
    final int doneCount = tasks
        .where(
          (Map<String, dynamic> task) =>
              !RepeatRule.isRepeating(task) && task['done'] == true,
        )
        .length;
    final String parentPath = entry.ancestors
        .map((Map<String, dynamic> item) => '${item['title'] ?? ''}')
        .where((String title) => title.isNotEmpty)
        .join(' / ');
    final String deadline = '${node['deadline'] ?? ''}';
    final String todayIso = isoOf(DateTime.now());

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SheetHead(
                    title: levelLabel(node['lv']),
                    subtitle: parentPath.isEmpty
                        ? '${node['title'] ?? ''} · 顶层方向'
                        : '${node['title'] ?? ''}\n$parentPath',
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: QingxuColors.screen,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: <Widget>[
                              Text(
                                pct == null ? '尚未拆解' : '${pct.round()}%',
                                style: TextStyle(
                                  fontSize: pct == null ? 12 : 24,
                                  fontWeight: pct == null
                                      ? FontWeight.w500
                                      : FontWeight.w600,
                                  color: pct == null
                                      ? QingxuColors.text3
                                      : QingxuColors.accent,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  '${_modeLabel(mode)}进度',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: QingxuColors.text3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (pct != null) ...<Widget>[
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: pct / 100,
                                minHeight: 5,
                                backgroundColor: QingxuColors.line,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  QingxuColors.accent,
                                ),
                              ),
                            ),
                          ],
                          if (deadline.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 9),
                            Text(
                              '预期完成时间 · $deadline',
                              style: TextStyle(
                                fontSize: 11,
                                color: QingxuColors.text3,
                              ),
                            ),
                          ],
                          const SizedBox(height: 11),
                          OutlinedButton(
                            onPressed: _openProgress,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: QingxuColors.text2,
                              side: BorderSide(color: QingxuColors.line),
                              visualDensity: VisualDensity.compact,
                              minimumSize: const Size(0, 34),
                            ),
                            child: const Text(
                              '调整进度',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (pct == null && tasks.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: OutlinedButton.icon(
                        onPressed: _addChild,
                        icon: const Icon(Icons.add, size: 15),
                        label: const Text(
                          '开始拆解',
                          style: TextStyle(fontSize: 12.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: QingxuColors.accent,
                          side: BorderSide(color: QingxuColors.line),
                          minimumSize: const Size.fromHeight(40),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Row(
                      children: <Widget>[
                        Text(
                          '关联任务',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: QingxuColors.text2,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${tasks.length} 项 · 已完成 $doneCount',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: QingxuColors.text3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
                    child: tasks.isEmpty
                        ? Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              '还没有关联任务',
                              style: TextStyle(
                                fontSize: 12,
                                color: QingxuColors.text3,
                              ),
                            ),
                          )
                        : Column(
                            children: <Widget>[
                              for (final Map<String, dynamic> task in tasks)
                                _GoalTaskRow(
                                  task: task,
                                  todayIso: todayIso,
                                  onToggle: () => _toggleTask(task),
                                  onOpen: () => _editTask(task),
                                ),
                            ],
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                    child: Column(
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: FilledButton(
                                onPressed: _addChild,
                                style: FilledButton.styleFrom(
                                  backgroundColor: QingxuColors.accent,
                                  minimumSize: const Size.fromHeight(40),
                                ),
                                child: const Text(
                                  '添加子目标',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _addTask,
                                style: _outlineStyle,
                                child: const Text(
                                  '添加关联任务',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _editNode,
                                style: _outlineStyle,
                                child: const Text(
                                  '编辑名称与时间',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _moveNode,
                                style: _outlineStyle,
                                child: const Text(
                                  '调整层级',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _archive,
                                style: _outlineStyle,
                                child: const Text(
                                  '归档',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _delete,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: QingxuColors.toneRed,
                                  side: BorderSide(color: QingxuColors.line),
                                  minimumSize: const Size.fromHeight(40),
                                ),
                                child: const Text(
                                  '删除',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  ButtonStyle get _outlineStyle => OutlinedButton.styleFrom(
    foregroundColor: QingxuColors.text2,
    side: BorderSide(color: QingxuColors.line),
    minimumSize: const Size.fromHeight(40),
  );

  String _modeLabel(String mode) {
    if (mode == 'manual') return '手动';
    if (mode == 'check') return '勾选';
    return '自动';
  }

  Future<void> _toggleTask(Map<String, dynamic> task) async {
    final String todayIso = isoOf(DateTime.now());
    final Snapshot next = _snap.copy();
    final Map<String, dynamic>? target = next
        .records('todo')
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (Map<String, dynamic>? item) =>
              item != null && idOf(item) == idOf(task),
          orElse: () => null,
        );
    if (target == null) return;
    if (!toggleTaskDone(target, todayIso)) {
      showToast(context, '这条循环任务今天不安排');
      return;
    }
    await _apply(next);
  }

  Future<void> _editTask(Map<String, dynamic> task) async {
    await showTaskSheet(
      context,
      snapshot: _snap,
      deviceId: widget.deviceId,
      initialDate: isoOf(DateTime.now()),
      onChanged: _apply,
      editing: task,
    );
  }

  Future<void> _addTask() async {
    // 原型在新建关联任务后收起弹层，让「尚未加入今日计划」提示可见（FR-G5）。
    final bool changed = await showTaskSheet(
      context,
      snapshot: _snap,
      deviceId: widget.deviceId,
      initialDate: isoOf(DateTime.now()),
      onChanged: _apply,
      presetGoalId: widget.goalId,
      presetSched: false,
    );
    if (!mounted || !changed) return;
    _close();
  }

  Future<void> _addChild() async {
    await showGoalForm(
      context,
      snapshot: _snap,
      deviceId: widget.deviceId,
      parentId: widget.goalId,
      onChanged: _apply,
      onExpand: _expand,
    );
  }

  Future<void> _editNode() async {
    final GoalEntry? entry = locateGoal(_snap.records('goal'), widget.goalId);
    if (entry == null) return;
    await showGoalForm(
      context,
      snapshot: _snap,
      deviceId: widget.deviceId,
      editing: entry.node,
      onChanged: _apply,
      onExpand: _expand,
    );
  }

  Future<void> _openProgress() async {
    await showGoalProgressSheet(
      context,
      snapshot: _snap,
      goalId: widget.goalId,
      onChanged: _apply,
    );
  }

  Future<void> _moveNode() async {
    // 原型在调整后收起弹层，让带「撤销」的提示可见（FR-G9）。
    final bool moved = await showMoveGoalSheet(
      context,
      snapshot: _snap,
      goalId: widget.goalId,
      expanded: widget.expanded,
      onExpandedChanged: widget.onExpandedChanged,
      onChanged: _apply,
    );
    if (!mounted || !moved) return;
    _close();
  }

  Future<void> _archive() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    await _apply(archiveGoal(_snap, widget.goalId));
    if (!mounted) return;
    _close();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已归档，可在已归档中恢复')));
  }

  Future<void> _delete() async {
    final GoalEntry? entry = locateGoal(_snap.records('goal'), widget.goalId);
    if (entry == null) return;
    final Set<String> ids = subtreeIds(entry.node).toSet();
    final List<Map<String, dynamic>> tasks = _snap
        .records('todo')
        .where(
          (Map<String, dynamic> task) =>
              ids.contains('${task['goalId'] ?? ''}'),
        )
        .toList();
    final int finished = tasks
        .where(
          (Map<String, dynamic> task) =>
              !RepeatRule.isRepeating(task) && task['done'] == true,
        )
        .length;
    final int nodeCount = ids.length;
    final bool ok = await confirmAction(
      context,
      title: '删除这个目标？',
      message:
          '将删除该节点及子树共 $nodeCount 个目标节点，挂在它们上面的 ${tasks.length} 个任务会一并删除（其中已完成 $finished 个），'
          '并会从其他设备同步移除。删除后父级进度会重新计算。',
      okText: '删除',
    );
    if (!ok || !mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    await _apply(deleteGoalTree(_snap, widget.goalId, src: widget.deviceId));
    if (!mounted) return;
    _close();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$nodeCount 个目标节点、${tasks.length} 个任务已删除'),
        ),
      );
  }
}

class _GoalTaskRow extends StatelessWidget {
  const _GoalTaskRow({
    required this.task,
    required this.todayIso,
    required this.onToggle,
    required this.onOpen,
  });

  final Map<String, dynamic> task;
  final String todayIso;
  final VoidCallback onToggle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final bool repeating = RepeatRule.isRepeating(task);
    final bool done = taskDone(task, todayIso);
    final bool paused = RepeatRule.repeatOf(task)?['paused'] == true;

    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: <Widget>[
            GestureDetector(
              onTap: onToggle,
              child: Icon(
                done ? Icons.check_circle : Icons.circle_outlined,
                size: 18,
                color: done ? QingxuColors.green : QingxuColors.text3,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                '${task['title'] ?? '未命名任务'}',
                style: TextStyle(
                  fontSize: 13,
                  color: done ? QingxuColors.text3 : QingxuColors.text,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (repeating)
              Pill(
                text: repText(task, todayIso),
                color: paused ? QingxuColors.text3 : QingxuColors.accent,
                background: paused
                    ? QingxuColors.screen
                    : QingxuColors.accentSoft,
              )
            else
              Pill(
                text: '${task['priority'] ?? 'P2'}',
                color: QingxuColors.text2,
                background: QingxuColors.screen,
              ),
          ],
        ),
      ),
    );
  }
}

/// 新建/编辑目标节点（PRD FR-G5 / FR-G6）。
Future<void> showGoalForm(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required Future<void> Function(Snapshot next) onChanged,
  required void Function(Iterable<String> ids) onExpand,
  String? parentId,
  Map<String, dynamic>? editing,
}) {
  return showFormLayer<void>(
    context,
    builder: (BuildContext context) => GoalFormSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      onChanged: onChanged,
      onExpand: onExpand,
      parentId: parentId,
      editing: editing,
    ),
  );
}

class GoalFormSheet extends StatefulWidget {
  const GoalFormSheet({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
    required this.onExpand,
    this.parentId,
    this.editing,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;
  final void Function(Iterable<String> ids) onExpand;
  final String? parentId;
  final Map<String, dynamic>? editing;

  @override
  State<GoalFormSheet> createState() => _GoalFormSheetState();
}

class _GoalFormSheetState extends State<GoalFormSheet> {
  late final TextEditingController _title;
  late final TextEditingController _deadline;
  late String _level;
  late final bool _isRoot;

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? editing = widget.editing;
    _isRoot = editing == null && widget.parentId == null;
    _title = TextEditingController(text: '${editing?['title'] ?? ''}');
    _deadline = TextEditingController(text: '${editing?['deadline'] ?? ''}');
    if (editing != null) {
      _level = '${editing['lv'] ?? 'goal'}';
    } else if (_isRoot) {
      _level = 'direction';
    } else {
      final GoalEntry? parent = locateGoal(
        widget.snapshot.records('goal'),
        widget.parentId!,
      );
      final int nextRank = (rankOfLevel(parent?.node['lv']) + 1).clamp(1, 3);
      _level = kGoalLevels[nextRank];
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _deadline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? editing = widget.editing;
    final GoalEntry? parent = widget.parentId == null
        ? null
        : locateGoal(widget.snapshot.records('goal'), widget.parentId!);
    final String subtitle = editing != null
        ? '${editing['title'] ?? '目标'}'
        : _isRoot
        ? '新的方向'
        : '挂在 ${parent?.node['title'] ?? '目标'} 下';

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetHead(
              title: editing != null ? '编辑目标' : (_isRoot ? '新增方向' : '添加子目标'),
              subtitle: subtitle,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('名称'),
                  TextField(
                    controller: _title,
                    decoration: _inputDecoration('要推进什么？'),
                  ),
                  if (!_isRoot && editing == null) ...<Widget>[
                    const SizedBox(height: 14),
                    const FieldLabel('层级'),
                    SegmentedChoice(
                      options: kChildLevels,
                      labels: const <String, String>{
                        'goal': '总目标',
                        'stage': '阶段目标',
                        'week': '子目标',
                      },
                      value: _level,
                      onChanged: (String value) =>
                          setState(() => _level = value),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '默认按父节点下一层，可以跳层；方向只能作为顶层创建。',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: QingxuColors.text3,
                      ),
                    ),
                  ],
                  if (_level != 'direction') ...<Widget>[
                    const SizedBox(height: 14),
                    const FieldLabel('预期完成时间', optional: true),
                    TextField(
                      controller: _deadline,
                      decoration: _inputDecoration('长期 / 半年内 / 本季度'),
                    ),
                  ],
                ],
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(context).pop(),
              onSave: _save,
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
      showToast(context, '请填写名称');
      return;
    }
    final Map<String, dynamic>? editing = widget.editing;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (editing != null) {
      final Snapshot next = updateGoalNode(
        widget.snapshot,
        idOf(editing),
        title: title,
        level: _level,
        deadline: _deadline.text.trim(),
      );
      await widget.onChanged(next);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('目标已更新')));
      return;
    }

    final ({Snapshot snapshot, String id}) result = addGoalNode(
      widget.snapshot,
      deviceId: widget.deviceId,
      parentId: widget.parentId,
      level: _level,
      title: title,
      deadline: _level == 'direction' ? '' : _deadline.text.trim(),
    );
    widget.onExpand(<String>[
      if (widget.parentId != null) widget.parentId!,
      if (result.id.isNotEmpty) result.id,
    ]);
    await widget.onChanged(result.snapshot);
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已创建「$title」')));
  }
}

/// 进度设置：自动 / 手动 / 勾选（PRD FR-G6、§4.5）。
Future<void> showGoalProgressSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String goalId,
  required Future<void> Function(Snapshot next) onChanged,
}) {
  return showQingxuSheet<void>(
    context,
    builder: (BuildContext context) => GoalProgressSheet(
      snapshot: snapshot,
      goalId: goalId,
      onChanged: onChanged,
    ),
  );
}

class GoalProgressSheet extends StatefulWidget {
  const GoalProgressSheet({
    super.key,
    required this.snapshot,
    required this.goalId,
    required this.onChanged,
  });

  final Snapshot snapshot;
  final String goalId;
  final Future<void> Function(Snapshot next) onChanged;

  @override
  State<GoalProgressSheet> createState() => _GoalProgressSheetState();
}

class _GoalProgressSheetState extends State<GoalProgressSheet> {
  late String _mode;
  late double _manual;
  late bool _done;

  @override
  void initState() {
    super.initState();
    final GoalEntry? entry = locateGoal(
      widget.snapshot.records('goal'),
      widget.goalId,
    );
    final Map<String, dynamic> node = entry?.node ?? <String, dynamic>{};
    _mode = '${node['pMode'] ?? 'auto'}';
    final GoalProgress progress = GoalProgress(
      todos: widget.snapshot.records('todo'),
      weekStart: _weekStartOf(),
    );
    final double? pct = entry == null ? null : progress.nodePct(node);
    _manual = _mode == 'manual'
        ? ((node['pManual'] is num ? node['pManual'] as num : 0)
              .round()
              .clamp(0, 100)
              .toDouble())
        : (pct ?? 0);
    _done = node['pDone'] == true;
  }

  DateTime _weekStartOf() {
    final DateTime now = DateTime.now();
    final DateTime day = DateTime(now.year, now.month, now.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  @override
  Widget build(BuildContext context) {
    final GoalEntry? entry = locateGoal(
      widget.snapshot.records('goal'),
      widget.goalId,
    );
    if (entry == null) return const SizedBox.shrink();
    final Map<String, dynamic> node = entry.node;
    final GoalProgress progress = GoalProgress(
      todos: widget.snapshot.records('todo'),
      weekStart: _weekStartOf(),
    );
    final double? autoPct = progress.nodePct(node);
    final bool switchingToManual =
        _mode == 'manual' && '${node['pMode'] ?? 'auto'}' != 'manual';
    final String hint = _mode == 'auto'
        ? '自动进度 = 关联任务完成率与直接子目标进度等权平均；没有可统计内容时显示「尚未拆解」。'
        : _mode == 'manual'
        ? '手动进度不参与自动计算。从自动切换到手动时，请确认下面的百分比。'
        : '勾选进度只有 0% 或 100%，适合开关型目标。';

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetHead(
              title: '进度设置',
              subtitle:
                  '${node['title'] ?? ''} · 当前为${_modeLabel('${node['pMode'] ?? 'auto'}')}进度',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('进度模式'),
                  SegmentedChoice(
                    options: const <String>['auto', 'manual', 'check'],
                    labels: const <String, String>{
                      'auto': '自动',
                      'manual': '手动',
                      'check': '勾选',
                    },
                    value: _mode,
                    onChanged: (String value) => setState(() => _mode = value),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    switchingToManual
                        ? '$hint 当前自动计算为 ${autoPct == null ? '尚未拆解' : '${autoPct.round()}%'}，请拖动确认。'
                        : hint,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.6,
                      color: switchingToManual
                          ? QingxuColors.toneRed
                          : QingxuColors.text3,
                    ),
                  ),
                  if (_mode == 'manual') ...<Widget>[
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: QingxuColors.accent,
                              thumbColor: QingxuColors.accent,
                              overlayColor: QingxuColors.accentSoft,
                            ),
                            child: Slider(
                              value: _manual.clamp(0, 100),
                              min: 0,
                              max: 100,
                              divisions: 100,
                              onChanged: (double value) =>
                                  setState(() => _manual = value),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text(
                            '${_manual.round()}%',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: QingxuColors.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_mode == 'check') ...<Widget>[
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '标记为已完成',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: QingxuColors.text,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                '开启后进度为 100%，关闭为 0%。',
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
                          value: _done,
                          onChanged: (bool value) =>
                              setState(() => _done = value),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(context).pop(),
              onSave: _save,
            ),
          ],
        ),
      ),
    );
  }

  String _modeLabel(String mode) {
    if (mode == 'manual') return '手动';
    if (mode == 'check') return '勾选';
    return '自动';
  }

  Future<void> _save() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    await widget.onChanged(
      setGoalProgress(
        widget.snapshot,
        widget.goalId,
        mode: _mode,
        manual: _manual.round(),
        done: _done,
      ),
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('进度设置已保存')));
  }
}

/// 层级调整：升级挂到最近合法祖先，降级由用户选择父节点（PRD FR-G9）。
/// 返回是否真的移动了节点。
Future<bool> showMoveGoalSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String goalId,
  required Map<String, bool> expanded,
  required VoidCallback onExpandedChanged,
  required Future<void> Function(Snapshot next) onChanged,
}) async {
  final bool? moved = await showFormLayer<bool>(
    context,
    builder: (BuildContext context) => MoveGoalSheet(
      snapshot: snapshot,
      goalId: goalId,
      expanded: expanded,
      onExpandedChanged: onExpandedChanged,
      onChanged: onChanged,
    ),
  );
  return moved == true;
}

class MoveGoalSheet extends StatefulWidget {
  const MoveGoalSheet({
    super.key,
    required this.snapshot,
    required this.goalId,
    required this.expanded,
    required this.onExpandedChanged,
    required this.onChanged,
  });

  final Snapshot snapshot;
  final String goalId;
  final Map<String, bool> expanded;
  final VoidCallback onExpandedChanged;
  final Future<void> Function(Snapshot next) onChanged;

  @override
  State<MoveGoalSheet> createState() => _MoveGoalSheetState();
}

class _MoveGoalSheetState extends State<MoveGoalSheet> {
  late String _level;
  String? _parentId;
  String _query = '';
  bool _saving = false;
  late final String _oldParentId;
  late final int _oldRank;

  @override
  void initState() {
    super.initState();
    final GoalEntry? entry = locateGoal(
      widget.snapshot.records('goal'),
      widget.goalId,
    );
    _level = '${entry?.node['lv'] ?? 'goal'}';
    _oldRank = rankOfLevel(_level);
    _oldParentId = entry?.parent == null ? '' : idOf(entry!.parent!);
    _parentId = _oldParentId.isEmpty ? null : _oldParentId;
  }

  @override
  Widget build(BuildContext context) {
    final GoalEntry? entry = locateGoal(
      widget.snapshot.records('goal'),
      widget.goalId,
    );
    if (entry == null) return const SizedBox.shrink();
    final Map<String, dynamic> node = entry.node;
    final int rank = rankOfLevel(_level);
    final List<({Map<String, dynamic> node, String path})> candidates =
        _candidates(entry, rank);
    final _ParentChoice choice = _resolveParent(entry, rank, candidates);
    final String title = '${node['title'] ?? ''}';
    final String currentPath = <String>[
      for (final Map<String, dynamic> ancestor in entry.ancestors)
        '${ancestor['title'] ?? ''}',
      title,
    ].where((String value) => value.isNotEmpty).join(' / ');
    final String newPath = rank == 0
        ? title
        : choice.parentId == null
        ? ''
        : '${goalPath(widget.snapshot.records('goal'), choice.parentId)} / $title';
    final String keyword = _query.trim();
    final List<({Map<String, dynamic> node, String path})> shown =
        keyword.isEmpty
        ? candidates
        : candidates
              .where(
                (({Map<String, dynamic> node, String path}) item) =>
                    '${item.node['title'] ?? ''}'.contains(keyword) ||
                    item.path.contains(keyword),
              )
              .toList();

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetHead(title: '调整层级', subtitle: '当前：$currentPath'),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('目标层级'),
                  SegmentedChoice(
                    options: kGoalLevels,
                    labels: const <String, String>{
                      'direction': '方向',
                      'goal': '总目标',
                      'stage': '阶段目标',
                      'week': '子目标',
                    },
                    value: _level,
                    onChanged: (String value) {
                      setState(() {
                        _level = value;
                        _query = '';
                        _parentId = rankOfLevel(value) == _oldRank
                            ? (_oldParentId.isEmpty ? null : _oldParentId)
                            : null;
                      });
                    },
                  ),
                  const SizedBox(height: 14),
                  if (rank == 0)
                    Text(
                      '调整为方向后，该节点会成为顶层方向，不再有父级。',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.6,
                        color: QingxuColors.text3,
                      ),
                    )
                  else if (choice.locked)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const FieldLabel('新的父级'),
                        SelectRow(
                          label: '挂到',
                          value: choice.parentId == null
                              ? '没有合法祖先'
                              : goalPath(
                                  widget.snapshot.records('goal'),
                                  choice.parentId,
                                ),
                          muted: choice.parentId == null,
                          onTap: () {},
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '升级时挂到最近的合法祖先，不跳级。',
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.6,
                            color: QingxuColors.text3,
                          ),
                        ),
                      ],
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const FieldLabel('新的父级'),
                        TextField(
                          decoration: InputDecoration(
                            hintText: '搜索父节点',
                            hintStyle: TextStyle(
                              fontSize: 13,
                              color: QingxuColors.text3,
                            ),
                            isDense: true,
                            filled: true,
                            fillColor: QingxuColors.surface,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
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
                              borderSide: BorderSide(
                                color: QingxuColors.accent,
                              ),
                            ),
                          ),
                          onChanged: (String value) =>
                              setState(() => _query = value),
                        ),
                        const SizedBox(height: 8),
                        if (shown.isEmpty)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              '没有符合条件的父节点',
                              style: TextStyle(
                                fontSize: 12,
                                color: QingxuColors.text3,
                              ),
                            ),
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 220),
                            child: ListView(
                              shrinkWrap: true,
                              children: <Widget>[
                                for (final ({
                                      Map<String, dynamic> node,
                                      String path,
                                    })
                                    item
                                    in shown)
                                  InkWell(
                                    onTap: () => setState(() {
                                      _parentId = idOf(item.node);
                                      _query = '';
                                    }),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            choice.parentId == idOf(item.node)
                                            ? QingxuColors.accentSoft
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          Expanded(
                                            child: Text(
                                              item.path,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                color: QingxuColors.text,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            levelLabel(item.node['lv']),
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: QingxuColors.text3,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  const SizedBox(height: 14),
                  const FieldLabel('调整后'),
                  SelectRow(
                    label: '路径',
                    value: newPath.isEmpty ? '暂无合法目标位置' : newPath,
                    muted: newPath.isEmpty,
                    onTap: () {},
                  ),
                ],
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(context).pop(),
              onSave: () => _save(entry),
              saveText: '保存调整',
            ),
          ],
        ),
      ),
    );
  }

  List<({Map<String, dynamic> node, String path})> _candidates(
    GoalEntry entry,
    int rank,
  ) {
    if (rank <= 0) return <({Map<String, dynamic> node, String path})>[];
    final Set<String> block = subtreeIds(entry.node).toSet();
    final List<({Map<String, dynamic> node, String path})> out =
        <({Map<String, dynamic> node, String path})>[];
    void walk(List<Map<String, dynamic>> list, List<String> path) {
      for (final Map<String, dynamic> node in list) {
        if (node['archived'] == true) continue;
        final List<String> nextPath = <String>[
          ...path,
          '${node['title'] ?? ''}',
        ];
        if (rankOfLevel(node['lv']) == rank - 1 &&
            !block.contains(idOf(node))) {
          out.add((node: node, path: nextPath.join(' / ')));
        }
        walk(goalChildren(node), nextPath);
      }
    }

    walk(widget.snapshot.records('goal'), <String>[]);
    return out;
  }

  _ParentChoice _resolveParent(
    GoalEntry entry,
    int rank,
    List<({Map<String, dynamic> node, String path})> candidates,
  ) {
    if (rank == 0) return const _ParentChoice(parentId: null, locked: true);
    if (rank < _oldRank) {
      for (int i = entry.ancestors.length - 1; i >= 0; i--) {
        if (rankOfLevel(entry.ancestors[i]['lv']) == rank - 1) {
          return _ParentChoice(
            parentId: idOf(entry.ancestors[i]),
            locked: true,
          );
        }
      }
      return const _ParentChoice(parentId: null, locked: true);
    }
    String? parentId = _parentId;
    if (parentId == null ||
        !candidates.any(
          (({Map<String, dynamic> node, String path}) item) =>
              idOf(item.node) == parentId,
        )) {
      parentId = candidates.isEmpty ? null : idOf(candidates.first.node);
    }
    return _ParentChoice(parentId: parentId, locked: false);
  }

  Future<void> _save(GoalEntry entry) async {
    if (_saving) return;
    final int rank = rankOfLevel(_level);
    final List<({Map<String, dynamic> node, String path})> candidates =
        _candidates(entry, rank);
    final _ParentChoice choice = _resolveParent(entry, rank, candidates);
    if (rank != 0 && choice.parentId == null) {
      showToast(context, '没有合法的父节点，保持原层级');
      return;
    }
    if (rank == _oldRank && (choice.parentId ?? '') == _oldParentId) {
      showToast(context, '层级没有变化');
      return;
    }
    _saving = true;
    final Snapshot before = widget.snapshot;
    final Map<String, bool> beforeExpanded = Map<String, bool>.of(
      widget.expanded,
    );
    final Snapshot next = moveGoalNode(
      widget.snapshot,
      id: widget.goalId,
      level: _level,
      parentId: choice.parentId,
    );
    if (identical(next, widget.snapshot)) {
      _saving = false;
      showToast(context, '这次调整没有改变位置');
      return;
    }

    final GoalEntry? moved = locateGoal(next.records('goal'), widget.goalId);
    final Set<String> expandIds = <String>{
      if (moved != null)
        for (final Map<String, dynamic> ancestor in moved.ancestors)
          idOf(ancestor),
      if (choice.parentId != null) choice.parentId!,
      widget.goalId,
    };
    for (final String id in expandIds) {
      widget.expanded[id] = true;
    }
    widget.onExpandedChanged();

    final String oldPath = <String>[
      for (final Map<String, dynamic> ancestor in entry.ancestors)
        '${ancestor['title'] ?? ''}',
      '${entry.node['title'] ?? ''}',
    ].where((String value) => value.isNotEmpty).join(' / ');
    final String newParentPath = choice.parentId == null
        ? '顶层'
        : goalPath(next.records('goal'), choice.parentId);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop(true);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已从「$oldPath」调整到「$newParentPath」'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              widget.expanded
                ..clear()
                ..addAll(beforeExpanded);
              widget.onExpandedChanged();
              widget.onChanged(before);
            },
          ),
        ),
      );
  }
}

class _ParentChoice {
  const _ParentChoice({required this.parentId, required this.locked});

  final String? parentId;
  final bool locked;
}

/// 已归档目标：只展示被归档的根节点，恢复即整棵子树恢复（FR-G7）。
Future<void> showArchivedGoalsSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required Future<void> Function(Snapshot next) onChanged,
}) {
  return showFormLayer<void>(
    context,
    builder: (BuildContext context) => ArchivedGoalsSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      onChanged: onChanged,
    ),
  );
}

class ArchivedGoalsSheet extends StatefulWidget {
  const ArchivedGoalsSheet({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;

  @override
  State<ArchivedGoalsSheet> createState() => _ArchivedGoalsSheetState();
}

class _ArchivedGoalsSheetState extends State<ArchivedGoalsSheet> {
  late Snapshot _snap = widget.snapshot;

  @override
  Widget build(BuildContext context) {
    final List<({Map<String, dynamic> node, String path})> list = archivedGoals(
      _snap.records('goal'),
    );
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SheetHead(title: '已归档', subtitle: '${list.length} 个节点'),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
              children: <Widget>[
                if (list.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '还没有归档的目标',
                      style: TextStyle(fontSize: 12, color: QingxuColors.text3),
                    ),
                  ),
                for (final ({Map<String, dynamic> node, String path}) item
                    in list)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    decoration: BoxDecoration(
                      color: QingxuColors.screen,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${item.node['title'] ?? ''}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: QingxuColors.text,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${item.path.isEmpty ? '顶层' : item.path} · ${levelLabel(item.node['lv'])}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: QingxuColors.text3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            final ScaffoldMessengerState messenger =
                                ScaffoldMessenger.of(context);
                            setState(() {
                              _snap = restoreGoal(_snap, idOf(item.node));
                            });
                            await widget.onChanged(_snap);
                            if (!mounted) return;
                            messenger
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                const SnackBar(content: Text('已恢复')),
                              );
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: QingxuColors.accent,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text(
                            '恢复',
                            style: TextStyle(fontSize: 12),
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
    );
  }
}
