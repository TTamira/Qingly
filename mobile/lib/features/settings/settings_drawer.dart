import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/avatar.dart';
import '../../core/credentials.dart';
import '../../core/palette.dart';
import '../../core/schema.dart';
import '../../core/store.dart';
import '../../core/sync.dart';
import '../shared/ui.dart';

/// 设置抽屉（原型 openProfileDrawer）。
///
/// 个人、外观、数据管理、数据同步四组按原型实现。
class SettingsDrawer extends StatefulWidget {
  const SettingsDrawer({
    super.key,
    required this.snapshot,
    required this.profile,
    required this.onChanged,
    required this.themeController,
    required this.onImportRemote,
    required this.credentials,
    required this.onSyncNow,
    required this.onConfigSaved,
    required this.onProfileSaved,
    this.store,
    this.deviceId = 'local',
    this.asPanel = false,
    this.onClose,
  });

  final Snapshot snapshot;
  final LocalProfile profile;
  final ValueChanged<Snapshot> onChanged;
  final QxThemeController themeController;

  /// 选完导入文件后交回宿主页面：抽屉需要先收起，合并确认在宿主层完成。
  final ValueChanged<Snapshot> onImportRemote;

  /// 应用密码只进系统安全存储；同步配置里不保留密码。
  final CredentialStore credentials;

  /// 触发一次真实同步（宿主负责并发排队与结果回写）。
  final Future<SyncResult> Function() onSyncNow;

  /// 同步配置保存后通知宿主刷新自动同步开关。
  final Future<void> Function() onConfigSaved;

  /// 个人资料保存后通知宿主，首页问候与头像立即更新。
  final ValueChanged<LocalProfile> onProfileSaved;
  final LocalStore? store;
  final String deviceId;

  /// 平板形态下作为内容区面板承载，不再套 Drawer（PRD §3.6）。
  final bool asPanel;

  /// 面板形态的关闭回调；为空时回退到关闭抽屉。
  final VoidCallback? onClose;

  @override
  State<SettingsDrawer> createState() => SettingsDrawerState();
}

/// 分组折叠状态：只在本次会话内保留。
///
/// 抽屉关闭后 State 会被销毁，所以状态放在进程内存里；不写入本地存储，重开 App 回到默认。
class _GroupFold {
  static bool personal = true;
  static bool theme = true;
  static bool data = false;
  static bool sync = false;
}

class SettingsDrawerState extends State<SettingsDrawer> {
  bool _personalOpen = _GroupFold.personal;
  bool _themeOpen = _GroupFold.theme;
  bool _dataOpen = _GroupFold.data;
  bool _syncOpen = _GroupFold.sync;
  bool _busy = false;
  List<BackupInfo> _backups = const <BackupInfo>[];
  SyncConfig _sync = const SyncConfig();
  int _dataBytes = 0;
  int _backupBytes = 0;
  bool _autoSync = false;
  bool _syncing = false;
  bool _hasPassword = false;
  String _avatar = '';
  bool _avatarBusy = false;

  late final TextEditingController _ownerCtrl = TextEditingController();
  late final TextEditingController _sloganCtrl = TextEditingController();
  late final TextEditingController _urlCtrl = TextEditingController();
  late final TextEditingController _userCtrl = TextEditingController();
  late final TextEditingController _passCtrl = TextEditingController();
  late final TextEditingController _pathCtrl = TextEditingController(
    text: '/qingxu/',
  );

  @override
  void initState() {
    super.initState();
    _fillProfile(widget.profile);
    _load();
  }

  /// 个人资料只暂存在抽屉里，取消或关闭时整体回退到已保存值。
  void _fillProfile(LocalProfile profile) {
    _ownerCtrl.text = profile.owner;
    _sloganCtrl.text = profile.slogan;
    _avatar = profile.avatar;
  }

