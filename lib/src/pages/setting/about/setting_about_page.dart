import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

class SettingAboutPage extends StatefulWidget {
  const SettingAboutPage({Key? key}) : super(key: key);

  @override
  _SettingAboutPageState createState() => _SettingAboutPageState();
}

class _SettingAboutPageState extends State<SettingAboutPage> {
  String appName = '';
  String packageName = '';
  String version = '';
  String buildNumber = '';
  String author = '酱天小禽兽(JTMonster)';
  String telegram = 'https://t.me/+PindoE9yvIpmOWI9';
  String gitRepo = 'https://github.com/jiangtian616/JHenTai';
  String helpPage = 'https://github.com/jiangtian616/JHenTai/wiki';

  @override
  void initState() {
    PackageInfo.fromPlatform().then((packageInfo) {
      if (!mounted) return;
      setState(() {
        appName = packageInfo.appName;
        packageName = packageInfo.packageName;
        version = packageInfo.version;
        buildNumber = packageInfo.buildNumber;
      });
    });
    super.initState();
  }

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'JHenTai',
        buildRows: (_) => NativeMenuRows()
          ..item('version', subtitle: displayVersion)
          ..item('author', subtitle: author)
          ..item('github',
              title: 'Github', subtitle: gitRepo, action: () => _open(gitRepo))
          ..item('telegram',
              title: 'Telegram(Chinese Mainly)',
              subtitle: '${'telegramHint'.tr}\n$telegram',
              action: () => _open(telegram))
          ..item('Q&A', subtitle: helpPage, action: () => _open(helpPage)),
        fallback: _flutterSettings,
      );

  String get displayVersion => version.isEmpty
      ? '1.0.0'
      : version + (buildNumber.isEmpty ? '' : '+$buildNumber');

  void _open(String url) =>
      launchUrlString(url, mode: LaunchMode.externalApplication);

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: const Text('JHenTai')),
      body: ListView(
        padding: const EdgeInsets.only(top: 16),
        children: [
          const NativeHeaderBoxInset(),
          ListTile(title: Text('version'.tr), subtitle: Text(displayVersion)),
          ListTile(title: Text('author'.tr), subtitle: SelectableText(author)),
          ListTile(
            title: const Text('Github'),
            subtitle: SelectableText(gitRepo),
            onTap: () =>
                launchUrlString(gitRepo, mode: LaunchMode.externalApplication),
          ),
          ListTile(
            title: const Text('Telegram(Chinese Mainly)'),
            subtitle: Text('telegramHint'.tr + '\n' + telegram),
            onTap: () =>
                launchUrlString(telegram, mode: LaunchMode.externalApplication),
          ),
          ListTile(
            title: Text('Q&A'.tr),
            subtitle: SelectableText(helpPage),
            onTap: () =>
                launchUrlString(helpPage, mode: LaunchMode.externalApplication),
          ),
          const NativeSettingsFooter(),
        ],
      ).withListTileTheme(context),
    );
  }
}
