import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 同步快照在 WebDAV 远端固定使用的文件名（PRD §7.5）。
const String kSyncFileName = 'qingxu-sync.json';

enum WebDavFailure {
  network,
  unauthorized,
  notFound,
  conflict,
  server,
  protocol,

  /// 507 Insufficient Storage：云端空间或上传额度用尽。
  quota,
}

class WebDavException implements Exception {
  const WebDavException(this.failure, this.message, {this.status});

  final WebDavFailure failure;
  final String message;
  final int? status;

  @override
  String toString() => 'WebDavException($failure, $status): $message';
}

/// 同步只依赖这几个动作，便于用内存实现替换网络（单测）。
abstract class WebDavTransport {
  /// 远端快照内容；远端不存在时返回 null。
  Future<String?> fetch();

  /// 探测式拉取：先用 1 字节 Range 探针判断远端是否变化，没变化时返回
  /// [WebDavFetch.notModified]，不下载正文。
  ///
  /// 默认实现退回 [fetch]（内存实现无需感知探针）。
  Future<WebDavFetch> fetchConditional(RemoteValidators? validators) async {
    final String? body = await fetch();
    return body == null ? const WebDavFetch.missing() : WebDavFetch.body(body);
  }

  /// 最近一次拿到的远端校验信息，供下一轮条件请求使用。
  RemoteValidators? get validators => null;

  /// 服务端拿不出 ETag（206 也没有）：命中后应退到低频整包，
  /// 而不是每轮「探针 + 整包下载」。
  bool get validationUnsupported => false;

  Future<void> upload(String body);

  void close();
}

/// 远端文件的校验信息：探针/完整响应里的 ETag 与文件总长。
///
/// 判断「有没有变化」只看 ETag；长度仅作记录，206 时取自 Content-Range。
class RemoteValidators {
  const RemoteValidators({this.etag, this.lastModified, this.length});

  final String? etag;
  final String? lastModified;
  final int? length;

  bool get isEmpty => etag == null && lastModified == null && length == null;
}

/// 条件拉取的结果：正文 / 未变化 / 远端没有文件。
class WebDavFetch {
  const WebDavFetch._({this.body, this.notModified = false, this.missing = false});

  const WebDavFetch.notModified() : this._(notModified: true);

  const WebDavFetch.missing() : this._(missing: true);

  const WebDavFetch.body(String body) : this._(body: body);

  final String? body;
  final bool notModified;
  final bool missing;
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

  RemoteValidators? _validators;
  bool _validationUnsupported = false;

  @override
  RemoteValidators? get validators => _validators;

