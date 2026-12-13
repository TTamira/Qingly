import 'dart:async';
import 'dart:convert';

import 'credentials.dart';
import 'merge.dart';
import 'schema.dart';
import 'store.dart';
import 'webdav.dart';

enum SyncStatus {
  ok,
  notConfigured,
  offline,
  unauthorized,
  remoteInvalid,
  uploadFailed,
  backupFailed,
  failed,
}

class SyncResult {
  const SyncResult(
    this.status,
    this.message, {
    this.added = 0,
    this.modified = 0,
    this.conflicts = 0,
    this.deletions = 0,
    this.at,
  });

  final SyncStatus status;
  final String message;
  final int added;
  final int modified;
  final int conflicts;
  final int deletions;
  final DateTime? at;

  bool get isSuccess => status == SyncStatus.ok;

  bool get isOffline => status == SyncStatus.offline;

  @override
  String toString() => 'SyncResult($status): $message';
}

/// 真实 WebDAV 同步（PRD §7）：
/// 拉取远端 → 校验 → 合并 → 本地落盘 → 上传合并结果；单流程运行，重复触发排队。
class SyncService {
  SyncService({
    required this.store,
    required this.deviceId,
    required this.readLocal,
    required this.writeLocal,
    required this.credentials,
    required this.transportFactory,
    this.retryDelay = const Duration(milliseconds: 700),
  });

  final LocalStore store;
  final String deviceId;
  final Snapshot Function() readLocal;
  final Future<void> Function(Snapshot snapshot) writeLocal;
  final CredentialStore credentials;
  final WebDavTransport Function(SyncConfig config, String password)
      transportFactory;
  final Duration retryDelay;

  Future<SyncResult>? _running;
  bool _queued = false;

  /// 是否正在同步（界面用于禁用按钮）。
  bool get isRunning => _running != null;

  SyncResult? _last;

  SyncResult? get last => _last;

  /// 重复调用不会并行：运行中再次触发只会标记一次排队，本轮结束后补跑一次。
  Future<SyncResult> sync() {
    final Future<SyncResult>? running = _running;
    if (running != null) {
      _queued = true;
      return running;
    }
    final Future<SyncResult> future = _drive();
    _running = future;
    return future;
  }

  Future<SyncResult> _drive() async {
    try {
      SyncResult result = await _runOnce();
      while (_queued) {
        _queued = false;
        result = await _runOnce();
      }
      _last = result;
      return result;
    } finally {
      _running = null;
    }
  }

  Future<SyncResult> _runOnce() async {
    SyncResult result = await _attempt();
    if (result.status == SyncStatus.offline) {
      // 网络类失败再试一次；认证、数据损坏等不重试。
      await Future<void>.delayed(retryDelay);
      result = await _attempt();
    }
    await _record(result);
    return result;
  }

