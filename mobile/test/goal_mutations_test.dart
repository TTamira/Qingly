import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/goal_mutations.dart';
import 'package:qingxu_mobile/core/goals.dart';
import 'package:qingxu_mobile/core/merge.dart';
import 'package:qingxu_mobile/core/schema.dart';

void main() {
  Map<String, dynamic> node({
    required Object id,
    required String lv,
    required String title,
    List<Map<String, dynamic>> children = const <Map<String, dynamic>>[],
    String deadline = '',
  }) {
    return <String, dynamic>{
      'id': id,
      'lv': lv,
      'title': title,
      'deadline': deadline,
      'children': <Map<String, dynamic>>[...children],
      'pMode': 'auto',
      'pManual': 0,
      'pDone': false,
      'archived': false,
    };
  }

  Snapshot base() {
    return Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'goal': <Map<String, dynamic>>[
          node(
            id: 'g1',
            lv: 'direction',
            title: '方向一',
            children: <Map<String, dynamic>>[
              node(
                id: 'g2',
                lv: 'goal',
                title: '总目标',
                children: <Map<String, dynamic>>[
                  node(id: 'g3', lv: 'stage', title: '阶段目标'),
                ],
              ),
            ],
          ),
          node(id: 'g9', lv: 'direction', title: '方向二'),
        ],
        'todo': <Map<String, dynamic>>[
          <String, dynamic>{'id': 't1', 'goalId': 'g3', 'sched': false, 'done': false},
          <String, dynamic>{'id': 't2', 'goalId': 'g3', 'done': false},
          <String, dynamic>{
            'id': 't3',
            'goalId': 'g3',
            'sched': false,
            'repeat': <String, dynamic>{'kind': 'daily', 'days': <int>[], 'until': '', 'paused': false},
            'doneOn': <String>['2026-11-14'],
          },
          <String, dynamic>{'id': 't4', 'goalId': 'g1', 'sched': false},
        ],
      },
    );
  }

  test('新增子目标追加到父级，且不改写入参快照', () {
    final Snapshot snapshot = base();
    final ({Snapshot snapshot, String id}) result = addGoalNode(
      snapshot,
      deviceId: 'dev',
      parentId: 'g2',
      level: 'stage',
      title: '新阶段',
      deadline: '本季度',
    );

    final GoalEntry? parent = locateGoal(result.snapshot.records('goal'), 'g2');
    expect(parent, isNotNull);
    expect(goalChildren(parent!.node).length, 2);
    expect(goalChildren(parent.node).last['title'], '新阶段');
    expect(goalChildren(parent.node).last['pMode'], 'auto');
    expect(result.id, isNotEmpty);

    final GoalEntry? original = locateGoal(snapshot.records('goal'), 'g2');
    expect(goalChildren(original!.node).length, 1);
  });

  test('新增方向追加到顶层，编辑只改名称与时间', () {
    final Snapshot snapshot = base();
    final ({Snapshot snapshot, String id}) result = addGoalNode(
      snapshot,
      deviceId: 'dev',
      level: 'direction',
      title: '方向三',
      deadline: '',
    );
    expect(result.snapshot.records('goal').length, 3);

    final Snapshot edited = updateGoalNode(
      result.snapshot,
      result.id,
      title: '方向三改',
      level: 'direction',
      deadline: '忽略',
    );
    final GoalEntry? entry = locateGoal(edited.records('goal'), result.id);
    expect(entry!.node['title'], '方向三改');
    expect(entry.node['deadline'], '');
  });

  test('调整层级会重贴子树层级并挂到新父级', () {
    final Snapshot snapshot = base();
    final Snapshot moved = moveGoalNode(
      snapshot,
      id: 'g2',
      level: 'direction',
    );

    final GoalEntry? entry = locateGoal(moved.records('goal'), 'g2');
    expect(entry, isNotNull);
    expect(entry!.parent, isNull);
    expect(entry.node['lv'], 'direction');
    final Map<String, dynamic> child = goalChildren(entry.node).single;
    expect(child['lv'], 'goal');
  });

  test('降级时挂到指定父节点，且拒绝移入自身子树', () {
    final Snapshot snapshot = base();
    final Snapshot moved = moveGoalNode(
      snapshot,
      id: 'g3',
      level: 'goal',
      parentId: 'g9',
    );
    final GoalEntry? entry = locateGoal(moved.records('goal'), 'g3');
    expect(entry!.parent, isNotNull);
    expect(idOf(entry.parent!), 'g9');

    final Snapshot rejected = moveGoalNode(
      snapshot,
      id: 'g2',
      level: 'stage',
      parentId: 'g3',
    );
    expect(identical(rejected, snapshot), isTrue);
  });

  test('归档只标记根节点，恢复后子树一并出现', () {
    final Snapshot snapshot = base();
    final Snapshot archived = archiveGoal(snapshot, 'g1');
    final GoalEntry? root = locateGoal(archived.records('goal'), 'g1');
    expect(root!.node['archived'], isTrue);
    final Map<String, dynamic> grandChild =
        goalChildren(goalChildren(root.node).single).single;
    expect(grandChild['archived'], isNot(true));

    final Snapshot restored = restoreGoal(archived, 'g1');
    expect(
      locateGoal(restored.records('goal'), 'g1')!.node['archived'],
      isFalse,
    );
  });

  test('删除节点一并删除子树内任务并写墓碑', () {
    final Snapshot snapshot = base();
    final Snapshot next = deleteGoalTree(snapshot, 'g2', src: 'dev');

    final List<Map<String, dynamic>> goals = next.records('goal');
    expect(locateGoal(goals, 'g2'), isNull);
    expect(locateGoal(goals, 'g3'), isNull);

    final Set<String> remaining = next
        .records('todo')
        .map((Map<String, dynamic> task) => '${task['id']}')
        .toSet();
    expect(remaining, <String>{'t4'});

    final Set<String> tombstoned = next.tombstones
        .map((Map<String, dynamic> item) => '${item['type']}:${item['id']}')
        .toSet();
    expect(
      tombstoned,
      containsAll(<String>['goal:g2', 'goal:g3', 'todo:t1', 'todo:t2', 'todo:t3']),
    );
    expect(tombstoned, isNot(contains('todo:t4')));
  });

  test('子树之外的任务不受影响', () {
    final Snapshot snapshot = base();
    final Snapshot next = deleteGoalTree(snapshot, 'g2');

    final Map<String, dynamic> kept = next
        .records('todo')
        .firstWhere((Map<String, dynamic> task) => '${task['id']}' == 't4');
    expect(kept['goalId'], 'g1');
    expect(kept['sched'], isFalse);
    expect(
      next.tombstones.any(
        (Map<String, dynamic> item) =>
            '${item['type']}:${item['id']}' == 'todo:t4',
      ),
      isFalse,
    );
  });

  test('循环任务与已完成任务不做特例，同样删除并写墓碑', () {
    final Snapshot snapshot = base();
    snapshot.records('todo').add(<String, dynamic>{
      'id': 't5',
      'goalId': 'g3',
      'sched': false,
      'done': true,
    });
    final Snapshot next = deleteGoalTree(snapshot, 'g2');

    final Set<String> remaining = next
        .records('todo')
        .map((Map<String, dynamic> task) => '${task['id']}')
        .toSet();
    expect(remaining, isNot(contains('t3')));
    expect(remaining, isNot(contains('t5')));

    final Set<String> tombstoned = next.tombstones
        .map((Map<String, dynamic> item) => '${item['type']}:${item['id']}')
        .toSet();
    expect(tombstoned, containsAll(<String>['todo:t3', 'todo:t5']));
  });

  test('同级排序插到指定下标，只更新父节点顺序时间', () {
    final Snapshot snapshot = base();
    final String parentAt = '${locateGoal(snapshot.records('goal'), 'g1')!
        .node['updatedAt'] ?? ''}';
    final String movedAt = '${locateGoal(snapshot.records('goal'), 'g2')!
        .node['updatedAt'] ?? ''}';

    // 顶层：g9 拖到第一位，写 __goalOrderAt，被拖节点自身 updatedAt 不变。
    final Snapshot rootMoved = moveGoalNode(
      snapshot,
      id: 'g9',
      level: 'direction',
      index: 0,
    );
    expect(
      rootMoved.records('goal').map((Map<String, dynamic> n) => '${n['id']}'),
      <String>['g9', 'g1'],
    );
    expect(rootMoved.extra[kGoalOrderField], isA<int>());
    expect(
      '${locateGoal(rootMoved.records('goal'), 'g9')!.node['updatedAt'] ?? ''}',
      '',
    );

    // 子级：g2 拖到 g3 之后，只改 g2 的 updatedAt，子节点 g3 不动。
    final Snapshot childMoved = moveGoalNode(
      snapshot,
      id: 'g2',
      level: 'goal',
      parentId: 'g1',
      index: 1,
    );
    final GoalEntry g1After = locateGoal(childMoved.records('goal'), 'g1')!;
    expect(g1After.node['updatedAt'], isNot(parentAt));
    expect(
      '${locateGoal(childMoved.records('goal'), 'g2')!.node['updatedAt'] ?? ''}',
      movedAt,
    );
    expect(
      '${locateGoal(childMoved.records('goal'), 'g3')!.node['updatedAt'] ?? ''}',
      '',
    );
  });

  test('同级排序不改层级，跨层级仍走父级校验', () {
    final Snapshot snapshot = base();
    final Snapshot reordered = moveGoalNode(
      snapshot,
      id: 'g3',
      level: 'stage',
      parentId: 'g2',
      index: 0,
    );
    final GoalEntry entry = locateGoal(reordered.records('goal'), 'g3')!;
    expect(entry.node['lv'], 'stage');
    expect(entry.depth, 2);

    // 非法父级（层级不匹配）返回原快照，不做降级/升级。
    final Snapshot invalid = moveGoalNode(
      snapshot,
      id: 'g3',
      level: 'stage',
      parentId: 'g1',
    );
    expect(identical(invalid, snapshot), isTrue);
  });

  // 补齐：同级排序用例插入时误删了这条既有覆盖，原样恢复。
  test('手动与勾选进度写入对应字段', () {
    final Snapshot snapshot = base();
    final Snapshot manual = setGoalProgress(
      snapshot,
      'g3',
      mode: 'manual',
      manual: 42,
      done: false,
    );
    final Map<String, dynamic> manualNode =
        locateGoal(manual.records('goal'), 'g3')!.node;
    expect(manualNode['pMode'], 'manual');
    expect(manualNode['pManual'], 42);

    final Snapshot checked = setGoalProgress(
      snapshot,
      'g3',
      mode: 'check',
      manual: 0,
      done: true,
    );
    final Map<String, dynamic> checkNode =
        locateGoal(checked.records('goal'), 'g3')!.node;
    expect(checkNode['pMode'], 'check');
    expect(checkNode['pDone'], isTrue);
  });
}
