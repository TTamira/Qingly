/// 页面共用部件：标题区、空状态、徽标、底部弹层与确认框。
library;

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/sync.dart';

/// 手机 / 平板断点（PRD §3.6）。
const double kTabletBreakpoint = 600;

bool isTabletWidth(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kTabletBreakpoint;

/// 平板宽度下限制阅读宽度并居中，避免把手机布局直接拉宽（PRD §3.6）。
class ElasticWidth extends StatelessWidget {
  const ElasticWidth({super.key, required this.child, this.maxWidth = 760});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (!constraints.hasBoundedWidth) return child;
        final double width = constraints.maxWidth <= maxWidth
            ? constraints.maxWidth
            : maxWidth;
        return Center(
          child: SizedBox(
            width: width,
            height: constraints.maxHeight,
            child: child,
          ),
        );
      },
    );
  }
}

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
    this.showBack = false,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (showBack)
                IconButton(
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  color: QingxuColors.text2,
                  visualDensity: VisualDensity.compact,
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: showBack ? 18 : 22,
                        fontWeight: FontWeight.w600,
                        color: QingxuColors.text,
                      ),
                    ),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12,
                          color: QingxuColors.text3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              ...actions,
            ],
          ),
        ],
      ),
    );
  }
}

/// 同步状态点：绿=上次成功，红=上次失败（含配额、认证、超时）；[SyncHealth.unknown]
/// 时不占位。点一下进入设置查看失败原因与时间。
class SyncDot extends StatelessWidget {
  const SyncDot({
    super.key,
    required this.health,
    this.hint = '',
    this.onTap,
    this.size = 8,
  });

  final SyncHealth health;
  final String hint;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (health == SyncHealth.unknown) return const SizedBox.shrink();
    final bool failed = health == SyncHealth.failed;
    final String tip = hint.isEmpty ? (failed ? '上次同步失败' : '同步正常') : hint;
    return Tooltip(
      message: tip,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: failed
                  ? QingxuColors.palette.danger
                  : QingxuColors.green3,
            ),
          ),
        ),
      ),
    );
  }
}

class CircleAction extends StatelessWidget {
  const CircleAction({
    super.key,
    required this.icon,
    required this.onTap,
    this.filled = false,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool filled;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final Widget button = GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled ? QingxuColors.accentSoft : QingxuColors.surface,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: QingxuColors.line),
        ),
        child: Icon(
          icon,
          size: 18,
          color: filled ? QingxuColors.accent : QingxuColors.text2,
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

class QingxuCard extends StatelessWidget {
  const QingxuCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin = EdgeInsets.zero,
  });

  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: QingxuColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: QingxuColors.line),
      ),
      child: child,
    );
  }
}

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.text,
    this.color,
    this.background,
    this.icon,
    this.strikeThrough = false,
  });

  final String text;
  final Color? color;
  final Color? background;
  final IconData? icon;
  final bool strikeThrough;

  @override
  Widget build(BuildContext context) {
    final Color fg = color ?? QingxuColors.text2;
    final Color bg = background ?? QingxuColors.screen;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 10, color: fg),
            const SizedBox(width: 2),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 10,
              color: fg,
              decoration: strikeThrough ? TextDecoration.lineThrough : null,
            ),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.actionText,
    this.onAction,
    this.topPadding = 44,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? actionText;
  final VoidCallback? onAction;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(28, topPadding, 28, 20),
      child: Column(
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: QingxuColors.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 23, color: QingxuColors.accent),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: QingxuColors.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              color: QingxuColors.text3,
            ),
          ),
          if (actionText != null && onAction != null) ...<Widget>[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: QingxuColors.accent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                minimumSize: const Size(128, 40),
              ),
              child: Text(actionText!, style: const TextStyle(fontSize: 13)),
            ),
          ],
        ],
      ),
    );
  }
}

/// 底部弹层：统一圆角、滚动与键盘避让。
Future<T?> showQingxuSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: QingxuColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (BuildContext context) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: builder(context),
        ),
      );
    },
  );
}

/// 表单类弹层：手机沿用底部弹层，平板改为 480–560dp 居中对话框（PRD §3.6）。
Future<T?> showFormLayer<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  if (!isTabletWidth(context)) {
    return showQingxuSheet<T>(context, builder: builder);
  }
  final Size size = MediaQuery.sizeOf(context);
  final double width = (size.width * 0.72).clamp(480.0, 560.0);
  return showDialog<T>(
    context: context,
    builder: (BuildContext context) {
      return Dialog(
        backgroundColor: QingxuColors.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: width,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: SizedBox(width: width, child: builder(context)),
        ),
      );
    },
  );
}

