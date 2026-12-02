import 'package:clashbrowser/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('bootstrap opens the browser home instead of subscription settings', (tester) async {
    await tester.pumpWidget(const ClashBrowser());
    expect(find.byKey(const Key('home-address')), findsOneWidget);
    expect(find.text('代理未就绪'), findsOneWidget);
    expect(find.text('Clash HTTPS 订阅链接'), findsNothing);
    await tester.tap(find.byTooltip('订阅与节点管理'));
    await tester.pumpAndSettle();
    expect(find.text('Clash HTTPS 订阅链接'), findsOneWidget);
  });

  testWidgets('import and delete a local node without enabling network', (tester) async {
    await tester.pumpWidget(const ClashBrowser());
    await tester.tap(find.byTooltip('订阅与节点管理'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('yaml-input')),
      'proxies: [{name: Demo, type: http, server: proxy.example, port: 80}]');
    await tester.tap(find.text('导入节点'));
    await tester.pumpAndSettle();
    expect(find.text('已导入 1 个节点'), findsOneWidget);
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('代理未就绪 · 浏览器网络已禁用'), findsOneWidget);
    final deleteButton = find.widgetWithText(OutlinedButton, '删除配置');
    // ListView's outer Scrollable is visited before nested editable fields.
    final pageScroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(deleteButton,
        tester.getSize(pageScroll).height / 2, scrollable: pageScroll);
    await tester.pumpAndSettle();
    expect(deleteButton.hitTestable(), findsOneWidget);
    await tester.tap(deleteButton.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Demo'), findsNothing);
  });
}
