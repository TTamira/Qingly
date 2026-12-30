import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/merge.dart';
import 'package:qingxu_mobile/core/origin.dart';
import 'package:qingxu_mobile/core/schema.dart';

Map<String, dynamic> todo(
  String id, {
  String title = '任务',
  String updatedAt = '2026-11-01T00:00:00.000Z',
  Map<String, dynamic>? origin,
}) {
  return <String, dynamic>{
    'id': id,
    'title': title,
    'done': false,
    'date': '2026-11-14',
    'space': 'work',
    'createdAt': '2026-11-01T00:00:00.000Z',
    'updatedAt': updatedAt,
    'origin': ?origin,
  };
}

Map<String, dynamic> goalNode(
  String id, {
  String title = '目标',
  String updatedAt = '2026-11-01T00:00:00.000Z',
  List<Map<String, dynamic>> children = const <Map<String, dynamic>>[],
}) {
  return <String, dynamic>{
    'id': id,
    'lv': 'goal',
    'title': title,
    'children': children,
    'createdAt': '2026-11-01T00:00:00.000Z',
    'updatedAt': updatedAt,
  };
}

/// 桌面端 `__cats` 的真实形状：`scope` 是数组，`deletedAt` 始终存在（未删除为 null）。
Map<String, dynamic> category(
  String gid, {
  String name = '工作',
  int order = 0,
  String color = '#5F7A99',
  List<String> scope = const <String>['todo', 'review'],
  int? deletedAt,
  String updatedAt = '2026-11-01T00:00:00.000Z',
}) {
  return <String, dynamic>{
    'gid': gid,
    'name': name,
    'order': order,
    'color': color,
    'scope': scope,
    'deletedAt': deletedAt,
    'updatedAt': updatedAt,
  };
}

Snapshot snapshot({
  List<Map<String, dynamic>> todo = const <Map<String, dynamic>>[],
  List<Map<String, dynamic>> goal = const <Map<String, dynamic>>[],
  List<Map<String, dynamic>> tombstones = const <Map<String, dynamic>>[],
  List<Map<String, dynamic>> categories = const <Map<String, dynamic>>[],
  Map<String, dynamic> extra = const <String, dynamic>{},
}) {
  return Snapshot(
    data: <String, List<Map<String, dynamic>>>{
      'todo': List<Map<String, dynamic>>.of(todo),
      'goal': List<Map<String, dynamic>>.of(goal),
    },
    tombstones: List<Map<String, dynamic>>.of(tombstones),
    categories: List<Map<String, dynamic>>.of(categories),
    extra: Map<String, dynamic>.of(extra),
  );
}

List<String> childIds(Map<String, dynamic> node) => <String>[
  for (final dynamic child in (node['children'] as List<dynamic>? ??
      const <dynamic>[]))
    idOf(asRecordMap(child)!),
];

