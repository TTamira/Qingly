import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/goal_progress.dart';

void main() {
  final DateTime weekStart = DateTime(2026, 11, 9); // 周一

  Map<String, dynamic> weekNode({
    required Object id,
    List<Map<String, dynamic>> children = const <Map<String, dynamic>>[],
  }) {
    return <String, dynamic>{
      'id': id,
      'lv': 'week',
      'title': '子目标',
      'children': children,
    };
  }

  test('自身任务全部完成时子目标达成，部分完成则不达成', () {
    final List<Map<String, dynamic>> goals = <Map<String, dynamic>>[
      weekNode(id: 1),
      weekNode(id: 2),
    ];
    final List<Map<String, dynamic>> todos = <Map<String, dynamic>>[
      <String, dynamic>{'id': 11, 'goalId': 1, 'done': true},
      <String, dynamic>{'id': 12, 'goalId': 1, 'done': true},
      <String, dynamic>{'id': 13, 'goalId': 2, 'done': true},
      <String, dynamic>{'id': 14, 'goalId': 2, 'done': false},
    ];
    final GoalProgress progress =
        GoalProgress(todos: todos, weekStart: weekStart);
    expect(progress.weekDoneCount(goals), 1);
  });

  test('归档隐藏整棵子树：根节点归档后子节点不参与统计', () {
    final List<Map<String, dynamic>> goals = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1,
        'lv': 'direction',
        'archived': true,
        'children': <Map<String, dynamic>>[weekNode(id: 2)],
      },
      weekNode(id: 3),
    ];
    final List<Map<String, dynamic>> todos = <Map<String, dynamic>>[
      <String, dynamic>{'id': 11, 'goalId': 2, 'done': true},
      <String, dynamic>{'id': 12, 'goalId': 3, 'done': true},
    ];
    final GoalProgress progress =
        GoalProgress(todos: todos, weekStart: weekStart);
    expect(progress.weekDoneCount(goals), 1);
  });

  test('循环任务按本周已打卡 / 应打卡折算，空节点不入分母', () {
    final Map<String, dynamic> recurring = <String, dynamic>{
      'id': 11,
      'goalId': 1,
      'repeat': <String, dynamic>{'kind': 'weekday'},
      'doneOn': <String>['2026-11-09', '2026-11-10', '2026-11-11', '2026-11-12', '2026-11-13'],
    };
    final List<Map<String, dynamic>> goals = <Map<String, dynamic>>[
      weekNode(id: 1),
      weekNode(id: 2),
    ];

    expect(
      GoalProgress(todos: <Map<String, dynamic>>[recurring], weekStart: weekStart)
          .weekDoneCount(goals),
      1,
    );
    expect(
      GoalProgress(todos: <Map<String, dynamic>>[], weekStart: weekStart)
          .weekDoneCount(goals),
      0,
    );
  });
}
