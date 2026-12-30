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
  Future<WebDavFetch> fetchConditional(RemoteValidators? validators) async {
    final String? body = await fetch();
    return body == null ? const WebDavFetch.missing() : WebDavFetch.body(body);
  }

  @override
  RemoteValidators? get validators => null;

  @override
  bool get validationUnsupported => false;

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

class NotModifiedTransport extends FakeTransport {
  NotModifiedTransport(this.tags);

  final RemoteValidators? tags;
  int conditionalCount = 0;

  @override
  Future<WebDavFetch> fetchConditional(RemoteValidators? validators) async {
    conditionalCount++;
    return const WebDavFetch.notModified();
  }

  @override
  RemoteValidators? get validators => tags;
}

/// 模拟「206 也不回 ETag」的服务端：探针拿不到校验信息。
class NoEtagTransport extends FakeTransport {
  @override
  RemoteValidators? get validators => null;

  @override
  bool get validationUnsupported => true;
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

Map<String, dynamic> cat(String gid, {String name = '工作', int updatedAt = 1000}) {
  return <String, dynamic>{
    'gid': gid,
    'name': name,
    'order': 0,
    'color': '#5F7A99',
    'scope': 'task',
    'updatedAt': updatedAt,
  };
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

  SyncService buildService({LocalStore? customStore, DateTime Function()? clock}) {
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
      clock: clock,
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

  test('远端更新时采用远端并写回本地，远端已有内容则不回传', () async {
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
    expect(transport.uploadCount, 0, reason: '合并结果与远端内容一致，不再回传整包');
    final List<BackupInfo> backups = await store.listBackups();
    expect(backups.isNotEmpty, isTrue);
    final Snapshot backup = await store.readBackup(backups.first.id);
    expect(backup.records('todo').single['title'], '旧标题', reason: '上传前快照应保留合并前内容');
    final SyncConfig saved = await store.loadSyncConfig();
    expect(saved.lastResult, '已拉取远端更新');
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

  test('远端无变化时不下正文、不落盘、不上传', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    final NotModifiedTransport conditional = NotModifiedTransport(
      const RemoteValidators(length: 2048),
    );
    transport = conditional;

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(result.message, '远端无变化');
    expect(conditional.conditionalCount, 1);
    expect(transport.fetchCount, 0, reason: '304 后不再拉正文');
    expect(transport.uploadCount, 0);
    expect(local.records('todo').single['title'], '本地任务');
  });

  test('启动/回前台强制完整拉取，跳过探针', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    final NotModifiedTransport forced =
        NotModifiedTransport(const RemoteValidators(etag: '"same"'));
    forced.remote = jsonEncode(local.toJson());
    transport = forced;

    final SyncResult result = await buildService().sync(forceFull: true);

    expect(result.status, SyncStatus.ok);
    expect(forced.conditionalCount, 0, reason: '强制完整拉取不应走探针');
    expect(forced.fetchCount, 1);
  });

  test('失败记录原因与时间，成功后清空', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    transport.failTimes = 5;
    transport.failure = const WebDavException(
      WebDavFailure.unauthorized,
      '401',
      status: 401,
    );

    await buildService().sync();
    SyncConfig failed = await store.loadSyncConfig();
    expect(failed.hasFailure, isTrue);
    expect(failed.lastFailMessage, contains('凭据错误'), reason: '401 要明确指向账号/密码');
    expect(failed.lastFailAt, isNotNull);
    expect(failed.lastFailStatus, SyncStatus.unauthorized.name);

    transport.failTimes = 0;
    await buildService().sync();
    failed = await store.loadSyncConfig();
    expect(failed.hasFailure, isFalse);
    expect(failed.lastFailAt, isNull);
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

  test('探针说远端没变但本地有改动时仍然上传', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地新任务')]);
    final NotModifiedTransport conditional = NotModifiedTransport(
      const RemoteValidators(etag: '"v1"'),
    );
    transport = conditional;
    final SyncService service = buildService();
    service.markDirty();

    final SyncResult result = await service.sync();

    expect(result.status, SyncStatus.ok);
    expect(result.message, '已上传本地改动');
    expect(conditional.conditionalCount, 1);
    expect(conditional.uploadCount, 1, reason: '探针命中也要把本地改动传上去');
    expect(service.hasPendingLocalChanges, isFalse);
    final List<BackupInfo> backups = await store.listBackups();
    expect(backups.isNotEmpty, isTrue, reason: '上传前仍然先存快照');
  });

  test('脏标记落盘：进程重启后仍会上传未同步的本地改动', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地新任务')]);
    final NotModifiedTransport conditional = NotModifiedTransport(
      const RemoteValidators(etag: '"v1"'),
    );
    transport = conditional;

    // 第一个进程：编辑后没来得及上传（上传失败也保留脏标记）。
    final SyncService first = buildService();
    first.markDirty();
    conditional.failTimes = 99;
    conditional.failure =
        const WebDavException(WebDavFailure.quota, '507', status: 507);
    await first.sync();
    expect((await store.loadSyncConfig()).pendingUpload, isTrue);

    // 第二个进程：配额恢复后探针仍然说「没变化」，但脏标记让它补传。
    final NotModifiedTransport second = NotModifiedTransport(
      const RemoteValidators(etag: '"v1"'),
    );
    second.remote = jsonEncode(snapshotWith(<Map<String, dynamic>>[]).toJson());
    transport = second;
    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(second.uploadCount, 1, reason: '进程重启后仍要补传未同步的改动');
    expect((await store.loadSyncConfig()).pendingUpload, isFalse);
  });

  test('编辑后 5 分钟窗口内合并成一次上传，到点即使没有聚焦也触发', () async {
    int flushes = 0;
    final UploadWindow window = UploadWindow(
      window: const Duration(milliseconds: 60),
      onFlush: () async => flushes++,
    );

    window.noteEdit();
    window.noteEdit();
    window.noteEdit();
    expect(flushes, 0, reason: '窗口内不立刻上传');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(flushes, 1, reason: '多次编辑合并成一次上传');

    window.noteEdit();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(flushes, 2, reason: '下一次编辑重新开窗口');

    window.cancel();
  });

  test('回前台去重 5 分钟内只同步一次，启动时先初始化计时器', () {
    final DateTime t0 = DateTime(2026, 1, 1, 8);
    final FocusGate gate = FocusGate();

    gate.arm(t0);
    expect(
      gate.allow(t0.add(const Duration(minutes: 1))),
      isFalse,
      reason: '刚同步完又被一次聚焦触发时不应重复拉',
    );
    expect(gate.allow(t0.add(const Duration(minutes: 5))), isTrue);
    expect(gate.allow(t0.add(const Duration(minutes: 6))), isFalse);
    expect(gate.allow(t0.add(const Duration(minutes: 10))), isTrue);
  });

  test('403 失败进入指数退避，退避期内不发请求，成功一次即复位', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    DateTime now = DateTime(2026, 1, 1);
    final SyncService service = buildService(clock: () => now);
    transport.failTimes = 99;
    transport.failure =
        const WebDavException(WebDavFailure.unauthorized, '403', status: 403);

    final SyncResult first = await service.sync();
    expect(first.status, SyncStatus.unauthorized);
    expect(service.backoff, const Duration(seconds: 30));
    expect(service.retryAt, isNotNull);

    final int afterFirst = transport.fetchCount;
    await service.sync();
    expect(transport.fetchCount, afterFirst, reason: '退避期内不再发请求');

    // 手动同步不受退避限制（配额恢复后可以直接生效）。
    await service.sync(manual: true);
    expect(transport.fetchCount, greaterThan(afterFirst));
    expect(service.backoff, const Duration(seconds: 60), reason: '再次失败退避翻倍');

    // 退避上限 1 小时。
    for (int i = 0; i < 10; i++) {
      now = now.add(service.backoff + const Duration(seconds: 1));
      await service.sync();
    }
    expect(service.backoff, const Duration(hours: 1));

    // 成功一次即复位。
    transport.failTimes = 0;
    transport.remote = jsonEncode(local.toJson());
    now = now.add(const Duration(hours: 1));
    final SyncResult ok = await service.sync();
    expect(ok.status, SyncStatus.ok);
    expect(service.backoff, Duration.zero);
    expect(service.retryAt, isNull);
  });

