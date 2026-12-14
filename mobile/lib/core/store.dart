/// 本地持久化：单 JSON 快照 + 内存 Store（PRD §4.2）。
///
/// 落盘采用「写临时文件 → 保留上一份 `.bak` → 原子替换」，任一步失败都不清空原文件。
/// 设备 `deviceId` 单独存放在本地配置文件中，不进入业务数据、导出文件与同步快照。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'merge.dart';
import 'palette.dart';
import 'schema.dart';

class LocalStore {
  LocalStore(this.directory);

  final Directory directory;

  static const String _snapshotName = 'qingxu-data.json';
  static const String _deviceName = 'device.json';
  static const String _profileName = 'profile.json';
  static const String _conflictDirName = 'conflicts';
  static const String _backupDirName = 'backups';
  static const String _syncName = 'sync.json';
  static const String _appearanceName = 'appearance.json';

  static Future<LocalStore> open() async {
    final Directory base = await getApplicationDocumentsDirectory();
    return LocalStore(Directory('${base.path}${Platform.pathSeparator}qingxu'));
  }

  File get snapshotFile =>
      File('${directory.path}${Platform.pathSeparator}$_snapshotName');

  File get _deviceFile =>
      File('${directory.path}${Platform.pathSeparator}$_deviceName');

  /// 冲突备份单独放在 `conflicts/` 子目录，与主数据文件分开。
  Directory get conflictDirectory =>
      Directory('${directory.path}${Platform.pathSeparator}$_conflictDirName');

  /// 手动备份单独放在 `backups/` 子目录，一份备份一个 JSON 文件。
  Directory get backupDirectory =>
      Directory('${directory.path}${Platform.pathSeparator}$_backupDirName');

  /// 读取本地快照。文件不存在返回空快照；解析失败抛出异常由调用方保留内存数据，
  /// 不得把「读取失败」当成「数据为空」（PRD §9.4）。
  Future<Snapshot> load() async {
    if (!await snapshotFile.exists()) return Snapshot.empty();
    final String text = await snapshotFile.readAsString();
    if (text.trim().isEmpty) {
      throw const SchemaException('本地快照为空');
    }
    final Object? decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const SchemaException('本地快照不是 JSON 对象');
    }
    return Snapshot.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<void> save(Snapshot snapshot) async {
    await directory.create(recursive: true);
    final File tmp = File('${snapshotFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
    if (await snapshotFile.exists()) {
      await snapshotFile.copy('${snapshotFile.path}.bak');
    }
    await tmp.rename(snapshotFile.path);
  }

  /// 设备实例标识：只存本地，恢复数据到新设备时保留目标设备自己的 ID。
  Future<String> deviceId() async {
    if (await _deviceFile.exists()) {
      final Object? decoded = jsonDecode(await _deviceFile.readAsString());
      if (decoded is Map) {
        final Object? id = decoded['deviceId'];
        if (id is String && id.isNotEmpty) return id;
      }
    }
    final String created =
        '${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 32).toRadixString(16)}';
    await directory.create(recursive: true);
    await _deviceFile.writeAsString(
      jsonEncode(<String, dynamic>{'deviceId': created}),
      flush: true,
    );
    return created;
  }

  /// 问候语用到的本地配置：`__owner` / `__slogan` 属设备本地配置，不进快照（PRD §4）。
  Future<LocalProfile> loadProfile() async {
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$_profileName',
    );
    if (!await file.exists()) return const LocalProfile();
    final Object? decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return const LocalProfile();
    return LocalProfile(
      owner: decoded['__owner'] is String ? decoded['__owner'] as String : '',
      slogan: decoded['__slogan'] is String
          ? decoded['__slogan'] as String
          : '',
      avatar: decoded['__avatar'] is String
          ? decoded['__avatar'] as String
          : '',
    );
  }

