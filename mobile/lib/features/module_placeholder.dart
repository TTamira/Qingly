import 'package:flutter/material.dart';

import '../app.dart';

/// 尚未实现业务模块的占位页；仅保留页面标题，避免自行补设计。
class ModulePlaceholder extends StatelessWidget {
  const ModulePlaceholder({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            color: QingxuColors.text,
          ),
        ),
      ),
    );
  }
}
