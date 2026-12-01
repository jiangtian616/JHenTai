import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/service/archive_download_service.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_service.dart';
import 'package:jhentai/src/service/local_gallery_service.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/path_service.dart';
import 'package:jhentai/src/setting/download_setting.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';
import 'package:path/path.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'startup keeps sibling galleries when a child directory cannot be listed',
    () async {
      final temp = await Directory.systemTemp.createTemp('jhentai-local-gallery-');
      final root = join(temp.path, 'Library');
      final group2 = join(root, 'Group 2');
      final group10 = join(root, 'Group 10');
      final blocked = Directory(join(group2, 'Unreadable'));
      addTearDown(() async {
        if (await blocked.exists()) {
          await _chmod('700', blocked);
        }
        await temp.delete(recursive: true);
      });

      await _createGallery(join(group10, 'Gallery 1'));
      await _createGallery(join(group2, 'Gallery 10'));
      await _createGallery(join(group2, 'Gallery 2'));
      final managedGallery = join(group2, 'Managed gallery');
      final managedArchive = join(group2, 'Managed archive');
      await _createGallery(join(managedGallery, 'Nested gallery'));
      await File(join(managedGallery, GalleryDownloadService.metadataFileName)).create();
      await _createGallery(join(managedArchive, 'Nested archive'));
      await File(join(managedArchive, ArchiveDownloadService.metadataFileName)).create();
      final blockedImage = await _createGallery(blocked.path);

      // Keep search permission so metadata lookups succeed before the listing fails.
      await _chmod('100', blocked);
      expect((await blocked.stat()).modeString(), '--x------');
      expect(await blockedImage.exists(), isTrue);
      final permissionDenied = isA<FileSystemException>().having((error) => error.osError?.errorCode, 'errno', 13);
      try {
        await blocked.list().drain<void>();
        markTestSkipped('The runner can list a directory with no read permission.');
        return;
      } on FileSystemException catch (error) {
        expect(error, permissionDenied);
      }

      final originalPathService = pathService;
      final originalDownloadSetting = downloadSetting;
      final originalLog = log;
      addTearDown(() {
        Get.reset();
        pathService = originalPathService;
        downloadSetting = originalDownloadSetting;
        log = originalLog;
      });

      final scanLog = _ScanLog();
      pathService = PathService()..appDocDir = temp;
      downloadSetting = DownloadSetting()..extraGalleryScanPath = <String>[root].obs;
      log = scanLog;

      final service = LocalGalleryService();
      await service.initBean().timeout(const Duration(seconds: 5));

      expect(service.loadingState, LoadingState.success);
      expect(service.rootDirectories, [root]);
      expect(service.path2SubDir[root], [group2, group10]);
      expect(service.allGalleries.map((gallery) => gallery.title), ['Gallery 1', 'Gallery 2', 'Gallery 10']);
      expect(service.path2GalleryDir[group2]?.map((gallery) => gallery.title), ['Gallery 2', 'Gallery 10']);
      expect(scanLog.errors, hasLength(1));
      final (message, error) = scanLog.errors.single;
      expect(message, contains(blocked.path));
      expect(error, permissionDenied);
    },
    skip: !Platform.isMacOS && !Platform.isLinux,
  );
}

Future<File> _createGallery(String path) => File(join(path, '01.jpg')).create(recursive: true);

Future<void> _chmod(String mode, Directory directory) async {
  final result = await Process.run('chmod', [mode, directory.path]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

class _ScanLog extends LogService {
  final errors = <(Object, Object?)>[];

  @override
  void debug(Object msg, [bool withStack = false]) {}

  @override
  void info(Object msg, [bool withStack = false]) {}

  @override
  void error(Object msg, [Object? error, StackTrace? stackTrace]) {
    errors.add((msg, error));
  }
}
