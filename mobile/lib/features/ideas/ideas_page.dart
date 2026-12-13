import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/records.dart';
import '../../core/schema.dart';
import '../shared/ui.dart';

const List<String> kIdeaMoods = <String>['灵感', '待验证', '收藏'];

Color _ideaColor(String mood) {
  switch (mood) {
    case '灵感':
      return QingxuColors.learn;
    case '待验证':
      return QingxuColors.work;
    case '收藏':
      return QingxuColors.accent;
    default:
      return QingxuColors.accent;
  }
}

/// 标题为空时用正文前 18 个字兜底（与原型 ideaTitle 一致）。
String ideaTitle(Map<String, dynamic> idea) {
  final String title = '${idea['title'] ?? ''}'.trim();
  if (title.isNotEmpty) return title;
  final String content = '${idea['content'] ?? ''}'
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (content.isEmpty) return '未命名';
  return content.length > 18 ? '${content.substring(0, 18)}…' : content;
}

/// 灵感碎片：标签筛选、正文兜底标题、新建/编辑/删除（PRD FR-I1 ~ FR-I4）。
class IdeasPage extends StatefulWidget {
  const IdeasPage({
    super.key,
    required this.snapshot,
    required this.deviceId,
    required this.onChanged,
  });

  final Snapshot snapshot;
  final String deviceId;
  final Future<void> Function(Snapshot next) onChanged;

  @override
  State<IdeasPage> createState() => _IdeasPageState();
}

class _IdeasPageState extends State<IdeasPage> {
  String _filter = '全部';

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> all =
        widget.snapshot.records('idea').toList()
          ..sort((Map<String, dynamic> a, Map<String, dynamic> b) {
            final int byDate = '${b['date'] ?? ''}'.compareTo(
              '${a['date'] ?? ''}',
            );
            if (byDate != 0) return byDate;
            return _number(b['id']).compareTo(_number(a['id']));
          });
    final List<Map<String, dynamic>> list = _filter == '全部'
        ? all
        : all
              .where(
                (Map<String, dynamic> idea) =>
                    '${idea['mood'] ?? '灵感'}' == _filter,
              )
              .toList();

    return SafeArea(
      bottom: false,
      child: Column(
        children: <Widget>[
          PageHeader(
            title: '灵感碎片',
            actions: <Widget>[
              CircleAction(
                icon: Icons.add,
                filled: true,
                tooltip: '记一条灵感',
                onTap: _openSheet,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 2, 18, 0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final String mood in <String>['全部', ...kIdeaMoods])
                    _FilterChip(
                      text: mood,
                      selected: _filter == mood,
                      onTap: () => setState(() => _filter = mood),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? ListView(
                    children: <Widget>[
                      EmptyState(
                        icon: Icons.lightbulb_outline,
                        title: '还没有灵感记录',
                        description: '先记下来，之后再验证或收藏，不用当时就想清楚。',
                        actionText: '记一条灵感',
                        onAction: _openSheet,
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
                    itemCount: list.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Map<String, dynamic> idea = list[index];
                      return _IdeaRow(
                        idea: idea,
                        onTap: () => _openSheet(editing: idea),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _openSheet({Map<String, dynamic>? editing}) async {
    await showIdeaSheet(
      context,
      snapshot: widget.snapshot,
      deviceId: widget.deviceId,
      onChanged: widget.onChanged,
      editing: editing,
    );
  }
}

int _number(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(right: 18),
        padding: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? QingxuColors.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            letterSpacing: 0.3,
            color: selected ? QingxuColors.text : QingxuColors.text3,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _IdeaRow extends StatelessWidget {
  const _IdeaRow({required this.idea, required this.onTap});

  final Map<String, dynamic> idea;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String mood = '${idea['mood'] ?? '灵感'}';
    final String content = '${idea['content'] ?? ''}'.trim();

    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: _ideaColor(mood), width: 2),
          bottom: const BorderSide(color: Color(0x11000000)),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 0, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      ideaTitle(idea),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        color: QingxuColors.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    mood,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: _ideaColor(mood),
                    ),
                  ),
                ],
              ),
              if (content.isNotEmpty) ...<Widget>[
                const SizedBox(height: 5),
                Text(
                  content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.7,
                    color: QingxuColors.text3,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '${idea['date'] ?? ''}',
                style: TextStyle(
                  fontSize: 9,
                  letterSpacing: 0.4,
                  color: QingxuColors.text3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showIdeaSheet(
  BuildContext context, {
  required Snapshot snapshot,
  required String deviceId,
  required Future<void> Function(Snapshot next) onChanged,
  Map<String, dynamic>? editing,
}) {
  return showQingxuSheet<void>(
    context,
    builder: (BuildContext context) => IdeaSheet(
      snapshot: snapshot,
      deviceId: deviceId,
      onChanged: onChanged,
      editing: editing,
    ),
  );
}

class IdeaSheet extends StatefulWidget {
  const IdeaSheet({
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
  State<IdeaSheet> createState() => _IdeaSheetState();
}

class _IdeaSheetState extends State<IdeaSheet> {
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
    _mood = '${editing?['mood'] ?? '灵感'}';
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
              title: editing ? '编辑灵感' : '记一条灵感',
              subtitle: editing ? ideaTitle(widget.editing!) : '先记下来',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const FieldLabel('标题', optional: true),
                  TextField(
                    controller: _title,
                    decoration: _decoration('一句话概括'),
                  ),
                  const SizedBox(height: 14),
                  const FieldLabel('标签'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final String mood in kIdeaMoods)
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
                  const FieldLabel('内容'),
                  TextField(
                    controller: _content,
                    minLines: 4,
                    maxLines: 8,
                    keyboardType: TextInputType.multiline,
                    decoration: _decoration('写下这个念头'),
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
    final String content = _content.text.trim();
    if (title.isEmpty && content.isEmpty) {
      showToast(context, '请填写标题或内容');
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Map<String, dynamic>? editing = widget.editing;
    final Snapshot next = widget.snapshot.copy();
    if (editing != null) {
      final Map<String, dynamic>? record = _find(
        next.records('idea'),
        idOf(editing),
      );
      if (record == null) return;
      record['title'] = title;
      record['mood'] = _mood;
      record['date'] = _date;
      record['content'] = content;
      record['updatedAt'] = nowIso();
    } else {
      next
          .records('idea')
          .add(
            RecordFactory(deviceId: widget.deviceId)
                .create('idea', <String, dynamic>{
                  'title': title,
                  'mood': _mood,
                  'date': _date,
                  'content': content,
                }, existingIds: allIds(next)),
          );
    }
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(editing != null ? '灵感已更新' : '灵感已记录')),
      );
  }

  Future<void> _delete() async {
    final Map<String, dynamic>? editing = widget.editing;
    if (editing == null) return;
    final bool ok = await confirmAction(
      context,
      title: '删除这条灵感？',
      message: '「${ideaTitle(editing)}」删除后无法恢复。',
      okText: '删除',
    );
    if (!ok || !mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Snapshot next = deleteFromSnapshot(
      widget.snapshot,
      'idea',
      idOf(editing),
      src: widget.deviceId,
    );
    await widget.onChanged(next);
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('灵感已删除')));
  }
}

Map<String, dynamic>? _find(List<Map<String, dynamic>> list, Object? id) {
  for (final Map<String, dynamic> record in list) {
    if (idOf(record) == '${id ?? ''}') return record;
  }
  return null;
}
