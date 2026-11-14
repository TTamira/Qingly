/// 记录级合并（PRD §7.3）。
///
/// 导入是记录级合并，不是整库覆盖：
/// - 内容相同 → 跳过，保留本机；
/// - 只有一端改动 → 取改动端；
/// - 两端都改且内容不同 → 记冲突并保留本机版本；
/// - 本机独有记录 → 保留；
/// - 偏好设置不在快照内，天然以本机为准；
/// - 删除清单同 `(type, id)` 取较早的 `deletedAt`，且优先于普通记录。
library;

import 'origin.dart';
import 'schema.dart';

class MergeConflict {
  const MergeConflict({
    required this.module,
    required this.id,
    required this.reason,
    required this.local,
    required this.remote,
  });

  final String module;
  final String id;

  /// `identity-mismatch`（身份不同＝撞号）或 `same-updatedAt`（同一条记录的修改冲突）。
  final String reason;
  final Map<String, dynamic> local;
  final Map<String, dynamic> remote;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'module': module,
        'id': id,
        'reason': reason,
        'local': local,
        'remote': remote,
      };
}

class MergeStats {
  int identical = 0;
  int adoptedRemote = 0;
  int keptLocal = 0;
  int remoteOnly = 0;
  int localOnly = 0;
  int conflicts = 0;
  int tombstoned = 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'identical': identical,
        'adoptedRemote': adoptedRemote,
        'keptLocal': keptLocal,
        'remoteOnly': remoteOnly,
        'localOnly': localOnly,
        'conflicts': conflicts,
        'tombstoned': tombstoned,
      };
}

class MergeOutcome {
  const MergeOutcome({
    required this.snapshot,
    required this.conflicts,
    required this.logs,
    required this.stats,
  });

  final Snapshot snapshot;
  final List<MergeConflict> conflicts;
  final List<String> logs;
  final MergeStats stats;
}

class MergeEngine {
  const MergeEngine({this.resolver = const OriginResolver()});

  final OriginResolver resolver;

  MergeOutcome merge(Snapshot local, Snapshot remote) {
    final MergeStats stats = MergeStats();
    final List<MergeConflict> conflicts = <MergeConflict>[];
    final List<String> logs = <String>[];

    final List<Map<String, dynamic>> tombstones =
        _mergeTombstones(local.tombstones, remote.tombstones);
    final Set<String> dead = <String>{
      for (final Map<String, dynamic> t in tombstones)
        tombstoneKey('${t['type']}', '${t['id']}'),
    };

    final Map<String, List<Map<String, dynamic>>> data =
        <String, List<Map<String, dynamic>>>{};
    for (final String module in kModules) {
      final List<Map<String, dynamic>> localList = local.records(module);
      final List<Map<String, dynamic>> remoteList = remote.records(module);
      data[module] = module == 'goal'
          ? _mergeNodes(localList, remoteList, dead, stats, conflicts, logs)
          : _mergeRecords(
              module, localList, remoteList, dead, stats, conflicts, logs);
    }

    return MergeOutcome(
      snapshot: Snapshot(
        data: data,
        tombstones: tombstones,
        version: local.version,
        extra: local.extra,
      ),
      conflicts: conflicts,
      logs: logs,
      stats: stats,
    );
  }

  /// 删除清单取并集，按 `(type, id)` 去重，同键保留较早的 `deletedAt`（PRD §7.4）。
  List<Map<String, dynamic>> _mergeTombstones(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
  ) {
    final Map<String, Map<String, dynamic>> byKey =
        <String, Map<String, dynamic>>{};
    final List<String> order = <String>[];

    void add(Map<String, dynamic> entry) {
      final String key = tombstoneKey('${entry['type']}', '${entry['id']}');
      final Map<String, dynamic>? existing = byKey[key];
      if (existing == null) {
        byKey[key] = entry;
        order.add(key);
        return;
      }
      if (_deletedAt(entry) < _deletedAt(existing)) {
        byKey[key] = entry;
      }
    }

    local.forEach(add);
    remote.forEach(add);
    return <Map<String, dynamic>>[for (final String key in order) byKey[key]!];
  }

  int _deletedAt(Map<String, dynamic> entry) {
    final Object? raw = entry['deletedAt'];
    if (raw is num) return raw.toInt();
    if (raw is String) {
      return int.tryParse(raw) ??
          DateTime.tryParse(raw)?.millisecondsSinceEpoch ??
          0;
    }
    return 0;
  }

  List<Map<String, dynamic>> _mergeRecords(
    String module,
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
    Set<String> dead,
    MergeStats stats,
    List<MergeConflict> conflicts,
    List<String> logs,
  ) {
    final Map<String, Map<String, dynamic>> remoteById =
        <String, Map<String, dynamic>>{for (final r in remote) idOf(r): r};
    final Set<String> handled = <String>{};
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];

    for (final Map<String, dynamic> l in local) {
      final String id = idOf(l);
      handled.add(id);
      if (dead.contains(tombstoneKey(module, id))) {
        stats.tombstoned++;
        continue;
      }
      final Map<String, dynamic>? r = remoteById[id];
      if (r == null) {
        out.add(l);
        stats.localOnly++;
        continue;
      }
      out.add(_resolveRecord(module, l, r, stats, conflicts, logs));
    }