  @override
  void dispose() {
    _ownerCtrl.dispose();
    _sloganCtrl.dispose();
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final LocalStore? store = widget.store;
    if (store == null) return;
    final List<BackupInfo> backups = await store.listBackups();
    final SyncConfig sync = await store.loadSyncConfig();
    final ({int data, int backups}) usage = await store.storageUsage();
    final String? savedPassword = await widget.credentials.readPassword();
    if (!mounted) return;
    setState(() {
      _backups = backups;
      _sync = sync;
      _dataBytes = usage.data;
      _backupBytes = usage.backups;
      _hasPassword = savedPassword != null && savedPassword.isNotEmpty;
      _fillSyncFields(sync);
    });
  }

  void _fillSyncFields(SyncConfig sync) {
    _urlCtrl.text = sync.url;
    _userCtrl.text = sync.user;
    _pathCtrl.text = sync.path;
    _autoSync = sync.autoSync;
  }

  /// 抽屉关闭时丢弃未保存的编辑，避免「取消」后仍留下草稿。
  void discardEdits() {
    if (!mounted) return;
    widget.themeController.revert();
    setState(() {
      _passCtrl.clear();
      _fillSyncFields(_sync);
      _fillProfile(widget.profile);
    });
  }

  Future<void> _refreshStorage() async {
    final LocalStore? store = widget.store;
    if (store == null) return;
    final ({int data, int backups}) usage = await store.storageUsage();
    if (!mounted) return;
    setState(() {
      _dataBytes = usage.data;
      _backupBytes = usage.backups;
    });
  }

