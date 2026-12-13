import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/credentials.dart';
import 'package:qingxu_mobile/core/schema.dart';
import 'package:qingxu_mobile/core/store.dart';
import 'package:qingxu_mobile/core/sync.dart';
import 'package:qingxu_mobile/core/webdav.dart';

class MemoryCredentials implements CredentialStore {
  MemoryCredentials([this.value]);

  String? value;

  @override
  Future<String?> readPassword() async => value;

  @override
  Future<void> savePassword(String password) async => value = password;

  @override
  Future<void> clear() async => value = null;
}

class FakeTransport implements WebDavTransport {
  FakeTransport({this.remote, this.failure, this.failTimes = 0});

  String? remote;
  WebDavException? failure;
  int failTimes;
  int fetchCount = 0;
  int uploadCount = 0;
  bool closed = false;
  final List<String> uploads = <String>[];

  Future<void> _maybeFail() async {
    if (failTimes > 0) {
      failTimes--;
      throw failure ?? const WebDavException(WebDavFailure.network, '断网');
    }
  }

  @override
  Future<String?> fetch() async {
    fetchCount++;
    await _maybeFail();
    return remote;
  }

  @override
  Future<void> upload(String body) async {
    uploadCount++;
    await _maybeFail();
    uploads.add(body);
    remote = body;
  }

  @override
  void close() => closed = true;
}

Map<String, dynamic> task(
  int id, {
  required String title,
  int updatedAt = 1000,
  String origin = 'dev-a',
}) {
  return <String, dynamic>{
    'id': id,
    'title': title,
    'updatedAt': updatedAt,
    'version': 1,
    'origin': origin,
  };
}

Snapshot snapshotWith(List<Map<String, dynamic>> tasks, {List<Map<String, dynamic>>? tombstones}) {
  return Snapshot(
    data: <String, List<Map<String, dynamic>>>{
      'todo': tasks,
    },
    tombstones: tombstones ?? <Map<String, dynamic>>[],
  );
}

