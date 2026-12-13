import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qingxu_mobile/core/avatar.dart';
import 'package:qingxu_mobile/core/store.dart';

/// 构造 300×100 的三段纯色图：左红、中绿、右蓝。
Uint8List triColorPng() {
  final img.Image source = img.Image(width: 300, height: 100);
  for (int y = 0; y < source.height; y++) {
    for (int x = 0; x < source.width; x++) {
      final img.Color color = x < 100
          ? img.ColorRgb8(255, 0, 0)
          : (x < 200 ? img.ColorRgb8(0, 255, 0) : img.ColorRgb8(0, 0, 255));
      source.setPixel(x, y, color);
    }
  }
  return Uint8List.fromList(img.encodePng(source));
}

void main() {
  test('头像：居中裁成 192×192 JPEG，并编码为 data URL', () {
    final String? dataUrl = avatarDataUrlFromBytes(triColorPng());
    expect(dataUrl, isNotNull);
    expect(dataUrl!.startsWith('data:image/jpeg;base64,'), isTrue);

    final Uint8List jpg = base64Decode(dataUrl.substring(dataUrl.indexOf(',') + 1));
    expect(jpg.sublist(0, 3), <int>[0xFF, 0xD8, 0xFF]);

    final img.Image? decoded = img.decodeJpg(jpg);
    expect(decoded, isNotNull);
    expect(decoded!.width, kAvatarSide);
    expect(decoded.height, kAvatarSide);

    // 300×100 居中裁方形后只剩中间的绿色区域。
    final img.Pixel center = decoded.getPixel(96, 96);
    expect(center.g, greaterThan(200));
    expect(center.r, lessThan(60));
    expect(center.b, lessThan(60));
  });

  test('头像：无法识别的字节返回 null', () {
    expect(avatarDataUrlFromBytes(Uint8List.fromList(<int>[1, 2, 3])), isNull);
  });

  test('头像：解析 data URL，格式不对返回 null', () {
    expect(avatarBytesFromDataUrl(''), isNull);
    expect(avatarBytesFromDataUrl('not-a-data-url'), isNull);
    expect(avatarBytesFromDataUrl('data:image/jpeg;base64,'), isNull);
    expect(
      avatarBytesFromDataUrl('data:image/jpeg;base64,QUJD'),
      <int>[65, 66, 67],
    );
  });

  test('个人资料问候语：问候语，称呼 → 单独其一 → 青序', () {
    expect(const LocalProfile(slogan: '早安', owner: '青').greeting, '早安，青');
    expect(const LocalProfile(slogan: '早安').greeting, '早安');
    expect(const LocalProfile(owner: '青').greeting, '青');
    expect(const LocalProfile().greeting, '青序');
  });

  test('个人资料占位字：称呼首字，无称呼则「青」', () {
    expect(const LocalProfile(owner: '青序').initial, '青');
    expect(const LocalProfile().initial, '青');
  });

  test('个人资料只写本机 profile.json，字段沿用 __owner/__slogan/__avatar', () async {
    final Directory dir = await Directory.systemTemp.createTemp('qx-profile-');
    addTearDown(() => dir.delete(recursive: true));
    final LocalStore store = LocalStore(dir);
    const LocalProfile saved = LocalProfile(
      owner: '青',
      slogan: '早安',
      avatar: 'data:image/jpeg;base64,QUJD',
    );
    await store.saveProfile(saved);

    final File file = File(
      '${dir.path}${Platform.pathSeparator}profile.json',
    );
    final Map<String, dynamic> raw =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(raw['__owner'], '青');
    expect(raw['__slogan'], '早安');
    expect(raw['__avatar'], 'data:image/jpeg;base64,QUJD');

    final LocalProfile loaded = await store.loadProfile();
    expect(loaded.owner, '青');
    expect(loaded.slogan, '早安');
    expect(loaded.avatar, 'data:image/jpeg;base64,QUJD');
  });
}
