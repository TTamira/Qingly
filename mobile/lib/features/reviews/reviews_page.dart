import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/records.dart';
import '../../core/schema.dart';
import '../shared/ui.dart';

const List<String> kReviewMoods = <String>['完成', '问题', '改进', '收获'];

Color _moodColor(String mood) {
  switch (mood) {
    case '完成':
      return QingxuColors.green;
    case '问题':
      return QingxuColors.other;
    case '改进':
      return QingxuColors.work;
    case '收获':
      return QingxuColors.learn;
    default:
      return QingxuColors.text3;
  }
}

/// 工作复盘：按日期倒序的记录列表与新建/编辑入口（PRD FR-R1 ~ FR-R5）。
class ReviewsPage extends StatelessWidget {
  const ReviewsPage({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> list = snapshot.records('review').toList()
      ..sort((Map<String, dynamic> a, Map<String, dynamic> b) {
        final int byDate = '${b['date'] ?? ''}'.compareTo('${a['date'] ?? ''}');
        if (byDate != 0) return byDate;
        return _number(b['id']).compareTo(_number(a['id']));
      });

    return SafeArea(
      bottom: false,
      child: Column(
        children: <Widget>[
          PageHeader(
            title: '工作复盘',
            actions: <Widget>[
              CircleAction(
                icon: Icons.add,
                filled: true,
                tooltip: '写复盘',
                onTap: () => showReviewSheet(
                  context,
                  snapshot: snapshot,
                  deviceId: deviceId,
                  onChanged: onChanged,
                ),
              ),
            ],
          ),
          Expanded(
            child: list.isEmpty
                ? ListView(
                    children: <Widget>[
                      EmptyState(
                        icon: Icons.article_outlined,
                        title: '还没有复盘记录',
                        description: '按日期记录完成、问题、改进和收获，形成可回看的记录。',
                        actionText: '写一条复盘',
                        onAction: () => showReviewSheet(
                          context,
                          snapshot: snapshot,
                          deviceId: deviceId,
                          onChanged: onChanged,
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
                    itemCount: list.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Map<String, dynamic> review = list[index];
                      return MarginCard(
                        child: InkWell(
                          onTap: () => showReviewSheet(
                            context,
                            snapshot: snapshot,
                            deviceId: deviceId,
                            onChanged: onChanged,
                            editing: review,
                          ),
                          child: _ReviewCard(review: review),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

int _number(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.review});

  final Map<String, dynamic> review;

  @override
  Widget build(BuildContext context) {
    final DateTime? date = DateTime.tryParse('${review['date'] ?? ''}');
    final String mood = '${review['mood'] ?? '完成'}';
    final String content = '${review['content'] ?? ''}'.trim();

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 42,
            child: Column(
              children: <Widget>[
                Text(
                  date == null ? '--' : '${date.day}',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    color: QingxuColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  date == null ? '' : '${date.month} 月',
                  style: TextStyle(fontSize: 10, color: QingxuColors.text3),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '${review['title'] ?? ''}'.trim().isEmpty
                            ? '未命名复盘'
                            : '${review['title']}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                          color: QingxuColors.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        mood,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: _moodColor(mood),
                        ),
                      ),
                    ),
                  ],
                ),
                if (content.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.55,
                      color: QingxuColors.text2,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 记录卡片外框（列表共用白底圆角）。
class MarginCard extends StatelessWidget {
  const MarginCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: QingxuColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: QingxuColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

Future<void> showReviewSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required Future<void> Function(Snapshot next) onChanged,
  Map<String, dynamic>? editing,
}) {
  return showQingxuSheet<void>(
    context,
    builder: (BuildContext context) => ReviewSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      onChanged: onChanged,
      editing: editing,
    ),
  );
}

class ReviewSheet extends StatefulWidget {
  const ReviewSheet({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
    this.editing,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;
  final Map<String, dynamic>? editing;

  @override
  State<ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<ReviewSheet> {
  late final TextEditingController _title;
  late final TextEditingController _content;
  late String _mood;
  late String _date;

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? editing = widget.editing;
    _title = TextEditingController(text: '${editing?['title'] ?? ''}');
    _content = TextEditingController(text: '${editing?['content'] ?? ''}');
    _mood = '${editing?['mood'] ?? '完成'}';
    _date = '${editing?['date'] ?? isoOf(DateTime.now())}';
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool editing = widget.editing != null;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetHead(
              title: editing ? '编辑复盘' : '写复盘',
              subtitle: editing
                  ? '${widget.editing!['title'] ?? '未命名复盘'}'
                  : '记录今天的工作',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('标题'),
                  TextField(
                    controller: _title,
                    decoration: _decoration('这次复盘关于什么？'),
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('分类'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final String mood in kReviewMoods)
                        ChipChoice(
                          text: mood,
                          selected: _mood == mood,
                          onTap: () => setState(() => _mood = mood),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('日期'),
                  SelectRow(
                    label: '记录日期',
                    value: _date,
                    onTap: () async {
                      final String? picked = await pickIsoDate(
                        context,
                        initial: _date,
                      );
                      if (picked != null) setState(() => _date = picked);
                    },
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('正文'),
                  TextField(
                    controller: _content,
                    minLines: 4,
                    maxLines: 8,
                    keyboardType: TextInputType.multiline,
                    decoration: _decoration('发生了什么，怎么想，接下来怎么做'),
                  ),
                ],
              ),
            ),
            SheetActions(
              onCancel: () => Navigator.of(context).pop(),
              onSave: _save,
              onDelete: editing ? _delete : null,
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _decoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(fontSize: 13, color: QingxuColors.text3),
      isDense: true,
      filled: true,
      fillColor: QingxuColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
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
    );
  }

  Future<void> _save() async {
    final String title = _title.text.trim();
    if (title.isEmpty) {
      showToast(context, '请填写复盘标题');
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Map<String, dynamic>? editing = widget.editing;
    final Snapshot next = widget.snapshot.copy();
    if (editing != null) {
      final Map<String, dynamic>? record = _find(
        next.records('review'),
        idOf(editing),
      );
      if (record == null) return;
      record['title'] = title;
      record['mood'] = _mood;
      record['date'] = _date;
      record['content'] = _content.text;
      record['updatedAt'] = nowIso();
    } else {
      next
          .records('review')
          .add(
            RecordFactory(deviceId: widget.deviceId)
                .create('review', <String, dynamic>{
                  'title': title,
                  'mood': _mood,
                  'date': _date,
                  'content': _content.text,
                }, existingIds: allIds(next)),
          );
    }
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(editing != null ? '复盘已更新' : '复盘已保存')),
      );
  }

  Future<void> _delete() async {
    final Map<String, dynamic>? editing = widget.editing;
    if (editing == null) return;
    final bool ok = await confirmAction(
      context,
      title: '删除这条复盘？',
      message: '「${editing['title'] ?? '未命名复盘'}」删除后无法恢复。',
      okText: '删除',
    );
    if (!ok || !mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Snapshot next = deleteFromSnapshot(
      widget.snapshot,
      'review',
      idOf(editing),
      src: widget.deviceId,
    );
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('复盘已删除')));
  }
}

Map<String, dynamic>? _find(List<Map<String, dynamic>> list, Object? id) {
  for (final Map<String, dynamic> record in list) {
    if (idOf(record) == '${id ?? ''}') return record;
  }
  return null;
}