  /// 保存称呼、问候语与头像：只写本机 `profile.json`，不进快照、不参与合并。
  Future<void> saveProfile(LocalProfile profile) async {
    await directory.create(recursive: true);
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$_profileName',
    );
    await file.writeAsString(
      jsonEncode(<String, dynamic>{
        '__owner': profile.owner,
        '__slogan': profile.slogan,
        '__avatar': profile.avatar,
      }),
      flush: true,
    );
  }

  /// 记录无法自动合并的冲突版本（本机版本保留在主快照中，远端版本写入此处）。
  ///
  /// 命名 `<设备>-<时间戳>.json`（PRD §10.2），存放在 `conflicts/` 子目录。
  Future<File?> saveConflicts(
    String deviceId,
    List<MergeConflict> conflicts,
  ) async {
    if (conflicts.isEmpty) return null;
    await conflictDirectory.create(recursive: true);
    final DateTime now = DateTime.now();
    final String name = '$deviceId-${now.millisecondsSinceEpoch}.json';
    final File file = File(
      '${conflictDirectory.path}${Platform.pathSeparator}$name',
    );
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'createdAt': now.toUtc().toIso8601String(),
        'items': <Map<String, dynamic>>[
          for (final MergeConflict conflict in conflicts) conflict.toJson(),
        ],
      }),
      flush: true,
    );
    return file;
  }

  /// 立即备份：把当前快照写成 `backups/bk-<毫秒>.json`。
  ///
  /// 先写临时文件再改名，避免中断留下半个备份；写入后按「保留最近 7 天、
  /// 最新一份始终保留」清理旧备份。
  Future<BackupInfo> createBackup(Snapshot snapshot) async {
    await backupDirectory.create(recursive: true);
    final DateTime now = DateTime.now();
    final String id = 'bk-${now.millisecondsSinceEpoch}';
    final String text = const JsonEncoder.withIndent('  ')
        .convert(snapshot.toJson());
    final File tmp = File(
      '${backupDirectory.path}${Platform.pathSeparator}$id.json.tmp',
    );
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(
      '${backupDirectory.path}${Platform.pathSeparator}$id.json',
    );
    await pruneBackups();
    return BackupInfo(id: id, at: now, size: utf8.encode(text).length);
  }

  /// 备份列表，按时间从新到旧。
  Future<List<BackupInfo>> listBackups() async {
    if (!await backupDirectory.exists()) return <BackupInfo>[];
    final List<BackupInfo> out = <BackupInfo>[];
    await for (final FileSystemEntity entity in backupDirectory.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      final String name = entity.path
          .split(Platform.pathSeparator)
          .last
          .replaceAll('.json', '');
      if (!name.startsWith('bk-')) continue;
      final int? millis = int.tryParse(name.substring(3));
      if (millis == null) continue;
      out.add(
        BackupInfo(
          id: name,
          at: DateTime.fromMillisecondsSinceEpoch(millis),
          size: await entity.length(),
        ),
      );
    }
    out.sort((BackupInfo a, BackupInfo b) => b.at.compareTo(a.at));
    return out;
  }

  /// 读取备份内容；损坏或不存在时抛出异常，由调用方提示「备份内容无法识别」。
  Future<Snapshot> readBackup(String id) async {
    final File file = File(
      '${backupDirectory.path}${Platform.pathSeparator}$id.json',
    );
    if (!await file.exists()) {
      throw const SchemaException('备份文件不存在');
    }
    final Object? decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) throw const SchemaException('备份不是 JSON 对象');
    return Snapshot.fromJson(Map<String, dynamic>.from(decoded));
  }

  /// 清理备份：保留最近 7 天，最新一份无论多久都保留。
  Future<void> pruneBackups() async {
    final List<BackupInfo> list = await listBackups();
    if (list.isEmpty) return;
    final DateTime cutoff = DateTime.now().subtract(const Duration(days: 7));
    for (int i = 1; i < list.length; i++) {
      final BackupInfo info = list[i];
      if (info.at.isAfter(cutoff)) continue;
      final File file = File(
        '${backupDirectory.path}${Platform.pathSeparator}${info.id}.json',
      );
      try {
        if (await file.exists()) await file.delete();
      } on Object catch (error) {
        debugPrint('清理备份失败：$error');
      }
    }
  }

  /// 存储占用：主数据文件与全部备份的字节数。
  Future<({int data, int backups})> storageUsage() async {
    int data = 0;
    if (await snapshotFile.exists()) data = await snapshotFile.length();
    int backups = 0;
    if (await backupDirectory.exists()) {
      await for (final FileSystemEntity entity in backupDirectory.list()) {
        if (entity is File) backups += await entity.length();
      }
    }
    return (data: data, backups: backups);
  }

  /// 同步配置只存本机，不进快照（与 `__owner` / `__slogan` 同级口径）。
  ///
  /// 应用密码不写进 `sync.json`：只存系统安全存储（见 `CredentialStore`），
  /// 读回配置后由调用方单独取出密码。
  Future<SyncConfig> loadSyncConfig() async {
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$_syncName',
    );
    if (!await file.exists()) return const SyncConfig();
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const SyncConfig();
      return SyncConfig.fromJson(Map<String, dynamic>.from(decoded));
    } on Object {
      return const SyncConfig();
    }
  }

  Future<void> saveSyncConfig(SyncConfig config) async {
    await directory.create(recursive: true);
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$_syncName',
    );
    await file.writeAsString(jsonEncode(config.toJson()), flush: true);
  }

  /// 主题只存本机，不进快照（与 `sync.json` 同口径）。
  ///
  /// 文件缺失或损坏时回落薰衣草，保证启动不会因外观配置失败而中断。
  Future<QxTheme> loadTheme() async {
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$_appearanceName',
    );
    if (!await file.exists()) return QxTheme.lavender;
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return QxTheme.lavender;
      final Object? id = decoded['theme'];
      return QxTheme.fromId(id is String ? id : null);
    } on Object {
      return QxTheme.lavender;
    }
  }

  Future<void> saveTheme(QxTheme theme) async {
    await directory.create(recursive: true);
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$_appearanceName',
    );
    await file.writeAsString(
      jsonEncode(<String, dynamic>{'theme': theme.id}),
      flush: true,
    );
  }
}

