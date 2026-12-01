import 'package:clashbrowser/core/browser.dart';
import 'package:clashbrowser/core/update_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:clashbrowser/core/core_adapter.dart';
import 'package:clashbrowser/core/subscription.dart';

void main() {
  test('update URL accepts only the official latest asset and release page', () {
    expect(harmonyUpdateLink(), harmonyPublicHap);
    expect(harmonyPublicHap, endsWith('/releases/latest/download/clashbrowser-unsigned.hap'));
    expect(isAllowedHarmonyUpdateLink(harmonyPublicHap), isTrue);
    expect(isAllowedHarmonyUpdateLink(harmonyReleasePage), isTrue);
    for (final url in ['https://evil.example/file.hap', '$harmonyPublicHap?x=1',
      'https://github.com/NoRegret-L/ClashBrowser/releases/download/untagged-abcdef1234/clashbrowser-unsigned.hap']) {
      expect(isAllowedHarmonyUpdateLink(url), isFalse);
    }
  });
  test('tvv.tw URL uses the resolved GitHub release-assets redirect', () {
    const signed = 'https://release-assets.githubusercontent.com/github-production-release-asset/1474043862/40e6c4d0-9ca7-460b-b7b3-78d76712a024?sp=r&sv=2018-11-09&se=2026-12-01T16%3A35%3A31Z&sig=example&jwt=example';
    final accelerated = harmonyTvvUrlForLocation(signed);
    expect(accelerated, 'https://tvv.tw/$signed');
    expect(isAllowedHarmonyUpdateLink(accelerated!), isTrue);
    expect(harmonyTvvUrlForLocation('https://github.com/NoRegret-L/ClashBrowser/releases/latest/download/clashbrowser-unsigned.hap'), isNull);
    expect(isAllowedHarmonyUpdateLink('https://tvv.tw/https://github.com/NoRegret-L/ClashBrowser/releases/latest/download/clashbrowser-unsigned.hap'), isFalse);
    expect(isAllowedHarmonyUpdateLink('https://tvv.tw/https://evil.example/file?token=x'), isFalse);
  });
  test('HTTPS address normalization', () {
    expect(browserAddress('example.com')?.toString(), 'https://example.com');
    expect(browserAddress('https://example.com/a?q=b')?.host, 'example.com');
  });
  test('rejects cleartext, credentials, local and unsupported schemes', () {
    for (final value in ['http://example.com', 'file:///etc/passwd',
      'https://user:pass@example.com', 'https://127.0.0.1',
      'https://[::1]', 'https://foo.localhost', 'https://localhost',
      'javascript:alert(1)', '']) {
      expect(browserAddress(value), isNull, reason: value);
    }
  });
  testWidgets('shared browser toolbar is disabled before native readiness', (tester) async {
    const channel = MethodChannel('test/browser-core');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async =>
      call.method == 'startLoopback' ? {
        'host': '127.0.0.1', 'port': 12345, 'ready': true,
        'tunEnabled': false, 'username': 'browser', 'password': 'fake',
      } : null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final profile = SubscriptionProfile.parse(
      'proxies: [{name: test, type: http, server: proxy.example, port: 80}]');
    final endpoint = await ChannelCoreAdapter(channel: channel).start(
      profile, selectedNode: 'test');
    await tester.pumpWidget(MaterialApp(home: BrowserScreen(endpoint: endpoint)));
    expect(find.byKey(const Key('browser-address')), findsOneWidget);
    for (final label in ['打开', '后退', '前进', '刷新', '停止加载']) {
      final button = find.byWidgetPredicate((widget) =>
        widget is IconButton && widget.tooltip == label);
      expect(button, findsOneWidget);
      expect(tester.widget<IconButton>(button).onPressed, isNull);
    }
    final surface = find.byKey(const ValueKey(0));
    final element = tester.element(surface);
    await tester.tap(find.byTooltip('收起浏览器工具栏'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('browser-address')), findsNothing);
    expect(tester.element(surface), same(element));
    expect(find.byTooltip('关闭浏览器'), findsOneWidget);
    await tester.tap(find.byTooltip('展开浏览器工具栏'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('browser-address')), findsOneWidget);
    expect(tester.element(surface), same(element));
  });
}
