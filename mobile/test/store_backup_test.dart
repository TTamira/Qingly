import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/schema.dart';
import 'package:qingxu_mobile/core/store.dart';

void main() {
  late Directory dir;
  late LocalStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qingxu-store-');
    store = LocalStore(dir);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Snapshot sample({int updatedAt = 1000}) {
    return Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'title': '写周报',
            'updatedAt': updatedAt,
            'version': 1,
            'origin': 'local',
          },
        ],
      },
    );
  }

  test('立即备份写入备份目录，列表与读取可还原内容', () async {
    final BackupInfo info = await store.createBackup(sample());

    final List<BackupInfo> list = await store.listBackups();
    expect(list.length, 1);
    expect(list.first.id, info.id);
    expect(list.first.size, greaterThan(0));

    final Snapshot restored = await store.readBackup(info.id);
    expect(restored.records('todo').length, 1);
    expect(restored.records('todo').first['title'], '写周报');

    final ({int data, int backups}) usage = await store.storageUsage();
    expect(usage.backups, info.size);
  });

  test('备份按时间从新到旧排序', () async {
    final File old = File(
      '${store.backupDirectory.path}${Platform.pathSeparator}'
      'bk-${DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch}.json',
    );
    await store.backupDirectory.create(recursive: true);
    await old.writeAsString(jsonEncode(sample().toJson()));
    await store.createBackup(sample(updatedAt: 2000));

    final List<BackupInfo> list = await store.listBackups();
    expect(list.length, 2);
    expect(list.first.at.isAfter(list.last.at), isTrue);
  });

  test('清理备份保留最近 7 天，最新一份即使更早也保留', () async {
    await store.backupDirectory.create(recursive: true);
    final int newestOld =
        DateTime.now().subtract(const Duration(days: 8)).millisecondsSinceEpoch;
    final int olderOld =
        DateTime.now().subtract(const Duration(days: 10)).millisecondsSinceEpoch;
    final File keep = File(
      '${store.backupDirectory.path}${Platform.pathSeparator}bk-$newestOld.json',
    );
    final File drop = File(
      '${store.backupDirectory.path}${Platform.pathSeparator}bk-$olderOld.json',
    );
    await keep.writeAsString(jsonEncode(sample().toJson()));
    await drop.writeAsString(jsonEncode(sample().toJson()));

    await store.pruneBackups();

    final List<BackupInfo> list = await store.listBackups();
    expect(list.length, 1);
    expect(list.first.id, 'bk-$newestOld');
  });

  test('同步配置落盘不含应用密码', () async {
    await store.saveSyncConfig(const SyncConfig(
      url: 'https://dav.example.com',
      user: 'me',
      password: 'secret',
      autoSync: true,
    ));

    final File file = File('${dir.path}${Platform.pathSeparator}sync.json');
    final String text = await file.readAsString();
    expect(text.contains('secret'), isFalse);

    final SyncConfig loaded = await store.loadSyncConfig();
    expect(loaded.url, 'https://dav.example.com');
    expect(loaded.user, 'me');
    expect(loaded.autoSync, isTrue);
    expect(loaded.password, '');
  });
}
