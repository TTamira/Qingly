import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/records.dart';
import '../../core/schema.dart';
import '../shared/ui.dart';

/// 排期增删改（PRD FR-C6）：字段为标题、分类、开始日期、结束日期。
Future<bool> showScheduleSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required String presetDate,
  required Future<void> Function(Snapshot next) onChanged,
  Map<String, dynamic>? editing,
}) async {
  final bool? changed = await showQingxuSheet<bool>(
    context,
    builder: (BuildContext context) => ScheduleSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      presetDate: presetDate,
      onChanged: onChanged,
      editing: editing,
    ),
  );
  return changed == true;
}

class ScheduleSheet extends StatefulWidget {
  const ScheduleSheet({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.presetDate,
    required this.onChanged,
    this.editing,
  });

  final Snapshot snapshot;
  final String deviceId;
  final String presetDate;
  final Future<void> Function(Snapshot next) onChanged;
  final Map<String, dynamic>? editing;

  @override
  State<ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<ScheduleSheet> {
  late final TextEditingController _title;
  late String _group;
  late String _from;
  late String _to;

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? editing = widget.editing;
    _title = TextEditingController(text: '${editing?['title'] ?? ''}');
    _group = '${editing?['group'] ?? '工作'}';
    final String from =
        '${editing?['from'] ?? editing?['date'] ?? widget.presetDate}';
    final String to =
        '${editing?['to'] ?? editing?['from'] ?? editing?['date'] ?? widget.presetDate}';
    _from = from;
    _to = to;
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool editing = widget.editing != null;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetHead(
              title: editing ? '编辑排期' : '新增排期',
              subtitle: editing ? '调整这条排期' : '安排一段时间',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('标题'),
                  TextField(
                    controller: _title,
                    decoration: InputDecoration(
                      hintText: '安排什么？',
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: QingxuColors.text3,
                      ),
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
                  const SizedBox(height: 14),
                  const FieldLabel('分类'),
                  SegmentedChoice(
                    options: kGroups,
                    value: _group,
                    onChanged: (String value) => setState(() => _group = value),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const FieldLabel('开始日期'),
                            SelectRow(
                              label: '开始',
                              value: formatMonthDay(_from),
                              onTap: () async {
                                final String? picked = await pickIsoDate(
                                  context,
                                  initial: _from,
                                );
                                if (picked != null) {
                                  setState(() => _from = picked);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const FieldLabel('结束日期', optional: true),
                            SelectRow(
                              label: '结束',
                              value: formatMonthDay(_to),
                              onTap: () async {
                                final String? picked = await pickIsoDate(
                                  context,
                                  initial: _to,
                                );
                                if (picked != null) {
                                  setState(() => _to = picked);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '跨天排期会覆盖日期段内的每一天；开始晚于结束时自动交换。',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: QingxuColors.text3,
                    ),
                  ),
                ],
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(context).pop(false),
              onSave: _save,
              onDelete: editing ? _delete : null,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final String title = _title.text.trim();
    if (title.isEmpty) {
      showToast(context, '请填写排期标题');
      return;
    }
    String from = _from;
    String to = _to.isEmpty ? from : _to;
    if (from.compareTo(to) > 0) {
      final String tmp = from;
      from = to;
      to = tmp;
    }
    final Snapshot next = widget.snapshot.copy();
    final bool editing = widget.editing != null;
    if (editing) {
      final Map<String, dynamic>? target = next
          .records('schedule')
          .cast<Map<String, dynamic>?>()
          .firstWhere(
            (Map<String, dynamic>? item) =>
                item != null && idOf(item) == idOf(widget.editing!),
            orElse: () => null,
          );
      if (target == null) {
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      target['title'] = title;
      target['group'] = _group;
      target['from'] = from;
      target['to'] = to;
      target['updatedAt'] = nowIso();
    } else {
      next
          .records('schedule')
          .add(
            RecordFactory(deviceId: widget.deviceId)
                .create('schedule', <String, dynamic>{
                  'title': title,
                  'group': _group,
                  'from': from,
                  'to': to,
                }, existingIds: allIds(next)),
          );
    }
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final Map<String, dynamic> editing = widget.editing!;
    final bool ok = await confirmAction(
      context,
      title: '删除这条排期？',
      message: '「${editing['title'] ?? '未命名排期'}」将从日历中移除，今日任务不受影响。',
      okText: '删除',
    );
    if (!ok || !mounted) return;
    final Snapshot next = deleteFromSnapshot(
      widget.snapshot,
      'schedule',
      idOf(editing),
    );
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }
}
