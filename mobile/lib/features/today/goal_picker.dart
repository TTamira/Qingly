import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/goals.dart';
import '../../core/schema.dart';
import '../shared/ui.dart';

/// 关联目标选择器（PRD FR-T5）：先选方向，再选该方向下除方向外的任意节点。
/// 返回空串表示「不关联」，null 表示取消。
Future<String?> showGoalPicker(
  BuildContext context, {
  required Snapshot snapshot,
  required String current,
}) {
  return showQingxuSheet<String>(
    context,
    builder: (BuildContext context) =>
        GoalPickerSheet(goals: snapshot.records('goal'), current: current),
  );
}

class GoalPickerSheet extends StatefulWidget {
  const GoalPickerSheet({
    super.key,
    required this.goals,
    required this.current,
  });

  final List<Map<String, dynamic>> goals;
  final String current;

  @override
  State<GoalPickerSheet> createState() => _GoalPickerSheetState();
}

class _GoalPickerSheetState extends State<GoalPickerSheet> {
  Map<String, dynamic>? _direction;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? direction = _direction;
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SheetHead(
            title: '选择目标',
            subtitle: direction == null
                ? '先选一个方向'
                : '${direction['title'] ?? '方向'} · 选择该方向下任意层级的节点',
          ),
          Flexible(
            child: direction == null ? _directionList() : _nodeList(direction),
          ),
        ],
      ),
    );
  }

  Widget _directionList() {
    final List<Map<String, dynamic>> directions = widget.goals
        .where((Map<String, dynamic> node) => node['archived'] != true)
        .toList();
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: <Widget>[
        _option(
          title: '不关联',
          trailing: '',
          onTap: () => Navigator.of(context).pop(''),
        ),
        for (final Map<String, dynamic> dir in directions)
          _option(
            title: '${dir['title'] ?? '未命名方向'}',
            trailing: '${goalChildren(dir).length} 项',
            selected: '${dir['id']}' == widget.current,
            onTap: () => setState(() {
              _direction = dir;
              _query = '';
            }),
          ),
        if (directions.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              '还没有可用的方向，先在目标拆解里新建一个方向。',
              style: TextStyle(fontSize: 12, color: QingxuColors.text3),
            ),
          ),
      ],
    );
  }

  Widget _nodeList(Map<String, dynamic> direction) {
    final List<({Map<String, dynamic> node, int depth})> flat =
        <({Map<String, dynamic> node, int depth})>[];
    void walk(List<Map<String, dynamic>> list, int depth) {
      for (final Map<String, dynamic> node in list) {
        if (node['archived'] == true) continue;
        flat.add((node: node, depth: depth));
        walk(goalChildren(node), depth + 1);
      }
    }

    walk(goalChildren(direction), 1);
    final String keyword = _query.trim();
    final List<({Map<String, dynamic> node, int depth})> shown = flat
        .where(
          (({Map<String, dynamic> node, int depth}) entry) =>
              keyword.isEmpty ||
              '${entry.node['title'] ?? ''}'.contains(keyword),
        )
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: TextField(
            onChanged: (String value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: '搜索节点名称',
              hintStyle: TextStyle(fontSize: 13, color: QingxuColors.text3),
              isDense: true,
              filled: true,
              fillColor: QingxuColors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: QingxuColors.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: QingxuColors.line),
              ),
            ),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            children: <Widget>[
              _option(
                title: '← 重新选择方向',
                trailing: '',
                onTap: () => setState(() {
                  _direction = null;
                  _query = '';
                }),
              ),
              _option(
                title: '不关联',
                trailing: '',
                selected: widget.current.isEmpty,
                onTap: () => Navigator.of(context).pop(''),
              ),
              for (final ({Map<String, dynamic> node, int depth}) entry
                  in shown)
                _option(
                  title: '${entry.node['title'] ?? '未命名节点'}',
                  trailing: levelLabel(entry.node['lv']),
                  indent: (entry.depth - 1) * 12,
                  selected: '${entry.node['id']}' == widget.current,
                  onTap: () => Navigator.of(context).pop('${entry.node['id']}'),
                ),
              if (shown.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '没有匹配的节点',
                    style: TextStyle(fontSize: 12, color: QingxuColors.text3),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _option({
    required String title,
    required String trailing,
    required VoidCallback onTap,
    bool selected = false,
    double indent = 0,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? QingxuColors.accentSoft : QingxuColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? QingxuColors.accent : QingxuColors.line,
          ),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: indent),
                child: Text(
                  title,
                  style: TextStyle(fontSize: 13, color: QingxuColors.text),
                ),
              ),
            ),
            if (trailing.isNotEmpty)
              Text(
                trailing,
                style: TextStyle(fontSize: 10.5, color: QingxuColors.text3),
              ),
          ],
        ),
      ),
    );
  }
}
