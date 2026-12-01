import 'dart:io';

import 'package:clashbrowser/core/saved_subscription_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saves, restores, replaces and deletes the complete subscription', () async {
    final directory = await Directory.systemTemp.createTemp('clashbrowser-subscription-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/subscription.yaml');
    final store = SavedSubscriptionFile(file: file);
    const first = 'proxies:\n  - name: first\n    type: http\n    server: a.example\n    port: 80\n';
    const second = 'proxies:\n  - name: second\n    type: http\n    server: b.example\n    port: 8080\n';
    expect(await store.read(), isNull);
    await store.save(first);
    expect(await store.read(), first);
    await store.save(second);
    expect(await store.read(), second);
    expect(await file.exists(), isTrue);
    await store.delete();
    expect(await store.read(), isNull);
  });

  test('rejects an oversized subscription before writing', () async {
    final directory = await Directory.systemTemp.createTemp('clashbrowser-subscription-limit-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/subscription.yaml');
    final store = SavedSubscriptionFile(file: file);
    await expectLater(
      store.save('x' * (SavedSubscriptionFile.maxBytes + 1)),
      throwsFormatException,
    );
    expect(await file.exists(), isFalse);
  });
}