/// 弹层标题区。
class SheetHead extends StatelessWidget {
  const SheetHead({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: QingxuColors.text,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: TextStyle(fontSize: 12, color: QingxuColors.text3),
            ),
          ],
        ],
      ),
    );
  }
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.optional = false});

  final String text;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: QingxuColors.text2,
            ),
          ),
          if (optional) ...<Widget>[
            const SizedBox(width: 4),
            Text(
              '可选',
              style: TextStyle(fontSize: 10.5, color: QingxuColors.text3),
            ),
          ],
        ],
      ),
    );
  }
}

/// 一组互斥选项按钮（原型 `.seg`）。
class SegmentedChoice extends StatelessWidget {
  const SegmentedChoice({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.labels,
  });

  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;

  /// 展示文案；缺省直接使用选项值。
  final Map<String, String>? labels;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: QingxuColors.screen,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: <Widget>[
          for (final String option in options)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(option),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == option
                        ? QingxuColors.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: value == option
                        ? const <BoxShadow>[
                            BoxShadow(
                              color: Color(0x12000000),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    labels?[option] ?? option,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: value == option
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: value == option
                          ? QingxuColors.text
                          : QingxuColors.text3,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ChipChoice extends StatelessWidget {
  const ChipChoice({
    super.key,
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
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? QingxuColors.accentSoft : QingxuColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? QingxuColors.accent : QingxuColors.line,
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: selected ? QingxuColors.accent : QingxuColors.text2,
          ),
        ),
      ),
    );
  }
}

/// 点击式输入行（日期、目标选择）。
class SelectRow extends StatelessWidget {
  const SelectRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.muted = false,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: QingxuColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: QingxuColors.line),
        ),
        child: Row(
          children: <Widget>[
            Text(
              label,
              style: TextStyle(fontSize: 12, color: QingxuColors.text3),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: muted ? QingxuColors.text3 : QingxuColors.text,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 16, color: QingxuColors.text3),
          ],
        ),
      ),
    );
  }
}

/// 表单底部操作按钮行。
class SheetActions extends StatelessWidget {
  const SheetActions({
    super.key,
    required this.onCancel,
    required this.onSave,
    this.onDelete,
    this.saveText = '保存',
  });

  final VoidCallback onCancel;
  final VoidCallback onSave;
  final VoidCallback? onDelete;
  final String saveText;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Row(
        children: <Widget>[
          if (onDelete != null) ...<Widget>[
            TextButton(
              onPressed: onDelete,
              style: TextButton.styleFrom(
                foregroundColor: QingxuColors.toneRed,
              ),
              child: const Text('删除'),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: OutlinedButton(
              onPressed: onCancel,
              style: OutlinedButton.styleFrom(
                foregroundColor: QingxuColors.text2,
                side: BorderSide(color: QingxuColors.line),
                minimumSize: const Size.fromHeight(42),
              ),
              child: const Text('取消'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: onSave,
              style: FilledButton.styleFrom(
                backgroundColor: QingxuColors.accent,
                minimumSize: const Size.fromHeight(42),
              ),
              child: Text(saveText),
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String okText = '确定',
}) async {
  final bool? result = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) {
      return AlertDialog(
        backgroundColor: QingxuColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: QingxuColors.text,
          ),
        ),
        content: Text(
          message,
          style: TextStyle(
            fontSize: 13,
            height: 1.6,
            color: QingxuColors.text2,
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: QingxuColors.accent),
            child: Text(okText),
          ),
        ],
      );
    },
  );
  return result == true;
}

void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<String?> pickIsoDate(
  BuildContext context, {
  required String initial,
}) async {
  final DateTime first = DateTime(2000);
  final DateTime last = DateTime(2100);
  final DateTime initialDate = DateTime.tryParse(initial) ?? DateTime.now();
  final DateTime? picked = await showDatePicker(
    context: context,
    initialDate: initialDate.isBefore(first) ? first : initialDate,
    firstDate: first,
    lastDate: last,
  );
  if (picked == null) return null;
  return '${picked.year}-${_two(picked.month)}-${_two(picked.day)}';
}

String _two(int value) => value < 10 ? '0$value' : '$value';

String isoOf(DateTime date) =>
    '${date.year}-${_two(date.month)}-${_two(date.day)}';

String formatMonthDay(String iso) {
  final DateTime? date = DateTime.tryParse(iso);
  if (date == null) return iso;
  return '${date.month}月${date.day}日';
}

const List<String> kWeekdayShort = <String>['日', '一', '二', '三', '四', '五', '六'];