/// 一份手动备份的元信息；`id` 即文件名去掉 `.json`。
class BackupInfo {
  const BackupInfo({required this.id, required this.at, required this.size});

  final String id;
  final DateTime at;
  final int size;
}

/// WebDAV 同步配置与最近一次同步状态，只存本机，不进快照。
///
/// 同步会真实请求远端（见 `SyncService` / `WebDavClient`）：`lastResult`
/// 记录最近一次同步的结果文案，`lastFail*` 记录最近一次失败的原因与时间；
/// [password] 不参与序列化，避免明文落盘。
class SyncConfig {
  const SyncConfig({
    this.url = '',
    this.user = '',
    this.password = '',
    this.path = '/qingxu/',
    this.autoSync = false,
    this.lastSyncAt,
    this.lastResult = '',
    this.lastConflicts = 0,
    this.lastFailAt,
    this.lastFailMessage = '',
    this.lastFailStatus = '',
    this.pendingUpload = false,
    this.lastFullSyncAt,
  });

  factory SyncConfig.fromJson(Map<String, dynamic> json) {
    String text(Object? value) => value is String ? value : '';
    return SyncConfig(
      url: text(json['url']),
      user: text(json['user']),
      path: text(json['path']).isEmpty ? '/qingxu/' : text(json['path']),
      autoSync: json['autoSync'] == true,
      lastSyncAt: json['lastSyncAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['lastSyncAt'] as num).toInt(),
            )
          : null,
      lastResult: text(json['lastResult']),
      lastConflicts: json['lastConflicts'] is num
          ? (json['lastConflicts'] as num).toInt()
          : 0,
      lastFailAt: json['lastFailAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['lastFailAt'] as num).toInt(),
            )
          : null,
      lastFailMessage: text(json['lastFailMessage']),
      lastFailStatus: text(json['lastFailStatus']),
      pendingUpload: json['pendingUpload'] == true,
      lastFullSyncAt: json['lastFullSyncAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['lastFullSyncAt'] as num).toInt(),
            )
          : null,
    );
  }

  final String url;
  final String user;

  /// 仅当前设置面板内使用，不读取也不写入本地文件。
  final String password;
  final String path;
  final bool autoSync;
  final DateTime? lastSyncAt;
  final String lastResult;
  final int lastConflicts;

