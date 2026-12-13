import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/goal_mutations.dart';
import '../../core/goal_progress.dart';
import '../../core/goals.dart';
import '../../core/schema.dart';
import '../shared/ui.dart';
import 'goal_sheets.dart';

/// 目标拆解：缩进树、进度展示、节点管理与归档入口（PRD §5.3 FR-G1 ~ FR-G3）。
///
/// 手机为单栏 + 底部弹层；平板为常驻目标树 + 右侧详情栏（PRD §3.6）。
class GoalsPage extends StatefulWidget {
  const GoalsPage({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;

  @override
  State<GoalsPage> createState() => _GoalsPageState();
}

class _GoalsPageState extends State<GoalsPage> {
  final Map<String, bool> _expanded = <String, bool>{};

  String? _selectedId;
  bool _detailOpen = false;

  final Map<String, GlobalKey> _rowKeys = <String, GlobalKey>{};
  String? _hoverId;
  bool _hoverBefore = true;

  DateTime get _weekStart {
    final DateTime now = DateTime.now();
    final DateTime day = DateTime(now.year, now.month, now.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  GoalProgress get _progress => GoalProgress(
    todos: widget.snapshot.records('todo'),
    weekStart: _weekStart,
  );

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> goals = widget.snapshot.records('goal');
    final List<GoalEntry> rows = goalRows(goals, _expanded);
    final List<({Map<String, dynamic> node, String path})> archived =
        archivedGoals(goals);
    final GoalEntry? selected = _selectedId == null
        ? null
        : locateGoal(goals, _selectedId!);

    return SafeArea(
      bottom: false,
      child: Column(
        children: <Widget>[
          PageHeader(
            title: '目标拆解',
            actions: <Widget>[
              if (archived.isNotEmpty)
                CircleAction(
                  icon: Icons.inventory_2_outlined,
                  tooltip: '已归档',
                  onTap: () => showArchivedGoalsSheet(
                    context,
                    snapshot: widget.snapshot,
                    deviceId: widget.deviceId,
                    onChanged: widget.onChanged,
                  ),
                ),
              if (archived.isNotEmpty) const SizedBox(width: 8),
              CircleAction(
                icon: Icons.add,
                filled: true,
                tooltip: '新增方向',
                onTap: _addDirection,
              ),
            ],
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                // 断点按整屏宽度判断；侧栏占位后的内容宽度只用于决定详情是否覆盖。
                if (!isTabletWidth(context)) {
                  return _mobileBody(rows);
                }
                return _tabletBody(
                  rows,
                  constraints.maxWidth,
                  selected: selected,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _mobileBody(List<GoalEntry> rows) {
    if (rows.isEmpty) {
      return ListView(
        children: <Widget>[
          EmptyState(
            icon: Icons.account_tree_outlined,
            title: '还没有目标',
            description: '新建一个方向，再向下拆出总目标、阶段目标和子目标。',
            actionText: '新建方向',
            onAction: _addDirection,
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int index) =>
          _row(rows[index], selectable: false),
    );
  }

  Widget _tabletBody(
    List<GoalEntry> rows,
    double width, {
    required GoalEntry? selected,
  }) {
    final Widget tree = _treePane(rows);
    // 详情关闭时目标树占满；宽度不足 280 + 360 时详情改为覆盖在树右侧。
    if (!_detailOpen || selected == null) return tree;
    final Widget detail = _DetailPane(
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      goalId: _selectedId!,
      expanded: _expanded,
      onExpandedChanged: () => setState(() {}),
      onChanged: widget.onChanged,
      onClose: _closeDetail,
    );
    if (width < 280 + 360) {
      return Stack(
        children: <Widget>[
          tree,
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: 360,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: QingxuColors.surface,
                border: Border(left: BorderSide(color: QingxuColors.line)),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 18,
                    offset: Offset(-4, 0),
                  ),
                ],
              ),
              child: detail,
            ),
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(width: 280, child: tree),
        VerticalDivider(width: 1, thickness: 1, color: QingxuColors.line),
        Expanded(child: detail),
      ],
    );
  }

  Widget _treePane(List<GoalEntry> rows) {
    if (rows.isEmpty) {
      return ListView(
        children: <Widget>[
          EmptyState(
            icon: Icons.account_tree_outlined,
            title: '还没有目标',
            description: '新建一个方向，再向下拆出总目标、阶段目标和子目标。',
            actionText: '新建方向',
            onAction: _addDirection,
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int index) => _dragRow(rows[index]),
    );
  }

  bool _hasChildren(GoalEntry entry) => goalChildren(entry.node).any(
    (Map<String, dynamic> child) => child['archived'] != true,
  );

  bool _isOpen(GoalEntry entry) => entry.depth == 0
      ? _expanded[idOf(entry.node)] != false
      : _expanded[idOf(entry.node)] == true;

  bool _canDrop(String draggedId, GoalEntry target) {
    if (draggedId == idOf(target.node)) return false;
    final GoalEntry? from = locateGoal(
      widget.snapshot.records('goal'),
      draggedId,
    );
    if (from == null) return false;
    final String fromParent = from.parent == null ? '' : idOf(from.parent!);
    final String targetParent = target.parent == null
        ? ''
        : idOf(target.parent!);
    return fromParent == targetParent;
  }

  /// 仅同级排序：只允许落在同一父节点的兄弟之间，跨层拖放直接拒绝。
  Widget _dragRow(GoalEntry entry) {
    final String id = idOf(entry.node);
    final GlobalKey key = _rowKeys.putIfAbsent(id, () => GlobalKey());
    return DragTarget<String>(
      onWillAcceptWithDetails: (DragTargetDetails<String> details) =>
          _canDrop(details.data, entry),
      onMove: (DragTargetDetails<String> details) {
        final RenderBox? box =
            key.currentContext?.findRenderObject() as RenderBox?;
        bool before = _hoverBefore;
        if (box != null) {
          before =
              box.globalToLocal(details.offset).dy < box.size.height / 2;
        }
        final bool expand = _hasChildren(entry) && !_isOpen(entry);
        final bool changed = _hoverId != id || _hoverBefore != before;
        _hoverId = id;
        _hoverBefore = before;
        if (expand) _expanded[id] = true;
        if (changed || expand) setState(() {});
      },
      onLeave: (String? data) {
        if (_hoverId == id) setState(() => _hoverId = null);
      },
      onAcceptWithDetails: (DragTargetDetails<String> details) {
        setState(() => _hoverId = null);
        _drop(details.data, entry, _hoverBefore);
      },
      builder:
          (
            BuildContext context,
            List<String?> candidate,
            List<dynamic> rejected,
          ) {
            final bool hot = _hoverId == id;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (hot && _hoverBefore) _insertLine(),
                KeyedSubtree(
                  key: key,
                  child: LongPressDraggable<String>(
                    data: id,
                    feedback: _dragFeedback(entry),
                    childWhenDragging: Opacity(
                      opacity: 0.35,
                      child: _row(entry, selectable: true),
                    ),
                    onDraggableCanceled: (_, _) => _rejectDrop(),
                    child: _row(entry, selectable: true),
                  ),
                ),
                if (hot && !_hoverBefore) _insertLine(),
              ],
            );
          },
    );
  }

  Widget _insertLine() => Container(
    height: 2,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: QingxuColors.accent,
  );

  Widget _dragFeedback(GoalEntry entry) => Material(
    color: Colors.transparent,
    child: Container(
      width: 240,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: QingxuColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: QingxuColors.accentLine),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Text(
        '${entry.node['title'] ?? ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: QingxuColors.text),
      ),
    ),
  );

  Future<void> _drop(String draggedId, GoalEntry target, bool before) async {
    final Snapshot snapshot = widget.snapshot;
    final List<Map<String, dynamic>> goals = snapshot.records('goal');
    final GoalEntry? from = locateGoal(goals, draggedId);
    if (from == null) return;
    final Map<String, dynamic>? parent = target.parent;
    final List<Map<String, dynamic>> siblings = parent == null
        ? goals
        : goalChildren(parent);
    final List<String> ids = siblings
        .map((Map<String, dynamic> node) => idOf(node))
        .where((String nodeId) => nodeId != draggedId)
        .toList();
    int at = ids.indexOf(idOf(target.node));
    if (at < 0) return;
    if (!before) at += 1;

    final List<Map<String, dynamic>> fromSiblings = from.parent == null
        ? goals
        : goalChildren(from.parent!);
    final int oldIndex = fromSiblings
        .map((Map<String, dynamic> node) => idOf(node))
        .toList()
        .indexOf(draggedId);
    if (at == oldIndex) return;

    final String level = '${from.node['lv']}';
    final String? parentId = parent == null ? null : idOf(parent);
    final Snapshot next = moveGoalNode(
      snapshot,
      id: draggedId,
      level: level,
      parentId: parentId,
      index: at,
    );
    if (identical(next, snapshot)) return;

    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    await widget.onChanged(next);
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('顺序已调整'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => widget.onChanged(
              moveGoalNode(
                snapshot,
                id: draggedId,
                level: level,
                parentId: parentId,
                index: oldIndex,
              ),
            ),
          ),
        ),
      );
  }

  void _rejectDrop() {
    if (!mounted) return;
    showToast(context, '只能在同一父级下排序，改层级请在详情里调整');
  }

  Widget _row(GoalEntry entry, {required bool selectable}) {
    final bool hasChildren = goalChildren(entry.node).any(
      (Map<String, dynamic> child) => child['archived'] != true,
    );
    final bool open = entry.depth == 0
        ? _expanded[idOf(entry.node)] != false
        : _expanded[idOf(entry.node)] == true;
    final double? pct = _progress.nodePct(entry.node);
    return _GoalRow(
      entry: entry,
      hasChildren: hasChildren,
      open: open,
      pct: pct,
      selected: selectable && idOf(entry.node) == _selectedId,
      onToggle: () => setState(() {
        _expanded[idOf(entry.node)] = !open;
      }),
      onOpen: () {
        if (!selectable) {
          _openDetail(idOf(entry.node));
          return;
        }
        setState(() {
          _selectedId = idOf(entry.node);
          _detailOpen = true;
        });
      },
    );
  }

  void _closeDetail() => setState(() => _detailOpen = false);

  Future<void> _addDirection() async {
    await showGoalForm(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      onChanged: widget.onChanged,
      onExpand: (Iterable<String> ids) => setState(() {
        for (final String id in ids) {
          _expanded[id] = true;
        }
      }),
    );
  }

  Future<void> _openDetail(String id) async {
    await showGoalDetailSheet(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      goalId: id,
      expanded: _expanded,
      onExpandedChanged: () => setState(() {}),
      onChanged: widget.onChanged,
    );
  }
}

/// 平板右侧详情栏：承载「看」，关闭只收起栏位，不影响页面与选中态。
class _DetailPane extends StatelessWidget {
  const _DetailPane({
    required this.snapshot,
    required this.deviceId,
    required this.goalId,
    required this.expanded,
    required this.onExpandedChanged,
    required this.onChanged,
    required this.onClose,
  });

  final Snapshot snapshot;
  final String deviceId;
  final String goalId;
  final Map<String, bool> expanded;
  final VoidCallback onExpandedChanged;
  final Future<void> Function(Snapshot next) onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: 42,
          child: Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              icon: const Icon(Icons.close, size: 18),
              color: QingxuColors.text3,
              tooltip: '收起详情',
              onPressed: onClose,
            ),
          ),
        ),
        Expanded(
          child: GoalDetailSheet(
            snapshot: snapshot,
            deviceId: deviceId,
            goalId: goalId,
            expanded: expanded,
            onExpandedChanged: onExpandedChanged,
            onChanged: onChanged,
            onClose: onClose,
          ),
        ),
      ],
    );
  }
}

