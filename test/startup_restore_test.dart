import 'package:clashbrowser/main.dart';
import 'package:clashbrowser/core/core_adapter.dart';
import 'package:clashbrowser/core/routing_policy.dart';
import 'package:clashbrowser/core/saved_node.dart';
import 'package:clashbrowser/core/subscription.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _PolicyStore extends RoutingPolicyStore {
  @override
  bool get persistent => true;
  @override
  Future<RoutingPolicy> restore() async => RoutingPolicy(mode: RoutingMode.strict);
}

void main() {
  testWidgets('restart restores exact node; cancelling prevents next startup', (tester) async {
    const storage = MethodChannel('test/startup-storage');
    const native = MethodChannel('test/startup-core');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? secret = SubscriptionProfile.parse(
      'proxies: [{name: A, type: http, server: a.example, port: 80}, '
      '{name: B, type: http, server: b.example, port: 81}]').startupSnapshot('B');
    var starts = 0;
    messenger.setMockMethodCallHandler(storage, (call) async {
      if (call.method == 'lastNodeRead') return secret;
      if (call.method == 'lastNodeSave') { secret = call.arguments as String; return true; }
      if (call.method == 'lastNodeDelete') { secret = null; return true; }
      throw MissingPluginException();
    });
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'startLoopback') {
        starts++;
        expect((call.arguments as Map)['configJson'], contains('b.example'));
        expect((call.arguments as Map)['configJson'], isNot(contains('a.example')));
        return {'host': '127.0.0.1', 'port': 12345, 'ready': true,
          'tunEnabled': false, 'username': 'browser', 'password': 'fake'};
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(storage, null);
      messenger.setMockMethodCallHandler(native, null);
    });
    final core = ChannelCoreAdapter(channel: native);
    await tester.pumpWidget(MaterialApp(home: SubscriptionScreen(
      savedNode: SavedNode(channel: storage), core: core, policyStore: _PolicyStore())));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(core.state, CoreState.listenerReady);
    expect(find.text('已自动启动上次使用的节点'), findsOneWidget);
    await tester.tap(find.byTooltip('订阅与节点管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消下次自动启动'));
    await tester.pumpAndSettle();
    expect(secret, SavedNode.autoStartDisabledMarker);
    expect(core.state, CoreState.listenerReady);
    await tester.pumpWidget(const SizedBox.shrink());
    final nextCore = ChannelCoreAdapter(channel: native);
    await tester.pumpWidget(MaterialApp(home: SubscriptionScreen(
      savedNode: SavedNode(channel: storage), core: nextCore, policyStore: _PolicyStore())));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(nextCore.state, CoreState.offline);
  });
}
