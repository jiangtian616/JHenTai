import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';

FToast _fToast = FToast();

void initToast(BuildContext context) {
  _fToast.init(context);
}

void toast(String msg, {bool isCenter = true, bool isShort = true}) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      final handled = await const MethodChannel('jhentai/native_browse').invokeMethod<bool>('showToast', {
        'text': msg,
        'center': isCenter,
        'short': isShort,
      });
      if (handled == true) return;
    } on MissingPluginException {
      // No native browse layer on this device.
    } on PlatformException {
      // Fall through to the standard Flutter overlay.
    }
  }
  if (_fToast.context == null) {
    return;
  }

  Widget toast = Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(25.0),
      color: UIConfig.toastBackGroundColor(Get.context!),
    ),
    child: Text(msg, style: TextStyle(color: UIConfig.toastTextColor(Get.context!))),
  );

  _fToast.removeCustomToast();
  _fToast.showToast(
    child: toast,
    toastDuration: Duration(seconds: isShort ? 1 : 2),
    positionedToastBuilder: (context, child) {
      if (isCenter) {
        return Positioned(
          top: 50,
          bottom: 50,
          left: 24,
          right: 24,
          child: child,
        );
      }
      return Positioned(
        bottom: 150.0,
        left: 24.0,
        right: 24.0,
        child: child,
      );
    },
  );
}