    for (final Map<String, dynamic> r in remote) {
      final String id = idOf(r);
      if (handled.contains(id)) continue;
      if (dead.contains(tombstoneKey(module, id))) {
        stats.tombstoned++;
        continue;
      }
      out.add(r);
      stats.remoteOnly++;
    }
    return out;
  }

  Map<String, dynamic> _resolveRecord(
    String module,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    MergeStats stats,
    List<MergeConflict> conflicts,
    List<String> logs,
  ) {
    if (contentEquals(local, remote)) {
      stats.identical++;
      return local;
    }

    final String id = idOf(local);
    final RecordIdentity localId = resolver.resolve(module, local);
    final RecordIdentity remoteId = resolver.resolve(module, remote);

    if (localId.source == IdentitySource.unknown ||
        remoteId.source == IdentitySource.unknown) {
      logs.add('$module/$id：身份未知，降级按 updatedAt 裁决');
    } else if (localId.key != remoteId.key) {
      // 身份不同＝撞号：双方保留、不比较时间。
      stats.conflicts++;
      conflicts.add(MergeConflict(
        module: module,
        id: id,
        reason: 'identity-mismatch',
        local: local,
        remote: remote,
      ));
      return local;
    }

    final int cmp = compareUpdatedAt(local, remote);
    if (cmp < 0) {
      stats.adoptedRemote++;
      return remote;
    }
    if (cmp > 0) {
      stats.keptLocal++;
      return local;
    }

    // 同身份、同 updatedAt、内容不同：真实的修改冲突，保留本机。
    stats.conflicts++;
    conflicts.add(MergeConflict(
      module: module,
      id: id,
      reason: 'same-updatedAt',
      local: local,
      remote: remote,
    ));
    return local;
  }

  /// goal 按节点 ID 递归合并（PRD §7.3）；删除清单命中节点时整棵子树丢弃。
  List<Map<String, dynamic>> _mergeNodes(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
    Set<String> dead,
    MergeStats stats,
    List<MergeConflict> conflicts,
    List<String> logs,
  ) {
    final Map<String, Map<String, dynamic>> remoteById =
        <String, Map<String, dynamic>>{for (final r in remote) idOf(r): r};
    final Set<String> handled = <String>{};
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];

    for (final Map<String, dynamic> l in local) {
      final String id = idOf(l);
      handled.add(id);
      if (dead.contains(tombstoneKey('goal', id))) {
        stats.tombstoned++;
        continue;
      }
      final Map<String, dynamic>? r = remoteById[id];
      if (r == null) {
        out.add(_pruneDead(l, dead, stats));
        stats.localOnly++;
        continue;
      }
      out.add(_resolveNode(l, r, dead, stats, conflicts, logs));
    }

    for (final Map<String, dynamic> r in remote) {
      final String id = idOf(r);
      if (handled.contains(id)) continue;
      if (dead.contains(tombstoneKey('goal', id))) {
        stats.tombstoned++;
        continue;
      }
      out.add(_pruneDead(r, dead, stats));
      stats.remoteOnly++;
    }
    return out;
  }

  Map<String, dynamic> _resolveNode(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    Set<String> dead,
    MergeStats stats,
    List<MergeConflict> conflicts,
    List<String> logs,
  ) {
    final String id = idOf(local);
    final List<Map<String, dynamic>> localChildren = _children(local);
    final List<Map<String, dynamic>> remoteChildren = _children(remote);

    Map<String, dynamic> base;
    if (contentEquals(local, remote, ignore: const <String>{'children'})) {
      stats.identical++;
      base = Map<String, dynamic>.of(local);
    } else {
      final RecordIdentity localId = resolver.resolve('goal', local);
      final RecordIdentity remoteId = resolver.resolve('goal', remote);
      if (localId.source == IdentitySource.unknown ||
          remoteId.source == IdentitySource.unknown) {
        logs.add('goal/$id：身份未知，降级按 updatedAt 裁决');
      } else if (localId.key != remoteId.key) {
        stats.conflicts++;
        conflicts.add(MergeConflict(
          module: 'goal',
          id: id,
          reason: 'identity-mismatch',
          local: local,
          remote: remote,
        ));
        base = Map<String, dynamic>.of(local);
        base['children'] = _mergeNodes(
            localChildren, remoteChildren, dead, stats, conflicts, logs);
        return base;
      }

      final int cmp = compareUpdatedAt(local, remote);
      if (cmp < 0) {
        stats.adoptedRemote++;
        base = Map<String, dynamic>.of(remote);
      } else if (cmp > 0) {
        stats.keptLocal++;
        base = Map<String, dynamic>.of(local);
      } else {
        stats.conflicts++;
        conflicts.add(MergeConflict(
          module: 'goal',
          id: id,
          reason: 'same-updatedAt',
          local: local,
          remote: remote,
        ));
        base = Map<String, dynamic>.of(local);
      }
    }

    if (localChildren.isNotEmpty || remoteChildren.isNotEmpty) {
      base['children'] =
          _mergeNodes(localChildren, remoteChildren, dead, stats, conflicts, logs);
    }
    return base;
  }

  List<Map<String, dynamic>> _children(Map<String, dynamic> node) {
    final Object? raw = node['children'];
    if (raw is! List) return <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      for (final Object? child in raw)
        if (asRecordMap(child) != null) asRecordMap(child)!,
    ];
  }

  Map<String, dynamic> _pruneDead(
    Map<String, dynamic> node,
    Set<String> dead,
    MergeStats stats,
  ) {
    final List<Map<String, dynamic>> children = <Map<String, dynamic>>[];
    for (final Map<String, dynamic> child in _children(node)) {
      if (dead.contains(tombstoneKey('goal', idOf(child)))) {
        stats.tombstoned++;
        continue;
      }
      children.add(_pruneDead(child, dead, stats));
    }
    if (children.isEmpty && node['children'] is! List) return node;
    return <String, dynamic>{...node, 'children': children};
  }
}
