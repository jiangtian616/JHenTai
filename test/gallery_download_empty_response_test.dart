import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/database/dao/gallery_dao.dart';
import 'package:jhentai/src/database/dao/gallery_image_dao.dart';
import 'package:jhentai/src/database/database.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_service.dart';
import 'package:jhentai/src/service/isolate_service.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/path_service.dart';
import 'package:jhentai/src/setting/download_setting.dart';
import 'package:jhentai/src/setting/network_setting.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:system_network_proxy_platform_interface/system_network_proxy_platform_interface.dart';

// Two synthetic 1x1 PNGs with different pixels.
final _oldPng = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC');
final _newPng = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC');
const _gid = 1;
const _title = 'Synthetic gallery';
const _timeout = Duration(seconds: 5);

typedef _ImageResponse = ({String headers, List<int> body});

_ImageResponse _imageResponse(String status, String type, List<int> body, {bool withLength = true}) {
  final length = withLength ? 'Content-Length: ${body.length}\r\n' : '';
  return (headers: 'HTTP/1.1 $status\r\nContent-Type: $type\r\n${length}Connection: close\r\n\r\n', body: body);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final validPng = _imageResponse('200 OK', 'image/png', _newPng);

  for (final withLength in [true, false]) {
    test(withLength ? 'an empty response with Content-Length: 0 preserves the old page' : 'an empty response at EOF leaves no page', () async {
      final emptyPng = _imageResponse('200 OK', 'image/png', [], withLength: withLength);
      final oldPage = withLength ? _oldPng : null;
      await _downloadGallery([emptyPng, validPng], oldPage: oldPage, verify: (service, server, page) async {
        await _settle(service, server, 1);
        expect(await page.exists() ? await page.readAsBytes() : null, oldPage);
        await _expectProgress(service, DownloadStatus.paused);
        expect(page.parent.listSync().where((entry) => entry.path.endsWith('.part')), isEmpty);

        await service.resumeDownloadGalleryByGid(_gid);
        await _settle(service, server, 2);
        expect(server.imagePageRequests, 1);
        expect(await page.readAsBytes(), _newPng);
        await _expectProgress(service, DownloadStatus.downloaded);
        expect(page.parent.listSync().where((entry) => entry.path.endsWith('.part')), isEmpty);
      });
    });
  }

  test('403 and a known HTML error still refresh the URL before saving a PNG', () async {
    final forbidden = _imageResponse('403 Forbidden', 'text/plain', utf8.encode('Forbidden'));
    final invalidToken = _imageResponse('200 OK', 'text/html; charset=UTF-8', utf8.encode('<p>Invalid token</p>'));
    await _downloadGallery([forbidden, invalidToken, validPng], oldPage: _oldPng, verify: (service, server, page) async {
      await _settle(service, server, 3);
      expect(server.imagePageRequests, 3);
      expect(await page.readAsBytes(), _newPng);
      await _expectProgress(service, DownloadStatus.downloaded);
      expect(page.parent.listSync().where((entry) => entry.path.endsWith('.part')), isEmpty);
    });
  });
}

Future<void> _settle(GalleryDownloadService service, _GalleryServer server, int requestCount) async {
  await server.delivered[requestCount - 1].future.timeout(_timeout);
  await service.executor.join(withWaiting: true).timeout(_timeout);
  expect(service.executor.scheduledCount, 0);
  expect(server.imageRequests, requestCount);
}

Future<void> _expectProgress(GalleryDownloadService service, DownloadStatus status) async {
  final gallery = (await GalleryDao.selectGalleries()).single;
  final image = (await GalleryImageDao.selectImagesByGalleryId(_gid)).single;
  final info = service.galleryDownloadInfos[_gid]!;
  final progress = info.downloadProgress;
  final completed = status == DownloadStatus.downloaded;
  expect(gallery.downloadStatusIndex, status.index);
  expect(image.downloadStatusIndex, status.index);
  expect(info.coverImage?.downloadStatus, status);
  expect(progress.downloadStatus, status);
  expect(progress.curCount, completed ? 1 : 0);
  expect(progress.hasDownloaded.single, completed);
}

