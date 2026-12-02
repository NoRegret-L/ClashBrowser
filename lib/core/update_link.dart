import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const harmonyReleasePage = 'https://github.com/NoRegret-L/ClashBrowser/releases';
const harmonyPublicHap = '$harmonyReleasePage/latest/download/clashbrowser-unsigned.hap';
const harmonyLatestReleaseApi =
    'https://tvv.tw/api.github.com/repos/NoRegret-L/ClashBrowser/releases/latest';
const appVersion = String.fromEnvironment('CLASHBROWSER_VERSION', defaultValue: 'development');
const _channel = MethodChannel('clashbrowser/storage/v1');
const _tvvReleaseAssetPrefix =
    'https://tvv.tw/github.com/NoRegret-L/ClashBrowser/releases/download/';
final _releaseTagPattern = RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+$');
final _officialVersionedHapPattern = RegExp(
    r'^https://github\.com/NoRegret-L/ClashBrowser/releases/download/v[0-9]+\.[0-9]+\.[0-9]+/clashbrowser-unsigned\.hap$');
final _tvvVersionedHapPattern = RegExp(
    r'^https://tvv\.tw/github\.com/NoRegret-L/ClashBrowser/releases/download/v[0-9]+\.[0-9]+\.[0-9]+/clashbrowser-unsigned\.hap$');

bool get isHarmonyUpdatePlatform =>
    Platform.operatingSystem == 'ohos' || Platform.operatingSystem == 'harmonyos';

String? harmonyTvvUrlForTag(String tag) {
  if (!_releaseTagPattern.hasMatch(tag)) return null;
  return '$_tvvReleaseAssetPrefix$tag/clashbrowser-unsigned.hap';
}

bool isAllowedHarmonyUpdateLink(String url) {
  if (url == harmonyReleasePage || url == harmonyPublicHap) return true;
  return _officialVersionedHapPattern.hasMatch(url) ||
      _tvvVersionedHapPattern.hasMatch(url);
}

String harmonyUpdateLink() => harmonyPublicHap;

class HarmonyUpdateTarget {
  const HarmonyUpdateTarget({
    required this.releaseTag,
    required this.officialUrl,
    required this.acceleratedUrl,
    this.sha256,
  });

  final String releaseTag;
  final String officialUrl;
  final String acceleratedUrl;
  final String? sha256;
}

/// Parse the latest non-draft, non-prerelease GitHub Release response.
/// Both the tag and the official asset URL are checked before constructing
/// the tvv.tw path; no temporary signed URL or redirect is used.
HarmonyUpdateTarget parseHarmonyReleaseMetadata(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map<String, dynamic> ||
      decoded['draft'] != false ||
      decoded['prerelease'] != false) {
    throw const FormatException('Latest release is not an official release');
  }

  final tag = decoded['tag_name'];
  final accelerated = tag is String ? harmonyTvvUrlForTag(tag) : null;
  if (tag is! String || accelerated == null) {
    throw const FormatException('Latest release tag is invalid');
  }

  final assets = decoded['assets'];
  if (assets is! List) {
    throw const FormatException('Release assets are unavailable');
  }

  Map<String, dynamic>? hap;
  for (final item in assets) {
    if (item is Map && item['name'] == 'clashbrowser-unsigned.hap') {
      hap = Map<String, dynamic>.from(item);
      break;
    }
  }
  if (hap == null || hap['state'] != 'uploaded') {
    throw const FormatException('Unsigned HAP is missing or not uploaded');
  }

  final expectedOfficial =
      'https://github.com/NoRegret-L/ClashBrowser/releases/download/$tag/clashbrowser-unsigned.hap';
  final official = hap['browser_download_url'];
  if (official is! String ||
      official != expectedOfficial ||
      !_officialVersionedHapPattern.hasMatch(official)) {
    throw const FormatException('Unexpected official HAP download address');
  }

  final rawDigest = hap['digest'];
  final digest = rawDigest is String &&
          RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(rawDigest)
      ? rawDigest
      : null;
  return HarmonyUpdateTarget(
    releaseTag: tag,
    officialUrl: expectedOfficial,
    acceleratedUrl: accelerated,
    sha256: digest,
  );
}

