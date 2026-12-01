import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const harmonyReleasePage = 'https://github.com/NoRegret-L/ClashBrowser/releases';
const harmonyPublicHap = '$harmonyReleasePage/latest/download/clashbrowser-unsigned.hap';
const harmonyLatestReleaseApi =
    'https://api.github.com/repos/NoRegret-L/ClashBrowser/releases/latest';
const appVersion = String.fromEnvironment('CLASHBROWSER_VERSION', defaultValue: 'development');
const _channel = MethodChannel('clashbrowser/storage/v1');

bool get isHarmonyUpdatePlatform =>
    Platform.operatingSystem == 'ohos' || Platform.operatingSystem == 'harmonyos';

String? harmonyTvvUrlForLocation(String location) {
  final uri = Uri.tryParse(location);
  if (uri == null || uri.scheme != 'https' ||
      uri.host != 'release-assets.githubusercontent.com' ||
      uri.userInfo.isNotEmpty || uri.hasFragment || !uri.hasQuery ||
      !uri.path.startsWith('/github-production-release-asset/')) {
    return null;
  }
  return 'https://tvv.tw/' + uri.toString();
}

bool isAllowedHarmonyUpdateLink(String url) {
  if (url == harmonyReleasePage || url == harmonyPublicHap) return true;
  final uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'https' && uri.host == 'tvv.tw' &&
      uri.userInfo.isEmpty && !uri.hasFragment && uri.hasQuery &&
      uri.path.startsWith(
          '/https://release-assets.githubusercontent.com/github-production-release-asset/');
}

String harmonyUpdateLink() => harmonyPublicHap;

class HarmonyUpdateTarget {
  const HarmonyUpdateTarget({
    required this.officialUrl,
    required this.acceleratedUrl,
    this.sha256,
  });

  final String officialUrl;
  final String acceleratedUrl;
  final String? sha256;
}

/// Resolve the latest public, non-draft Release asset on demand. GitHub's
/// signed release-assets URL is short-lived, so it is never cached or stored.
Future<HarmonyUpdateTarget> resolveHarmonyUpdateTarget({HttpClient? client}) async {
  final http = client ?? HttpClient();
  http.findProxy = (_) => 'DIRECT';
  http.connectionTimeout = const Duration(seconds: 20);
  try {
    final apiRequest = await http.getUrl(Uri.parse(harmonyLatestReleaseApi));
    apiRequest.followRedirects = false;
    apiRequest.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    apiRequest.headers.set(HttpHeaders.userAgentHeader, 'ClashBrowser-Updater');
    final apiResponse = await apiRequest.close().timeout(const Duration(seconds: 20));
    if (apiResponse.statusCode != HttpStatus.ok ||
        apiResponse.contentLength > 1024 * 1024) {
      throw const FormatException('Latest release metadata unavailable');
    }
    final raw = await apiResponse.transform(utf8.decoder).join()
        .timeout(const Duration(seconds: 20));
    final release = jsonDecode(raw) as Map<String, dynamic>;
    if (release['draft'] != false || release['prerelease'] != false) {
      throw const FormatException('Latest release is not official');
    }
    final assets = release['assets'];
    if (assets is! List) {
      throw const FormatException('Release assets unavailable');
    }
    Map<String, dynamic>? hap;
    for (final item in assets) {
      if (item is Map && item['name'] == 'clashbrowser-unsigned.hap' &&
          item['state'] == 'uploaded') {
        hap = Map<String, dynamic>.from(item);
        break;
      }
    }
    if (hap == null) throw const FormatException('Unsigned HAP is missing');

    final official = Uri.tryParse(hap['browser_download_url'] as String? ?? '');
    if (official == null || official.scheme != 'https' ||
        official.host != 'github.com' || official.userInfo.isNotEmpty ||
        official.hasFragment ||
        !official.path.startsWith('/NoRegret-L/ClashBrowser/releases/download/') ||
        !official.path.endsWith('/clashbrowser-unsigned.hap')) {
      throw const FormatException('Unexpected HAP download address');
    }

    final assetRequest = await http.getUrl(official);
    assetRequest.followRedirects = false;
    assetRequest.headers.set(HttpHeaders.userAgentHeader, 'ClashBrowser-Updater');
    final assetResponse = await assetRequest.close().timeout(const Duration(seconds: 20));
    if (assetResponse.statusCode != HttpStatus.found) {
      throw const FormatException('GitHub did not return a signed asset redirect');
    }
    final location = assetResponse.headers.value(HttpHeaders.locationHeader);
    if (location == null) throw const FormatException('Signed asset address missing');
    final signed = official.resolve(location);
    final accelerated = harmonyTvvUrlForLocation(signed.toString());
    if (accelerated == null) {
      throw const FormatException('Unexpected signed asset host');
    }

    final rawDigest = hap['digest'];
    final digest = rawDigest is String &&
            RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(rawDigest)
        ? rawDigest
        : null;
    return HarmonyUpdateTarget(
      officialUrl: official.toString(),
      acceleratedUrl: accelerated,
      sha256: digest,
    );
  } finally {
    if (client == null) http.close(force: true);
  }
}

