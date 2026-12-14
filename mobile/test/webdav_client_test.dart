import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/webdav.dart';

void main() {
  late HttpServer server;
  late List<String> requests;
  late List<String> conditionalRequests;
  late List<int> putLengths;
  String? stored;
  bool folderExists = true;
  bool missingFolderGet = false;
  bool ignoreRange = false;
  String? etag;
  String? putEtag;
  int? getStatus;
  int? putStatus;

  setUp(() async {
    requests = <String>[];
    conditionalRequests = <String>[];
    putLengths = <int>[];
    stored = null;
    folderExists = true;
    missingFolderGet = false;
    ignoreRange = false;
    etag = null;
    putEtag = null;
    getStatus = null;
    putStatus = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest request) async {
      requests.add('${request.method} ${request.uri.path}');
      final String? auth =
          request.headers.value(HttpHeaders.authorizationHeader);
      if (auth != 'Basic ${base64Encode(utf8.encode('me:pass'))}') {
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
        return;
      }
      switch (request.method) {
        case 'GET':
          if (request.headers.value('If-None-Match') != null ||
              request.headers.value('If-Modified-Since') != null) {
            // 坚果云对条件请求一律 403；测试里也确保客户端不再发这些头。
            conditionalRequests.add(request.method);
            request.response.statusCode = HttpStatus.forbidden;
          } else if (getStatus != null) {
            request.response.statusCode = getStatus!;
          } else if (stored == null) {
            request.response.statusCode =
                missingFolderGet ? HttpStatus.conflict : HttpStatus.notFound;
          } else if (request.headers.value('Range') != null && !ignoreRange) {
            final List<int> bytes = utf8.encode(stored!);
            request.response.statusCode = HttpStatus.partialContent;
            if (etag != null) {
              request.response.headers.set('ETag', etag!);
            }
            request.response.headers
                .set('Content-Range', 'bytes 0-0/${bytes.length}');
            final List<int> first =
                bytes.isEmpty ? <int>[] : bytes.sublist(0, 1);
            request.response.contentLength = first.length;
            request.response.add(first);
          } else {
            // 未带 Range，或服务端忽略 Range：回完整内容。
            if (etag != null) {
              request.response.headers.set('ETag', etag!);
            }
            request.response.contentLength = utf8.encode(stored!).length;
            request.response.write(stored);
          }
        case 'PUT':
          if (putStatus != null) {
            request.response.statusCode = putStatus!;
          } else if (!folderExists) {
            request.response.statusCode = HttpStatus.conflict;
          } else {
            putLengths.add(request.headers.contentLength);
            stored = await utf8.decodeStream(request);
            if (putEtag != null) {
              request.response.headers.set('ETag', putEtag!);
            }
            request.response.statusCode = HttpStatus.created;
          }
        case 'MKCOL':
          folderExists = true;
          request.response.statusCode = HttpStatus.created;
        default:
          request.response.statusCode = HttpStatus.methodNotAllowed;
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  WebDavClient client({String password = 'pass'}) {
    return WebDavClient(
      baseUrl: 'http://127.0.0.1:${server.port}/dav',
      user: 'me',
      password: password,
      folder: '/qingxu/',
      timeout: const Duration(seconds: 5),
    );
  }

  test('GET 404 视为远端无文件', () async {
    final WebDavClient dav = client();
    expect(await dav.fetch(), isNull);
    expect(requests.single, 'GET /dav/qingxu/qingxu-sync.json');
    dav.close();
  });

  test('GET 409（目录不存在）也视为远端无文件', () async {
    missingFolderGet = true;
    final WebDavClient dav = client();
    expect(await dav.fetch(), isNull);
    expect(requests.single, 'GET /dav/qingxu/qingxu-sync.json');
    dav.close();
  });

  test('GET 返回远端内容', () async {
    stored = '{"version":1}';
    final WebDavClient dav = client();
    expect(await dav.fetch(), '{"version":1}');
    dav.close();
  });

  test('账号或密码错误抛 unauthorized', () async {
    final WebDavClient dav = client(password: 'wrong');
    await expectLater(
      dav.fetch(),
      throwsA(
        isA<WebDavException>().having(
          (WebDavException e) => e.failure,
          'failure',
          WebDavFailure.unauthorized,
        ),
      ),
    );
    dav.close();
  });

  test('目录不存在时先 MKCOL 再重试上传', () async {
    folderExists = false;
    final WebDavClient dav = client();

    await dav.upload('payload');

    expect(stored, 'payload');
    expect(requests.first, 'PUT /dav/qingxu/qingxu-sync.json');
    expect(requests.contains('MKCOL /dav/qingxu/'), isTrue);
    expect(
      requests.where((String r) => r.startsWith('PUT')).length,
      2,
    );
    // 第二次 PUT 没有回 ETag，补一次 1 字节 Range 探针取校验信息。
    expect(requests.last, 'GET /dav/qingxu/qingxu-sync.json');
    expect(dav.validators?.etag, isNull);
    dav.close();
  });

  test('上传用 PUT 响应的 ETag 更新缓存，不再发探针', () async {
    putEtag = '"uploaded"';
    final WebDavClient dav = client();

    await dav.upload('payload');

    expect(dav.validators?.etag, '"uploaded"');
    expect(
      requests.where((String r) => r.startsWith('GET')),
      isEmpty,
      reason: 'PUT 已回 ETag，不需要再探测',
    );
    dav.close();
  });

  test('上传显式带 Content-Length，不使用 chunked', () async {
    final WebDavClient dav = client();

    await dav.upload('payload-中文');

    expect(stored, 'payload-中文');
    expect(putLengths.single, utf8.encode('payload-中文').length);
    dav.close();
  });

  test('206 探针 ETag 一致时返回 notModified，不下载正文', () async {
    stored = '{"version":1}';
    etag = '"v1"';
    final WebDavClient dav = client();

    final WebDavFetch first = await dav.fetchConditional(null);
    expect(first.body, '{"version":1}');
    expect(dav.validators?.etag, '"v1"');
    expect(
      dav.validators?.length,
      utf8.encode(stored!).length,
      reason: '总长应取自 Content-Range，而不是 206 的 1 字节 body',
    );

    final int before = requests.length;
    final WebDavFetch second = await dav.fetchConditional(dav.validators);
    expect(second.notModified, isTrue);
    expect(second.body, isNull);
    expect(requests.sublist(before), <String>[
      'GET /dav/qingxu/qingxu-sync.json',
    ], reason: '只有一次 1 字节 Range 探针');
    expect(conditionalRequests, isEmpty, reason: '不再发条件请求头');
    dav.close();
  });

  test('206 探针 ETag 不同时完整拉取', () async {
    stored = '{"version":2}';
    etag = '"v2"';
    final WebDavClient dav = client();

    final WebDavFetch result = await dav.fetchConditional(
      const RemoteValidators(etag: '"v1"'),
    );

    expect(result.notModified, isFalse);
    expect(result.body, stored);
    expect(requests, <String>[
      'GET /dav/qingxu/qingxu-sync.json',
      'GET /dav/qingxu/qingxu-sync.json',
    ], reason: '探针后必须完整 GET');
    dav.close();
  });

  test('206 没有 ETag 时不存只有长度的元信息，改标记不支持校验', () async {
    stored = '{"version":1}';
    etag = null;
    final WebDavClient dav = client();

    await dav.fetchConditional(null);

    expect(dav.validators, isNull, reason: '只有长度不能当成校验信息');
    expect(dav.validationUnsupported, isTrue);
    dav.close();
  });

  test('服务端忽略 Range 回 200 时按完整内容处理', () async {
    stored = '{"version":1}';
    etag = '"v1"';
    ignoreRange = true;
    final WebDavClient dav = client();

    final WebDavFetch result = await dav.fetchConditional(
      const RemoteValidators(etag: '"v1"'),
    );

    expect(
      result.notModified,
      isFalse,
      reason: '200 说明没按 Range 返回，不能当成「远端无变化」',
    );
    expect(result.body, stored);
    expect(requests, <String>[
      'GET /dav/qingxu/qingxu-sync.json',
    ], reason: '200 已带完整正文，不再多发一次 GET');
    dav.close();
  });

  test('探针返回 403 归类为 unauthorized，不误判为未变化', () async {
    stored = '{"version":1}';
    etag = '"v1"';
    getStatus = HttpStatus.forbidden;
    final WebDavClient dav = client();

    await expectLater(
      dav.fetchConditional(const RemoteValidators(etag: '"v1"')),
      throwsA(
        isA<WebDavException>().having(
          (WebDavException e) => e.failure,
          'failure',
          WebDavFailure.unauthorized,
        ),
      ),
    );
    expect(requests, <String>['GET /dav/qingxu/qingxu-sync.json']);
    expect(conditionalRequests, isEmpty);
    dav.close();
  });

  test('上传返回 507 归类为 quota', () async {
    putStatus = HttpStatus.insufficientStorage;
    final WebDavClient dav = client();

    await expectLater(
      dav.upload('payload'),
      throwsA(
        isA<WebDavException>().having(
          (WebDavException e) => e.failure,
          'failure',
          WebDavFailure.quota,
        ),
      ),
    );
    dav.close();
  });

  test('连接失败归类为 network', () async {    final WebDavClient dav = WebDavClient(
      baseUrl: 'http://127.0.0.1:1/dav',
      user: 'me',
      password: 'pass',
      timeout: const Duration(seconds: 2),
    );
    await expectLater(
      dav.fetch(),
      throwsA(
        isA<WebDavException>().having(
          (WebDavException e) => e.failure,
          'failure',
          WebDavFailure.network,
        ),
      ),
    );
    dav.close();
  });
}
