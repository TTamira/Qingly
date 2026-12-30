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

  /// 远端空间/上传配额用尽（507），需要用户去清理或等下月额度。
  quota,
}

/// 界面上「同步状态点」的三种取值（失败必须在界面上可见）。
enum SyncHealth { unknown, ok, failed }

class SyncResult {
  const SyncResult(
    this.status,
    this.message, {
    this.added = 0,
    this.modified = 0,
    this.conflicts = 0,
    this.deletions = 0,
    this.at,
    this.httpStatus,
  });

  final SyncStatus status;
  final String message;
  final int added;
  final int modified;
  final int conflicts;
  final int deletions;
  final DateTime? at;

  /// 远端返回的 HTTP 状态（403/5xx 用于判定是否进入指数退避）。
  final int? httpStatus;

  bool get isSuccess => status == SyncStatus.ok;

  bool get isOffline => status == SyncStatus.offline;

  @override
  String toString() => 'SyncResult($status): $message';
}

/// 编辑后统一上传的窗口：从首次编辑起算 [window]，到点触发一次上传。
///
/// 窗口内的后续编辑不顺延，一律合并成一次 PUT；到点即触发，不依赖窗口聚焦。
class UploadWindow {
  UploadWindow({
    required this.onFlush,
    this.window = const Duration(minutes: 5),
  });

  final Future<void> Function() onFlush;
  final Duration window;

  Timer? _timer;

  bool get pending => _timer != null;

