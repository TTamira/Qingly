import 'package:flutter/material.dart';

import 'app.dart';
import 'core/schema.dart';
import 'core/store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Snapshot snapshot = Snapshot.empty();
  LocalProfile profile = const LocalProfile();
  LocalStore? store;
  try {
    store = await LocalStore.open();
    snapshot = await store.load();
    profile = await store.loadProfile();
  } on Object catch (error) {
    // 读取失败不得当作「数据为空」：保留原文件，仅以空快照渲染。
    debugPrint('本地快照读取失败，保留原文件：$error');
  }

  runApp(
    QingxuApp(
      store: store,
      initialSnapshot: snapshot,
      initialProfile: profile,
    ),
  );
}
