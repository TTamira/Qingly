import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu_mobile/core/webdav.dart';

void main() {
  late HttpServer server;
  late List<String> requests;
  late List<int> putLengths;
  String? stored;
  bool folderExists = true;
  bool missingFolderGet = false;

  setUp(() async {
    requests = <String>[];
    putLengths = <int>[];
    stored = null;
    folderExists = true;
    missingFolderGet = false;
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
          if (stored == null) {
            request.response.statusCode =
                missingFolderGet ? HttpStatus.conflict : HttpStatus.notFound;
          } else {
            request.response.write(stored);
          }
        case 'PUT':
          if (!folderExists) {
            request.response.statusCode = HttpStatus.conflict;
          } else {
            putLengths.add(request.headers.contentLength);
            stored = await utf8.decodeStream(request);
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
    expect(requests.last, 'PUT /dav/qingxu/qingxu-sync.json');
    dav.close();
  });

  test('上传显式带 Content-Length，不使用 chunked', () async {
    final WebDavClient dav = client();

    await dav.upload('payload-中文');

    expect(stored, 'payload-中文');
    expect(putLengths.single, utf8.encode('payload-中文').length);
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
