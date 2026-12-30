/// 记录创建与删除（PRD §4.3、§7.4）。
///
/// - 新建记录写入不可变 `origin`，ID 本机撞号时递增重试；
/// - 删除为「物理移除 + 删除清单登记」，两者在同一次保存中完成；
/// - `origin` 只在新记录创建时写入，旧记录一律不补写、不写回。
library;

import 'origin.dart';
import 'schema.dart';

class RecordFactory {
  RecordFactory({required this.deviceId, this.rules = IdRules.verified});

  final String deviceId;
  final IdRules rules;

  /// 创建一条带完整元数据的新记录。
  Map<String, dynamic> create(
    String module,
    Map<String, dynamic> fields, {
    required Iterable<String> existingIds,
  }) {
    final int createdAtMs = DateTime.now().millisecondsSinceEpoch;
    final String iso = DateTime.now().toUtc().toIso8601String();
    return <String, dynamic>{
      'id': _uniqueId(createdAtMs, existingIds),
      'space': 'work',
      'createdAt': iso,
      'updatedAt': iso,
      'origin': originForNewRecord(
        deviceId: deviceId,
        createdAtMs: createdAtMs,
      ),
      ...fields,
    };
  }

  /// 新增目标节点 ID：沿用桌面端 `Date.now()*10 + 序号`（原型 `newGoalId`）。
  int createGoalId({required Iterable<String> existingIds}) {
    final Set<String> taken = existingIds.toSet();
    final int base = DateTime.now().millisecondsSinceEpoch * 10;
    for (int i = 0; i < 10; i++) {
      if (!taken.contains('${base + i}')) return base + i;
    }
    int candidate = base + 10;
    while (taken.contains('$candidate')) {
      candidate++;
    }
    return candidate;
  }

  /// 新建 ID 为 `Date.now()` 裸毫秒（数字，与桌面端一致）；本机已知撞号时递增重试（PRD §4.3）。
  /// 既有记录中的字符串 ID 原样保留，不做类型迁移。
  int _uniqueId(int base, Iterable<String> existingIds) {
    final Set<String> taken = existingIds.toSet();
    int candidate = base;
    while (taken.contains('$candidate')) {
      candidate++;
    }
    return candidate;
  }
}

/// 快照内全部记录 ID（含目标子树），新建时避免撞号。
Set<String> allIds(Snapshot snapshot) {
  final Set<String> ids = <String>{};
  for (final String module in kModules) {
    if (module == 'goal') continue;
    for (final Map<String, dynamic> record in snapshot.records(module)) {
      ids.add(idOf(record));
    }
  }

  void walk(List<Map<String, dynamic>> nodes) {
    for (final Map<String, dynamic> node in nodes) {
      ids.add(idOf(node));
      final Object? children = node['children'];
      if (children is! List) continue;
      final List<Map<String, dynamic>> list = children
          .map((Object? child) => asRecordMap(child))
          .whereType<Map<String, dynamic>>()
          .toList();
      walk(list);
    }
  }

  walk(snapshot.records('goal'));
  return ids;
}

/// 在快照中删除记录：物理移除 + 顶层 `__tombstones` 登记。
///
/// 目标节点删除时，对实际被删除的节点及子树节点逐一登记；
/// 仅解除任务关联时不得登记任务删除（PRD §7.4）。
Snapshot deleteFromSnapshot(
  Snapshot snapshot,
  String module,
  String id, {
  String? src,
  int? deletedAtMs,
}) {
  final int deletedAt = deletedAtMs ?? DateTime.now().millisecondsSinceEpoch;
  final Snapshot result = Snapshot(
    data: <String, List<Map<String, dynamic>>>{
      for (final String key in snapshot.data.keys)
        key: List<Map<String, dynamic>>.of(snapshot.data[key] ?? const []),
    },
    tombstones: List<Map<String, dynamic>>.of(snapshot.tombstones),
    categories: <Map<String, dynamic>>[
      for (final Map<String, dynamic> category in snapshot.categories)
        Map<String, dynamic>.of(category),
    ],
    version: snapshot.version,
    extra: Map<String, dynamic>.of(snapshot.extra),
  );

  if (module == 'goal') {
    final List<String> removed = _removeGoalNode(result.records('goal'), id);
    for (final String nodeId in removed) {
      result.tombstones.add(
        makeTombstone(type: 'goal', id: nodeId, deletedAt: deletedAt, src: src),
      );
    }
    return result;
  }

  final List<Map<String, dynamic>> list = result.records(module);
  final int before = list.length;
  list.removeWhere((Map<String, dynamic> record) => idOf(record) == id);
  if (list.length != before) {
    result.tombstones.add(
      makeTombstone(type: module, id: id, deletedAt: deletedAt, src: src),
    );
  }
  return result;
}

/// 返回实际被移除的节点 ID（含整棵子树）。
List<String> _removeGoalNode(List<Map<String, dynamic>> nodes, String id) {
  for (int i = 0; i < nodes.length; i++) {
    final Map<String, dynamic> node = nodes[i];
    if (idOf(node) == id) {
      final List<String> ids = <String>[];
      _collectIds(node, ids);
      nodes.removeAt(i);
      return ids;
    }
    final Object? rawChildren = node['children'];
    if (rawChildren is List) {
      final List<Map<String, dynamic>> children = <Map<String, dynamic>>[];
      for (final Object? child in rawChildren) {
        final Map<String, dynamic>? map = asRecordMap(child);
        if (map != null) children.add(map);
      }
      final List<String> removed = _removeGoalNode(children, id);
      if (removed.isNotEmpty) {
        node['children'] = children;
        return removed;
      }
    }
  }
  return <String>[];
}

void _collectIds(Map<String, dynamic> node, List<String> out) {
  out.add(idOf(node));
  final Object? rawChildren = node['children'];
  if (rawChildren is! List) return;
  for (final Object? child in rawChildren) {
    final Map<String, dynamic>? map = asRecordMap(child);
    if (map != null) _collectIds(map, out);
  }
}
