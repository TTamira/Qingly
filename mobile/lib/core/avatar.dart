/// 头像处理：居中裁成方形、缩放到 192×192、编码为 JPEG。
///
/// 结果以 data URL 存进本机 `profile.json` 的 `__avatar`，与桌面端字段一致。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 头像边长：与原型 canvas 一致（192×192）。
const int kAvatarSide = 192;

/// 把任意图片字节居中裁成 [kAvatarSide] 方形 JPEG，返回 data URL。
///
/// 透明区域按原型口径垫白底；无法识别时返回 null。
String? avatarDataUrlFromBytes(Uint8List bytes) {
  final img.Image? decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final img.Image resized = img.copyResizeCropSquare(
    decoded,
    size: kAvatarSide,
    interpolation: img.Interpolation.average,
  );
  final img.Image canvas = img.Image(
    width: kAvatarSide,
    height: kAvatarSide,
    numChannels: 3,
  );
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(canvas, resized);
  final Uint8List jpg = Uint8List.fromList(
    img.encodeJpg(canvas, quality: 86),
  );
  return 'data:image/jpeg;base64,${base64Encode(jpg)}';
}

/// 解析 `__avatar` 里的 data URL，返回图片字节；格式不合法时返回 null。
Uint8List? avatarBytesFromDataUrl(String dataUrl) {
  final String value = dataUrl.trim();
  if (!value.startsWith('data:image/')) return null;
  final int comma = value.indexOf(',');
  if (comma < 0 || comma == value.length - 1) return null;
  try {
    return base64Decode(value.substring(comma + 1));
  } on FormatException {
    return null;
  }
}