  @override
  bool get validationUnsupported => _validationUnsupported;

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
    _rememberValidators(response);
    return response.body;
  }

  /// 用 1 字节 Range 探针判断远端是否变化（省下载额度，不改变合并口径）：
  /// `GET Range: bytes=0-0` 返回 206 时只读响应头，ETag 与本地缓存一致即视为
  /// 无变化；ETag 不同或本地没有才完整 GET。坚果云对条件头（If-None-Match /
  /// If-Modified-Since）一律回 403，HEAD 也不返回 ETag，因此不再使用这两者。
  /// 服务端忽略 Range 直接回 200 时，正文就是完整内容，按完整拉取处理。
  @override
  Future<WebDavFetch> fetchConditional(RemoteValidators? validators) async {
    final RemoteValidators? meta = validators ?? _validators;
    RemoteValidators? probeTags;
    final _Response probe = await _send(
      'GET',
      fileUri,
      headers: <String, String>{'Range': 'bytes=0-0'},
    );
    if (_isMissing(probe.status)) return const WebDavFetch.missing();
    if (probe.status == HttpStatus.partialContent) {
      probeTags = _tagsOf(probe);
      if (meta?.etag != null &&
          meta!.etag!.isNotEmpty &&
          probeTags.etag != null &&
          probeTags.etag == meta.etag) {
        _validators = probeTags;
        _validationUnsupported = false;
        return const WebDavFetch.notModified();
      }
      // ETag 不同或本地没有：继续完整 GET。
    } else if (probe.status >= 200 && probe.status < 300) {
      // 服务端忽略 Range：正文即完整内容，不再多发一次请求。
      _rememberValidators(probe);
      return WebDavFetch.body(probe.body);
    } else {
      // 401/403/5xx 等照常报错，绝不当作「远端无变化」。
      _ensureOk(probe, '读取远端数据');
    }

    final _Response response = await _send('GET', fileUri);
    if (_isMissing(response.status)) return const WebDavFetch.missing();
    _ensureOk(response, '读取远端数据');
    // 完整 GET 不回 ETag 时沿用探针的 ETag（同一版本），否则下一轮又要整包下载。
    if (response.header('etag') == null && probeTags?.etag != null) {
      _validators = probeTags;
    } else {
      _rememberValidators(response);
    }
    return WebDavFetch.body(response.body);
  }

  bool _isMissing(int status) =>
      status == HttpStatus.notFound || status == HttpStatus.conflict;

  RemoteValidators _tagsOf(_Response response) {
    return RemoteValidators(
      etag: response.header('etag'),
      lastModified: response.header('last-modified'),
      length: _totalLength(response),
    );
  }

  /// 206 用 Content-Range 的总长；完整响应没有 Content-Range 时退回 Content-Length。
  int? _totalLength(_Response response) {
    final String? range = response.header('content-range');
    if (range != null) {
      final int slash = range.lastIndexOf('/');
      if (slash >= 0) {
        final String total = range.substring(slash + 1).trim();
        if (total != '*') {
          final int? parsed = int.tryParse(total);
          if (parsed != null) return parsed;
        }
      }
    }
    return int.tryParse(response.header('content-length') ?? '');
  }

  void _rememberValidators(_Response response) {
    final RemoteValidators tags = _tagsOf(response);
    if (tags.etag != null && tags.etag!.isNotEmpty) {
      _validators = tags;
      _validationUnsupported = false;
      return;
    }
    // 只有长度/时间无法判断内容是否变化：不存「只有长度」的半截元信息，
    // 改记「该服务端不支持校验」，由调用方退到低频整包。
    _validators = null;
    _validationUnsupported = true;
  }

  @override
  Future<void> upload(String body) async {
    final _Response first = await _send('PUT', fileUri, body: body);
    if (first.status == HttpStatus.notFound ||
        first.status == HttpStatus.conflict) {
      await _ensureFolder();
      final _Response retry = await _send('PUT', fileUri, body: body);
      _ensureOk(retry, '上传远端数据');
      await _refreshValidatorsAfterUpload(retry);
      return;
    }
    _ensureOk(first, '上传远端数据');
    await _refreshValidatorsAfterUpload(first);
  }

  /// 上传成功后用 PUT 响应里的 ETag 更新缓存；没有就补一次 1 字节 Range 探针。
  /// 探针也拿不到 ETag 就标记「该服务端不支持校验」，由调用方退到低频整包。
  Future<void> _refreshValidatorsAfterUpload(_Response put) async {
    final String? etag = put.header('etag');
    if (etag != null && etag.isNotEmpty) {
      _validators = RemoteValidators(
        etag: etag,
        lastModified: put.header('last-modified'),
        length: _totalLength(put),
      );
      _validationUnsupported = false;
      return;
    }
    try {
      final _Response probe = await _send(
        'GET',
        fileUri,
        headers: <String, String>{'Range': 'bytes=0-0'},
      );
      if (probe.status >= 200 && probe.status < 300) {
        final RemoteValidators tags = _tagsOf(probe);
        if (tags.etag != null && tags.etag!.isNotEmpty) {
          _validators = tags;
          _validationUnsupported = false;
          return;
        }
      }
    } on WebDavException {
      // 忽略：拿不到校验信息就退回完整 GET
    }
    _validators = null;
    _validationUnsupported = true;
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

  Future<_Response> _send(
    String method,
    Uri uri, {
    String? body,
    Map<String, String>? headers,
  }) async {
    HttpClientRequest? request;
    try {
      request = await _http.openUrl(method, uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('$user:$password'))}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (headers != null) {
        headers.forEach(request.headers.set);
      }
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
      return _Response(response.statusCode, text, response.headers);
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
        '$action：账号或应用密码不正确，或本月上传流量/空间已用尽',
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
    if (response.status == HttpStatus.insufficientStorage) {
      throw WebDavException(
        WebDavFailure.quota,
        '$action：远端空间或上传配额已用尽',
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
  const _Response(this.status, this.body, [this.headers]);

  final int status;
  final String body;
  final HttpHeaders? headers;

  /// 取响应头（大小写不敏感）；没有则返回 null。
  String? header(String name) {
    final HttpHeaders? h = headers;
    if (h == null) return null;
    final List<String>? values = h[name];
    if (values == null || values.isEmpty) return null;
    final String value = values.first.trim();
    return value.isEmpty ? null : value;
  }
}
