import 'package:clashbrowser/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void dumpFlexes(WidgetTester tester, String stage) {
  for (final element in tester.allElements) {
    final render = element.renderObject;
    if (render is RenderFlex) {
      final ancestors = <String>[];
      element.visitAncestorElements((ancestor) {
        ancestors.add(ancestor.widget.toStringShort());
        return true;
      });
      debugPrint('$stage FLEX size=${render.size} constraints=${render.constraints}');
      debugPrint('$stage FLEX PATH ${ancestors.join(' <- ')}');
      debugPrint(render.toStringDeep());
    }
  }
}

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
    expect(tester.takeException(), isNull, reason: 'home initial layout');
    await tester.tap(find.byTooltip('订阅与节点管理'));
    final tapError = tester.takeException();
    if (tapError != null) dumpFlexes(tester, 'AFTER TAP');
    expect(tapError, isNull, reason: 'settings tap layout');
    await tester.pumpAndSettle();
    final settingsError = tester.takeException();
    if (settingsError != null) dumpFlexes(tester, 'AFTER SETTLE');
    expect(settingsError, isNull, reason: 'settings initial layout');
    const yaml = 'proxies:\\n'
        '  - name: Demo\\n'
        '    type: http\\n'
        '    server: proxy.example\\n'
        '    port: 80';
    await tester.enterText(find.byKey(const Key('yaml-input')), yaml);
    expect(
      tester.widget<TextField>(find.byKey(const Key('yaml-input'))).controller!.text,
      yaml,
    );
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'YAML editor layout before import');
    final importButton = find.text('导入节点');
    await tester.ensureVisible(importButton);
    await tester.pumpAndSettle();
    expect(importButton.hitTestable(), findsOneWidget);
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'settings layout after importing YAML');
    expect(find.text('已导入 1 个节点'), findsOneWidget);
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('代理未就绪 · 浏览器网络已禁用'), findsOneWidget);
    final deleteButton = find.widgetWithText(OutlinedButton, '删除配置');
    final settingsList = find.byType(ListView).last;
    await tester.dragFrom(
      tester.getTopLeft(settingsList) + const Offset(8, 100),
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    expect(deleteButton, findsOneWidget);
    expect(deleteButton.hitTestable(), findsOneWidget);
    await tester.tap(deleteButton.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Demo'), findsNothing);
  });
}
