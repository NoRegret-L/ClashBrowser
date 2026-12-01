import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const harmonyReleasePage = 'https://github.com/NoRegret-L/ClashBrowser/releases';
const harmonyPublicHap = '$harmonyReleasePage/download/ohos-device-test/clashbrowser-unsigned.hap';
const _builtLink = String.fromEnvironment('CLASHBROWSER_OHOS_UPDATE_URL');
const _channel = MethodChannel('clashbrowser/storage/v1');

bool get isHarmonyUpdatePlatform =>
    Platform.operatingSystem == 'ohos' || Platform.operatingSystem == 'harmonyos';

bool isAllowedHarmonyUpdateLink(String url) =>
    url == harmonyReleasePage ||
    url == harmonyPublicHap ||
    RegExp(r'^https://github\.com/NoRegret-L/ClashBrowser/releases/download/untagged-[a-f0-9]+/clashbrowser-unsigned\.hap$').hasMatch(url);

String harmonyUpdateLink([String configured = _builtLink]) =>
    isAllowedHarmonyUpdateLink(configured) && configured != harmonyReleasePage
        ? configured : harmonyPublicHap;

Future<void> showHarmonyUpdate(BuildContext context) async {
  final link = harmonyUpdateLink();
  await showDialog<void>(context: context, builder: (dialog) {
    Future<void> open(String url) async {
      try {
        if (await _channel.invokeMethod<bool>('openUpdateLink', url) == true) return;
      } catch (_) {
        // Keep the copy option available if the system has no link handler.
      }
      if (dialog.mounted) {
        ScaffoldMessenger.of(dialog).showSnackBar(
          const SnackBar(content: Text('无法打开系统浏览器，请复制链接手动打开。')));
      }
    }
    return AlertDialog(
      title: const Text('HarmonyOS 应用更新'),
      content: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('CI 生成的无签名 HAP 测试包。草稿仅仓库授权账号可访问；公开发布前需要安全和许可证审查。'),
          const SizedBox(height: 8),
          SelectableText(link),
          const SizedBox(height: 8),
          const Text('由你主动打开系统浏览器下载，不经过应用内代理。不自动安装。请核对 Releases 中的 SHA256SUMS。'),
          TextButton(onPressed: () => open(link), child: const Text('打开 HAP 下载链接')),
          TextButton(onPressed: () => open(harmonyReleasePage), child: const Text('打开 GitHub Releases')),
          TextButton(onPressed: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (dialog.mounted) {
              ScaffoldMessenger.of(dialog).showSnackBar(
                const SnackBar(content: Text('已复制 HAP 链接')));
            }
          }, child: const Text('复制 HAP 链接')),
        ],
      )),
      actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('关闭'))],
    );
  });
}