/// Query the latest Release metadata through tvv.tw's GitHub API proxy.
/// HubProxy accepts the upstream host/path without a nested https:// prefix.
Future<HarmonyUpdateTarget> resolveHarmonyUpdateTarget({HttpClient? client}) async {
  final http = client ?? HttpClient();
  http.findProxy = (_) => 'DIRECT';
  http.connectionTimeout = const Duration(seconds: 20);
  try {
    final request = await http.getUrl(Uri.parse(harmonyLatestReleaseApi));
    request.followRedirects = false;
    request.persistentConnection = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    request.headers.set(HttpHeaders.userAgentHeader, 'ClashBrowser-Updater');
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw const FormatException('tvv.tw latest-release API request failed');
    }
    if (response.contentLength > 1024 * 1024) {
      await response.drain<void>();
      throw const FormatException('Latest-release metadata is too large');
    }
    final buffer = await response.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (builder, chunk) {
        if (builder.length + chunk.length > 1024 * 1024) {
          throw const FormatException('Latest-release metadata is too large');
        }
        builder.add(chunk);
        return builder;
      },
    ).timeout(const Duration(seconds: 20));
    return parseHarmonyReleaseMetadata(utf8.decode(buffer.takeBytes()));
  } finally {
    if (client == null) http.close(force: true);
  }
}

Future<void> showHarmonyUpdate(BuildContext context) async {
  String? acceleratedLink;
  String? officialLink;
  String? releaseTag;
  String? digest;
  String? resolveError;
  bool resolving = false;
  bool autoStarted = false;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      Future<void> open(String url) async {
        try {
          if (await _channel.invokeMethod<bool>('openUpdateLink', url) == true) return;
        } catch (_) {
          // Keep selectable and copyable URLs available if no link handler exists.
        }
        if (dialogContext.mounted) {
          ScaffoldMessenger.of(dialogContext).showSnackBar(
            const SnackBar(content: Text('无法打开下载链接，请复制后手动打开。')),
          );
        }
      }

      Future<void> copy(String url, String message) async {
        await Clipboard.setData(ClipboardData(text: url));
        if (dialogContext.mounted) {
          ScaffoldMessenger.of(dialogContext).showSnackBar(
            SnackBar(content: Text(message)),
          );
        }
      }

      return StatefulBuilder(
        builder: (_, setDialogState) {
          Future<void> resolve() async {
            if (resolving) return;
            setDialogState(() {
              resolving = true;
              resolveError = null;
            });
            try {
              final target = await resolveHarmonyUpdateTarget();
              if (!dialogContext.mounted) return;
              setDialogState(() {
                acceleratedLink = target.acceleratedUrl;
                officialLink = target.officialUrl;
                releaseTag = target.releaseTag;
                digest = target.sha256;
              });
            } catch (_) {
              if (dialogContext.mounted) {
                setDialogState(() => resolveError =
                    '无法通过 tvv.tw 获取最新正式版；可使用 GitHub 官方备用链接。');
              }
            } finally {
              if (dialogContext.mounted) {
                setDialogState(() => resolving = false);
              }
            }
          }

          if (!autoStarted) {
            autoStarted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (dialogContext.mounted) resolve();
            });
          }

          return AlertDialog(
            title: const Text('HarmonyOS 应用更新'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('当前版本：$appVersion'),
                  Text('最新正式版本：${releaseTag ?? (resolving ? '正在查询…' : '尚未获取')}'),
                  const SizedBox(height: 8),
                  const Text('tvv.tw 加速链接使用固定 Release 版本路径，不依赖临时签名 URL。打开页面后会自动查询最新正式版。'),
                  const SizedBox(height: 8),
                  SelectableText(
                    acceleratedLink ?? (resolving
                        ? '正在通过 tvv.tw 查询最新正式版本…'
                        : '查询成功后将在此显示可复制的 tvv.tw 链接。'),
                  ),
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
                    child: Text(resolving ? '正在查询…' : '重新查询最新版本'),
                  ),
                  TextButton(
                    onPressed: acceleratedLink == null
                        ? null
                        : () => copy(acceleratedLink!, '已复制 tvv.tw 加速链接'),
                    child: const Text('复制 tvv.tw 加速链接'),
                  ),
                  TextButton(
                    onPressed: acceleratedLink == null
                        ? null
                        : () => open(acceleratedLink!),
                    child: const Text('打开 tvv.tw 加速下载'),
                  ),
                  const Divider(),
                  const Text('备用：GitHub 官方下载'),
                  SelectableText(officialLink ?? harmonyPublicHap),
                  TextButton(
                    onPressed: () => copy(
                      officialLink ?? harmonyPublicHap,
                      '已复制 GitHub 官方下载链接',
                    ),
                    child: const Text('复制 GitHub 官方链接'),
                  ),
                  TextButton(
                    onPressed: () => open(officialLink ?? harmonyPublicHap),
                    child: const Text('打开 GitHub 官方下载'),
                  ),
                  TextButton(
                    onPressed: () => open(harmonyReleasePage),
                    child: const Text('打开 GitHub Releases'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      );
    },
  );
}
