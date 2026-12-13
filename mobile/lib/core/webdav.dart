import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 同步快照在 WebDAV 远端固定使用的文件名（PRD §7.5）。
const String kSyncFileName = 'qingxu-sync.json';

enum WebDavFailure { network, unauthorized, notFound, conflict, server, protocol }

class WebDavException implements Exception {
  const WebDavException(this.failure, this.message, {this.status});

  final WebDavFailure failure;
  final String message;
  final int? status;

  @override
  String toString() => 'WebDavException($failure, $status): $message';
}

/// 同步只依赖这三个动作，便于用内存实现替换网络（单测）。
abstract class WebDavTransport {
  /// 远端快照内容；远端不存在时返回 null。
  Future<String?> fetch();

  Future<void> upload(String body);

  void close();
}

/// 极简 WebDAV 客户端：GET / PUT，目录缺失时补一次 MKCOL。
class WebDavClient implements WebDavTransport {
  WebDavClient({
    required this.baseUrl,
    required this.user,
    required this.password,
    this.folder = '/qingxu/',
    HttpClient? http,
    this.timeout = const Duration(seconds: 15),
    this.retryDelay = const Duration(milliseconds: 800),
  }) : _http = http ?? HttpClient() {
    _http.connectionTimeout = timeout;
  }

  final String baseUrl;
  final String user;
  final String password;
  final String folder;
  final Duration timeout;
  final Duration retryDelay;
  final HttpClient _http;

  Uri get fileUri => Uri.parse('${_folderUrl()}$kSyncFileName');

  Uri get folderUri => Uri.parse(_folderUrl());

  String _folderUrl() {
    String base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    String path = folder.trim();
    if (path.isEmpty) path = '/';
    if (!path.startsWith('/')) path = '/$path';
    if (!path.endsWith('/')) path = '$path/';
    return '$base$path';
  }

  @override
  Future<String?> fetch() async {
    final _Response response = await _send('GET', fileUri);
    // 坚果云等部分服务在目录尚不存在时对 GET 返回 409，
    // 语义上等同于"远端还没有数据"，交给上传流程去建目录。
    if (response.status == HttpStatus.notFound ||
        response.status == HttpStatus.conflict) {
      return null;
    }
    _ensureOk(response, '读取远端数据');
    return response.body;
  }

  @override
  Future<void> upload(String body) async {
    final _Response first = await _send('PUT', fileUri, body: body);
    if (first.status == HttpStatus.notFound ||
        first.status == HttpStatus.conflict) {
      await _ensureFolder();
      final _Response retry = await _send('PUT', fileUri, body: body);
      _ensureOk(retry, '上传远端数据');
      return;
    }
    _ensureOk(first, '上传远端数据');
  }

  Future<void> _ensureFolder() async {
    final _Response response = await _send('MKCOL', folderUri);
    if (response.status == HttpStatus.created ||
        response.status == HttpStatus.ok ||
        response.status == HttpStatus.methodNotAllowed) {
      return;
    }
    _ensureOk(response, '创建远端目录');
  }

  @override
  void close() => _http.close(force: true);

  Future<_Response> _send(String method, Uri uri, {String? body}) async {
    HttpClientRequest? request;
    try {
      request = await _http.openUrl(method, uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('$user:$password'))}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        final List<int> bytes = utf8.encode(body);
        request.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        // 显式给长度：部分 WebDAV 服务不接受 chunked 的 PUT。
        request.headers.contentLength = bytes.length;
        request.add(bytes);
      }
      final HttpClientResponse response = await request.close().timeout(timeout);
      final String text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      return _Response(response.statusCode, text);
    } on WebDavException {
      rethrow;
    } on TimeoutException {
      throw WebDavException(WebDavFailure.network, '连接超时');
    } on SocketException catch (error) {
      throw WebDavException(WebDavFailure.network, error.message);
    } on HandshakeException catch (error) {
      throw WebDavException(WebDavFailure.network, error.message);
    } on HttpException catch (error) {
      throw WebDavException(WebDavFailure.network, error.message);
    } on Object catch (error) {
      throw WebDavException(WebDavFailure.protocol, '$error');
    }
  }

  void _ensureOk(_Response response, String action) {
    if (response.status >= 200 && response.status < 300) return;
    if (response.status == HttpStatus.unauthorized ||
        response.status == HttpStatus.forbidden) {
      throw WebDavException(
        WebDavFailure.unauthorized,
        '$action：账号或应用密码不正确',
        status: response.status,
      );
    }
    if (response.status == HttpStatus.notFound) {
      throw WebDavException(
        WebDavFailure.notFound,
        '$action：远端路径不存在',
        status: response.status,
      );
    }
    if (response.status == HttpStatus.conflict ||
        response.status == HttpStatus.locked) {
      throw WebDavException(
        WebDavFailure.conflict,
        '$action：远端目录不可写',
        status: response.status,
      );
    }
    if (response.status >= 500) {
      throw WebDavException(
        WebDavFailure.server,
        '$action：远端服务异常（${response.status}）',
        status: response.status,
      );
    }
    throw WebDavException(
      WebDavFailure.protocol,
      '$action：未预期的响应（${response.status}）',
      status: response.status,
    );
  }
}

class _Response {
  const _Response(this.status, this.body);

  final int status;
  final String body;
}
