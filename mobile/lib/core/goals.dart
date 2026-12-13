/// 目标树读取工具（PRD §4.4 / §5.3）：只读遍历，不改写原始数据。
library;

import 'schema.dart';

const List<String> kGoalLevels = <String>['direction', 'goal', 'stage', 'week'];

const Map<String, String> kLevelLabels = <String, String>{
  'direction': '方向',
  'goal': '总目标',
  'stage': '阶段目标',
  'week': '子目标',
};

int rankOfLevel(Object? lv) {
  final int index = kGoalLevels.indexOf('$lv');
  return index < 0 ? -1 : index;
}

String levelLabel(Object? lv) => kLevelLabels['$lv'] ?? '目标';

class GoalEntry {
  const GoalEntry({
    required this.node,
    required this.depth,
    required this.parent,
    required this.ancestors,
    required this.index,
  });

  final Map<String, dynamic> node;
  final int depth;
  final Map<String, dynamic>? parent;
  final List<Map<String, dynamic>> ancestors;
  final int index;
}

/// 按当前展开状态生成缩进行列表；默认展开方向层（同原型 `isGoalOpen`）。
List<GoalEntry> goalRows(
  List<Map<String, dynamic>> goals,
  Map<String, bool> expanded,
) {
  final List<GoalEntry> rows = <GoalEntry>[];

  void walk(
    List<Map<String, dynamic>> list,
    int depth,
    Map<String, dynamic>? parent,
    List<Map<String, dynamic>> ancestors,
  ) {
    for (int i = 0; i < list.length; i++) {
      final Map<String, dynamic> node = list[i];
      if (node['archived'] == true) continue;
      final GoalEntry entry = GoalEntry(
        node: node,
        depth: depth,
        parent: parent,
        ancestors: ancestors,
        index: i,
      );
      rows.add(entry);
      final List<Map<String, dynamic>> children = goalChildren(node);
      final bool open = depth == 0
          ? expanded[idOf(node)] != false
          : expanded[idOf(node)] == true;
      if (children.any(
            (Map<String, dynamic> child) => child['archived'] != true,
          ) &&
          open) {
        walk(children, depth + 1, node, <Map<String, dynamic>>[
          ...ancestors,
          node,
        ]);
      }
    }
  }

  walk(goals, 0, null, <Map<String, dynamic>>[]);
  return rows;
}

List<Map<String, dynamic>> goalChildren(Map<String, dynamic> node) {
  final Object? raw = node['children'];
  if (raw is! List) return <Map<String, dynamic>>[];
  return raw
      .map((Object? value) => asRecordMap(value))
      .whereType<Map<String, dynamic>>()
      .toList();
}

GoalEntry? locateGoal(List<Map<String, dynamic>> goals, String id) {
  GoalEntry? found;

  void walk(
    List<Map<String, dynamic>> list,
    int depth,
    Map<String, dynamic>? parent,
    List<Map<String, dynamic>> ancestors,
  ) {
    if (found != null) return;
    for (int i = 0; i < list.length; i++) {
      final Map<String, dynamic> node = list[i];
      if (idOf(node) == id) {
        found = GoalEntry(
          node: node,
          depth: depth,
          parent: parent,
          ancestors: ancestors,
          index: i,
        );
        return;
      }
      walk(goalChildren(node), depth + 1, node, <Map<String, dynamic>>[
        ...ancestors,
        node,
      ]);
      if (found != null) return;
    }
  }

  walk(goals, 0, null, <Map<String, dynamic>>[]);
  return found;
}

/// 目标路径（方向 / 总目标 / ...）；无法解析返回空串，调用方回落「临时」。
String goalPath(List<Map<String, dynamic>> goals, Object? id) {
  if (id == null || '$id'.isEmpty) return '';
  final GoalEntry? entry = locateGoal(goals, '$id');
  if (entry == null) return '';
  return <String>[
    for (final Map<String, dynamic> node in entry.ancestors)
      '${node['title'] ?? ''}',
    '${entry.node['title'] ?? ''}',
  ].where((String title) => title.isNotEmpty).join(' / ');
}

/// 关联到某节点的任务（不过滤 `sched`，PRD §4.5）。
List<Map<String, dynamic>> tasksOf(
  List<Map<String, dynamic>> todos,
  Object? nodeId,
) {
  final String id = '$nodeId';
  return todos
      .where((Map<String, dynamic> task) => '${task['goalId'] ?? ''}' == id)
      .toList();
}

List<String> subtreeIds(Map<String, dynamic> node) {
  final List<String> ids = <String>[];
  void walk(Map<String, dynamic> current) {
    ids.add(idOf(current));
    for (final Map<String, dynamic> child in goalChildren(current)) {
      walk(child);
    }
  }

  walk(node);
  return ids;
}

Map<String, dynamic>? findParentOf(
  List<Map<String, dynamic>> goals,
  String childId,
) {
  Map<String, dynamic>? parent;
  void walk(List<Map<String, dynamic>> list) {
    for (final Map<String, dynamic> node in list) {
      if (parent != null) return;
      if (goalChildren(node)
          .any((Map<String, dynamic> c) => idOf(c) == childId)) {
        parent = node;
        return;
      }
      walk(goalChildren(node));
    }
  }

  walk(goals);
  return parent;
}

/// 可被归档的根节点列表（只标记根节点，整棵子树退出显示）。
List<({Map<String, dynamic> node, String path})> archivedGoals(
  List<Map<String, dynamic>> goals,
) {
  final List<({Map<String, dynamic> node, String path})> out =
      <({Map<String, dynamic> node, String path})>[];
  void walk(List<Map<String, dynamic>> list, List<String> path) {
    for (final Map<String, dynamic> node in list) {
      if (node['archived'] == true) {
        out.add((node: node, path: path.join(' / ')));
      } else {
        walk(goalChildren(node), <String>[...path, '${node['title'] ?? ''}']);
      }
    }
  }

  walk(goals, <String>[]);
  return out;
}
