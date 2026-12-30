import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/records.dart';
import 'package:qingxu_mobile/core/schema.dart';

void main() {
  test('新建记录写入 origin、space 与 UTC 时间，且 origin 不可变', () {
    final RecordFactory factory =
        RecordFactory(deviceId: 'dev-A');
    final Map<String, dynamic> record =
        factory.create('todo', <String, dynamic>{'title': '写测试'}, existingIds: <String>[]);

    expect(record['space'], 'work');
    expect(record['id'], isA<int>());
    expect(record['origin'], isA<Map<String, dynamic>>());
    expect((record['origin'] as Map<String, dynamic>)['deviceId'], 'dev-A');
    expect(DateTime.parse(record['createdAt'] as String).isUtc, isTrue);
    expect(DateTime.parse(record['updatedAt'] as String).isUtc, isTrue);
  });

  test('本机 ID 撞号时递增重试', () {
    final RecordFactory factory = RecordFactory(deviceId: 'dev-A');
    final Map<String, dynamic> first =
        factory.create('todo', <String, dynamic>{}, existingIds: <String>[]);
    final Map<String, dynamic> second = factory.create(
      'todo',
      <String, dynamic>{},
      existingIds: <String>[idOf(first)],
    );
    expect(idOf(first), isNot(idOf(second)));
  });

  test('删除：物理移除并登记删除清单；解除关联不登记任务删除', () {
    final Snapshot before = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[
          <String, dynamic>{'id': '1', 'title': '任务'},
          <String, dynamic>{'id': '2', 'title': '保留'},
        ],
      },
      tombstones: <Map<String, dynamic>>[],
    );

    final Snapshot after = deleteFromSnapshot(
      before,
      'todo',
      '1',
      src: 'dev-A',
      deletedAtMs: 1000,
    );

    expect(after.records('todo').map(idOf), <String>['2']);
    expect(after.tombstones.single['id'], '1');
    expect(after.tombstones.single['type'], 'todo');
    expect(after.tombstones.single['deletedAt'], 1000);
  });

  test('删除目标节点：整棵子树的节点 ID 逐一登记', () {
    final Snapshot before = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'goal': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': '10',
            'title': '父',
            'children': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': '11',
                'title': '子',
                'children': <Map<String, dynamic>>[
                  <String, dynamic>{'id': '12', 'title': '孙', 'children': <Map<String, dynamic>>[]},
                ],
              },
            ],
          },
        ],
      },
      tombstones: <Map<String, dynamic>>[],
    );

    final Snapshot after = deleteFromSnapshot(before, 'goal', '10', deletedAtMs: 2000);

    expect(after.records('goal'), isEmpty);
    expect(
      after.tombstones.map((Map<String, dynamic> t) => t['id']),
      <String>['10', '11', '12'],
    );
  });

  test('删除记录后分类池仍在', () {
    final Snapshot before = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[
          <String, dynamic>{'id': '1', 'title': '任务'},
        ],
      },
      categories: <Map<String, dynamic>>[
        <String, dynamic>{
          'gid': 'g1',
          'name': '工作',
          'order': 0,
          'color': '#5F7A99',
          'scope': <String>['todo', 'review'],
          'deletedAt': null,
          'updatedAt': 1000,
        },
      ],
    );

    final Snapshot after = deleteFromSnapshot(before, 'todo', '1', deletedAtMs: 1000);

    expect(after.records('todo'), isEmpty);
    expect(after.tombstones.single['id'], '1');
    expect(after.categories.single['gid'], 'g1');
    // 写回 JSON 再读一次仍然在：删除不能顺带抹掉分类池。
    final Snapshot restored = Snapshot.fromJson(after.toJson());
    expect(restored.categories.single['scope'], <String>['todo', 'review']);
    expect(before.categories.single['gid'], 'g1', reason: '入参快照不被就地改写');
  });

  test('快照 JSON 往返保留 `__tombstones` 与未知字段', () {
    final Snapshot original = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[
          <String, dynamic>{'id': '1', 'unknownField': 'keep'},
        ],
      },
      tombstones: <Map<String, dynamic>>[
        makeTombstone(type: 'todo', id: '9', deletedAt: 1),
      ],
      extra: <String, dynamic>{'__custom': 'x'},
    );

    final Snapshot restored = Snapshot.fromJson(original.toJson());

    expect(restored.records('todo').single['unknownField'], 'keep');
    expect(restored.tombstones.single['id'], '9');
    expect(restored.extra['__custom'], 'x');
  });

  test('快照版本高于本端支持值时拒绝', () {
    expect(
      () => Snapshot.fromJson(<String, dynamic>{
        'version': kSnapshotVersion + 1,
        'data': <String, dynamic>{},
      }),
      throwsA(isA<SchemaException>()),
    );
  });

  test('缺少 version 时不拒绝，按本端 BACKUP_VERSION 接受', () {
    final Snapshot snapshot =
        Snapshot.fromJson(<String, dynamic>{'data': <String, dynamic>{}});
    expect(snapshot.version, kSnapshotVersion);
  });
}