void main() {
  const MergeEngine engine = MergeEngine();

  test('内容相同：跳过并保留本机', () {
    final MergeOutcome out = engine.merge(
      snapshot(todo: <Map<String, dynamic>>[todo('1')]),
      snapshot(todo: <Map<String, dynamic>>[todo('1')]),
    );
    expect(out.snapshot.records('todo').length, 1);
    expect(out.stats.identical, 1);
    expect(out.conflicts, isEmpty);
  });

  test('单端改过：远端较新取远端', () {
    final MergeOutcome out = engine.merge(
      snapshot(todo: <Map<String, dynamic>>[todo('1', title: '旧')]),
      snapshot(todo: <Map<String, dynamic>>[
        todo('1', title: '新', updatedAt: '2026-11-02T00:00:00.000Z'),
      ]),
    );
    expect(out.snapshot.records('todo').single['title'], '新');
    expect(out.stats.adoptedRemote, 1);
  });

  test('单端改过：本机较新保留本机', () {
    final MergeOutcome out = engine.merge(
      snapshot(todo: <Map<String, dynamic>>[
        todo('1', title: '本机新', updatedAt: '2026-11-03T00:00:00.000Z'),
      ]),
      snapshot(todo: <Map<String, dynamic>>[todo('1', title: '远端旧')]),
    );
    expect(out.snapshot.records('todo').single['title'], '本机新');
    expect(out.stats.keptLocal, 1);
  });

  test('两端都改且内容不同、updatedAt 相同：记冲突并保留本机', () {
    final MergeOutcome out = engine.merge(
      snapshot(todo: <Map<String, dynamic>>[todo('1', title: '本机版')]),
      snapshot(todo: <Map<String, dynamic>>[todo('1', title: '远端版')]),
    );
    expect(out.snapshot.records('todo').single['title'], '本机版');
    expect(out.stats.conflicts, 1);
    expect(out.conflicts.single.reason, 'same-updatedAt');
    expect(out.conflicts.single.remote['title'], '远端版');
  });

  test('本机独有保留、远端独有并入', () {
    final MergeOutcome out = engine.merge(
      snapshot(todo: <Map<String, dynamic>>[todo('1')]),
      snapshot(todo: <Map<String, dynamic>>[todo('2')]),
    );
    expect(
      out.snapshot.records('todo').map((Map<String, dynamic> e) => e['id']),
      <String>['1', '2'],
    );
    expect(out.stats.localOnly, 1);
    expect(out.stats.remoteOnly, 1);
  });

  test('身份不同（同 ID 不同 origin）：视为撞号，双方保留本机且不比较时间', () {
    final MergeOutcome out = engine.merge(
      snapshot(todo: <Map<String, dynamic>>[
        todo('1', title: '本机', origin: <String, dynamic>{
          'deviceId': 'A',
          'createdAt': 1000,
        }),
      ]),
      snapshot(todo: <Map<String, dynamic>>[
        todo('1', title: '远端', updatedAt: '2026-12-01T00:00:00.000Z',
            origin: <String, dynamic>{'deviceId': 'B', 'createdAt': 2000}),
      ]),
    );
    expect(out.snapshot.records('todo').single['title'], '本机');
    expect(out.conflicts.single.reason, 'identity-mismatch');
  });

  test('删除清单：删除本机记录并阻止远端旧副本复活', () {
    final MergeOutcome out = engine.merge(
      snapshot(
        todo: <Map<String, dynamic>>[todo('1')],
        tombstones: <Map<String, dynamic>>[
          makeTombstone(type: 'todo', id: '1', deletedAt: 100),
        ],
      ),
      snapshot(todo: <Map<String, dynamic>>[todo('1')]),
    );
    expect(out.snapshot.records('todo'), isEmpty);
    expect(out.stats.tombstoned, 1);
  });

  test('删除清单同 (type,id) 取较早的 deletedAt', () {
    final MergeOutcome out = engine.merge(
      snapshot(tombstones: <Map<String, dynamic>>[
        makeTombstone(type: 'todo', id: '1', deletedAt: 300),
      ]),
      snapshot(tombstones: <Map<String, dynamic>>[
        makeTombstone(type: 'todo', id: '1', deletedAt: 200),
      ]),
    );
    expect(out.snapshot.tombstones.single['deletedAt'], 200);
  });

  test('goal 递归合并：仅合并子节点新增，父节点取较新版本', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', title: '本机父',
            updatedAt: '2026-11-05T00:00:00.000Z',
            children: <Map<String, dynamic>>[goalNode('11')]),
      ]),
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', title: '远端父',
            children: <Map<String, dynamic>>[goalNode('12')]),
      ]),
    );
    final Map<String, dynamic> root = out.snapshot.records('goal').single;
    expect(root['title'], '本机父');
    final List<dynamic> children = root['children'] as List<dynamic>;
    expect(children.length, 2);
  });

  test('goal 删除清单命中节点：整棵子树丢弃', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', children: <Map<String, dynamic>>[goalNode('11')]),
      ]),
      snapshot(
        goal: <Map<String, dynamic>>[
          goalNode('10', children: <Map<String, dynamic>>[goalNode('11')]),
        ],
        tombstones: <Map<String, dynamic>>[
          makeTombstone(type: 'goal', id: '11', deletedAt: 100),
        ],
      ),
    );
    final Map<String, dynamic> root = out.snapshot.records('goal').single;
    expect((root['children'] as List<dynamic>), isEmpty);
  });

  test('goal 子顺序不同、父 updatedAt 不同：取较新一方的顺序', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', updatedAt: '2026-11-01T00:00:00.000Z',
            children: <Map<String, dynamic>>[goalNode('11'), goalNode('12')]),
      ]),
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', updatedAt: '2026-11-02T00:00:00.000Z',
            children: <Map<String, dynamic>>[goalNode('12'), goalNode('11')]),
      ]),
    );
    final Map<String, dynamic> root = out.snapshot.records('goal').single;
    expect(childIds(root), <String>['12', '11']);
    expect(out.stats.adoptedRemote, 1);
    expect(out.conflicts, isEmpty);
  });

  test('goal 只有子顺序不同、父 updatedAt 相同：记冲突并保留本机顺序', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10',
            children: <Map<String, dynamic>>[goalNode('11'), goalNode('12')]),
      ]),
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10',
            children: <Map<String, dynamic>>[goalNode('12'), goalNode('11')]),
      ]),
    );
    final Map<String, dynamic> root = out.snapshot.records('goal').single;
    expect(childIds(root), <String>['11', '12']);
    expect(out.conflicts.single.reason, 'same-updatedAt');
    expect(out.conflicts.single.id, '10');
  });

  test('goal 内容与顺序都不同：胜出侧顺序优先，另一侧独有子节点追加尾部', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', title: '本机父',
            updatedAt: '2026-11-03T00:00:00.000Z',
            children: <Map<String, dynamic>>[goalNode('11'), goalNode('12')]),
      ]),
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', title: '远端父',
            updatedAt: '2026-11-01T00:00:00.000Z',
            children: <Map<String, dynamic>>[goalNode('12'), goalNode('13')]),
      ]),
    );
    final Map<String, dynamic> root = out.snapshot.records('goal').single;
    expect(root['title'], '本机父');
    expect(childIds(root), <String>['11', '12', '13']);
    expect(out.stats.keptLocal, 1);
  });

  test('goal 顶层顺序：__goalOrderAt 较大的一侧优先，并随 extra 透传', () {
    final MergeOutcome out = engine.merge(
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g1'), goalNode('g2')],
        extra: <String, dynamic>{kGoalOrderField: 100},
      ),
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g2'), goalNode('g1')],
        extra: <String, dynamic>{kGoalOrderField: 200},
      ),
    );
    expect(
      out.snapshot.records('goal').map(idOf),
      <String>['g2', 'g1'],
    );
    expect(out.snapshot.extra[kGoalOrderField], 200);
    expect(out.snapshot.toJson()[kGoalOrderField], 200);
    expect(out.stats.adoptedRemote, 1);
    expect(out.conflicts, isEmpty);
  });

  test('goal 顶层顺序：两侧 __goalOrderAt 相同则记冲突并保留本机顺序', () {
    final MergeOutcome out = engine.merge(
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g1'), goalNode('g2')],
        extra: <String, dynamic>{kGoalOrderField: 100},
      ),
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g2'), goalNode('g1')],
        extra: <String, dynamic>{kGoalOrderField: 100},
      ),
    );
    expect(out.snapshot.records('goal').map(idOf), <String>['g1', 'g2']);
    expect(out.conflicts.single.id, kGoalOrderField);
    expect(out.conflicts.single.reason, 'same-updatedAt');
  });

  test('goal 顶层只新增节点不算顺序分歧', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[goalNode('g1')]),
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g1'), goalNode('g2')],
        extra: <String, dynamic>{kGoalOrderField: 200},
      ),
    );
    expect(out.snapshot.records('goal').map(idOf), <String>['g1', 'g2']);
    expect(out.conflicts, isEmpty);
    expect(out.stats.remoteOnly, 1);
  });

  test('extra 字段透传：远端独有字段保留，__goalOrderAt 取较大值', () {
    final MergeOutcome out = engine.merge(
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g1')],
        extra: <String, dynamic>{kGoalOrderField: 300, 'localOnly': 1},
      ),
      snapshot(
        goal: <Map<String, dynamic>>[goalNode('g1')],
        extra: <String, dynamic>{kGoalOrderField: 200, 'remoteOnly': 'x'},
      ),
    );
    expect(out.snapshot.extra['remoteOnly'], 'x');
    expect(out.snapshot.extra['localOnly'], 1);
    expect(out.snapshot.extra[kGoalOrderField], 300);
    expect(out.conflicts, isEmpty);
  });

  test('顺序类差异会反映为「与远端不同」，避免本机胜出时不上传', () {
    final MergeOutcome out = engine.merge(
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10', updatedAt: '2026-11-05T00:00:00.000Z',
            children: <Map<String, dynamic>>[goalNode('11'), goalNode('12')]),
      ]),
      snapshot(goal: <Map<String, dynamic>>[
        goalNode('10',
            children: <Map<String, dynamic>>[goalNode('12'), goalNode('11')]),
      ]),
    );
    expect(out.stats.keptLocal, 1);
    expect(out.changedVsLocal, isFalse);
    expect(out.changedVsRemote, isTrue);
  });

  test('身份解析不写回：旧记录解析后仍无 origin 字段', () {
    const OriginResolver resolver = OriginResolver();
    final Map<String, dynamic> legacy = <String, dynamic>{'id': 1700000000000};
    final RecordIdentity identity = resolver.resolve('todo', legacy);
    expect(identity.source, IdentitySource.legacy);
    expect(identity.key, 'origin:legacy:1700000000000');
    expect(legacy.containsKey('origin'), isFalse);
  });

  test('目标节点 ID 混有两种来源，一律按未知身份处理', () {
    const OriginResolver resolver = OriginResolver();
    for (final int id in <int>[1700000000000, 17000000000001]) {
      final RecordIdentity identity =
          resolver.resolve('goal', <String, dynamic>{'id': id});
      expect(identity.source, IdentitySource.unknown);
    }
  });

  test('分类池往返：顶层 __cats 原样读出并写回', () {
    final Snapshot parsed = Snapshot.fromJson(<String, dynamic>{
      'app': kAppTag,
      'version': kSnapshotVersion,
      kCategoriesField: <Map<String, dynamic>>[category('g1')],
      'data': <String, dynamic>{},
    });

    expect(parsed.categories.single['gid'], 'g1');
    expect(parsed.extra.containsKey(kCategoriesField), isFalse);

    final Map<String, dynamic> out = parsed.toJson();
    expect(out[kCategoriesField], isA<List<dynamic>>());
    expect((out[kCategoriesField] as List<dynamic>).length, 1);
    expect((out[kCategoriesField] as List<dynamic>).single, category('g1'));
    // 落盘再读一次仍然在：不能读一次就丢。
    final Snapshot again =
        Snapshot.fromJson(Map<String, dynamic>.from(out));
    expect(again.categories.single['name'], '工作');
  });

  test('远端有分类池、本机没有：采用远端分类', () {
    final MergeOutcome out = engine.merge(
      snapshot(),
      snapshot(categories: <Map<String, dynamic>>[category('g1')]),
    );

    expect(out.snapshot.categories.single['gid'], 'g1');
    expect(out.changedVsLocal, isTrue, reason: '本机需要落盘远端分类');
    expect(out.changedVsRemote, isFalse, reason: '远端已经是最新，不必回传');
  });

  test('本机有分类池、远端没有：保留本机分类并上传，不能抹空', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[category('g1')]),
      snapshot(),
    );

    expect(out.snapshot.categories.single['gid'], 'g1');
    expect(out.changedVsLocal, isFalse);
    expect(out.changedVsRemote, isTrue, reason: '远端缺分类池，要把本机的传上去');
  });

  test('两侧分类池完全一致：不产生上传也不回写', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[category('g1')]),
      snapshot(categories: <Map<String, dynamic>>[category('g1')]),
    );

    expect(out.changedVsLocal, isFalse);
    expect(out.changedVsRemote, isFalse);
    expect(out.snapshot.categories.length, 1);
  });

  test('同名不同 gid：按 gid 配对，两个分类都保留', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[category('g1', name: '阅读')]),
      snapshot(categories: <Map<String, dynamic>>[category('g2', name: '阅读')]),
    );

    expect(
      out.snapshot.categories.map((Map<String, dynamic> c) => c['gid']),
      <String>['g1', 'g2'],
    );
    expect(out.changedVsLocal, isTrue);
    expect(out.changedVsRemote, isTrue);
  });

  test('同 gid 两端都改：updatedAt 较晚的一方胜出', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', name: '本机改名', updatedAt: '2026-11-03T00:00:00.000Z'),
      ]),
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', name: '远端改名', updatedAt: '2026-11-02T00:00:00.000Z'),
      ]),
    );

    expect(out.snapshot.categories.single['name'], '本机改名');
    expect(out.changedVsLocal, isFalse);
    expect(out.changedVsRemote, isTrue);
  });

  test('单侧软删：较新的软删随 updatedAt 传播，不复活也不丢弃', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', deletedAt: 5000, updatedAt: '2026-11-05T00:00:00.000Z'),
      ]),
      snapshot(categories: <Map<String, dynamic>>[category('g1')]),
    );

    expect(out.snapshot.categories.single['gid'], 'g1');
    expect(out.snapshot.categories.single['deletedAt'], 5000, reason: '软删要保留并向外传播');
    expect(out.changedVsLocal, isFalse);
    expect(out.changedVsRemote, isTrue);
  });

  test('软删后又被改名：改名较新时以改名版本胜出（可恢复）', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', name: '恢复后', updatedAt: '2026-11-06T00:00:00.000Z'),
      ]),
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', deletedAt: 5000, updatedAt: '2026-11-05T00:00:00.000Z'),
      ]),
    );

    expect(out.snapshot.categories.single['deletedAt'], isNull);
    expect(out.snapshot.categories.single['name'], '恢复后');
  });

  test('分类池顺序不同但内容一致：不算与远端有差异', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', order: 0),
        category('g2', name: '生活', order: 1),
      ]),
      snapshot(categories: <Map<String, dynamic>>[
        category('g2', name: '生活', order: 1),
        category('g1', order: 0),
      ]),
    );

    expect(out.changedVsRemote, isFalse);
    expect(out.snapshot.categories.length, 2);
  });

  test('分类仅 updatedAt 不同：不算变化，也不回传', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', updatedAt: '2026-11-03T00:00:00.000Z'),
      ]),
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', updatedAt: '2026-11-01T00:00:00.000Z'),
      ]),
    );

    expect(out.changedVsLocal, isFalse, reason: 'updatedAt 不参与「是否变化」判断');
    expect(out.changedVsRemote, isFalse, reason: '只差 updatedAt 不应触发整包回传');
    expect(out.snapshot.categories.single['gid'], 'g1');
  });

  test('分类 scope 顺序不同：不算变化，也不回传', () {
    final MergeOutcome out = engine.merge(
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', scope: <String>['todo', 'review']),
      ]),
      snapshot(categories: <Map<String, dynamic>>[
        category('g1', scope: <String>['review', 'todo']),
      ]),
    );

    expect(out.changedVsLocal, isFalse, reason: 'scope 排序后比较');
    expect(out.changedVsRemote, isFalse);
    expect(out.snapshot.categories.single['gid'], 'g1');
  });

  test('sameContent 把分类池算进内容比较', () {
    final Snapshot a = snapshot(categories: <Map<String, dynamic>>[category('g1')]);
    final Snapshot b = snapshot(categories: <Map<String, dynamic>>[category('g2')]);
    expect(engine.sameContent(a, a.copy()), isTrue);
    expect(engine.sameContent(a, b), isFalse);

    final Snapshot withDeleted = snapshot(categories: <Map<String, dynamic>>[
      category('g1', deletedAt: 100),
    ]);
    expect(engine.sameContent(a, withDeleted), isFalse);
  });
}
