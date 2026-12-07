import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/mixin/scroll_to_top_state_mixin.dart';
import 'package:jhentai/src/model/tag_set.dart';
import 'package:jhentai/src/service/local_tag_service.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

class TagSetsState with Scroll2TopStateMixin {
  int currentTagSetNo = 1;

  List<({int number, String name})> onlineTagSets = [];
  List<WatchedTag> tags = <WatchedTag>[];

  bool get isLocalTagSet => currentTagSetNo == LocalTagService.localTagSetNo;

  List<({int number, String name})> get tagSets => [
        ...onlineTagSets,
        (number: LocalTagService.localTagSetNo, name: 'localTagSet'.tr),
      ];

  late bool currentTagSetEnable;
  Color? currentTagSetBackgroundColor;
  late String apikey;

  LoadingState loadingState = LoadingState.idle;
  LoadingState updateTagSetState = LoadingState.idle;
  LoadingState updateTagState = LoadingState.idle;

  final TextEditingController searchController = TextEditingController();
  bool searchMode = false;
  String searchKeyword = '';
}