  void noteEdit() {
    if (_timer != null) return;
    _timer = Timer(window, () {
      _timer = null;
      unawaited(onFlush());
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

/// 回前台 / 窗口聚焦的去重窗口：移动端每次亮屏都会回前台，
/// 刚同步完的几秒内再触发一次只会白白多一轮请求。
class FocusGate {
  FocusGate({this.window = const Duration(minutes: 5), DateTime? at})
    : _lastAt = at;

  final Duration window;

  DateTime? _lastAt;

  /// 启动时把计时器初始化，避免刚拉完又被一次聚焦重复拉。
  void arm(DateTime now) => _lastAt = now;

  bool allow(DateTime now) {
    final DateTime? last = _lastAt;
    if (last != null && now.difference(last) < window) return false;
    _lastAt = now;
    return true;
  }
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
    this.fullPullInterval = const Duration(hours: 24),
    this.noValidatorFullPullInterval = const Duration(hours: 1),
    this.backoffBase = const Duration(seconds: 30),
    this.backoffMax = const Duration(hours: 1),
    this.authBackoffBase = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LocalStore store;
  final String deviceId;
  final Snapshot Function() readLocal;
  final Future<void> Function(Snapshot snapshot) writeLocal;
  final CredentialStore credentials;
  final WebDavTransport Function(SyncConfig config, String password)
      transportFactory;
  final Duration retryDelay;

  /// 无条件整包拉取的兜底间隔（即使探针说「没变化」）。
  final Duration fullPullInterval;

  /// 服务端拿不出 ETag（206 也没有）时的整包间隔：低频整包，不逐轮下载。
  final Duration noValidatorFullPullInterval;

  /// 403/5xx/配额失败的指数退避起点与上限。
  final Duration backoffBase;
  final Duration backoffMax;

  /// 凭据错误（401）的退避起点：重试无用，起步就拉开。
  final Duration authBackoffBase;

  final DateTime Function() _clock;

  Future<SyncResult>? _running;
  bool _queued = false;

  /// 远端校验信息（ETag / 文件总长）：只在本进程内复用，
  /// 让 5~10 分钟一次的轮询在远端无变化时只发一次 1 字节 Range 探针。
  RemoteValidators? _remoteMeta;

  /// 该服务端不支持校验（没有 ETag）：不再逐轮探针 + 整包，改低频整包。
  bool _validationUnsupported = false;

  /// 本地有尚未上传的改动：探针命中「远端无变化」时也要把它传上去。
  bool _dirty = false;

  /// 最近一次无条件整包拉取的时间（跨进程保存在 `sync.json`）。
  DateTime? _lastFullPullAt;

  DateTime? _retryAt;
  Duration _backoff = Duration.zero;
  int _failStreak = 0;

  /// 下一次同步是否跳过探针直接完整拉取（单测与显式兜底使用）。
  bool _forceFull = false;
  bool _queuedFull = false;

  /// 是否正在同步（界面用于禁用按钮）。
  bool get isRunning => _running != null;

  /// 本地是否还有未上传的改动。
  bool get hasPendingLocalChanges => _dirty;

  /// 该服务端是否不支持 ETag 校验（退到低频整包）。
  bool get validationUnsupported => _validationUnsupported;

  /// 退避到的时刻与当前退避时长（null/0 表示没有退避）。
  DateTime? get retryAt => _retryAt;

  Duration get backoff => _backoff;

  /// 本机记录改动后调用：即使探针说「远端没变化」，也要把本地改动传上去。
  void markDirty() => _dirty = true;

  SyncResult? _last;

  SyncResult? get last => _last;

  /// 重复调用不会并行：运行中再次触发只会标记一次排队，本轮结束后补跑一次。
  ///
  /// [forceFull] 为 true 时跳过探针直接完整拉取；
  /// [manual] 为用户显式触发的同步，不受退避限制（配额恢复后可直接生效）。
  Future<SyncResult> sync({bool forceFull = false, bool manual = false}) {
    final Future<SyncResult>? running = _running;
    if (running != null) {
      _queued = true;
      if (forceFull) _queuedFull = true;
      return running;
    }
    if (!manual && _inBackoff) {
      return Future<SyncResult>.value(
        _last ?? SyncResult(SyncStatus.failed, '失败后进入退避，稍后自动重试', at: _clock()),
      );
    }
    _forceFull = forceFull;
    final Future<SyncResult> future = _drive();
    _running = future;
    return future;
  }

  Future<SyncResult> _drive() async {
    try {
      SyncResult result = await _runOnce(_forceFull);
      _forceFull = false;
      while (_queued) {
        _queued = false;
        final bool full = _queuedFull;
        _queuedFull = false;
        result = await _runOnce(full);
      }
      _last = result;
      return result;
    } finally {
      _running = null;
    }
  }

  Future<SyncResult> _runOnce(bool forceFull) async {
    SyncResult result = await _attempt(forceFull);
    if (result.status == SyncStatus.offline) {
      // 网络类失败再试一次；认证、数据损坏等不重试。
      await Future<void>.delayed(retryDelay);
      result = await _attempt(forceFull);
    }
    _noteOutcome(result);
    await _record(result);
    return result;
  }

  /// 403/5xx/配额/凭据失败的指数退避（最长 [backoffMax]）；任意一次成功即复位。
  void _noteOutcome(SyncResult result) {
    if (result.isSuccess) {
      _failStreak = 0;
      _backoff = Duration.zero;
      _retryAt = null;
      return;
    }
    final int status = result.httpStatus ?? 0;
    final bool hard = status == 401 ||
        status == 403 ||
        status >= 500 ||
        result.status == SyncStatus.quota;
    if (!hard) return;
    _failStreak += 1;
    final int steps = _failStreak > 10 ? 10 : _failStreak - 1;
    // 凭据错误重试再多次也没用（用户得改密码），起步间隔就拉开，避免每轮空打请求。
    final Duration base = status == 401 ? authBackoffBase : backoffBase;
    Duration next = base * (1 << steps);
    if (next > backoffMax) next = backoffMax;
    _backoff = next;
    _retryAt = _clock().add(next);
  }

  bool get _inBackoff {
    final DateTime? at = _retryAt;
    return at != null && _clock().isBefore(at);
  }

  /// 是否需要无条件整包拉取：平时每 [fullPullInterval] 一次；
  /// 服务端不支持校验时改用 [noValidatorFullPullInterval]。
  ///
  /// 没有记录时不算到期：启动先走探针，整包兜底从本次起算。
  bool _fullPullDue() {
    final DateTime? last = _lastFullPullAt;
    if (last == null) return false;
    final Duration interval = _validationUnsupported
        ? noValidatorFullPullInterval
        : fullPullInterval;
    return _clock().difference(last) >= interval;
  }

  Future<SyncResult> _attempt(bool forceFull) async {
    final SyncConfig config = await store.loadSyncConfig();
    if (!config.isConfigured) {
      return const SyncResult(SyncStatus.notConfigured, '未配置服务器地址或账号');
    }
    final String password = (await credentials.readPassword()) ?? '';
    if (password.isEmpty) {
      return const SyncResult(SyncStatus.notConfigured, '缺少应用密码，请重新填写');
    }
    _lastFullPullAt ??= config.lastFullSyncAt ?? _clock();
    if (config.pendingUpload) _dirty = true;

    final WebDavTransport transport;
    try {
      transport = transportFactory(config, password);
    } on Object catch (error) {
      return SyncResult(SyncStatus.failed, '同步配置无法使用：$error');
    }

    try {
      final bool fullDue = forceFull || _fullPullDue();
      // 服务端不支持校验且还没到低频整包时间：本轮不发任何请求，避免逐轮整包。
      if (_validationUnsupported && !fullDue && !_dirty) {
        return SyncResult(SyncStatus.ok, '远端无变化', at: _clock());
      }
      // 有本地改动又无法校验远端时，必须整包拉一次再合并，不能盲传。
      final bool needFull = fullDue || (_validationUnsupported && _dirty);

      WebDavFetch fetched;
      try {
        if (needFull) {
          final String? body = await transport.fetch();
          fetched = body == null
              ? const WebDavFetch.missing()
              : WebDavFetch.body(body);
          if (fullDue) _lastFullPullAt = _clock();
        } else {
          fetched = await transport.fetchConditional(_remoteMeta);
        }
      } on WebDavException catch (error) {
        return _fromException(error);
      }
      _remoteMeta = transport.validators ?? _remoteMeta;
      if (transport.validationUnsupported) {
        _validationUnsupported = true;
        _remoteMeta = null;
      }

      // 远端没变化：只有本地还有未上传改动时才上传，否则什么都不做。
      if (fetched.notModified) {
        if (!_dirty) {
          return SyncResult(SyncStatus.ok, '远端无变化', at: _clock());
        }
        final SyncResult uploaded = await _uploadLocal(transport);
        return uploaded;
      }
      final String? remoteText = fetched.missing ? null : fetched.body;

      final Snapshot local = readLocal();
      if (remoteText == null) {
        if (_isEmpty(local)) {
          _dirty = false;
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
          _remoteMeta = null; // 上传可能已部分生效，校验信息作废
          _dirty = true;
          return _fromException(error, prefix: '首次上传失败');
        }
        _remoteMeta = transport.validators ?? _remoteMeta;
        _dirty = !const MergeEngine().sameContent(readLocal(), local);
        return SyncResult(
          SyncStatus.ok,
          '已把本地数据上传到远端',
          added: _count(local),
          at: _clock(),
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

      Snapshot base = local;
      MergeOutcome outcome = const MergeEngine().merge(base, remote);
      const MergeEngine engine = MergeEngine();

      // 写回前夹着两次 await（冲突存档、上传前快照），用户可能在这段时间里继续编辑。
      // 因此每次真正写回前都重新读一次本地：只要与「参与合并的那份」不同，就用最新本地
      // 重新合并，绝不用旧结果整体覆盖；连续几轮都在变就保留脏标记，留到下一轮再同步。
      for (int attempt = 0; ; attempt++) {
        final bool needsApply = outcome.changedVsLocal;
        final bool needsUpload = outcome.changedVsRemote;
        if (!needsApply && !needsUpload) {
          _dirty = false;
          return SyncResult(SyncStatus.ok, '已是最新', at: _clock());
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
          await store.createBackup(base);
        } on Object {
          return const SyncResult(SyncStatus.backupFailed, '上传前快照失败，已取消本次同步');
        }

        final Snapshot current = readLocal();
        if (!engine.sameContent(current, base)) {
          if (attempt >= 2) {
            // 用户还在编辑：这一轮不写回，脏标记留着，下一轮再合并。
            _dirty = true;
            return SyncResult(
              SyncStatus.ok,
              '本地刚有新的改动，本轮不再写回，稍后自动重试',
              at: _clock(),
            );
          }
          base = current;
          outcome = engine.merge(base, remote);
          continue;
        }

        try {
          await writeLocal(outcome.snapshot);
        } on Object {
          return const SyncResult(SyncStatus.failed, '本地保存失败，已保留原数据');
        }

        // 合并结果远端已经有了（只是本机落后）：落盘即可，不必回传。
        if (!needsUpload) {
          // 写盘期间可能又有新编辑：与写回内容不一致时保留脏标记，下一轮补传。
          _dirty = !engine.sameContent(readLocal(), outcome.snapshot);
          return SyncResult(
            SyncStatus.ok,
            '已拉取远端更新',
            added: outcome.stats.remoteOnly,
            modified: outcome.stats.adoptedRemote,
            conflicts: outcome.conflicts.length,
            deletions: outcome.stats.tombstoned,
            at: _clock(),
          );
        }

        try {
          await transport.upload(jsonEncode(outcome.snapshot.toJson()));
        } on WebDavException catch (error) {
          _remoteMeta = null;
          _dirty = true; // 合并结果只落在本机，下次还得补传
          return _fromException(
            error,
            prefix: '已合并到本地，但上传失败',
            stats: outcome,
          );
        }
        _remoteMeta = transport.validators ?? _remoteMeta;
        // 上传期间本地若又变了（还没进本次快照），脏标记必须留着。
        _dirty = !engine.sameContent(readLocal(), outcome.snapshot);

        return SyncResult(
          SyncStatus.ok,
          '已同步',
          added: outcome.stats.remoteOnly,
          modified: outcome.stats.adoptedRemote,
          conflicts: outcome.conflicts.length,
          deletions: outcome.stats.tombstoned,
          at: _clock(),
        );
      }
    } on Object catch (error) {
      return SyncResult(SyncStatus.failed, '同步失败：$error');
    } finally {
      transport.close();
    }
  }

  /// 探针说「远端没变化」但本地有改动：备份后把本地整包传上去。
  Future<SyncResult> _uploadLocal(WebDavTransport transport) async {
    const MergeEngine engine = MergeEngine();
    Snapshot local = readLocal();
    if (_isEmpty(local)) {
      _dirty = false;
      return SyncResult(SyncStatus.ok, '已是最新', at: _clock());
    }
    // 备份是 await，期间用户可能又改了：临传前重取一次，变了就换用最新本地。
    for (int attempt = 0; ; attempt++) {
      try {
        await store.createBackup(local);
      } on Object {
        return const SyncResult(SyncStatus.backupFailed, '上传前快照失败，已取消本次同步');
      }
      final Snapshot current = readLocal();
      if (engine.sameContent(current, local)) break;
      if (attempt >= 2) {
        _dirty = true;
        return SyncResult(
          SyncStatus.ok,
          '本地刚有新的改动，本轮不再上传，稍后自动重试',
          at: _clock(),
        );
      }
      local = current;
    }
    try {
      await transport.upload(jsonEncode(local.toJson()));
    } on WebDavException catch (error) {
      _remoteMeta = null;
      _dirty = true;
      return _fromException(error, prefix: '本地改动上传失败');
    }
    _remoteMeta = transport.validators ?? _remoteMeta;
    // 上传期间又有编辑：脏标记留着，下一轮补传。
    _dirty = !engine.sameContent(readLocal(), local);
    return SyncResult(SyncStatus.ok, '已上传本地改动', at: _clock());
  }

  Future<void> _record(SyncResult result) async {
    try {
      final SyncConfig config = await store.loadSyncConfig();
      if (!config.isConfigured) return;
      // 能走到这里说明地址与账号已配置；此时任何非成功结果都要在界面上可见
      final bool failed = !result.isSuccess;
      await store.saveSyncConfig(
        config.withSyncResult(
          at: _clock(),
          message: result.message,
          conflicts: result.conflicts,
          failure: failed ? result.message : null,
          failureStatus: failed ? result.status.name : null,
          pendingUpload: _dirty,
          lastFullSyncAt: _lastFullPullAt,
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
        // 界面要能区分「凭据错误」与「配额/网络」：401 是密码/账号问题，403 多为流量或空间用尽。
        message = error.status == 401
            ? '凭据错误：账号或应用密码不正确（401）'
            : '认证失败，或本月上传流量/空间已用尽（403）';
      case WebDavFailure.notFound:
        status = SyncStatus.failed;
        message = '远端路径不存在，请检查服务器地址与路径';
      case WebDavFailure.conflict:
        status = SyncStatus.failed;
        message = '远端目录不可写，请检查路径权限';
      case WebDavFailure.server:
        status = SyncStatus.failed;
        message = '远端服务异常，请稍后再试';
      case WebDavFailure.quota:
        status = SyncStatus.quota;
        message = '远端空间或上传配额已用尽，请清理云端文件或等额度恢复';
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
      at: _clock(),
      httpStatus: error.status,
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
      snapshot.categories.isEmpty &&
      kModules.every((String module) => snapshot.records(module).isEmpty);
}