  test('服务端没有 ETag 时不逐轮整包，只按低频兜底拉取', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    final NoEtagTransport noEtag = NoEtagTransport();
    noEtag.remote = jsonEncode(local.toJson());
    transport = noEtag;
    DateTime now = DateTime(2026, 1, 1);
    final SyncService service = buildService(clock: () => now);

    final SyncResult first = await service.sync();
    expect(first.status, SyncStatus.ok);
    expect(service.validationUnsupported, isTrue);
    final int afterFirst = noEtag.fetchCount;

    await service.sync();
    await service.sync();
    expect(
      noEtag.fetchCount,
      afterFirst,
      reason: '拿不到 ETag 后退到低频整包，不再每轮下载',
    );

    // 低频兜底到点后整包拉一次。
    now = now.add(const Duration(hours: 2));
    await service.sync();
    expect(noEtag.fetchCount, afterFirst + 1);

    // 本地有改动时该传还是要传。
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务'), task(2, title: '新增')]);
    service.markDirty();
    await service.sync();
    expect(noEtag.uploadCount, 1);
    expect(service.hasPendingLocalChanges, isFalse);
  });

  test('远端新增记录只是位置不同时不回传整包', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本机任务')]);
    transport.remote = jsonEncode(
      snapshotWith(<Map<String, dynamic>>[
        task(2, title: '远端新增', updatedAt: 1500, origin: 'dev-b'),
        task(1, title: '本机任务'),
      ]).toJson(),
    );

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(transport.uploadCount, 0, reason: '顺序差异不是上传理由');
    expect(local.records('todo').length, 2);
  });

  test('合并写回期间的用户编辑不会被整体覆盖', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[
      task(1, title: '本机', updatedAt: 1000),
    ]);
    transport.remote = jsonEncode(
      snapshotWith(<Map<String, dynamic>>[
        task(1, title: '远端改', updatedAt: 2000, origin: 'dev-b'),
      ]).toJson(),
    );
    bool injected = false;
    // 复现复核场景：备份写入被拖慢，期间用户又新增了一条记录。
    final SlowBackupStore slow = SlowBackupStore(
      store.directory,
      delay: const Duration(milliseconds: 60),
      onBackup: () {
        if (injected) return;
        injected = true;
        local = local.copy()
          ..records('todo').add(task(2, title: '同步期间新增', updatedAt: 2500));
      },
    );

    final SyncResult result = await buildService(customStore: slow).sync();

    expect(result.status, SyncStatus.ok);
    expect(injected, isTrue, reason: '编辑确实发生在写回之前');
    final List<String> titles =
        local.records('todo').map((Map<String, dynamic> r) => '${r['title']}').toList();
    expect(titles, contains('同步期间新增'), reason: '本地不能丢这条编辑');
    expect(titles, contains('远端改'));
    final Snapshot uploaded = Snapshot.fromJson(
      Map<String, dynamic>.from(jsonDecode(transport.remote!) as Map),
    );
    final List<String> remoteTitles =
        uploaded.records('todo').map((Map<String, dynamic> r) => '${r['title']}').toList();
    expect(remoteTitles, contains('同步期间新增'), reason: '重新合并后必须一起上传');
    expect(remoteTitles, contains('远端改'));
  });

  test('401 凭据错误也进退避（起步更长），并给出区分文案', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    DateTime now = DateTime(2026, 1, 1);
    final SyncService service = buildService(clock: () => now);
    transport.failTimes = 99;
    transport.failure =
        const WebDavException(WebDavFailure.unauthorized, '401', status: 401);

    final SyncResult first = await service.sync();

    expect(first.status, SyncStatus.unauthorized);
    expect(first.message, contains('凭据错误'));
    expect(service.backoff, const Duration(minutes: 5), reason: '401 起步间隔应比 403 更长');
    final int calls = transport.fetchCount;
    await service.sync();
    expect(transport.fetchCount, calls, reason: '退避期内不再空打请求');

    // 成功后复位
    transport.failTimes = 0;
    transport.remote = jsonEncode(local.toJson());
    now = now.add(const Duration(minutes: 6));
    expect((await service.sync()).status, SyncStatus.ok);
    expect(service.backoff, Duration.zero);
  });

  test('同一次编辑只产生一次整包上传', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    transport.remote = jsonEncode(snapshotWith(<Map<String, dynamic>>[]).toJson());
    final SyncService service = buildService();
    service.markDirty();

    // 窗口还没到点，就被轮询/聚焦触发了一次（合并里已经带上这条编辑）
    await service.sync();
    expect(transport.uploadCount, 1);
    expect(service.hasPendingLocalChanges, isFalse);

    // 窗口到点再触发：不该再整包一次
    await service.sync();
    expect(transport.uploadCount, 1, reason: '同一次编辑只能有一次 PUT');

    // 但期间新增的编辑仍然要能传上去
    local = local.copy()..records('todo').add(task(2, title: '后来的编辑', updatedAt: 3000));
    service.markDirty();
    await service.sync();
    expect(transport.uploadCount, 2);
  });

  test('分类池一致时不产生上传', () async {
    await configure();
    local = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[],
      },
      categories: <Map<String, dynamic>>[cat('g1')],
    );
    transport.remote = jsonEncode(local.toJson());
    final SyncService service = buildService();
    service.markDirty();

    final SyncResult result = await service.sync();

    expect(result.status, SyncStatus.ok);
    expect(transport.uploadCount, 0, reason: '内容一致不应整包回传');
    expect(service.hasPendingLocalChanges, isFalse);
  });

  test('远端没有分类池：把本机分类随整包传上去', () async {
    await configure();
    local = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[],
      },
      categories: <Map<String, dynamic>>[cat('g1')],
    );
    transport.remote = jsonEncode(Snapshot.empty().toJson());

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(transport.uploadCount, 1);
    final Map<String, dynamic> uploaded =
        Map<String, dynamic>.from(jsonDecode(transport.remote!) as Map);
    expect(uploaded[kCategoriesField], isA<List<dynamic>>());
    expect(
      (uploaded[kCategoriesField] as List<dynamic>).single,
      containsPair('gid', 'g1'),
    );
  });

  test('远端 JSON 完全缺 __cats 字段：本机分类不被抹掉并随整包上传', () async {
    await configure();
    local = Snapshot(
      data: <String, List<Map<String, dynamic>>>{
        'todo': <Map<String, dynamic>>[task(1, title: '本地任务')],
      },
      categories: <Map<String, dynamic>>[cat('g1')],
    );
    final Map<String, dynamic> remoteJson =
        Map<String, dynamic>.from(local.toJson())..remove(kCategoriesField);
    transport.remote = jsonEncode(remoteJson);

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(local.categories.single['gid'], 'g1', reason: '缺字段不能当成空池覆盖本机');
    expect(transport.uploadCount, 1, reason: '远端没有分类池，要把本机的传上去');
    final Map<String, dynamic> uploaded =
        Map<String, dynamic>.from(jsonDecode(transport.remote!) as Map);
    expect(
      (uploaded[kCategoriesField] as List<dynamic>).single,
      containsPair('gid', 'g1'),
    );
  });

  test('远端文件缺失、本机只有分类池：仍算有数据并上传', () async {
    await configure();
    local = Snapshot(categories: <Map<String, dynamic>>[cat('g1')]);
    transport.remote = null;
    final SyncService service = buildService();

    final SyncResult result = await service.sync();

    expect(result.status, SyncStatus.ok);
    expect(transport.uploadCount, 1, reason: '只剩分类池也不等于空库');
    expect(service.hasPendingLocalChanges, isFalse);
    final Map<String, dynamic> uploaded =
        Map<String, dynamic>.from(jsonDecode(transport.remote!) as Map);
    expect(
      (uploaded[kCategoriesField] as List<dynamic>).single,
      containsPair('gid', 'g1'),
    );
  });

  test('远端有分类池、本机没有：同步后本机采用远端分类且不回传', () async {
    await configure();
    local = snapshotWith(<Map<String, dynamic>>[task(1, title: '本地任务')]);
    final Snapshot remote = snapshotWith(
      <Map<String, dynamic>>[task(1, title: '本地任务')],
    )..categories.add(cat('g1'));
    transport.remote = jsonEncode(remote.toJson());

    final SyncResult result = await buildService().sync();

    expect(result.status, SyncStatus.ok);
    expect(local.categories.single['gid'], 'g1', reason: '本地不能丢远端分类池');
    expect(transport.uploadCount, 0, reason: '本机只是追赶远端，无需回传');
  });
}

/// 备份写入慢的存档：用来复现「写回期间用户继续编辑」的时间窗。
class SlowBackupStore extends LocalStore {
  SlowBackupStore(super.directory, {required this.onBackup, required this.delay});

  final void Function() onBackup;
  final Duration delay;

  @override
  Future<BackupInfo> createBackup(Snapshot snapshot) async {
    await Future<void>.delayed(delay);
    onBackup();
    return super.createBackup(snapshot);
  }
}

class _FailingBackupStore extends LocalStore {
  _FailingBackupStore(super.dir);

  @override
  Future<BackupInfo> createBackup(Snapshot snapshot) async {
    throw const FileSystemException('disk full');
  }
}
