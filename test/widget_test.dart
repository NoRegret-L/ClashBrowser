import 'package:clashbrowser/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
    final settingsError = tester.takeException();
    if (settingsError != null) {
      for (final element in tester.allElements) {
        final render = element.renderObject;
        if (render is RenderFlex) {
          final ancestors = <String>[];
          element.visitAncestorElements((ancestor) {
            ancestors.add(ancestor.widget.toStringShort());
            return true;
          });
          debugPrint('SETTINGS FLEX ${element.widget.runtimeType} size=${render.size} constraints=${render.constraints}');
          debugPrint('SETTINGS FLEX PATH ${ancestors.join(' <- ')}');
          debugPrint(render.toStringDeep());
          debugPrint(element.toStringDeep());
        }
      }
    }
    expect(settingsError, isNull, reason: 'settings initial layout');
    await tester.enterText(find.byKey(const Key('yaml-input')),
      'proxies: [{name: Demo, type: http, server: proxy.example, port: 80}]');
    await tester.pump();
    final editorError = tester.takeException();
    if (editorError != null) {
      for (final element in tester.allElements) {
        final render = element.renderObject;
        if (render is RenderFlex) {
          final ancestors = <String>[];
          element.visitAncestorElements((ancestor) {
            ancestors.add(ancestor.widget.toStringShort());
            return true;
          });
          debugPrint('EDITOR FLEX ${element.widget.runtimeType} size=${render.size} constraints=${render.constraints}');
          debugPrint('EDITOR FLEX PATH ${ancestors.join(' <- ')}');
          debugPrint(element.toStringDeep());
        }
      }
    }
    expect(editorError, isNull, reason: 'YAML editor layout before import');
    await tester.tap(find.text('导入节点'));
    await tester.pumpAndSettle();
    final importError = tester.takeException();
    if (importError != null) {
      for (final element in tester.allElements) {
        final render = element.renderObject;
        if (render is RenderFlex) {
          debugPrint('IMPORT FLEX ${element.widget.runtimeType} size=${render.size} constraints=${render.constraints}');
        }
      }
    }
    expect(importError, isNull, reason: 'settings layout after importing YAML');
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
