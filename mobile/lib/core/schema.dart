/// 数据契约：模块常量、记录级元数据与快照结构。
///
/// 口径来源：MOBILE_PRD.md v1.3 §4（数据模型）与 §4.6（同步快照格式）。
library;

const String kAppTag = 'personal-workbench';

/// 快照顶层 `version`，跟随桌面端 `BACKUP_VERSION` 常量，实际值为 `1`。
///
/// 桌面端另有一个 `SCHEMA_VERSION = 2` 表示数据结构版本，与快照 `version` 无关，不得混用。
const int kSnapshotVersion = 1;

/// 同步快照只包含的工作区业务模块（PRD §4.6）。
const List<String> kModules = <String>[
  'todo',
  'schedule',
  'goal',
  'review',
  'idea',
];

/// 快照顶层的分类池字段。
///
/// 桌面端把可配置分类池挂在快照顶层而不放进 `data`：它是「配置」而非业务记录，
/// 每项含 `gid`、名称、`order`、颜色、`scope`、`deletedAt`、`updatedAt`。
/// 必须原样往返并参与合并，否则移动端一读一写就会把桌面端的分类抹空。
const String kCategoriesField = '__cats';

/// 记录级元数据；比较「业务内容是否相同」时忽略这些字段。
const Set<String> kMetaFields = <String>{
  'updatedAt',
  'version',
  'origin',
  'deletedAt',
};

class SchemaException implements Exception {
  const SchemaException(this.message);

  final String message;

  @override
  String toString() => 'SchemaException: $message';
}

String idOf(Map<String, dynamic> record) => '${record['id']}';

/// 分类池条目按 `gid` 配对；缺失时返回空串，由调用方按「无法配对」处理。
String gidOf(Map<String, dynamic> category) => '${category['gid'] ?? ''}';

int? updatedAtMillis(Map<String, dynamic> record) {
  final Object? raw = record['updatedAt'];
  if (raw is num) return raw.toInt();
  if (raw is String) return DateTime.tryParse(raw)?.millisecondsSinceEpoch;
  return null;
}

/// `updatedAt` 缺失按最旧处理，避免缺失记录覆盖已有记录。
int compareUpdatedAt(Map<String, dynamic> a, Map<String, dynamic> b) {
  final int? am = updatedAtMillis(a);
  final int? bm = updatedAtMillis(b);
  if (am == null && bm == null) return 0;
  if (am == null) return -1;
  if (bm == null) return 1;
  return am.compareTo(bm);
}

/// 比较业务内容：忽略记录级元数据与调用方指定字段（例如 goal 的 `children`）。
bool contentEquals(
  Map<String, dynamic> a,
  Map<String, dynamic> b, {
  Set<String> ignore = const <String>{},
}) {
  return deepEquals(_strip(a, ignore), _strip(b, ignore));
}

/// 深度比较任意 JSON 值（含数组顺序）。
bool deepEquals(Object? a, Object? b) => _deepEquals(a, b);

Map<String, dynamic> _strip(Map<String, dynamic> src, Set<String> ignore) {
  final Map<String, dynamic> out = <String, dynamic>{};
  src.forEach((String key, Object? value) {
    if (kMetaFields.contains(key) || ignore.contains(key)) return;
    out[key] = value;
  });
  return out;
}

