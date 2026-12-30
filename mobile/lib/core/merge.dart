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

/// 顶层目标顺序的调整时间（毫秒），随快照 extra 字段原样透传。
///
/// 顶层方向没有父节点，拖拽排序后用它记录本次调整时间，跨端合并时据此裁决顺序。
const String kGoalOrderField = '__goalOrderAt';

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
    required this.changedVsLocal,
    required this.changedVsRemote,
  });

  final Snapshot snapshot;
  final List<MergeConflict> conflicts;
  final List<String> logs;
  final MergeStats stats;

  /// 合并结果与本机数据是否不同（需要落盘）。
  final bool changedVsLocal;

  /// 合并结果与远端数据是否不同（需要上传）。
  final bool changedVsRemote;
}

class MergeEngine {
  const MergeEngine({this.resolver = const OriginResolver()});

  final OriginResolver resolver;

  MergeOutcome merge(Snapshot local, Snapshot remote) {
    final MergeStats stats = MergeStats();
    final List<MergeConflict> conflicts = <MergeConflict>[];
    final List<String> logs = <String>[];

    final List<Map<String, dynamic>> tombstones = _mergeTombstones(
      local.tombstones,
      remote.tombstones,
    );
    final Set<String> dead = <String>{
      for (final Map<String, dynamic> t in tombstones)
        tombstoneKey('${t['type']}', '${t['id']}'),
    };

    final Map<String, List<Map<String, dynamic>>> data =
        <String, List<Map<String, dynamic>>>{};
    for (final String module in kModules) {
      final List<Map<String, dynamic>> localList = local.records(module);
      final List<Map<String, dynamic>> remoteList = remote.records(module);
      if (module == 'goal') {
        final bool localBase = _goalOrderLocalBase(
          localList,
          remoteList,
          local,
          remote,
          stats,
          conflicts,
          logs,
        );
        data[module] = _mergeNodes(
          localList,
          remoteList,
          dead,
          stats,
          conflicts,
          logs,
          localBase: localBase,
        );
      } else {
        data[module] = _mergeRecords(
          module,
          localList,
          remoteList,
          dead,
          stats,
          conflicts,
          logs,
        );
      }
    }

    final List<Map<String, dynamic>> categories = _mergeCategories(
      local.categories,
      remote.categories,
      logs,
    );

    return MergeOutcome(
      snapshot: Snapshot(
        data: data,
        tombstones: tombstones,
        categories: categories,
        version: local.version,
        extra: _mergeExtra(local.extra, remote.extra),
      ),
      conflicts: conflicts,
      logs: logs,
      stats: stats,
      changedVsLocal: !_sameAsSnapshot(
        data,
        tombstones,
        categories,
        local,
      ),
      changedVsRemote: !_sameAsSnapshot(
        data,
        tombstones,
        categories,
        remote,
        ignoreOrder: true,
      ),
    );
  }

  /// 分类池按 `gid` 配对合并（`__cats`）。
  ///
  /// - 远端没有分类池：保留本机（并因此判定「与远端不同」，把本机分类传上去）；
  /// - 本机没有：采用远端；
  /// - 同 `gid`：内容相同取本机；否则 `updatedAt` 较晚的一方胜出，
  ///   因此一端的软删（`deletedAt`）会随较新的 `updatedAt` 传播到另一端；
  ///   时间也相同时保留本机，避免两端互相覆盖；
  /// - 同名不同 `gid` 视为两个分类，双方都保留（分类以 `gid` 为身份，不能按名字配对）。
  List<Map<String, dynamic>> _mergeCategories(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
    List<String> logs,
  ) {
    // 单侧为空时只返回一层复制，避免合并结果与本机快照共享同一个 List。
    if (remote.isEmpty) return List<Map<String, dynamic>>.of(local);
    if (local.isEmpty) return List<Map<String, dynamic>>.of(remote);

    final Map<String, Map<String, dynamic>> remoteByGid =
        <String, Map<String, dynamic>>{
          for (final Map<String, dynamic> r in remote)
            if (gidOf(r).isNotEmpty) gidOf(r): r,
        };
    final Set<String> handled = <String>{};
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];

    for (final Map<String, dynamic> l in local) {
      final String gid = gidOf(l);
      if (gid.isEmpty) {
        // 没有 gid 的条目无法配对，按本机独有条目保留。
        out.add(l);
        continue;
      }
      handled.add(gid);
      final Map<String, dynamic>? r = remoteByGid[gid];
      out.add(r == null ? l : _resolveCategory(l, r, logs));
    }

