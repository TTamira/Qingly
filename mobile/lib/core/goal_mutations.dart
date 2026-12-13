/// 目标树写操作（PRD FR-G5 ~ FR-G9）：所有修改返回新快照，不改写入参。
///
/// 层级重贴、解绑任务与删除清单登记集中在此，界面只负责收集参数。
library;

import 'goals.dart';
import 'merge.dart';
import 'records.dart';
import 'schema.dart';

/// 目标的业务字段（新建节点默认进度模式 `auto`）。
const List<String> kChildLevels = <String>['goal', 'stage', 'week'];

List<Map<String, dynamic>> _cloneNodes(Object? raw) {
  if (raw is! List) return <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
  for (final Object? item in raw) {
    final Map<String, dynamic>? node = asRecordMap(item);
    if (node == null) continue;
    out.add(<String, dynamic>{
      ...node,
      'children': _cloneNodes(node['children']),
    });
  }
  return out;
}

/// 复制快照，并把目标树深拷贝一份，避免就地修改原快照的嵌套 `children`。
Snapshot copyWithGoalTree(Snapshot snapshot) {
  final Snapshot next = snapshot.copy();
  next.data['goal'] = _cloneNodes(snapshot.records('goal'));
  return next;
}

({Snapshot snapshot, String id}) addGoalNode(
  Snapshot snapshot, {
  required String deviceId,
  String? parentId,
  required String level,
  required String title,
  required String deadline,
}) {
  final Snapshot next = copyWithGoalTree(snapshot);
  final List<Map<String, dynamic>> roots = next.records('goal');
  Map<String, dynamic>? parent;
  if (parentId != null) {
    final GoalEntry? entry = locateGoal(roots, parentId);
    if (entry == null) return (snapshot: snapshot, id: '');
    parent = entry.node;
  }

  final RecordFactory factory = RecordFactory(deviceId: deviceId);
  final Map<String, dynamic> record = factory.create('goal', <String, dynamic>{
    'lv': level,
    'title': title,
    'deadline': deadline,
    'children': <Map<String, dynamic>>[],
    'pMode': 'auto',
    'pManual': 0,
    'pDone': false,
    'archived': false,
    'archivedAt': 0,
  }, existingIds: allIds(next));
  record['id'] = factory.createGoalId(existingIds: allIds(next));

  if (parent == null) {
    roots.add(record);
  } else {
    final List<Map<String, dynamic>> children = goalChildren(parent);
    children.add(record);
    parent['children'] = children;
  }
  return (snapshot: next, id: idOf(record));
}

Snapshot updateGoalNode(
  Snapshot snapshot,
  String id, {
  required String title,
  required String level,
  required String deadline,
}) {
  final Snapshot next = copyWithGoalTree(snapshot);
  final GoalEntry? entry = locateGoal(next.records('goal'), id);
  if (entry == null) return snapshot;
  entry.node['title'] = title;
  entry.node['deadline'] = level == 'direction' ? '' : deadline;
  entry.node['updatedAt'] = nowIso();
  return next;
}

Snapshot setGoalProgress(
  Snapshot snapshot,
  String id, {
  required String mode,
  required int manual,
  required bool done,
}) {
  final Snapshot next = copyWithGoalTree(snapshot);
  final GoalEntry? entry = locateGoal(next.records('goal'), id);
  if (entry == null) return snapshot;
  final Map<String, dynamic> node = entry.node;
  node['pMode'] = mode;
  if (mode == 'manual') node['pManual'] = manual.clamp(0, 100);
  if (mode == 'check') node['pDone'] = done;
  node['updatedAt'] = nowIso();
  return next;
}

Snapshot archiveGoal(Snapshot snapshot, String id) {
  final Snapshot next = copyWithGoalTree(snapshot);
  final GoalEntry? entry = locateGoal(next.records('goal'), id);
  if (entry == null) return snapshot;
  entry.node['archived'] = true;
  entry.node['archivedAt'] = DateTime.now().millisecondsSinceEpoch;
  entry.node['updatedAt'] = nowIso();
  return next;
}

Snapshot restoreGoal(Snapshot snapshot, String id) {
  final Snapshot next = copyWithGoalTree(snapshot);
  final GoalEntry? entry = locateGoal(next.records('goal'), id);
  if (entry == null) return snapshot;
  entry.node['archived'] = false;
  entry.node['archivedAt'] = 0;
  entry.node['updatedAt'] = nowIso();
  return next;
}