class _GoalRow extends StatelessWidget {
  const _GoalRow({
    required this.entry,
    required this.hasChildren,
    required this.open,
    required this.pct,
    required this.onToggle,
    required this.onOpen,
    this.selected = false,
  });

  final GoalEntry entry;
  final bool hasChildren;
  final bool open;
  final double? pct;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic> node = entry.node;
    final bool root = entry.depth == 0;
    final String deadline = '${node['deadline'] ?? ''}';

    return Container(
      decoration: BoxDecoration(
        color: selected ? QingxuColors.accentSoft : Colors.transparent,
        border: Border(
          top: BorderSide(color: root ? QingxuColors.line : Colors.transparent),
          bottom: BorderSide(
            color: root ? QingxuColors.line : const Color(0x11000000),
          ),
        ),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: EdgeInsets.only(
            left: entry.depth * 13,
            top: root ? 13 : 10,
            bottom: root ? 13 : 10,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              GestureDetector(
                onTap: hasChildren ? onToggle : null,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1, right: 5),
                  child: Icon(
                    hasChildren
                        ? (open ? Icons.expand_more : Icons.chevron_right)
                        : Icons.chevron_right,
                    size: 16,
                    color: hasChildren ? QingxuColors.text2 : QingxuColors.line,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Pill(
                            text: levelLabel(node['lv']),
                            color: QingxuColors.accent,
                            background: QingxuColors.accentSoft,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '${node['title'] ?? ''}',
                            style: TextStyle(
                              fontSize: root ? 15 : 14,
                              fontWeight: root
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              height: 1.45,
                              color: QingxuColors.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (deadline.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        '预期完成时间 · $deadline',
                        style: TextStyle(
                          fontSize: 11,
                          color: QingxuColors.text3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: pct == null
                    ? Text(
                        '尚未拆解',
                        style: TextStyle(
                          fontSize: 9.5,
                          color: QingxuColors.text3,
                          letterSpacing: 0.4,
                        ),
                      )
                    : Text(
                        '${pct!.round()}%',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: QingxuColors.accent,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