bool _deepEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final Object? key in a.keys) {
      if (!b.containsKey(key)) return false;
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

String newIdString() => '${DateTime.now().millisecondsSinceEpoch}';

String nowIso() => DateTime.now().toUtc().toIso8601String();

Map<String, dynamic>? asRecordMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

/// 本地数据快照 / 同步快照（PRD §4.6）。
///
/// 顶层为 `app`、`version`、`__tombstones`、`__cats`、`data`；`data` 只含工作区业务模块，
/// 不包含私人记录、本地资料与设备本地配置。未知顶层字段保存在 [extra] 中，
/// 读写后原样保留（PRD §8.6）。
class Snapshot {
  Snapshot({
    Map<String, List<Map<String, dynamic>>>? data,
    List<Map<String, dynamic>>? tombstones,
    List<Map<String, dynamic>>? categories,
    this.version = kSnapshotVersion,
    Map<String, dynamic>? extra,
  }) : data = data ?? <String, List<Map<String, dynamic>>>{},
       tombstones = tombstones ?? <Map<String, dynamic>>[],
       categories = categories ?? <Map<String, dynamic>>[],
       extra = extra ?? <String, dynamic>{};

  factory Snapshot.empty() => Snapshot();

  /// 从 JSON 解析；仅当 `version` 高于本端支持的 `BACKUP_VERSION` 时拒绝（PRD §4.6）。
  factory Snapshot.fromJson(Map<String, dynamic> json) {
    final Object? rawVersion = json['version'];
    if (rawVersion is num && rawVersion.toInt() > kSnapshotVersion) {
      throw SchemaException('快照 version=$rawVersion 高于本端支持值 $kSnapshotVersion');
    }

    final Map<String, List<Map<String, dynamic>>> data =
        <String, List<Map<String, dynamic>>>{};
    final Map<String, dynamic>? rawData = asRecordMap(json['data']);
    if (rawData != null) {
      for (final String module in kModules) {
        final Object? list = rawData[module];
        if (list is List) {
          data[module] = list
              .map((Object? e) => asRecordMap(e))
              .whereType<Map<String, dynamic>>()
              .toList();
        }
      }
    }

    final List<Map<String, dynamic>> tombstones = <Map<String, dynamic>>[];
    final Object? rawTombstones = json['__tombstones'];
    if (rawTombstones is List) {
      for (final Object? e in rawTombstones) {
        final Map<String, dynamic>? t = asRecordMap(e);
        if (t != null) tombstones.add(t);
      }
    }

    // 分类池原样读入：缺失即视为「对端还没有分类池」，由合并侧保留本机，不能当成空池覆盖。
    final List<Map<String, dynamic>> categories = <Map<String, dynamic>>[];
    final Object? rawCategories = json[kCategoriesField];
    if (rawCategories is List) {
      for (final Object? e in rawCategories) {
        final Map<String, dynamic>? c = asRecordMap(e);
        if (c != null) categories.add(c);
      }
    }

    final Map<String, dynamic> extra = <String, dynamic>{};
    json.forEach((String key, Object? value) {
      if (key == 'app' ||
          key == 'version' ||
          key == 'data' ||
          key == kCategoriesField ||
          key == '__tombstones') {
        return;
      }
      extra[key] = value;
    });

    return Snapshot(
      data: data,
      tombstones: tombstones,
      categories: categories,
      version: rawVersion is num ? rawVersion.toInt() : kSnapshotVersion,
      extra: extra,
    );
  }

  Map<String, List<Map<String, dynamic>>> data;
  List<Map<String, dynamic>> tombstones;

  /// 顶层分类池（`__cats`）；空列表表示本端还没有分类池。
  List<Map<String, dynamic>> categories;

  final int version;
  final Map<String, dynamic> extra;

  List<Map<String, dynamic>> records(String module) =>
      data.putIfAbsent(module, () => <Map<String, dynamic>>[]);

  /// 浅层复制模块列表与记录，供「修改后整体替换」使用，避免就地改写入参快照。
  Snapshot copy() {
    return Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        for (final String key in data.keys)
          key: <Map<String, dynamic>>[
            for (final Map<String, dynamic> record
                in data[key] ?? const <Map<String, dynamic>>[])
              Map<String, dynamic>.of(record),
          ],
      },
      tombstones: <Map<String, dynamic>>[
        for (final Map<String, dynamic> item in tombstones)
          Map<String, dynamic>.of(item),
      ],
      categories: <Map<String, dynamic>>[
        for (final Map<String, dynamic> item in categories)
          Map<String, dynamic>.of(item),
      ],
      version: version,
      extra: Map<String, dynamic>.of(extra),
    );
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> out = <String, dynamic>{
      ...extra,
      'app': kAppTag,
      'version': version,
      'exportedAt': nowIso(),
      '__tombstones': tombstones,
      'data': <String, dynamic>{
        for (final String module in kModules) module: records(module),
      },
      // 放在 extra 之后：即使 extra 里残留同名键，也以本字段为准。
      kCategoriesField: categories,
    };
    return out;
  }
}

/// 删除清单条目键：按 `(type, id)` 去重（PRD §7.4）。
String tombstoneKey(String type, String id) => '$type::$id';

Map<String, dynamic> makeTombstone({
  required String type,
  required String id,
  required int deletedAt,
  String? src,
}) {
  return <String, dynamic>{
    'id': id,
    'type': type,
    'deletedAt': deletedAt,
    'src': ?src,
  };
}