/// 删除节点及子树：子树内关联任务一并删除并写任务墓碑（与桌面端一致），再登记目标删除清单（FR-G8）。
///
/// 循环任务、已完成任务不做特例；所有墓碑共用同一个 `deletedAt`。
Snapshot deleteGoalTree(Snapshot snapshot, String id, {String? src}) {
  final Snapshot next = copyWithGoalTree(snapshot);
  final GoalEntry? entry = locateGoal(next.records('goal'), id);
  if (entry == null) return snapshot;

  final Set<String> ids = subtreeIds(entry.node).toSet();
  final int deletedAt = DateTime.now().millisecondsSinceEpoch;
  final List<String> taskIds = <String>[
    for (final Map<String, dynamic> task in next.records('todo'))
      if (ids.contains('${task['goalId'] ?? ''}')) idOf(task),
  ];

  Snapshot result = next;
  for (final String taskId in taskIds) {
    result = deleteFromSnapshot(
      result,
      'todo',
      taskId,
      src: src,
      deletedAtMs: deletedAt,
    );
  }
  return deleteFromSnapshot(
    result,
    'goal',
    id,
    src: src,
    deletedAtMs: deletedAt,
  );
}

/// 移动节点并重贴层级标签（FR-G9 / FR-G11）。
///
/// 非法目标（父级不存在、已归档、层级不匹配、落在自身子树内）返回原快照。
Snapshot moveGoalNode(
  Snapshot snapshot, {
  required String id,
  required String level,
  String? parentId,
  int? index,
}) {
  final int rank = rankOfLevel(level);
  if (rank < 0) return snapshot;

  final Snapshot next = copyWithGoalTree(snapshot);
  final List<Map<String, dynamic>> roots = next.records('goal');
  final GoalEntry? entry = locateGoal(roots, id);
  if (entry == null) return snapshot;

  final String oldParentId = entry.parent == null ? '' : idOf(entry.parent!);
  // 同级排序：父节点不变、层级不变，只改顺序（桌面端同一套规则）。
  final bool sameParent =
      rank == rankOfLevel(entry.node['lv']) &&
      (parentId ?? '') == oldParentId;

  Map<String, dynamic>? target;
  if (rank > 0) {
    if (parentId == null) return snapshot;
    final GoalEntry? parent = locateGoal(roots, parentId);
    if (parent == null || parent.node['archived'] == true) return snapshot;
    if (subtreeIds(entry.node).contains(parentId)) return snapshot;
    if (rankOfLevel(parent.node['lv']) != rank - 1) return snapshot;
    target = parent.node;
  }

  _detach(roots, id);
  void restamp(Map<String, dynamic> node, int current) {
    node['lv'] = kGoalLevels[current.clamp(0, kGoalLevels.length - 1)];
    final List<Map<String, dynamic>> children = goalChildren(node);
    for (final Map<String, dynamic> child in children) {
      restamp(child, current + 1);
    }
    node['children'] = children;
  }

  restamp(entry.node, rank);
  if (!sameParent) entry.node['updatedAt'] = nowIso();
  if (target == null) {
    final int at = (index ?? roots.length).clamp(0, roots.length);
    roots.insert(at, entry.node);
    if (sameParent) {
      next.extra[kGoalOrderField] = DateTime.now().millisecondsSinceEpoch;
    }
  } else {
    final List<Map<String, dynamic>> children = goalChildren(target);
    final int at = (index ?? children.length).clamp(0, children.length);
    children.insert(at, entry.node);
    target['children'] = children;
    // 同级排序只更新父节点的 updatedAt，子节点自身不改。
    if (sameParent) target['updatedAt'] = nowIso();
  }
  return next;
}

void _detach(List<Map<String, dynamic>> roots, String id) {
  final GoalEntry? entry = locateGoal(roots, id);
  if (entry == null) return;
  final Map<String, dynamic>? parent = entry.parent;
  if (parent == null) {
    roots.removeWhere((Map<String, dynamic> node) => idOf(node) == id);
    return;
  }
  final List<Map<String, dynamic>> children = goalChildren(parent);
  children.removeWhere((Map<String, dynamic> node) => idOf(node) == id);
  parent['children'] = children;
}
