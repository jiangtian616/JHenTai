import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/service/local_config_service.dart';
import 'package:jhentai/src/service/windows_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('macOS window startup keeps the native title bar and system background', () async {
    const window = MethodChannel('window_manager');
    const screen = MethodChannel('screen_retriever');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final originalConfig = localConfigService;
    final focused = Completer<void>();
    final backgroundChanges = <Object?>[];
    Object? titleBarStyle;

    addTearDown(() {
      localConfigService = originalConfig;
      messenger.setMockMethodCallHandler(window, null);
      messenger.setMockMethodCallHandler(screen, null);
    });
    localConfigService = _EmptyWindowConfig();
    messenger.setMockMethodCallHandler(window, (call) async {
      switch (call.method) {
        case 'isFullScreen':
        case 'isMaximized':
        case 'isMinimized':
          return false;
        case 'getBounds':
          return {'x': 0.0, 'y': 0.0, 'width': 800.0, 'height': 600.0};
        case 'setBackgroundColor':
          backgroundChanges.add(call.arguments);
        case 'setTitleBarStyle':
          titleBarStyle = call.arguments;
        case 'focus':
          focused.complete();
      }
      return null;
    });
    messenger.setMockMethodCallHandler(screen, (call) async {
      switch (call.method) {
        case 'getPrimaryDisplay':
          return {
            'id': 1,
            'size': {'width': 1280.0, 'height': 800.0},
          };
        case 'getAllDisplays':
          return {'displays': []};
        case 'getCursorScreenPoint':
          return {'x': 0.0, 'y': 0.0};
      }
      throw MissingPluginException(call.method);
    });

    await WindowService().doInitBean();
    await focused.future;

    expect(titleBarStyle, containsPair('titleBarStyle', 'normal'));
    expect(titleBarStyle, containsPair('windowButtonVisibility', true));
    expect(backgroundChanges, isEmpty);
  }, skip: !Platform.isMacOS);
}

class _EmptyWindowConfig extends LocalConfigService {
  @override
  Future<String?> read({required ConfigEnum configKey, String subConfigKey = LocalConfigService.defaultSubConfigKey}) async => null;
}
