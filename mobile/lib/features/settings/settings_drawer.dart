import 'package:flutter/material.dart';

import '../../app.dart';

/// 设置抽屉入口（原型 openProfileDrawer）。
///
/// 本轮只提供入口与分组骨架：个人、外观设置、数据管理、数据同步四组，
/// 组内交互与同步内容随后实现。
class SettingsDrawer extends StatelessWidget {
  const SettingsDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: QingxuColors.screen,
      width: 300,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Padding(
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
            const Divider(height: 1, color: QingxuColors.line),
            ListTile(
              title: const Text('个人', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right, size: 18),
            ),
            ListTile(
              title: const Text('外观设置', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right, size: 18),
            ),
            ListTile(
              title: const Text('数据管理', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right, size: 18),
            ),
            ListTile(
              title: const Text('数据同步', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