Future<void> showHarmonyUpdate(BuildContext context) async {
  String? acceleratedLink;
  String? digest;
  String? resolveError;
  bool resolving = false;
  await showDialog<void>(context: context, builder: (dialog) {
    Future<void> open(String url) async {
      try {
        if (await _channel.invokeMethod<bool>('openUpdateLink', url) == true) return;
      } catch (_) {
        // Keep the copy option available if the system has no link handler.
      }
      if (dialog.mounted) {
        ScaffoldMessenger.of(dialog).showSnackBar(
          const SnackBar(content: Text('无法打开下载链接，请复制后手动打开。')));
      }
    }

    return StatefulBuilder(builder: (dialog, setDialogState) {
      Future<void> resolve() async {
        setDialogState(() {
          resolving = true;
          resolveError = null;
        });
        try {
          final target = await resolveHarmonyUpdateTarget();
          if (!dialog.mounted) return;
          setDialogState(() {
            acceleratedLink = target.acceleratedUrl;
            digest = target.sha256;
          });
        } catch (_) {
          if (dialog.mounted) {
            setDialogState(() => resolveError =
                '获取加速地址失败；可以使用 GitHub 官方直连下载。');
          }
        } finally {
          if (dialog.mounted) setDialogState(() => resolving = false);
        }
      }

      return AlertDialog(
        title: const Text('HarmonyOS 应用更新'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('当前版本：$appVersion'),
            const Text('每次打开加速下载前，实时获取 GitHub 的临时签名地址；不会保存已过期的签名链接。'),
            const SizedBox(height: 8),
            SelectableText(acceleratedLink ?? harmonyPublicHap),
            if (digest != null) ...[
              const SizedBox(height: 8),
              SelectableText('GitHub SHA-256：$digest'),
            ],
            if (resolveError != null) ...[
              const SizedBox(height: 8),
              Text(resolveError!),
            ],
            TextButton(
              onPressed: resolving ? null : resolve,
              child: Text(resolving ? '正在获取加速地址…' : '获取 tvv.tw 加速下载链接'),
            ),
            if (acceleratedLink != null)
              TextButton(
                onPressed: () => open(acceleratedLink!),
                child: const Text('打开 tvv.tw 加速下载'),
              ),
            TextButton(
              onPressed: () => open(harmonyPublicHap),
              child: const Text('GitHub 官方直连备用'),
            ),
            TextButton(
              onPressed: () => open(harmonyReleasePage),
              child: const Text('打开 GitHub Releases'),
            ),
            TextButton(onPressed: () async {
              await Clipboard.setData(
                  ClipboardData(text: acceleratedLink ?? harmonyPublicHap));
              if (dialog.mounted) {
                ScaffoldMessenger.of(dialog).showSnackBar(
                  const SnackBar(content: Text('已复制当前下载链接')));
              }
            }, child: const Text('复制当前下载链接')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('关闭')),
        ],
      );
    });
  });
}
