import 'package:collection/collection.dart' show IterableExtension;
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/utils/toast_util.dart';

import '../widget/eh_search_config_dialog.dart';
import 'jh_service.dart';
import 'log.dart';

QuickSearchService quickSearchService = QuickSearchService();

class QuickSearchService extends GetxController with JHLifeCircleBeanWithConfigStorage implements JHLifeCircleBean {
  LinkedHashMap<String, SearchConfig> quickSearchConfigs = LinkedHashMap();

  final ScrollController drawerScrollController = _PersistentScrollController();

  @override
  ConfigEnum get configEnum => ConfigEnum.quickSearch;

  @override
  void applyBeanConfig(String configString) {
    Map map = jsonDecode(configString);

    quickSearchConfigs = LinkedHashMap.from(map.map((key, value) => MapEntry(key, SearchConfig.fromJson(value))));
  }

  @override
  String toConfigString() {
    return jsonEncode(quickSearchConfigs);
  }

  @override
  Future<void> doInitBean() async {
    Get.put(this, permanent: true);
  }

  @override
  void doAfterBeanReady() {}

  Future<void> addQuickSearch(String name, SearchConfig searchConfig) async {
    final error = await saveQuickSearch(name, searchConfig);
    toast(error ?? 'saveSuccess'.tr, isShort: error == null);
  }

  Future<String?> saveQuickSearch(String name, SearchConfig config, {String? previousName}) async {
    if (name.trim().isEmpty) return 'pleaseInputValidName'.tr;
    if (name != previousName && quickSearchConfigs.containsKey(name)) {
      return 'sameNameExists'.tr;
    }

    if (previousName == null) {
      final duplicate = quickSearchConfigs.entries.firstWhereOrNull(
        (entry) => mapEquals(entry.value.toQueryParameters(), config.toQueryParameters()),
      );
      if (duplicate != null) return '${'sameConfigExists'.tr}: ${duplicate.key}';
      quickSearchConfigs[name] = config;
    } else {
      if (!quickSearchConfigs.containsKey(previousName)) return 'noData'.tr;
      quickSearchConfigs = LinkedHashMap.fromEntries(
        quickSearchConfigs.entries.map((entry) => entry.key == previousName ? MapEntry(name, config) : entry),
      );
    }

    await saveBeanConfig();
    updateSafely();
    return null;
  }

  Future<void> removeQuickSearch(String name) async {
    log.info('Remove quick search: $name');

    quickSearchConfigs.remove(name);
    await saveBeanConfig();
    update();
  }

  Future<void> reOrderQuickSearch(int oldIndex, int newIndex) async {
    log.info('reOrder quick search, oldIndex:$oldIndex, newIndex:$newIndex');

    List<MapEntry<String, SearchConfig>> entries = quickSearchConfigs.entries.toList();
    final MapEntry<String, SearchConfig> item = entries.removeAt(oldIndex);
    entries.insert(newIndex, item);

    quickSearchConfigs = LinkedHashMap.fromEntries(entries);
    await saveBeanConfig();
    updateSafely();
  }

  Future<void> handleUpdateQuickSearch(MapEntry<String, SearchConfig> oldConfig) async {
    Map<String, dynamic>? result = await Get.dialog(
      EHSearchConfigDialog(
        type: EHSearchConfigDialogType.update,
        quickSearchName: oldConfig.key,
        searchConfig: oldConfig.value,
      ),
    );

    if (result == null) {
      return;
    }

    final error = await saveQuickSearch(
      result['quickSearchName'],
      result['searchConfig'],
      previousName: oldConfig.key,
    );
    toast(error ?? 'updateSuccess'.tr);
  }
}

/// 在 attach 时自动跳回上次记录的偏移量，解决 Drawer 卸载重挂后位置丢失的问题
class _PersistentScrollController extends ScrollController {
  double _savedOffset = 0.0;

  _PersistentScrollController() : super(keepScrollOffset: false) {
    addListener(_onScroll);
  }

  void _onScroll() {
    if (hasClients) {
      _savedOffset = offset;
    }
  }

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    if (_savedOffset > 0.0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (hasClients && position.hasContentDimensions) {
          final double target = _savedOffset.clamp(position.minScrollExtent, position.maxScrollExtent);
          if ((position.pixels - target).abs() > 0.5) {
            position.jumpTo(target);
          }
        }
      });
    }
  }

  @override
  void dispose() {
    removeListener(_onScroll);
    super.dispose();
  }
}
