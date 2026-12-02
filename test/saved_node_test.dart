import 'package:clashbrowser/core/saved_node.dart';
import 'package:clashbrowser/core/subscription.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only selected node roundtrips, no other credential or rules', () async {
    const channel = MethodChannel('test/last-node');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? secret;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'lastNodeRead': return secret;
        case 'lastNodeSave': secret = call.arguments as String; return true;
        case 'lastNodeDelete': secret = null; return true;
        default: throw MissingPluginException();
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = SavedNode(channel: channel);
    final profile = SubscriptionProfile.parse(
      'proxies: [{name: A, type: http, server: a.example, port: 80, password: other-secret}, '
      '{name: B, type: http, server: b.example, port: 81, password: selected-secret}]\nrules: [MATCH,DIRECT]');
    final snapshot = profile.startupSnapshot('B');
    expect(snapshot, isNot(contains('other-secret')));
    expect(snapshot, isNot(contains('rules')));
    expect(await store.read(), isNull);
    await store.save(snapshot);
    final restored = SubscriptionProfile.restoreStartupSnapshot((await store.read())!);
    expect(restored.nodeNames, ['B']);
    expect(restored.startupSnapshot('B'), snapshot);
    await expectLater(store.save('{"proxies":[]}'), throwsFormatException);
    final big = SubscriptionProfile.parse(
      'proxies: [{name: big, type: http, server: b.example, port: 80, password: ${List.filled(1024, "x").join()}}]');
    await expectLater(store.save(big.startupSnapshot('big')), throwsFormatException);
    expect(await store.read(), snapshot);
    await store.disableAutoStart();
    expect(await store.read(), SavedNode.autoStartDisabledMarker);
    // A deliberate new node save replaces the opt-out marker.
    await store.save(snapshot);
    expect(await store.read(), snapshot);
    await store.delete();
    expect(await store.read(), isNull);
  });
}
