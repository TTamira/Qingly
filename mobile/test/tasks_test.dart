import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/goals.dart';
import 'package:qingxu_mobile/core/records.dart';
import 'package:qingxu_mobile/core/schema.dart';
import 'package:qingxu_mobile/core/tasks.dart';

Map<String, dynamic> task({
  Object? id = 1,
  String? date,
  bool done = false,
  bool? sched,
  Map<String, dynamic>? repeat,
  List<String> doneOn = const <String>[],
  String goalId = '',
}) {
  return <String, dynamic>{
    'id': id,
    'title': 'T$id',
    'date': date ?? '',
    'done': done,
    'doneOn': doneOn,
    'sched': sched,
    'repeat': repeat ?? <String, dynamic>{'kind': 'none'},
    'goalId': goalId,
  };
}

void main() {
  const String today = '2026-11-15'; // 周日

  group('planTasks', () {
    test('普通任务只出现在自己的日期，无日期任务仅在今天', () {
      final List<Map<String, dynamic>> todos = <Map<String, dynamic>>[
        task(id: 1, date: today),
        task(id: 2, date: '2026-11-16'),
        task(id: 3),
        task(id: 4, date: today, sched: false),
      ];
      final List<String> ids = planTasks(todos, today, today)
          .map((Map<String, dynamic> t) => idOf(t))
          .toList();
      expect(ids, <String>['1', '3']);
      expect(planTasks(todos, '2026-11-16', today).single['id'], 2);
      expect(planTasks(todos, '2026-11-16', '2026-11-16').length, 2);
    });

    test('循环任务按 repActive 判定，暂停/未开始/已结束/非排期日排除', () {
      final List<Map<String, dynamic>> todos = <Map<String, dynamic>>[
        task(id: 1, repeat: <String, dynamic>{'kind': 'daily', 'start': today}),
        task(id: 2, repeat: <String, dynamic>{'kind': 'daily', 'start': today, 'paused': true}),
        task(id: 3, repeat: <String, dynamic>{'kind': 'daily', 'start': '2026-11-16'}),
        task(id: 4, repeat: <String, dynamic>{'kind': 'daily', 'until': '2026-11-14'}),
        task(id: 5, repeat: <String, dynamic>{'kind': 'custom', 'days': <int>[2]}),
      ];
      final List<String> ids = planTasks(todos, today, today)
          .map((Map<String, dynamic> t) => idOf(t))
          .toList();
      expect(ids, <String>['1']);
    });

    test('planTasksForList 未完成在前，已完成沉底且保持相对顺序', () {
      final List<Map<String, dynamic>> todos = <Map<String, dynamic>>[
        task(id: 1, date: today, done: true),
        task(id: 2, date: today),
        task(id: 3, date: today, done: true),
        task(id: 4, date: today),
      ];
      final List<String> ids = planTasksForList(todos, today, today)
          .map((Map<String, dynamic> t) => idOf(t))
          .toList();
      expect(ids, <String>['2', '4', '1', '3']);
    });
  });

  group('toggleTaskDone', () {
    test('普通任务勾选后补写日期，可取消', () {
      final Map<String, dynamic> item = task(id: 1);
      expect(toggleTaskDone(item, today), isTrue);
      expect(item['done'], isTrue);
      expect(item['date'], today);
      expect(item['updatedAt'], isA<String>());
      expect(toggleTaskDone(item, today), isTrue);
      expect(item['done'], isFalse);
    });

    test('循环任务只改当天 doneOn，不改 done 和历史', () {
      final Map<String, dynamic> item = task(
        id: 2,
        repeat: <String, dynamic>{'kind': 'daily', 'start': today},
        doneOn: <String>['2026-11-14'],
      );
      expect(toggleTaskDone(item, today), isTrue);
      expect(item['doneOn'], <String>['2026-11-14', today]);
      expect(item['done'], isFalse);
      expect(toggleTaskDone(item, today), isTrue);
      expect(item['doneOn'], <String>['2026-11-14']);
    });

    test('循环任务非排期日不可打卡', () {
      final Map<String, dynamic> item = task(
        id: 3,
        repeat: <String, dynamic>{'kind': 'custom', 'days': <int>[1]},
      );
      expect(toggleTaskDone(item, today), isFalse);
      expect(item['doneOn'], isEmpty);
    });
  });

  group('repText', () {
    test('每天/工作日/自定义/暂停/结束', () {
      expect(repText(task(repeat: <String, dynamic>{'kind': 'daily'}), today), '每天');
      expect(repText(task(repeat: <String, dynamic>{'kind': 'weekday'}), today), '工作日');
      expect(
        repText(task(repeat: <String, dynamic>{'kind': 'custom', 'days': <int>[6, 0]}), today),
        '每周日六',
      );
      expect(repText(task(repeat: <String, dynamic>{'kind': 'daily', 'paused': true}), today), '已暂停');
      expect(
        repText(task(repeat: <String, dynamic>{'kind': 'daily', 'until': '2026-11-01'}), today),
        '已结束',
      );
    });
  });

  group('目标树', () {
    final List<Map<String, dynamic>> goals = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1,
        'title': '方向A',
        'lv': 'direction',
        'children': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 11,
            'title': '总目标A1',
            'lv': 'goal',
            'children': <Map<String, dynamic>>[
              <String, dynamic>{'id': 111, 'title': '阶段A1-1', 'lv': 'stage', 'children': <Map<String, dynamic>>[]},
            ],
          },
        ],
      },
      <String, dynamic>{'id': 2, 'title': '方向B', 'lv': 'direction', 'archived': true},
    ];

    test('goalPath 返回根到节点的标题路径', () {
      expect(goalPath(goals, 111), '方向A / 总目标A1 / 阶段A1-1');
      expect(goalPath(goals, 'missing'), '');
      expect(goalPath(goals, null), '');
    });

    test('goalRows 默认展开方向，跳过归档子树', () {
      final List<GoalEntry> rows = goalRows(goals, <String, bool>{});
      expect(rows.map((GoalEntry e) => idOf(e.node)).toList(), <String>['1', '11']);
      final List<GoalEntry> openAll = goalRows(goals, <String, bool>{'1': true, '11': true});
      expect(openAll.length, 3);
    });

    test('archivedGoals 只回报归档根节点', () {
      final List<({Map<String, dynamic> node, String path})> archived = archivedGoals(goals);
      expect(archived.length, 1);
      expect(idOf(archived.single.node), '2');
    });
  });

  group('RecordFactory', () {
    test('新记录 id 为数字，已知撞号时递增且不重复', () {
      final Snapshot snapshot = Snapshot.empty();
      snapshot.records('todo').add(<String, dynamic>{'id': 1000});
      final RecordFactory factory = RecordFactory(deviceId: 'dev');
      final Map<String, dynamic> record = factory.create(
        'todo',
        <String, dynamic>{'title': 'x'},
        existingIds: <String>{'1000'},
      );
      expect(record['id'], isA<int>());
      expect('${record['id']}', isNot('1000'));
      expect(record['origin'], containsPair('deviceId', 'dev'));
    });

    test('allIds 覆盖目标子树', () {
      final Snapshot snapshot = Snapshot.empty();
      snapshot.records('goal').add(<String, dynamic>{
        'id': 1,
        'children': <Map<String, dynamic>>[
          <String, dynamic>{'id': '2', 'children': <Map<String, dynamic>>[]},
        ],
      });
      snapshot.records('idea').add(<String, dynamic>{'id': 9});
      expect(allIds(snapshot), <String>{'1', '2', '9'});
    });
  });
}
