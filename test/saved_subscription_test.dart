import 'package:clashbrowser/core/saved_subscription.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('secure link roundtrip, replace, validate and forget', () async {
    const channel = MethodChannel('test/subscription/storage');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? secret;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'subscriptionRead') return secret;
      if (call.method == 'subscriptionSave') {
        secret = call.arguments as String;
        return true;
      }
      if (call.method == 'subscriptionDelete') {
        secret = null;
        return true;
      }
      throw MissingPluginException();
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = SavedSubscriptionLink(channel: channel);
    expect(await store.read(), isNull);
    await store.save(' https://example.com/sub?token=demo ');
    expect(await store.read(), 'https://example.com/sub?token=demo');
    await expectLater(store.save('http://example.com/sub'), throwsFormatException);
    expect(await store.read(), 'https://example.com/sub?token=demo');
    await store.save('https://example.org/sub?token=second');
    expect(await store.read(), 'https://example.org/sub?token=second');
    await store.delete();
    expect(await store.read(), isNull);
  });
}