  Future<void> _backupNow() async {
    final LocalStore? store = widget.store;
    if (store == null) {
      showToast(context, '当前环境不支持本地备份');
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final BackupInfo info = await store.createBackup(widget.snapshot);
      final List<BackupInfo> backups = await store.listBackups();
      if (!mounted) return;
      setState(() => _backups = backups);
      await _refreshStorage();
      if (!mounted) return;
      showToast(context, '已备份 · ${_formatBytes(info.size)}');
    } on Object catch (error) {
      if (!mounted) return;
      showToast(context, '备份失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(BackupInfo info) async {
    final LocalStore? store = widget.store;
    if (store == null) return;
    final bool ok = await confirmAction(
      context,
      title: '从备份恢复？',
      message: '将用 ${_formatTime(info.at)} 的备份覆盖当前全部数据，未备份的改动会丢失。',
      okText: '恢复',
    );
    if (!ok || !mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    try {
      final Snapshot restored = await store.readBackup(info.id);
      widget.onChanged(restored);
      if (!mounted) return;
      navigator.pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已从备份恢复')));
    } on Object {
      if (!mounted) return;
      showToast(context, '备份内容无法识别');
    }
  }

  Future<void> _importFile() async {
    final LocalStore? store = widget.store;
    if (store == null) {
      showToast(context, '当前环境不支持本地导入');
      return;
    }
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: <String>['json'],
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToast(context, '无法打开文件选择器：$error');
      return;
    }
    if (file == null || !mounted) return;

    Snapshot remote;
    try {
      final Object? decoded = jsonDecode(utf8.decode(await file.readAsBytes()));
      if (decoded is! Map) throw const SchemaException('不是 JSON 对象');
      remote = Snapshot.fromJson(Map<String, dynamic>.from(decoded));
    } on Object {
      if (!mounted) return;
      showToast(context, '文件无法识别，需要本原型导出的 JSON');
      return;
    }

    // 抽屉是独立一层，弹层挂在它之上收不到点击；先收起抽屉，
    // 再把合并确认、备份与落盘交回宿主页面（抽屉关闭后自身会被卸载）。
    if (!mounted) return;
    _close();
    widget.onImportRemote(remote);
  }

  /// 抽屉与平板面板共用：有宿主回调时交给宿主，否则关闭抽屉。
  void _close() {
    final VoidCallback? onClose = widget.onClose;
    if (onClose != null) {
      onClose();
      return;
    }
    Navigator.of(context).pop();
  }

  /// 把表单里的配置落盘（密码进安全存储），然后真正发一次同步。
  Future<void> _syncNow() async {
    if (_syncing) return;
    final String url = _urlCtrl.text.trim();
    final String user = _userCtrl.text.trim();
    final String pass = _passCtrl.text;
    if (url.isEmpty) {
      showToast(context, '请先填写 WebDAV 服务器地址');
      return;
    }
    if (user.isEmpty) {
      showToast(context, '请填写 WebDAV 账号');
      return;
    }
    if (pass.isEmpty && !_hasPassword) {
      showToast(context, '请填写应用密码');
      return;
    }
    final String path = _pathCtrl.text.trim().isEmpty
        ? '/qingxu/'
        : _pathCtrl.text.trim();
    setState(() => _syncing = true);
    try {
      if (pass.isNotEmpty) {
        await widget.credentials.savePassword(pass);
        _hasPassword = true;
      }
      final SyncConfig next = _sync.copyWith(
        url: url,
        user: user,
        path: path,
        autoSync: _autoSync,
      );
      _sync = next;
      await widget.store?.saveSyncConfig(next);

      final SyncResult result = await widget.onSyncNow();
      if (!mounted) return;
      final SyncConfig latest =
          await widget.store?.loadSyncConfig() ?? _sync;
      if (!mounted) return;
      setState(() {
        _sync = latest;
        _hasPassword = true;
      });
      showToast(context, result.message);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _save() async {
    final String path = _pathCtrl.text.trim().isEmpty
        ? '/qingxu/'
        : _pathCtrl.text.trim();
    final String pass = _passCtrl.text;
    if (pass.isNotEmpty) {
      await widget.credentials.savePassword(pass);
      _hasPassword = true;
    }
    final SyncConfig next = _sync.copyWith(
      url: _urlCtrl.text.trim(),
      user: _userCtrl.text.trim(),
      path: path,
      autoSync: _autoSync,
    );
    _sync = next;
    await widget.store?.saveSyncConfig(next);
    await widget.onConfigSaved();
    // 个人组：只有点「保存」才写 profile.json，并立即通知首页刷新问候与头像。
    final LocalProfile profile = LocalProfile(
      owner: _ownerCtrl.text.trim(),
      slogan: _sloganCtrl.text.trim(),
      avatar: _avatar,
    );
    await widget.store?.saveProfile(profile);
    widget.onProfileSaved(profile);
    // 主题已在卡片点击时实时预览，保存时落到「已保存」并写入本机。
    widget.themeController.commit(widget.themeController.current);
    await widget.store?.saveTheme(widget.themeController.current);
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    _close();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('设置已保存')));
  }

  int get _taskCount => widget.snapshot.records('todo').length;

  int get _goalCount {
    int count = 0;
    void visit(List<Map<String, dynamic>> nodes) {
      for (final Map<String, dynamic> node in nodes) {
        if (node['lv'] == 'goal') count++;
        final Object? children = node['children'];
        if (children is List) {
          visit(<Map<String, dynamic>>[
            for (final Object? child in children)
              if (asRecordMap(child) != null) asRecordMap(child)!,
          ]);
        }
      }
    }

    visit(widget.snapshot.records('goal'));
    return count;
  }

  String get _lastModifiedText {
    int newest = 0;
    void take(Map<String, dynamic> record) {
      final int? millis = updatedAtMillis(record);
      if (millis != null && millis > newest) newest = millis;
      final Object? children = record['children'];
      if (children is List) {
        for (final Object? child in children) {
          final Map<String, dynamic>? node = asRecordMap(child);
          if (node != null) take(node);
        }
      }
    }

    for (final String module in kModules) {
      for (final Map<String, dynamic> record in widget.snapshot.records(
        module,
      )) {
        take(record);
      }
    }
    if (newest == 0) return '—';
    final DateTime at = DateTime.fromMillisecondsSinceEpoch(newest);
    return '${at.year}-${_two(at.month)}-${_two(at.day)} '
        '${_two(at.hour)}:${_two(at.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final Widget content = SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '青序',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: QingxuColors.text3,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    '设置',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                      color: QingxuColors.text,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: QingxuColors.line),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
                children: <Widget>[
                  _GroupHeader(
                    title: '个人',
                    open: _personalOpen,
                    onTap: () => setState(
                      () => _personalOpen = _GroupFold.personal = !_personalOpen,
                    ),
                  ),
                  if (_personalOpen) _personalBody(),
                  _GroupHeader(
                    title: '外观设置',
                    open: _themeOpen,
                    onTap: () => setState(
                      () => _themeOpen = _GroupFold.theme = !_themeOpen,
                    ),
                  ),
                  if (_themeOpen) _themeBody(),
                  _GroupHeader(
                    title: '数据管理',
                    open: _dataOpen,
                    onTap: () => setState(
                      () => _dataOpen = _GroupFold.data = !_dataOpen,
                    ),
                  ),
                  if (_dataOpen) _dataBody(),
                  _GroupHeader(
                    title: '数据同步',
                    open: _syncOpen,
                    onTap: () => setState(
                      () => _syncOpen = _GroupFold.sync = !_syncOpen,
                    ),
                  ),
                  if (_syncOpen) _syncBody(),
                ],
              ),
            ),
            Divider(height: 1, color: QingxuColors.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
              child: Row(
                children: <Widget>[
                  TextButton(
                    onPressed: _close,
                    style: TextButton.styleFrom(
                      foregroundColor: QingxuColors.text2,
                    ),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _save,
                    style: FilledButton.styleFrom(
                      backgroundColor: QingxuColors.accent,
                    ),
                    child: const Text('保存'),
                  ),
                ],
              ),
            ),
          ],
        ),
    );
    if (widget.asPanel) {
      return ColoredBox(color: QingxuColors.screen, child: content);
    }
    return Drawer(
      backgroundColor: QingxuColors.screen,
      width: 320,
      child: content,
    );
  }

  Widget _personalBody() {
    final String owner = _ownerCtrl.text.trim();
    final String initial = owner.isEmpty ? '青' : owner.substring(0, 1);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const FieldLabel('头像'),
          Row(
            children: <Widget>[
              GestureDetector(
                onTap: _avatarBusy ? null : _pickAvatar,
                child: _avatarPreview(initial),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    OutlinedButton(
                      onPressed: _avatarBusy ? null : _pickAvatar,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: QingxuColors.text2,
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        side: BorderSide(color: QingxuColors.line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        _avatarBusy
                            ? '处理中…'
                            : (_avatar.isEmpty ? '选择图片' : '更换头像'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '居中裁成方形，圆形展示',
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.6,
                        color: QingxuColors.text3,
                      ),
                    ),
                    if (_avatar.isNotEmpty)
                      TextButton(
                        onPressed: _avatarBusy
                            ? null
                            : () => setState(() => _avatar = ''),
                        style: TextButton.styleFrom(
                          foregroundColor: QingxuColors.text3,
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 0),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          '移除头像',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const FieldLabel('称呼'),
          _input(
            _ownerCtrl,
            '留空则只显示问候语',
            maxLength: 16,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 3),
          const FieldLabel('问候语'),
          _input(_sloganCtrl, '例如：今天先做最重要的一件事', maxLength: 24),
          const _Hint('留空时显示称呼；两者都为空则显示「青序」。'),
        ],
      ),
    );
  }

  /// 46px 圆形头像：有图显示图片，无图显示称呼首字，无称呼则「青」。
  Widget _avatarPreview(String initial) {
    final Uint8List? bytes = avatarBytesFromDataUrl(_avatar);
    return Container(
      width: 46,
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: QingxuColors.accentSoft,
        shape: BoxShape.circle,
        border: Border.all(color: QingxuColors.accentLine),
      ),
      child: bytes == null
          ? Text(
              initial,
              style: TextStyle(
                fontFamily: 'serif',
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: QingxuColors.accent3,
              ),
            )
          : ClipOval(
              child: Image.memory(
                bytes,
                width: 46,
                height: 46,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
            ),
    );
  }

  Future<void> _pickAvatar() async {
    if (_avatarBusy) return;
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(type: FileType.image);
    } on Object catch (error) {
      if (mounted) showToast(context, '无法打开图片选择器：$error');
      return;
    }
    if (picked == null || !mounted) return;
    setState(() => _avatarBusy = true);
    try {
      final Uint8List bytes = await picked.readAsBytes();
      final String? dataUrl = await compute(avatarDataUrlFromBytes, bytes);
      if (!mounted) return;
      if (dataUrl == null) {
        showToast(context, '图片无法识别');
        return;
      }
      setState(() => _avatar = dataUrl);
    } on Object catch (error) {
      if (mounted) showToast(context, '图片读取失败：$error');
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Widget _themeBody() {
    final List<QxTheme> themes = QxTheme.values;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const FieldLabel('主题'),
          Row(
            children: <Widget>[
              Expanded(child: _themeCard(themes[0])),
              const SizedBox(width: 9),
              Expanded(child: _themeCard(themes[1])),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: <Widget>[
              Expanded(child: _themeCard(themes[2])),
              const SizedBox(width: 9),
              Expanded(child: _themeCard(themes[3])),
            ],
          ),
          const _Hint('点卡片实时预览，保存后全站生效。'),
        ],
      ),
    );
  }

  /// 主题卡片：预览块用该主题自己的颜色，不跟当前主题走（原型 .theme-card）。
  Widget _themeCard(QxTheme theme) {
    final QxPalette p = QxPalette(theme);
    final bool on = widget.themeController.current == theme;
    return InkWell(
      onTap: () => widget.themeController.preview(theme),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: on ? p.accent : p.line),
          boxShadow: on
              ? <BoxShadow>[
                  BoxShadow(
                    color: p.accentSoft,
                    blurRadius: 0,
                    spreadRadius: 3,
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _themePreview(p),
            const SizedBox(height: 7),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Expanded(
                  child: Text(
                    theme.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .2,
                      color: on ? p.accent3 : p.text,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  theme.sub,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w500,
                    letterSpacing: .3,
                    color: p.text4,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _themePreview(QxPalette p) {
    return SizedBox(
      height: 54,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.screen,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: p.line),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Stack(
            children: <Widget>[
              Positioned(
                left: 7,
                top: 8,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: p.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Positioned(
                left: 20,
                top: 9,
                child: _tcLine(width: 23, color: p.text, opacity: .5),
              ),
              Positioned(
                left: 20,
                top: 14.5,
                child: _tcLine(width: 15, color: p.text, opacity: .28),
              ),
              Positioned(
                left: 7,
                right: 7,
                bottom: 6,
                child: Container(
                  height: 21,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(left: 6),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: p.line),
                  ),
                  child: Container(
                    width: 13,
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: .8),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tcLine({
    required double width,
    required Color color,
    required double opacity,
  }) {
    return Container(
      width: width,
      height: 2.5,
      decoration: BoxDecoration(
        color: color.withValues(alpha: opacity),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }

  Widget _dataBody() {
    final int total = _dataBytes + _backupBytes;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const FieldLabel('备份'),
          _blockButton('立即备份', _busy ? null : _backupNow),
          const SizedBox(height: 10),
          if (_backups.isEmpty)
            Text(
              '还没有备份，点上方按钮生成第一份。',
              style: TextStyle(fontSize: 12, color: QingxuColors.text3),
            )
          else
            for (final BackupInfo info in _backups) _backupRow(info),
          const _Hint('保留最近 7 天的备份；最新一份即使超过 7 天也会保留。'),
          const SizedBox(height: 18),
          const FieldLabel('导入'),
          _blockButton('从本地文件导入', _importFile),
          const _Hint('按记录合并，不会覆盖本机独有记录；导入前会预览差异并自动备份。'),
          const SizedBox(height: 18),
          const FieldLabel('数据状态'),
          _StatRow(label: '任务数', value: '$_taskCount'),
          _StatRow(label: '目标数', value: '$_goalCount'),
          _StatRow(label: '最后修改', value: _lastModifiedText),
          _StatRow(label: '存储占用', value: _formatBytes(total)),
          _Hint(
            '数据 ${_formatBytes(_dataBytes)}，备份 ${_formatBytes(_backupBytes)}。',
          ),
        ],
      ),
    );
  }

  Widget _syncBody() {
    final DateTime? at = _sync.lastSyncAt;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const _Hint('启动、回前台、下拉刷新与前台每 8 分钟会自动同步；远端无变化时只做一次条件检查，不下载整包。'),
          const SizedBox(height: 12),
          const FieldLabel('WebDAV 配置'),
          _input(_urlCtrl, '服务器地址'),
          _input(_userCtrl, '账号'),
          _input(_passCtrl, '应用密码', obscure: true),
          _input(_pathCtrl, '远端路径'),
          _Hint(
            _hasPassword
                ? '已保存应用密码（系统安全存储）。修改密码时重新填写即可。'
                : '建议使用应用密码，而不是账号的登录密码。密码保存在系统安全存储，不写入数据文件。',
          ),
          const SizedBox(height: 18),
          const FieldLabel('同步状态'),
          _StatRow(
            label: '最近一次同步',
            value: at == null ? '尚未同步' : _formatTime(at),
          ),
          _StatRow(
            label: '结果',
            value: _sync.lastResult.isEmpty
                ? (_sync.isConfigured ? '还没有同步记录' : '未配置同步')
                : _sync.lastResult,
          ),
          _StatRow(label: '冲突数量', value: '${_sync.lastConflicts} 项'),
          if (_sync.hasFailure) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
              decoration: BoxDecoration(
                color: QingxuColors.palette.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '同步失败',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: QingxuColors.palette.danger,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _sync.lastFailMessage,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: QingxuColors.palette.danger,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '失败时间 '
                    '${_sync.lastFailAt == null ? '未知' : _formatTime(_sync.lastFailAt!)}',
                    style: TextStyle(fontSize: 11.5, color: QingxuColors.text3),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 11),
          SizedBox(
            height: 42,
            child: FilledButton(
              onPressed: _syncing ? null : _syncNow,
              style: FilledButton.styleFrom(
                backgroundColor: QingxuColors.accent,
              ),
              child: Text(_syncing ? '同步中…' : '立即同步'),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '自动同步',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: QingxuColors.text,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '保存配置后，数据改动时自动同步',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: QingxuColors.text3,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _autoSync,
                onChanged: (bool value) => setState(() => _autoSync = value),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _backupRow(BackupInfo info) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Text(
                  _formatTime(info.at),
                  style: TextStyle(fontSize: 12.5, color: QingxuColors.text),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatBytes(info.size),
                  style: TextStyle(fontSize: 11.5, color: QingxuColors.text3),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => _restore(info),
            style: TextButton.styleFrom(
              foregroundColor: QingxuColors.accent,
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('恢复', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  Widget _blockButton(String text, VoidCallback? onPressed) {
    return SizedBox(
      height: 42,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: QingxuColors.text2,
          side: BorderSide(color: QingxuColors.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text(text, style: const TextStyle(fontSize: 13)),
      ),
    );
  }

  Widget _input(
    TextEditingController controller,
    String hint, {
    bool obscure = false,
    int? maxLength,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        maxLength: maxLength,
        onChanged: onChanged,
        style: TextStyle(fontSize: 13.5, color: QingxuColors.text),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 13, color: QingxuColors.text3),
          counterText: maxLength == null ? null : '',
          isDense: true,
          filled: true,
          fillColor: QingxuColors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: QingxuColors.line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: QingxuColors.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: QingxuColors.accent),
          ),
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.title,
    required this.open,
    required this.onTap,
  });

  final String title;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: TextStyle(fontSize: 14, color: QingxuColors.text),
              ),
            ),
            AnimatedRotation(
              turns: open ? 0.25 : 0,
              duration: const Duration(milliseconds: 150),
              child: Icon(
                Icons.chevron_right,
                size: 18,
                color: QingxuColors.text3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: QingxuColors.text3),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: QingxuColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          height: 1.5,
          color: QingxuColors.text3,
        ),
      ),
    );
  }
}

String _two(int value) => value < 10 ? '0$value' : '$value';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
}

/// 备份与同步状态的时间口径与原型一致：今天/昨天显示时分，更早显示月-日。
String _formatTime(DateTime at) {
  final DateTime now = DateTime.now();
  final String hm = '${_two(at.hour)}:${_two(at.minute)}';
  if (isoOf(at) == isoOf(now)) return '今天 $hm';
  if (isoOf(at) == isoOf(now.subtract(const Duration(days: 1)))) {
    return '昨天 $hm';
  }
  return '${_two(at.month)}-${_two(at.day)} $hm';
}