  Future<SyncResult> _attempt() async {
    final SyncConfig config = await store.loadSyncConfig();
    if (!config.isConfigured) {
      return const SyncResult(SyncStatus.notConfigured, '未配置服务器地址或账号');
    }
    final String password = (await credentials.readPassword()) ?? '';
    if (password.isEmpty) {
      return const SyncResult(SyncStatus.notConfigured, '缺少应用密码，请重新填写');
    }

    final WebDavTransport transport;
    try {
      transport = transportFactory(config, password);
    } on Object catch (error) {
      return SyncResult(SyncStatus.failed, '同步配置无法使用：$error');
    }

    try {
      String? remoteText;
      try {
        remoteText = await transport.fetch();
      } on WebDavException catch (error) {
        return _fromException(error);
      }

      final Snapshot local = readLocal();
      if (remoteText == null) {
        if (_isEmpty(local)) {
          return const SyncResult(SyncStatus.ok, '远端还没有数据，本地也尚未记录');
        }
        try {
          await store.createBackup(local);
        } on Object {
          return const SyncResult(SyncStatus.backupFailed, '上传前快照失败，已取消本次同步');
        }
        try {
          await transport.upload(jsonEncode(local.toJson()));
        } on WebDavException catch (error) {
          return _fromException(error, prefix: '首次上传失败');
        }
        return SyncResult(
          SyncStatus.ok,
          '已把本地数据上传到远端',
          added: _count(local),
          at: DateTime.now(),
        );
      }

      if (remoteText.trim().isEmpty) {
        return const SyncResult(SyncStatus.remoteInvalid, '远端文件为空，已保留本地数据');
      }

      Snapshot remote;
      try {
        final Object? decoded = jsonDecode(remoteText);
        if (decoded is! Map) throw const SchemaException('不是 JSON 对象');
        remote = Snapshot.fromJson(Map<String, dynamic>.from(decoded));
      } on Object {
        return const SyncResult(
          SyncStatus.remoteInvalid,
          '远端文件无法识别，已保留本地数据',
        );
      }

      final MergeOutcome outcome = const MergeEngine().merge(local, remote);

      // 远端没有带来新内容、本机也没有待同步的改动时不落盘、不备份、不上传，
      // 避免前台 30 秒轮询反复写远端和堆积备份。
      // 顺序类改动可能只改「哪一侧的顺序胜出」，因此不能只看统计计数，
      // 要比较合并结果与本机 / 远端是否真的不同。
      final bool needsApply = outcome.changedVsLocal;
      final bool needsUpload = outcome.changedVsRemote;
      if (!needsApply && !needsUpload) {
        return SyncResult(SyncStatus.ok, '已是最新', at: DateTime.now());
      }

      // 冲突版本另存备份；写不进去只跳过该条，不阻断其他记录。
      if (outcome.conflicts.isNotEmpty) {
        try {
          await store.saveConflicts(deviceId, outcome.conflicts);
        } on Object {
          // 备份失败不阻断同步，冲突记录仍保留在本机数据里。
        }
      }

      // 上传前保留本地快照：失败则中止，避免远端与本地都不可回退。
      try {
        await store.createBackup(local);
      } on Object {
        return const SyncResult(SyncStatus.backupFailed, '上传前快照失败，已取消本次同步');
      }

      try {
        await writeLocal(outcome.snapshot);
      } on Object {
        return const SyncResult(SyncStatus.failed, '本地保存失败，已保留原数据');
      }

      try {
        await transport.upload(jsonEncode(outcome.snapshot.toJson()));
      } on WebDavException catch (error) {
        return _fromException(
          error,
          prefix: '已合并到本地，但上传失败',
          stats: outcome,
        );
      }

      return SyncResult(
        SyncStatus.ok,
        '已同步',
        added: outcome.stats.remoteOnly,
        modified: outcome.stats.adoptedRemote,
        conflicts: outcome.conflicts.length,
        deletions: outcome.stats.tombstoned,
        at: DateTime.now(),
      );
    } on Object catch (error) {
      return SyncResult(SyncStatus.failed, '同步失败：$error');
    } finally {
      transport.close();
    }
  }

  Future<void> _record(SyncResult result) async {
    try {
      final SyncConfig config = await store.loadSyncConfig();
      if (!config.isConfigured) return;
      await store.saveSyncConfig(
        config.copyWith(
          lastSyncAt: DateTime.now(),
          lastResult: result.message,
          lastConflicts: result.conflicts,
        ),
      );
    } on Object {
      // 状态记录失败不影响数据本身。
    }
  }

  SyncResult _fromException(
    WebDavException error, {
    String? prefix,
    MergeOutcome? stats,
  }) {
    final String message;
    final SyncStatus status;
    switch (error.failure) {
      case WebDavFailure.network:
        status = SyncStatus.offline;
        message = '离线或网络不可用，已保留本地数据';
      case WebDavFailure.unauthorized:
        status = SyncStatus.unauthorized;
        message = '认证失败，请检查账号与应用密码';
      case WebDavFailure.notFound:
        status = SyncStatus.failed;
        message = '远端路径不存在，请检查服务器地址与路径';
      case WebDavFailure.conflict:
        status = SyncStatus.failed;
        message = '远端目录不可写，请检查路径权限';
      case WebDavFailure.server:
        status = SyncStatus.failed;
        message = '远端服务异常，请稍后再试';
      case WebDavFailure.protocol:
        status = SyncStatus.failed;
        message = '同步失败：${error.message}';
    }
    return SyncResult(
      status,
      prefix == null ? message : '$prefix：$message',
      modified: stats?.stats.adoptedRemote ?? 0,
      added: stats?.stats.remoteOnly ?? 0,
      conflicts: stats?.conflicts.length ?? 0,
      deletions: stats?.stats.tombstoned ?? 0,
    );
  }

  int _count(Snapshot snapshot) {
    int total = 0;
    for (final String module in kModules) {
      total += snapshot.records(module).length;
    }
    return total;
  }

  bool _isEmpty(Snapshot snapshot) =>
      snapshot.tombstones.isEmpty &&
      kModules.every((String module) => snapshot.records(module).isEmpty);
}
