/// 记录身份（PRD §4.3、§7.3 方案 B）。
///
/// 身份解析是**只读过程**：解析结果不写回记录。
/// 若在编辑旧记录时补写 `origin`，写入的会是当前设备的 `deviceId`，而另一端仍推导为
/// `legacy`，同一条记录会被判成撞号并拆成两条——这是「算出来但不写回」的根本原因。
library;

import 'schema.dart';

/// 桌面端各模块 ID 生成规则，按记录类型分别判定（PRD §7.3 / D11）。
///
/// 依据：任务类记录统一由 `newItem` 创建，`base.id = Date.now()`（裸毫秒）；
/// 目标节点混有两种来源——用户新建为裸毫秒，内置示范树由
/// `injectPythonGoalOnce()` 以 `Date.now()*10 + 序号` 生成，单看 ID 无法判别，
/// 因此一律判为未知身份、不推导。不得对所有模块统一使用 `Math.floor(id / 10)`。
enum IdRule {
  /// 未核验或无法可靠反推：不据此推导身份。
  unknown,

  /// 模块 ID 直接是毫秒时间戳。
  epochMs,
}

class IdRules {
  const IdRules(this._rules);

  final Map<String, IdRule> _rules;

  IdRule of(String module) => _rules[module] ?? IdRule.unknown;

  /// 已核验的规则：todo / schedule / review / idea 来自 `newItem`，ID 为裸毫秒；
  /// goal 未列入，按未知身份处理。
  static const IdRules verified = IdRules(<String, IdRule>{
    'todo': IdRule.epochMs,
    'schedule': IdRule.epochMs,
    'review': IdRule.epochMs,
    'idea': IdRule.epochMs,
  });
}

enum IdentitySource { origin, legacy, unknown }

class RecordIdentity {
  const RecordIdentity(this.key, this.source);

  final String key;
  final IdentitySource source;

  bool isSameAs(Object? other) => other is RecordIdentity && other.key == key;

  @override
  String toString() => key;
}

class OriginResolver {
  const OriginResolver({
    this.rules = IdRules.verified,
    this.now,
  });

  final IdRules rules;
  final DateTime Function()? now;

  /// 2000-01-01，用于排除明显不可能是毫秒时间戳的 ID。
  static const int _minEpochMs = 946684800000;

  /// 解析记录的有效身份，**不修改记录**（PRD §4.3）。
  RecordIdentity resolve(String module, Map<String, dynamic> record) {
    final Object? origin = record['origin'];
    if (origin is Map) {
      final Object? deviceId = origin['deviceId'];
      final Object? createdAt = origin['createdAt'];
      if (deviceId is String && deviceId.isNotEmpty && createdAt is num) {
        return RecordIdentity(
          'origin:$deviceId:${createdAt.toInt()}',
          IdentitySource.origin,
        );
      }
    }

    final IdRule rule = rules.of(module);
    if (rule == IdRule.unknown) {
      return RecordIdentity('unknown:${idOf(record)}', IdentitySource.unknown);
    }

    final int? rawId = int.tryParse(idOf(record));
    if (rawId == null) {
      return RecordIdentity('unknown:${idOf(record)}', IdentitySource.unknown);
    }
    final int? createdAtMs = rule == IdRule.epochMs ? rawId : null;
    if (createdAtMs == null || !_plausible(createdAtMs)) {
      return RecordIdentity('unknown:${idOf(record)}', IdentitySource.unknown);
    }
    // 旧记录推导出的身份：deviceId 固定为 `legacy`，创建时间由 ID 反推。
    return RecordIdentity('origin:legacy:$createdAtMs', IdentitySource.legacy);
  }

  bool _plausible(int epochMs) {
    final DateTime current = (now ?? DateTime.now)();
    final int upper = current.millisecondsSinceEpoch + const Duration(days: 1).inMilliseconds;
    return epochMs >= _minEpochMs && epochMs <= upper;
  }
}

/// 新建记录时写入的 `origin`；创建后不得再修改（PRD §4.3）。
Map<String, dynamic> originForNewRecord({
  required String deviceId,
  required int createdAtMs,
}) {
  return <String, dynamic>{
    'deviceId': deviceId,
    'createdAt': createdAtMs,
  };
}