    for (final Map<String, dynamic> r in remote) {
      final String gid = gidOf(r);
      if (gid.isNotEmpty && handled.contains(gid)) continue;
      out.add(r);
    }
    return out;
  }

  Map<String, dynamic> _resolveCategory(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    List<String> logs,
  ) {
    // 只比语义字段：仅 `updatedAt` 或 `scope` 顺序不同不算改动，避免噪音日志。
    if (_catEquals(local, remote)) return local;
    final int cmp = compareUpdatedAt(local, remote);
    if (cmp < 0) return remote;
    if (cmp > 0) return local;
    logs.add('__cats/${gidOf(local)}：updatedAt 相同但内容不同，保留本机');
    return local;
  }

  /// 分类池条目比较，与桌面 `catEq` 同口径。
  ///
  /// 只比语义字段：忽略 `updatedAt`（只用于合并裁决），`scope` 排序后比较，
  /// `deletedAt` 归一（缺键、`null` 与 `0` 视为相同），`order` 按数值、`color` 缺省为空串。
  bool _catEquals(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (gidOf(a) != gidOf(b)) return false;
    if (a['name'] != b['name']) return false;
    if (_catOrder(a) != _catOrder(b)) return false;
    if ('${a['color'] ?? ''}' != '${b['color'] ?? ''}') return false;
    if (_scopeKey(a['scope']) != _scopeKey(b['scope'])) return false;
    return _catDeletedAt(a) == _catDeletedAt(b);
  }

  /// 桌面对 `order` 取 `+x.order || 0`：非数值按 0 处理。
  int _catOrder(Map<String, dynamic> category) {
    final Object? raw = category['order'];
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw) ?? 0;
    return 0;
  }

  /// 桌面 `scKey`：数组排序后拼接；非数组按空串处理。
  String _scopeKey(Object? raw) {
    if (raw is! List) return '';
    final List<String> parts = <String>[for (final Object? item in raw) '$item'];
    parts.sort();
    return parts.join(',');
  }

  /// 桌面 `(x.deletedAt||null)`：缺键、`null`、`0` 归一为「未删除」。
  Object? _catDeletedAt(Map<String, dynamic> category) {
    final Object? raw = category['deletedAt'];
    if (raw == null) return null;
    if (raw is num && raw == 0) return null;
    return raw;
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
      conflicts.add(
        MergeConflict(
          module: module,
          id: id,
          reason: 'identity-mismatch',
          local: local,
          remote: remote,
        ),
      );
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
    conflicts.add(
      MergeConflict(
        module: module,
        id: id,
        reason: 'same-updatedAt',
        local: local,
        remote: remote,
      ),
    );
    return local;
  }

  /// 顶层方向没有父节点，顺序分歧由快照 `extra.__goalOrderAt` 裁决。
  ///
  /// 只有「两侧共有的顶层节点相对顺序不同」才算顺序分歧；单纯新增节点不算，
  /// 避免把普通新增误判成排序冲突。
  bool _goalOrderLocalBase(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
    Snapshot localSnapshot,
    Snapshot remoteSnapshot,
    MergeStats stats,
    List<MergeConflict> conflicts,
    List<String> logs,
  ) {
    final List<String> localIds = <String>[for (final n in local) idOf(n)];
    final List<String> remoteIds = <String>[for (final n in remote) idOf(n)];
    final Set<String> localSet = localIds.toSet();
    final Set<String> remoteSet = remoteIds.toSet();
    final List<String> sharedLocal = <String>[
      for (final String id in localIds)
        if (remoteSet.contains(id)) id,
    ];
    final List<String> sharedRemote = <String>[
      for (final String id in remoteIds)
        if (localSet.contains(id)) id,
    ];
    if (deepEquals(sharedLocal, sharedRemote)) return true;

    final int localAt = _orderAt(localSnapshot.extra[kGoalOrderField]);
    final int remoteAt = _orderAt(remoteSnapshot.extra[kGoalOrderField]);
    if (remoteAt > localAt) {
      stats.adoptedRemote++;
      logs.add('goal：顶层顺序按 $kGoalOrderField 取远端');
      return false;
    }
    if (localAt > remoteAt) {
      stats.keptLocal++;
      logs.add('goal：顶层顺序按 $kGoalOrderField 保留本机');
      return true;
    }

    // 两侧都没有更新的顺序时间却顺序不同：记为修改冲突并保留本机。
    stats.conflicts++;
    conflicts.add(
      MergeConflict(
        module: 'goal',
        id: kGoalOrderField,
        reason: 'same-updatedAt',
        local: <String, dynamic>{'order': localIds},
        remote: <String, dynamic>{'order': remoteIds},
      ),
    );
    return true;
  }

  int _orderAt(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) {
      return int.tryParse(raw) ??
          DateTime.tryParse(raw)?.millisecondsSinceEpoch ??
          0;
    }
    return 0;
  }

  /// 子节点顺序只比较 ID 序列，不比较子节点自身的 `updatedAt`。
  bool _sameOrder(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (idOf(a[i]) != idOf(b[i])) return false;
    }
    return true;
  }

  /// extra 以本机为准，远端补充本机没有的字段；`__goalOrderAt` 取较大值。
  Map<String, dynamic> _mergeExtra(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final Map<String, dynamic> out = <String, dynamic>{...remote, ...local};
    final int localAt = _orderAt(local[kGoalOrderField]);
    final int remoteAt = _orderAt(remote[kGoalOrderField]);
    final int at = localAt > remoteAt ? localAt : remoteAt;
    if (at > 0) out[kGoalOrderField] = at;
    return out;
  }

  bool _sameAsSnapshot(
    Map<String, List<Map<String, dynamic>>> data,
    List<Map<String, dynamic>> tombstones,
    List<Map<String, dynamic>> categories,
    Snapshot other, {
    bool ignoreOrder = false,
  }) {
    if (ignoreOrder) {
      // 上传只看内容集合：远端把新增记录插在别处时数组顺序不同，
      // 不代表内容有变化，不能因此回传整包（PRD §7.3「记录级合并」）。
      if (!_sameUnordered(
        tombstones,
        other.tombstones,
        keyOf: (Map<String, dynamic> t) => tombstoneKey('${t['type']}', '${t['id']}'),
      )) {
        return false;
      }
      // 分类池同理：按 gid 配对只比语义字段，顺序差异不算变化。
      if (!_sameUnordered(
        categories,
        other.categories,
        keyOf: gidOf,
        same: _catEquals,
      )) {
        return false;
      }
      for (final String module in kModules) {
        final bool same = module == 'goal'
            ? _sameUnordered(
                data[module] ?? const <Map<String, dynamic>>[],
                other.data[module] ?? const <Map<String, dynamic>>[],
                same: _sameNode,
              )
            : _sameUnordered(
                data[module] ?? const <Map<String, dynamic>>[],
                other.data[module] ?? const <Map<String, dynamic>>[],
              );
        if (!same) return false;
      }
      return true;
    }
    if (!deepEquals(tombstones, other.tombstones)) return false;
    // 分类池与桌面 `snapshotSame` 一致：只比语义字段，数组顺序不算差异。
    if (!_sameUnordered(
      categories,
      other.categories,
      keyOf: gidOf,
      same: _catEquals,
    )) {
      return false;
    }
    for (final String module in kModules) {
      if (!deepEquals(
        data[module] ?? const <Map<String, dynamic>>[],
        other.data[module] ?? const <Map<String, dynamic>>[],
      )) {
        return false;
      }
    }
    return true;
  }

  /// 两份快照内容是否完全一致（含数组顺序）。
  ///
  /// 写回前的竞态检查用：合并计算期间用户可能又改了本地，
  /// 只有这一份比对为 true 才允许把合并结果整体写回。
  bool sameContent(Snapshot a, Snapshot b) =>
      _sameAsSnapshot(a.data, a.tombstones, a.categories, b);

  /// 顺序无关的集合比较：同 id 的记录一一配对后比内容，顺序本身不算差异。
  bool _sameUnordered(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b, {
    String Function(Map<String, dynamic> entry)? keyOf,
    bool Function(Map<String, dynamic> a, Map<String, dynamic> b)? same,
  }) {
    if (a.length != b.length) return false;
    final String Function(Map<String, dynamic>) key = keyOf ?? idOf;
    final bool Function(Map<String, dynamic>, Map<String, dynamic>) equals =
        same ?? deepEquals;
    final Map<String, List<int>> byKey = <String, List<int>>{};
    for (int i = 0; i < b.length; i++) {
      (byKey[key(b[i])] ??= <int>[]).add(i);
    }
    final Set<int> used = <int>{};
    for (final Map<String, dynamic> item in a) {
      final List<int>? candidates = byKey[key(item)];
      if (candidates == null) return false;
      int found = -1;
      for (final int i in candidates) {
        if (used.contains(i)) continue;
        if (equals(item, b[i])) {
          found = i;
          break;
        }
      }
      if (found < 0) return false;
      used.add(found);
    }
    return true;
  }

  /// goal 节点比较：自身内容严格相等，子节点顺序无关地递归比较。
  bool _sameNode(Map<String, dynamic> a, Map<String, dynamic> b) {
    final Map<String, dynamic> left = Map<String, dynamic>.of(a)..remove('children');
    final Map<String, dynamic> right = Map<String, dynamic>.of(b)..remove('children');
    if (!deepEquals(left, right)) return false;
    return _sameUnordered(_children(a), _children(b), same: _sameNode);
  }

  /// goal 按节点 ID 递归合并（PRD §7.3）；删除清单命中节点时整棵子树丢弃。
  ///
  /// [localBase] 决定子顺序以哪一侧为基准：胜出侧顺序优先，另一侧独有的
  /// 子节点按对方顺序追加到尾部，再递归套用同一规则。
  List<Map<String, dynamic>> _mergeNodes(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
    Set<String> dead,
    MergeStats stats,
    List<MergeConflict> conflicts,
    List<String> logs, {
    required bool localBase,
  }) {
    final Map<String, Map<String, dynamic>> localById =
        <String, Map<String, dynamic>>{for (final l in local) idOf(l): l};
    final Map<String, Map<String, dynamic>> remoteById =
        <String, Map<String, dynamic>>{for (final r in remote) idOf(r): r};
    final List<Map<String, dynamic>> base = localBase ? local : remote;
    final List<Map<String, dynamic>> other = localBase ? remote : local;
    final Map<String, Map<String, dynamic>> otherById =
        localBase ? remoteById : localById;
    final Set<String> handled = <String>{};
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];

    for (final Map<String, dynamic> node in base) {
      final String id = idOf(node);
      handled.add(id);
      if (dead.contains(tombstoneKey('goal', id))) {
        stats.tombstoned++;
        continue;
      }
      final Map<String, dynamic>? otherNode = otherById[id];
      if (otherNode == null) {
        out.add(_pruneDead(node, dead, stats));
        if (localBase) {
          stats.localOnly++;
        } else {
          stats.remoteOnly++;
        }
        continue;
      }
      out.add(
        _resolveNode(
          localBase ? node : otherNode,
          localBase ? otherNode : node,
          dead,
          stats,
          conflicts,
          logs,
        ),
      );
    }

    for (final Map<String, dynamic> node in other) {
      final String id = idOf(node);
      if (handled.contains(id)) continue;
      if (dead.contains(tombstoneKey('goal', id))) {
        stats.tombstoned++;
        continue;
      }
      out.add(_pruneDead(node, dead, stats));
      if (localBase) {
        stats.remoteOnly++;
      } else {
        stats.localOnly++;
      }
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
    final bool sameContent = contentEquals(
      local,
      remote,
      ignore: const <String>{'children'},
    );
    final bool sameOrder = _sameOrder(localChildren, remoteChildren);

    bool localBase;
    if (sameContent && sameOrder) {
      // 内容与子顺序都相同：未变。
      stats.identical++;
      localBase = true;
    } else if (sameContent) {
      // 只有子顺序不同：按父节点 updatedAt 裁决。
      final int cmp = compareUpdatedAt(local, remote);
      if (cmp < 0) {
        stats.adoptedRemote++;
        localBase = false;
      } else if (cmp > 0) {
        stats.keptLocal++;
        localBase = true;
      } else {
        stats.conflicts++;
        conflicts.add(
          MergeConflict(
            module: 'goal',
            id: id,
            reason: 'same-updatedAt',
            local: local,
            remote: remote,
          ),
        );
        localBase = true;
      }
    } else {
      // 内容不同：先判身份，再按 updatedAt 裁决。
      final RecordIdentity localId = resolver.resolve('goal', local);
      final RecordIdentity remoteId = resolver.resolve('goal', remote);
      if (localId.source == IdentitySource.unknown ||
          remoteId.source == IdentitySource.unknown) {
        logs.add('goal/$id：身份未知，降级按 updatedAt 裁决');
        localBase = _newerIsLocal(local, remote, stats, conflicts);
      } else if (localId.key != remoteId.key) {
        // 身份不同＝撞号：保留本机，子节点仍按同一规则合并。
        stats.conflicts++;
        conflicts.add(
          MergeConflict(
            module: 'goal',
            id: id,
            reason: 'identity-mismatch',
            local: local,
            remote: remote,
          ),
        );
        localBase = true;
      } else {
        localBase = _newerIsLocal(local, remote, stats, conflicts);
      }
    }

    final Map<String, dynamic> base = Map<String, dynamic>.of(
      localBase ? local : remote,
    );
    if (localChildren.isNotEmpty || remoteChildren.isNotEmpty) {
      base['children'] = _mergeNodes(
        localChildren,
        remoteChildren,
        dead,
        stats,
        conflicts,
        logs,
        localBase: localBase,
      );
    }
    return base;
  }

  /// 按父节点 `updatedAt` 裁决，相同则记 `same-updatedAt` 冲突并保留本机。
  bool _newerIsLocal(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    MergeStats stats,
    List<MergeConflict> conflicts,
  ) {
    final int cmp = compareUpdatedAt(local, remote);
    if (cmp < 0) {
      stats.adoptedRemote++;
      return false;
    }
    if (cmp > 0) {
      stats.keptLocal++;
      return true;
    }
    stats.conflicts++;
    conflicts.add(
      MergeConflict(
        module: 'goal',
        id: idOf(local),
        reason: 'same-updatedAt',
        local: local,
        remote: remote,
      ),
    );
    return true;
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
