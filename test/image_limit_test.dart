import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/exception/eh_site_exception.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/pages/setting/eh/setting_eh_page.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/utils/eh_spider_parser.dart';

class _QuotaRequest extends Fake implements EHRequest {
  final reset = Completer<void>();
  final refresh = Completer<void>();
  int resets = 0;
  int queries = 0;

  @override
  Future<T> requestResetImageLimit<T>({HtmlParser<T>? parser}) async {
    resets++;
    await reset.future;
    return null as T;
  }

  @override
  Future<T> requestHomePage<T>({HtmlParser<T>? parser}) async {
    if (++queries > 1) {
      await refresh.future;
    }
    return (isDonator: true, currentConsumption: queries == 1 ? 100 : 0, totalLimit: 5000, resetCost: 10) as T;
  }

  @override
  Future<T> requestSettingPage<T>(HtmlParser<T> parser) => Completer<T>().future;

  @override
  Future<T> requestExchangePage<T>({HtmlParser<T>? parser}) async => <String, String>{} as T;

  @override
  Future<T> requestHathPage<T>({HtmlParser<T>? parser}) async => '0' as T;
}

class _SilentLog extends Fake implements LogService {
  @override
  void debug(Object msg, [bool withStack = false]) {}

  @override
  void error(Object msg, [Object? error, StackTrace? stackTrace]) {}
}

void main() {
  final title = find.text('imageLimits');
  final spinner = find.descendant(of: find.widgetWithText(ListTile, 'imageLimits'), matching: find.byType(CupertinoActivityIndicator));

  Future<_QuotaRequest> startReset(WidgetTester tester) async {
    final originalRequest = ehRequest;
    final originalLog = log;
    final memberId = userSetting.ipbMemberId.value;
    addTearDown(() {
      ehRequest = originalRequest;
      log = originalLog;
      userSetting.ipbMemberId.value = memberId;
      Get.reset();
    });
    final request = _QuotaRequest();
    ehRequest = request;
    log = _SilentLog();
    userSetting.ipbMemberId.value = 1;

    await tester.pumpWidget(const GetMaterialApp(home: SettingEHPage()));
    await tester.pump();
    expect(find.text('100 / 5000'), findsOneWidget);
    await tester.longPress(title);
    await tester.pump();
    expect(spinner, findsOneWidget);
    return request;
  }

  testWidgets('reset and refresh share one loading indicator and block duplicate requests', (tester) async {
    final request = await startReset(tester);
    await tester.tap(title);
    await tester.longPress(title);
    expect(request.queries, 1);
    expect(request.resets, 1);

    request.reset.complete();
    await tester.pump();
    expect(request.queries, 2);
    expect(spinner, findsOneWidget);
    await tester.longPress(title);
    expect(request.resets, 1);

    request.refresh.complete();
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(spinner, findsNothing);
    expect(find.text('0 / 5000'), findsOneWidget);
  });

  testWidgets('failed reset restores the previous quota without refreshing', (tester) async {
    final request = await startReset(tester);
    request.reset.completeError(EHSiteException(type: EHSiteExceptionType.internalError, message: 'Reset failed'));
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(spinner, findsNothing);
    expect(find.text('100 / 5000'), findsOneWidget);
    expect(request.queries, 1);
  });
}