void main() {
  late Directory dir;
  late LocalStore store;
  late Snapshot local;
  late MemoryCredentials credentials;
  late FakeTransport transport;
  late int factoryCalls;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qingxu-sync-');
    store = LocalStore(dir);
    local = Snapshot.empty();
    credentials = MemoryCredentials('app-pass');
    transport = FakeTransport();
    factoryCalls = 0;
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  SyncService buildService({LocalStore? customStore}) {
    final LocalStore used = customStore ?? store;
    return SyncService(
      store: used,
      deviceId: 'dev-a',
      readLocal: () => local,
      writeLocal: (Snapshot next) async {
        local = next;
        await used.save(next);
      },
      credentials: credentials,
      transportFactory: (SyncConfig config, String password) {
        factoryCalls++;
        expect(password, 'app-pass');
        return transport;
      },
      retryDelay: Duration.zero,
    );
  }

  Future<void> configure({bool withCredentials = true}) async {
    await store.saveSyncConfig(
      const SyncConfig(url: 'https://dav.example.com/dav', user: 'me'),
    );
    if (!withCredentials) credentials.value = null;
  }

  test('未配置时直接返回 notConfigured，不发请求', () async {
    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.notConfigured);
    expect(factoryCalls, 0);
    expect(transport.fetchCount, 0);
  });

  test('缺少应用密码时不发请求', () async {
    await configure(withCredentials: false);

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.notConfigured);
    expect(transport.fetchCount, 0);
  });

  test('远端没有文件时上传本地数据', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(transport.uploadCount, 1);
    final Snapshot uploaded =
        Snapshot.fromJson(Map<String, dynamic>.from(jsonDecode(transport.uploads.single)));
    expect(uploaded.records('todo').single['title'], '本地任务');
    expect((await store.listBackups()).isNotEmpty, isTrue);
  });

  test('远端更新时采用远端并回传合并结果', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '旧标题', updatedAt: 1000)]);
    transport.remote = jsonEncode(
      snapshotWith(<Map<String, dynamic>>[
        task(1, title: '新标题', updatedAt: 2000, origin: 'dev-b'),
        task(2, title: '远端新增', updatedAt: 1500, origin: 'dev-b'),
      ]).toJson(),
    );

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(result.modified, 1);
    expect(result.added, 1);
    expect(local.records('todo').length, 2);
    expect(local.records('todo').first['title'], '新标题');
    expect(transport.uploadCount, 1);
    final List<BackupInfo> backups = await store.listBackups();
    expect(backups.isNotEmpty, isTrue);
    final Snapshot backup = await store.readBackup(backups.first.id);
    expect(backup.records('todo').single['title'], '旧标题', reason: '上传前快照应保留合并前内容');
    final SyncConfig saved = await store.loadSyncConfig();
    expect(saved.lastResult, '已同步');
    expect(saved.lastSyncAt, isNotNull);
  });

  test('同 id 同时改动记冲突并保留本机版本，冲突另存备份', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本机版本', updatedAt: 2000)]);
    transport.remote = jsonEncode(
      snapshotWith(<Map<String, dynamic>>[
        task(1, title: '远端版本', updatedAt: 2000, origin: 'dev-b'),
      ]).toJson(),
    );

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(result.conflicts, 1);
    expect(local.records('todo').single['title'], '本机版本');
    final List<File> files = store.conflictDirectory
        .listSync()
        .whereType<File>()
        .toList();
    expect(files.length, 1);
    final Map<String, dynamic> file =
        Map<String, dynamic>.from(jsonDecode(await files.single.readAsString()));
    final Map<String, dynamic> conflict = Map<String, dynamic>.from(
      (file['items'] as List<dynamic>).single as Map<dynamic, dynamic>,
    );
    expect(conflict['reason'], 'same-updatedAt');
    expect((conflict['remote'] as Map<String, dynamic>)['title'], '远端版本');
  });

  test('内容一致时不重复上传，也不重复备份', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    transport.remote = jsonEncode(local.toJson());
    final SyncService service = buildService();

    final SyncResult first = await service.sync();
    final int backupsAfterFirst = (await store.listBackups()).length;
    final SyncResult second = await service.sync();

    expect(first.status, SyncStatus.ok);
    expect(first.message, '已是最新');
    expect(second.message, '已是最新');
    expect(transport.uploadCount, 0);
    expect((await store.listBackups()).length, backupsAfterFirst);
  });

  test('远端文件损坏时保留本地且不上传', () async {    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    transport.remote = '{ not json';

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.remoteInvalid);
    expect(transport.uploadCount, 0);
    expect(local.records('todo').single['title'], '本地任务');
  });

  test('网络失败重试一次后成功', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    transport.failTimes = 1;

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(transport.fetchCount, 2);
  });

  test('连续失败返回 offline 且不动本地', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    transport.failTimes = 5;

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.offline);
    expect(transport.fetchCount, 2);
    expect(local.records('todo').single['title'], '本地任务');
    final SyncConfig saved = await store.loadSyncConfig();
    expect(saved.lastResult, contains('离线'));
  });

  test('认证失败不重试', () async {
    await configure();
    transport.failTimes = 5;
    transport.failure =
        const WebDavException(WebDavFailure.unauthorized, '401', status: 401);

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.unauthorized);
    expect(transport.fetchCount, 1);
  });

  test('上传前快照失败则中止，不覆盖本地也不上传', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '旧标题', updatedAt: 1000)]);
    transport.remote = jsonEncode(
      snapshotWith(<Map<String, dynamic>>[task(1, title: '新标题', updatedAt: 2000)]).toJson(),
    );
    final _FailingBackupStore failing = _FailingBackupStore(dir);

    final SyncResult result = await buildService(customStore: failing).sync();

    expect(result.status, SyncStatus.backupFailed);
    expect(transport.uploadCount, 0);
    expect(local.records('todo').single['title'], '旧标题');
  });

  test('运行中重复触发会排队补跑一次', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);

    final SyncService service = buildService();
    final Future<SyncResult> first = service.sync();
    final Future<SyncResult> second = service.sync();

    expect(identical(first, second), isTrue);
    await first;
    expect(transport.fetchCount, 2);
  });

  test('墓碑按并集合并并取较早删除时间', () async {
    await configure();
    local = snapshotWith(
      <Map<String, dynamic>>[task(1, title: '本地任务')],
      tombstones: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'todo', 'id': 9, 'deletedAt': 2000},
      ],
    );
    transport.remote = jsonEncode(
      snapshotWith(
        <Map<String, dynamic>>[],
        tombstones: <Map<String, dynamic>>[
          <String, dynamic>{'type': 'todo', 'id': 9, 'deletedAt': 1000},
          <String, dynamic>{'type': 'todo', 'id': 10, 'deletedAt': 1200},
        ],
      ).toJson(),
    );

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    final Map<int, int> byId = <int, int>{
      for (final Map<String, dynamic> item in local.tombstones)
        (item['id'] as num).toInt(): (item['deletedAt'] as num).toInt(),
    };
    expect(byId[9], 1000);
    expect(byId.containsKey(10), isTrue);
  });
}

class _FailingBackupStore extends LocalStore {
  _FailingBackupStore(super.dir);

  @override
  Future<BackupInfo> createBackup(Snapshot snapshot) async {
    throw const FileSystemException('disk full');
  }
}