Future<void> _downloadGallery(
  List<_ImageResponse> replies, {
  required List<int>? oldPage,
  required Future<void> Function(GalleryDownloadService, _GalleryServer, File) verify,
}) async {
  final root = await Directory.systemTemp.createTemp('jhentai-empty-response-');
  final server = _GalleryServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), replies);
  final service = GalleryDownloadService();
  final originalDb = appDb;
  final originalPath = pathService;
  final originalDownload = downloadSetting;
  final originalNetwork = networkSetting;
  final originalRequest = ehRequest;
  final originalIsolates = isolateService;
  final originalLog = log;
  final originalHttp = HttpOverrides.current;
  final originalPaths = PathProviderPlatform.instance;
  final originalProxy = SystemNetworkProxyPlatform.instance;
  final originalDbWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;

  PathProviderPlatform.instance = _TestPaths(root.path);
  SystemNetworkProxyPlatform.instance = _NoSystemProxy();
  pathService = PathService()
    ..appDocDir = root
    ..tempDir = root;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  appDb = AppDb();
  downloadSetting = DownloadSetting()
    ..downloadPath = path.join(root.path, 'downloads').obs
    ..maximum.value = 20;
  networkSetting = NetworkSetting()..proxyType.value = JProxyType.direct;
  ehRequest = EHRequest();
  isolateService = _InlineIsolates();
  log = _TestLog();

  addTearDown(() async {
    await server.http.close(force: true);
    await appDb.close();
    await Get.delete<GalleryDownloadService>(force: true);
    appDb = originalDb;
    pathService = originalPath;
    downloadSetting = originalDownload;
    networkSetting = originalNetwork;
    ehRequest = originalRequest;
    isolateService = originalIsolates;
    log = originalLog;
    HttpOverrides.global = originalHttp;
    PathProviderPlatform.instance = originalPaths;
    SystemNetworkProxyPlatform.instance = originalProxy;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = originalDbWarning;
    await root.delete(recursive: true);
  });

  final page = File(path.join(downloadSetting.downloadPath.value, '$_gid - $_title', '0.png'));
  if (oldPage != null) {
    await page.parent.create(recursive: true);
    await page.writeAsBytes(oldPage);
  }

  await HttpOverrides.runWithHttpOverrides(() async {
    await ehRequest.doInitBean();
    await service.doInitBean();
    try {
      await service.downloadGallery(GalleryDownloadRequest(
        gid: _gid,
        token: 'synthetic0',
        title: _title,
        category: 'Manga',
        pageCount: 1,
        galleryUrl: '${server.origin}/gallery',
        publishTime: '2026-01-01 00:00:00',
        downloadOriginalImage: false,
        group: 'Test',
        tags: '',
      ));
      await verify(service, server, page);
    } finally {
      await service.pauseAllDownloadGallery();
      await service.executor.close().timeout(_timeout);
      // The gallery service writes its metadata on a 500 ms timer.
      await Future<void>.delayed(const Duration(milliseconds: 550));
    }
  }, _LoopbackHttp(server.http.port));
}

class _GalleryServer {
  final HttpServer http;
  final List<_ImageResponse> replies;
  final List<Completer<void>> delivered;
  int imageRequests = 0;
  int imagePageRequests = 0;

  _GalleryServer(this.http, this.replies) : delivered = List.generate(replies.length, (_) => Completer<void>()) {
    http.listen(_respond);
  }

  String get origin => 'http://127.0.0.1:${http.port}';

  Future<void> _respond(HttpRequest request) async {
    final response = request.response;
    switch (request.uri.path) {
      case '/gallery':
        response.headers.contentType = ContentType.html;
        response.write('''
<div id="gn">$_title</div><div id="gj"></div>
<div id="gd1"><div style="width:1px;height:1px;background:url($origin/page.png)"></div></div>
<div id="gdc"><div class="cs">Manga</div></div><div id="grt2"></div><div id="rating_image" class="ir"></div>
<div id="gd5"><p><a href="https://e-hentai.org/g/1/synthetic0/">Gallery</a></p><p></p><p></p></div>
<div id="gdd"><table>
  <tr><td></td><td class="gdt2">2026-01-01 00:00:00</td></tr><tr><td></td><td></td></tr><tr><td></td><td></td></tr>
  <tr><td></td><td>English</td></tr><tr><td></td><td class="gdt2">1 page</td></tr>
</table></div>
<div class="gtb"><div class="gpc">Showing 1 - 1 of 1 images</div></div>
<table class="ptt"><tr><td>prev</td><td class="ptds"><a>1</a></td><td>next</td></tr></table>
<div id="gdt"><div class="gdtm"><div><a href="$origin/image"></a></div></div></div>
''');
      case '/image':
        ++imagePageRequests;
        response.headers.contentType = ContentType.html;
        response.write('''
<img id="img" src="$origin/page.png" style="height:1px;width:1px">
<div id="i6"><div><a href="?f_shash=synthetic" id="first"></a></div></div>
<a id="loadfail" onclick="return nl('reload')"></a>
''');
      case '/page.png':
        final attempt = imageRequests++;
        final reply = attempt < replies.length ? replies[attempt] : replies.last;
        // Detach so the length-less response ends at EOF without Dart's auto framing.
        final socket = await response.detachSocket(writeHeaders: false);
        socket.write(reply.headers);
        socket.add(reply.body);
        await socket.close();
        if (attempt < delivered.length) {
          delivered[attempt].complete();
        }
        return;
      default:
        response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}

class _NoSystemProxy extends SystemNetworkProxyPlatform {
  @override
  Future<bool> getProxyEnable() async => false;
}

class _TestPaths extends PathProviderPlatform {
  final String temporaryPath;

  _TestPaths(this.temporaryPath);

  @override
  Future<String?> getTemporaryPath() async => temporaryPath;
}

class _LoopbackHttp extends HttpOverrides {
  final int port;

  _LoopbackHttp(this.port);

  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, _, __) {
      if (uri.host != '127.0.0.1' || uri.port != port) {
        throw StateError('Expected a request to the test server');
      }
      return Socket.startConnect(InternetAddress.loopbackIPv4, port);
    };
}

class _InlineIsolates extends IsolateService {
  @override
  Future<R> run<Q, R>(FutureOr<R> Function(Q) callback, Q message, {String? debugLabel}) async => callback(message);
}

class _TestLog extends LogService {
  @override
  void debug(Object msg, [bool withStack = false]) {}

  @override
  void info(Object msg, [bool withStack = false]) {}

  @override
  void trace(Object msg, [bool withStack = false]) {}

  @override
  void download(Object msg) {}

  @override
  void error(Object msg, [Object? error, StackTrace? stackTrace]) {}
}