  /// 最近一次失败的时间、原因与状态；成功后清空（失败必须在界面上可见）。
  final DateTime? lastFailAt;
  final String lastFailMessage;
  final String lastFailStatus;

  /// 本地有尚未上传到远端的改动：探针说「远端没变化」时也要把它传上去。
  final bool pendingUpload;

  /// 整包兜底的计时起点：首次同步时初始化，之后每 24 小时无条件整包拉一次。
  final DateTime? lastFullSyncAt;

  /// 地址与账号都填了才算配置完成；密码单独放安全存储。
  bool get isConfigured => url.trim().isNotEmpty && user.trim().isNotEmpty;

  bool get hasFailure => lastFailMessage.isNotEmpty;

  /// 只改可编辑字段；同步状态（含上次失败原因）原样保留，避免保存设置时被清空。
  SyncConfig copyWith({
    String? url,
    String? user,
    String? password,
    String? path,
    bool? autoSync,
    DateTime? lastSyncAt,
    String? lastResult,
    int? lastConflicts,
  }) {
    return SyncConfig(
      url: url ?? this.url,
      user: user ?? this.user,
      password: password ?? this.password,
      path: path ?? this.path,
      autoSync: autoSync ?? this.autoSync,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      lastResult: lastResult ?? this.lastResult,
      lastConflicts: lastConflicts ?? this.lastConflicts,
      lastFailAt: lastFailAt,
      lastFailMessage: lastFailMessage,
      lastFailStatus: lastFailStatus,
      pendingUpload: pendingUpload,
      lastFullSyncAt: lastFullSyncAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'url': url,
    'user': user,
    'path': path,
    'autoSync': autoSync,
    'lastSyncAt': lastSyncAt?.millisecondsSinceEpoch,
    'lastResult': lastResult,
    'lastConflicts': lastConflicts,
    'lastFailAt': lastFailAt?.millisecondsSinceEpoch,
    'lastFailMessage': lastFailMessage,
    'lastFailStatus': lastFailStatus,
    'pendingUpload': pendingUpload,
    'lastFullSyncAt': lastFullSyncAt?.millisecondsSinceEpoch,
  };

  /// 记录一次同步结果：失败时同时留下原因与时间（[failure] 为 null 表示成功，清空失败信息）。
  ///
  /// [pendingUpload] / [lastFullSyncAt] 为 null 表示沿用原值。
  SyncConfig withSyncResult({
    required DateTime at,
    required String message,
    required int conflicts,
    String? failure,
    String? failureStatus,
    bool? pendingUpload,
    DateTime? lastFullSyncAt,
  }) {
    return SyncConfig(
      url: url,
      user: user,
      password: password,
      path: path,
      autoSync: autoSync,
      lastSyncAt: at,
      lastResult: message,
      lastConflicts: conflicts,
      lastFailAt: failure == null ? null : at,
      lastFailMessage: failure ?? '',
      lastFailStatus: failure == null ? '' : (failureStatus ?? ''),
      pendingUpload: pendingUpload ?? this.pendingUpload,
      lastFullSyncAt: lastFullSyncAt ?? this.lastFullSyncAt,
    );
  }
}

/// 设备本地配置：称呼、问候语与头像，只存本地，不进快照。
class LocalProfile {
  const LocalProfile({
    this.owner = '',
    this.slogan = '',
    this.avatar = '',
  });

  final String owner;
  final String slogan;

  /// 192×192 JPEG 的 data URL；空串表示未设置头像。
  final String avatar;

  /// 首页问候语，与桌面端 `heroGreet()` 一致：
  /// 有问候语时「问候语，称呼」；否则显示称呼；两者都空显示「青序」。
  String get greeting {
    final String custom = slogan.trim();
    final String name = owner.trim();
    if (custom.isEmpty) return name.isEmpty ? '青序' : name;
    return name.isEmpty ? custom : '$custom，$name';
  }

  /// 头像占位字：有称呼取首字，否则「青」。
  String get initial =>
      owner.trim().isEmpty ? '青' : owner.trim().substring(0, 1);
}
