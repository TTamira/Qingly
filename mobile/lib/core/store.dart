/// 本地持久化：单 JSON 快照 + 内存 Store（PRD §4.2）。
///
/// 落盘采用「写临时文件 → 保留上一份 `.bak` → 原子替换」，任一步失败都不清空原文件。
/// 设备 `deviceId` 单独存放在本地配置文件中，不进入业务数据、导出文件与同步快照。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'merge.dart';
import 'schema.dart';

class LocalStore {
  LocalStore(this.directory);

  final Directory directory;

  static const String _snapshotName = 'qingxu-data.json';
  static const String _deviceName = 'device.json';
  static const String _profileName = 'profile.json';
  static const String _conflictDirName = 'conflicts';

  static Future<LocalStore> open() async {
    final Directory base = await getApplicationDocumentsDirectory();
    return LocalStore(
      Directory('${base.path}${Platform.pathSeparator}qingxu'),
    );
  }

  File get snapshotFile =>
      File('${directory.path}${Platform.pathSeparator}$_snapshotName');

  File get _deviceFile =>
      File('${directory.path}${Platform.pathSeparator}$_deviceName');

  /// 冲突备份单独放在 `conflicts/` 子目录，与主数据文件分开。
  Directory get conflictDirectory =>
      Directory('${directory.path}${Platform.pathSeparator}$_conflictDirName');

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
    final File file =
        File('${directory.path}${Platform.pathSeparator}$_profileName');
    if (!await file.exists()) return const LocalProfile();
    final Object? decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return const LocalProfile();
    return LocalProfile(
      owner: decoded['__owner'] is String ? decoded['__owner'] as String : '',
      slogan: decoded['__slogan'] is String ? decoded['__slogan'] as String : '',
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
}

/// 设备本地配置：称呼与问候语，只存本地，不进快照。
class LocalProfile {
  const LocalProfile({this.owner = '', this.slogan = ''});

  final String owner;
  final String slogan;

  /// 首页问候语，与桌面端 `heroGreet()` 一致：
  /// 有问候语时「问候语，称呼」；否则显示称呼；两者都空显示「青序」。
  String get greeting {
    final String custom = slogan.trim();
    final String name = owner.trim();
    if (custom.isEmpty) return name.isEmpty ? '青序' : name;
    return name.isEmpty ? custom : '$custom，$name';
  }

  /// 头像占位字：有称呼取首字，否则「青」。
  String get initial => owner.trim().isEmpty ? '青' : owner.trim().substring(0, 1);
}
