import 'package:flutter/material.dart';

import 'app.dart';
import 'core/schema.dart';
import 'core/store.dart';
import 'features/home/home_page.dart';
import 'features/module_placeholder.dart';
import 'features/settings/settings_drawer.dart';

/// 五个主导航：首页、今日计划、目标拆解、工作复盘、灵感碎片（PRD §3.1）。
class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.initialSnapshot,
    this.initialProfile = const LocalProfile(),
    this.store,
  });

  final Snapshot initialSnapshot;
  final LocalProfile initialProfile;
  final LocalStore? store;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late Snapshot _snapshot = widget.initialSnapshot;
  late LocalProfile _profile = widget.initialProfile;
  int _index = 0;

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

  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = <Widget>[
      HomePage(
        snapshot: _snapshot,
        profile: _profile,
        onOpenSettings: () => _scaffoldKey.currentState?.openDrawer(),
        onRefresh: _reload,
        onGoToday: () => setState(() => _index = 1),
      ),
      const ModulePlaceholder(title: '今日计划'),
      const ModulePlaceholder(title: '目标拆解'),
      const ModulePlaceholder(title: '工作复盘'),
      const ModulePlaceholder(title: '灵感碎片'),
    ];

    return Scaffold(
      key: _scaffoldKey,
      drawer: const SettingsDrawer(),
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (int value) => setState(() => _index = value),
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home, color: QingxuColors.accent),
            label: '首页',
          ),
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today, color: QingxuColors.accent),
            label: '今日计划',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_tree_outlined),
            selectedIcon: Icon(Icons.account_tree, color: QingxuColors.accent),
            label: '目标拆解',
          ),
          NavigationDestination(
            icon: Icon(Icons.rate_review_outlined),
            selectedIcon: Icon(Icons.rate_review, color: QingxuColors.accent),
            label: '工作复盘',
          ),
          NavigationDestination(
            icon: Icon(Icons.lightbulb_outline),
            selectedIcon: Icon(Icons.lightbulb, color: QingxuColors.accent),
            label: '灵感碎片',
          ),
        ],
      ),
    );
  }
}
