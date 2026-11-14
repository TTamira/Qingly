import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/today_stats.dart';

void main() {
  final DateTime today = DateTime(2026, 11, 15); // 周日

  test('不过滤 sched；一次性任务按 date 为今天计入', () {
    final TodayStats stats = TodayStats(
      today: today,
      todos: <Map<String, dynamic>>[
        <String, dynamic>{'id': 1, 'date': '2026-11-15', 'done': true},
        <String, dynamic>{
          'id': 2,
          'date': '2026-11-15',
          'done': false,
          'sched': false,
        },
        <String, dynamic>{'id': 3, 'date': '2026-11-14', 'done': true},
      ],
    );
    expect(stats.compute(), (done: 1, total: 2));
  });

  test('循环任务按 repActive 计入分母，doneOn 含今天才算完成', () {
    final TodayStats stats = TodayStats(
      today: today,
      todos: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 1,
          'repeat': <String, dynamic>{'kind': 'daily'},
          'doneOn': <String>['2026-11-15'],
        },
        <String, dynamic>{
          'id': 2,
          'repeat': <String, dynamic>{'kind': 'daily'},
          'doneOn': <String>['2026-11-14'],
        },
      ],
    );
    expect(stats.compute(), (done: 1, total: 2));
  });

  test('暂停、未开始、已结束、非排期日的循环任务不计入分母', () {
    final TodayStats stats = TodayStats(
      today: today,
      todos: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 1,
          'repeat': <String, dynamic>{'kind': 'daily', 'paused': true},
        },
        <String, dynamic>{
          'id': 2,
          'repeat': <String, dynamic>{'kind': 'daily', 'start': '2026-11-20'},
        },
        <String, dynamic>{
          'id': 3,
          'repeat': <String, dynamic>{'kind': 'daily', 'until': '2026-11-10'},
        },
        <String, dynamic>{
          'id': 4,
          // 周日不在周一至周五范围内
          'repeat': <String, dynamic>{'kind': 'weekday'},
        },
      ],
    );
    expect(stats.compute(), (done: 0, total: 0));
  });
}
