import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'app.dart';
import 'core/avatar.dart';
import 'core/credentials.dart';
import 'core/merge.dart';
import 'core/palette.dart';
import 'core/schema.dart';
import 'core/store.dart';
import 'core/sync.dart';
import 'core/webdav.dart';
import 'features/goals/goals_page.dart';
import 'features/home/home_page.dart';
import 'features/ideas/ideas_page.dart';
import 'features/reviews/reviews_page.dart';
import 'features/settings/settings_drawer.dart';
import 'features/shared/ui.dart';
import 'features/today/calendar_view.dart' show DayAction;
import 'features/today/today_page.dart';

/// 五个主导航：首页、今日计划、目标拆解、工作复盘、灵感碎片（PRD §3.1）。
class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.themeController,
    required this.initialSnapshot,
    this.initialProfile = const LocalProfile(),
    this.store,
    this.deviceId = 'local',
    this.credentials,
  });

  final QxThemeController themeController;
  final Snapshot initialSnapshot;
  final LocalProfile initialProfile;
  final LocalStore? store;
  final String deviceId;
  final CredentialStore? credentials;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  /// PRD §3.6：小于 600dp 走手机单栏，大于等于 600dp 走平板侧栏。
  static const double _sidebarWidth = 258;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<SettingsDrawerState> _settingsKey =
      GlobalKey<SettingsDrawerState>();
  final GlobalKey _pagesKey = GlobalKey();
  bool _settingsOpen = false;
  late Snapshot _snapshot = widget.initialSnapshot;
  late LocalProfile _profile = widget.initialProfile;
  late final CredentialStore _credentials =
      widget.credentials ?? SecureCredentialStore();
  SyncService? _syncService;
  Timer? _pollTimer;
  bool _autoSyncEnabled = false;
  bool _resumed = true;
  int _index = 0;
  TodayNavRequest? _todayRequest;
  int _navSeq = 0;

  /// 编辑后统一上传的窗口：首次编辑起算 5 分钟，窗口内的后续编辑合并成一次 PUT。
  static const Duration _uploadWindow = Duration(minutes: 5);

  /// 回前台去重：5 分钟内反复亮屏只同步一次。
  final FocusGate _focusGate = FocusGate(window: const Duration(minutes: 5));

  UploadWindow? _upload;

  /// 首页/侧栏状态点与设置页失败详情用的最近一次同步状态。
  SyncHealth _syncHealth = SyncHealth.unknown;
  String _syncHint = '';

  /// 前台轮询间隔：5~10 分钟区间取 8 分钟；远端无变化时只有一次 1 字节 Range 探针。
  static const Duration _pollInterval = Duration(minutes: 8);

  /// 首页日格弹层里选中任务/排期后，切到今日计划并定位到对应日期与记录。
  void _openDay(String iso, DayAction action) {
    setState(() {
      _navSeq += 1;
      _todayRequest = TodayNavRequest(
        seq: _navSeq,
        iso: iso,
        kind: action.type,
        id: action.id,
      );
      _index = 1;
    });
  }

  @override
  void initState() {
    super.initState();
    // 主题切换时整页重建：页面里的颜色是静态取值，必须重新 build 才能拿到新色板。
    widget.themeController.addListener(_onThemeChanged);
    WidgetsBinding.instance.addObserver(this);
    _initSync();
  }

  @override
  void dispose() {
    widget.themeController.removeListener(_onThemeChanged);
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _upload?.cancel();
    super.dispose();
  }

  /// PRD §7.1：启动、回前台、下拉刷新、前台轮询、手动「立即同步」。
  Future<void> _initSync() async {
    final LocalStore? store = widget.store;
    if (store == null) return;
    final SyncConfig config = await store.loadSyncConfig();
    if (!mounted) return;
    _autoSyncEnabled = config.autoSync;
    _syncService = SyncService(
      store: store,
      deviceId: widget.deviceId,
      readLocal: () => _snapshot,
      // 只有同步自己写回时才算「非用户编辑」，这个标记必须只包住写回这一次落盘：
      // 同步过程中的用户编辑仍然要打脏标记，否则改动会静默消失。
      writeLocal: (Snapshot next) async {
        _applyingFromSync = true;
        try {
          await _apply(next);
        } finally {
          _applyingFromSync = false;
        }
      },
      credentials: _credentials,
      transportFactory: (SyncConfig config, String password) => WebDavClient(
        baseUrl: config.url,
        user: config.user,
        password: password,
        folder: config.path,
      ),
    );
    _applySyncState(
      config.hasFailure ? SyncHealth.failed : SyncHealth.unknown,
      config.hasFailure ? config.lastFailMessage : '',
    );
    _upload = UploadWindow(
      onFlush: () => _syncNow(),
      window: _uploadWindow,
    );
    _startPoll();
    if (config.isConfigured) {
      // 启动先走探针：ETag 变了才整包拉；聚焦去重从此刻起算，
      // 避免刚拉完又被一次 focus 重复拉一遍。
      _focusGate.arm(DateTime.now());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_syncNow());
      });
    }
  }

  /// 前台轮询；后台/最小化时停表，回前台再开（避免后台继续打请求）。
  /// 关掉「自动同步」后不再定时轮询，只保留手动同步与启动时的一次探针。
  void _startPoll() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!_autoSyncEnabled) return;
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      if (_resumed) unawaited(_syncNow());
    });
  }

  void _stopPoll() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _applySyncState(SyncHealth health, String hint) {
    _syncHealth = health;
    _syncHint = hint;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (!_resumed) {
      _stopPoll();
      return;
    }
    if (!_autoSyncEnabled) return; // 关掉自动同步后，只在启动时同步一次
    _startPoll();
    // 回前台先探针；5 分钟内反复亮屏不重复请求。
    if (_focusGate.allow(DateTime.now())) unawaited(_syncNow());
  }

  /// 运行中重复触发由 SyncService 合并排队，这里只负责把结果落到界面。
  ///
  /// [manual] 为用户显式触发（下拉刷新、设置页「立即同步」），不受退避限制。
  Future<SyncResult> _syncNow({bool manual = false}) async {
    final SyncService? service = _syncService;
    if (service == null) {
      return const SyncResult(SyncStatus.notConfigured, '当前环境不支持同步');
    }
    // 同步过程中的用户编辑照常打脏标记（见 writeLocal 包装），这里不再整体屏蔽。
    final SyncResult result = await service.sync(manual: manual);
    // 本地已经没有待上传改动：这次同步已经把窗口里攒的编辑一起传了，
    // 不必等窗口到点再补一次整包（同一次编辑只产生一次 PUT）。
    if (!service.hasPendingLocalChanges) _upload?.cancel();
    if (!mounted) return result;
    if (result.isSuccess) await _reload();
    if (mounted) {
      setState(() {
        _applySyncState(
          result.isSuccess ? SyncHealth.ok : SyncHealth.failed,
          result.isSuccess ? '' : result.message,
        );
      });
    }
    return result;
  }

  /// 设置页保存后更新自动同步开关，并立即同步一次。
  Future<void> _onConfigSaved() async {
    final LocalStore? store = widget.store;
    if (store == null) return;
    final SyncConfig config = await store.loadSyncConfig();
    if (!mounted) return;
    setState(() {
      _autoSyncEnabled = config.autoSync;
      _applySyncState(
        config.hasFailure ? SyncHealth.failed : SyncHealth.unknown,
        config.hasFailure ? config.lastFailMessage : '',
      );
    });
    // 开关变化立刻生效：关掉就不再定时轮询，打开就恢复前台轮询。
    _startPoll();
    if (config.isConfigured) unawaited(_syncNow(manual: true));
  }

  /// 数据改动后攒进 5 分钟上传窗口：窗口内的连续编辑合并成一次 PUT，
  /// 到点即触发，不需要等窗口聚焦。
  void _scheduleAutoSync() {
    if (!_autoSyncEnabled || _syncService == null) return;
    _upload?.noteEdit();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  /// 导入确认交给宿主页面：抽屉是独立一层，弹层挂在抽屉之上收不到点击，
  /// 因此设置页选完文件后先收起抽屉，再由这里完成预览、备份与合并。
  Future<void> _importRemote(Snapshot remote) async {
    final Snapshot before = _snapshot;
    final MergeOutcome outcome = const MergeEngine().merge(before, remote);
    final int added = outcome.stats.remoteOnly;
    final int modified = outcome.stats.adoptedRemote;
    final int conflicts = outcome.conflicts.length;
    final int deletions = outcome.stats.tombstoned;
    // 分类池变更不计入 MergeStats，只有分类不同时计数全为 0；
    // 因此按「合并结果是否真的与本机不同」判定，避免把这类导入当成无改动丢弃。
    if (!outcome.changedVsLocal) {
      showToast(context, '没有需要合并的改动');
      return;
    }
    final bool? confirmed = await showQingxuSheet<bool>(
      context,
      builder: (BuildContext sheetContext) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SheetHead(title: '合并导入？', subtitle: '按记录合并，不会覆盖本机独有记录'),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Row(
                children: <Widget>[
                  _countCell('$added', '新增'),
                  _countCell('$modified', '修改'),
                  _countCell('$conflicts', '冲突'),
                  _countCell('$deletions', '删除'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              child: Text(
                '同 id 合并：只有一端改过时采用该端；两端都改过且内容不同记为冲突，'
                '保留本机版本；导入前会自动备份，可在提示里撤销。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: QingxuColors.text3,
                ),
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(sheetContext).pop(false),
              onSave: () => Navigator.of(sheetContext).pop(true),
              saveText: '合并导入',
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    final LocalStore? store = widget.store;
    try {
      await store?.createBackup(before);
    } on Object {
      if (mounted) showToast(context, '快照失败，已取消导入');
      return;
    }
    try {
      await _apply(outcome.snapshot);
      await store?.saveConflicts(widget.deviceId, outcome.conflicts);
    } on Object {
      await _apply(before);
      if (mounted) showToast(context, '导入失败，已回到导入前');
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已合并 · 新增 $added / 修改 $modified / 冲突 $conflicts'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => _apply(before),
          ),
        ),
      );
  }

  Widget _countCell(String value, String label) {
    return Expanded(
      child: Column(
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: QingxuColors.text,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: QingxuColors.text3),
          ),
        ],
      ),
    );
  }

  Future<bool> _reload() async {
    final LocalStore? store = widget.store;
    if (store == null) return false;
    try {
      final Snapshot latest = await store.load();
      final LocalProfile profile = await store.loadProfile();
      if (!mounted) return false;
      setState(() {
        _snapshot = latest;
        _profile = profile;
      });
      return true;
    } on Object {
      // 刷新失败保留页面已有数据，不得清空（PRD §3.2）。
      return false;
    }
  }

  /// 下拉刷新：先同步，再读回本地最新数据。
  Future<bool> _refresh() async {
    await _syncNow(manual: true);
    return _reload();
  }

  bool _applyingFromSync = false;

  /// 记录级修改统一经过此处：先更新界面，再原子落盘；失败不清空内存数据。
  Future<void> _apply(Snapshot next) async {
    setState(() => _snapshot = next);
    final LocalStore? store = widget.store;
    if (store == null) return;
    // 本机改动要打脏标记：即使探针说「远端没变化」，手动同步/轮询也要把它传上去。
    if (!_applyingFromSync) _syncService?.markDirty();
    try {
      await store.save(next);
    } on Object catch (error) {
      debugPrint('本地保存失败：$error');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，改动仅保留在本次打开中')));
      return;
    }
    if (!_applyingFromSync) _scheduleAutoSync();
  }

  void _openSettings() {
    if (MediaQuery.sizeOf(context).width >= kTabletBreakpoint) {
      setState(() => _settingsOpen = true);
      return;
    }
    _scaffoldKey.currentState?.openDrawer();
  }

  Widget _settingsDrawer({bool asPanel = false}) {
    return SettingsDrawer(
      key: _settingsKey,
      asPanel: asPanel,
      onClose: asPanel ? () => setState(() => _settingsOpen = false) : null,
      snapshot: _snapshot,
      profile: _profile,
      store: widget.store,
      deviceId: widget.deviceId,
      themeController: widget.themeController,
      onImportRemote: _importRemote,
      credentials: _credentials,
      onSyncNow: () => _syncNow(manual: true),
      onConfigSaved: _onConfigSaved,
      onProfileSaved: (LocalProfile profile) =>
          setState(() => _profile = profile),
      onChanged: _apply,
    );
  }

  /// 平板设置面板：占用内容区，不再用抽屉承载整套设置（PRD §3.6）。
  Widget _settingsPanel() {
    return ElasticWidth(
      maxWidth: 560,
      child: _settingsDrawer(asPanel: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = <Widget>[
      HomePage(
        snapshot: _snapshot,
        profile: _profile,
        syncHealth: _syncHealth,
        syncHint: _syncHint,
        onOpenSettings: _openSettings,
        onRefresh: _refresh,
        onGoToday: () => setState(() => _index = 1),
        onOpenDay: _openDay,
      ),
      ElasticWidth(
        child: TodayPage(
          snapshot: _snapshot,
          deviceId: widget.deviceId,
          onChanged: _apply,
          request: _todayRequest,
        ),
      ),
      GoalsPage(
        snapshot: _snapshot,
        deviceId: widget.deviceId,
        onChanged: _apply,
      ),
      ElasticWidth(
        child: ReviewsPage(
          snapshot: _snapshot,
          deviceId: widget.deviceId,
          onChanged: _apply,
        ),
      ),
      ElasticWidth(
        child: IdeasPage(
          snapshot: _snapshot,
          deviceId: widget.deviceId,
          onChanged: _apply,
        ),
      ),
    ];
    // 跨断点切换时用同一个 GlobalKey 迁移页面树，保留滚动、展开与选中状态。
    final Widget tabs = IndexedStack(
      key: _pagesKey,
      index: _index,
      children: pages,
    );

    if (MediaQuery.sizeOf(context).width < kTabletBreakpoint) {
      return Scaffold(
        key: _scaffoldKey,
        onDrawerChanged: (bool open) {
          if (!open) _settingsKey.currentState?.discardEdits();
        },
        drawer: _settingsDrawer(),
        body: tabs,
        bottomNavigationBar: _TabBar(
          index: _index,
          onSelected: (int value) => setState(() => _index = value),
        ),
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: _sidebarWidth,
            child: SafeArea(
              right: false,
              child: _TabletSidebar(
                index: _index,
                settingsOpen: _settingsOpen,
                profile: _profile,
                syncHealth: _syncHealth,
                syncHint: _syncHint,
                onSelected: (int value) => setState(() {
                  _index = value;
                  _settingsOpen = false;
                }),
                onOpenSettings: _openSettings,
              ),
            ),
          ),
          Container(width: 1, color: QingxuColors.line),
          Expanded(
            child: Stack(
              children: <Widget>[
                Positioned.fill(child: tabs),
                if (_settingsOpen) Positioned.fill(child: _settingsPanel()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 五个主导航的名称与图标，手机底部 tab 与平板左侧导航共用（PRD §3.1）。
const List<String> _navLabels = <String>[
  '首页',
  '今日计划',
  '目标拆解',
  '工作复盘',
  '灵感碎片',
];

const List<IconData> _navIcons = <IconData>[
  Icons.home_outlined,
  Icons.today_outlined,
  Icons.account_tree_outlined,
  Icons.rate_review_outlined,
  Icons.lightbulb_outline,
];

/// 底部导航：原型 .tabbar / .tab（64 高、屏幕底色、图标 40×23 选中底）。
class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.onSelected});

  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: QingxuColors.screen,
      child: SafeArea(
        top: false,
        child: Container(
          height: 64,
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
          decoration: BoxDecoration(
            color: QingxuColors.screen,
            border: Border(top: BorderSide(color: QingxuColors.line)),
          ),
          child: Row(
            children: <Widget>[
              for (int i = 0; i < _navLabels.length; i++)
                Expanded(child: _tab(context, i)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int i) {
    final bool active = i == index;
    final Color color = active ? QingxuColors.accent3 : QingxuColors.tabIdle;
    return InkWell(
      onTap: () => onSelected(i),
      borderRadius: BorderRadius.circular(10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Container(
            width: 40,
            height: 23,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? QingxuColors.tabActiveBg : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(_navIcons[i], size: 18, color: color),
          ),
          const SizedBox(height: 3),
          Text(
            _navLabels[i],
            style: TextStyle(
              fontSize: active ? 10 : 9.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              letterSpacing: 0.2,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 平板左侧导航（PRD §3.6）：258dp、五项顺序同底部 tab，设置入口在底部。
class _TabletSidebar extends StatelessWidget {
  const _TabletSidebar({
    required this.index,
    required this.settingsOpen,
    required this.profile,
    required this.syncHealth,
    required this.syncHint,
    required this.onSelected,
    required this.onOpenSettings,
  });

  final int index;
  final bool settingsOpen;
  final LocalProfile profile;
  final SyncHealth syncHealth;
  final String syncHint;
  final ValueChanged<int> onSelected;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: QingxuColors.screen,
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
            child: Row(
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
                const Spacer(),
                SyncDot(health: syncHealth, hint: syncHint, onTap: onOpenSettings),
              ],
            ),
          ),
          for (int i = 0; i < _navLabels.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _navItem(i),
            ),
          const Spacer(),
          Divider(height: 1, color: QingxuColors.line),
          const SizedBox(height: 10),
          _settingsEntry(),
        ],
      ),
    );
  }

  Widget _navItem(int i) {
    final bool active = !settingsOpen && i == index;
    final Color color = active ? QingxuColors.accent3 : QingxuColors.text2;
    return InkWell(
      onTap: () => onSelected(i),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? QingxuColors.tabActiveBg : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: <Widget>[
            Icon(_navIcons[i], size: 18, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _navLabels[i],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  letterSpacing: 0.2,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingsEntry() {
    final String owner = profile.owner.trim();
    return InkWell(
      onTap: onOpenSettings,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: settingsOpen ? QingxuColors.tabActiveBg : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: QingxuColors.accentSoft,
                shape: BoxShape.circle,
                border: Border.all(color: QingxuColors.accentLine),
              ),
              child: _avatar(),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    owner.isEmpty ? '青序' : owner,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: QingxuColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '设置与外观',
                    style: TextStyle(fontSize: 10, color: QingxuColors.text3),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.settings_outlined,
              size: 17,
              color: QingxuColors.text3,
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatar() {
    final Uint8List? bytes = avatarBytesFromDataUrl(profile.avatar);
    if (bytes != null) {
      return ClipOval(
        child: Image.memory(
          bytes,
          width: 34,
          height: 34,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }
    return Text(
      profile.initial,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: QingxuColors.accent3,
      ),
    );
  }
}
