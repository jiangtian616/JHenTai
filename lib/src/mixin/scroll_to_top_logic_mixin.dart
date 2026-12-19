import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/mixin/scroll_to_top_state_mixin.dart';

import '../setting/preference_setting.dart';

bool scrollToTopPrefersVisible({required bool movingTowardTop}) => switch (preferenceSetting.hideScroll2TopButton.value) {
      Scroll2TopButtonModeEnum.never => true,
      Scroll2TopButtonModeEnum.always => false,
      Scroll2TopButtonModeEnum.scrollDown => movingTowardTop,
      Scroll2TopButtonModeEnum.scrollUp => !movingTowardTop,
    };

mixin Scroll2TopLogicMixin on GetxController {
  final String scroll2TopButtonId = 'scroll2TopButtonId';

  Worker? scroll2TopSettingWorker;

  Scroll2TopStateMixin get scroll2TopState;

  bool get shouldDisplayFAB => scrollToTopPrefersVisible(movingTowardTop: scroll2TopState.isScrollingDown);

  @override
  void onInit() {
    super.onInit();
    scroll2TopSettingWorker = ever(preferenceSetting.hideScroll2TopButton, (_) => updateSafely([scroll2TopButtonId]));
  }

  @override
  void onClose() {
    super.dispose();
    scroll2TopState.scrollController.dispose();
    scroll2TopSettingWorker?.dispose();
  }

  void jump2Top() {
    if (scroll2TopState.scrollController.hasClients) {
      scroll2TopState.scrollController.jumpTo(0);
    }
  }

  void scroll2Top() {
    if (scroll2TopState.scrollController.hasClients) {
      scroll2TopState.scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.ease,
      );
    }
  }

  bool onUserScroll(UserScrollNotification notification) {
    if (notification.direction != ScrollDirection.idle) {
      updateScrollDirection(movingTowardTop: notification.direction == ScrollDirection.forward);
    }
    return false;
  }

  void updateScrollDirection({required bool movingTowardTop}) {
    final oldValue = scroll2TopState.isScrollingDown;
    scroll2TopState.isScrollingDown = movingTowardTop;

    // if always or never show FAB, we don't need to update
    if (preferenceSetting.hideScroll2TopButton.value == Scroll2TopButtonModeEnum.never ||
        preferenceSetting.hideScroll2TopButton.value == Scroll2TopButtonModeEnum.always) {
      return;
    }

    // update only when scroll direction changed, toggle FAB.
    if (oldValue != scroll2TopState.isScrollingDown) {
      updateSafely([scroll2TopButtonId]);
    }

  }
}
