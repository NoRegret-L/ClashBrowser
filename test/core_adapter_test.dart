import 'dart:convert';
import 'package:clashbrowser/core/core_adapter.dart';
import 'package:clashbrowser/core/local_access_candidate.dart';
import 'package:clashbrowser/core/subscription.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/core');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final profile = SubscriptionProfile.parse(
    'proxies: [{name: test, type: http, server: proxy.example, port: 80}]');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('requires explicit local readiness, then stops', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'startLoopback') {
        return {'host': '127.0.0.1', 'port': 12345, 'ready': true,
          'tunEnabled': false};
      }
      return null;
    });
    final adapter = ChannelCoreAdapter(channel: channel);
    final endpoint = await adapter.start(profile, selectedNode: 'test');
    expect(endpoint.host, '127.0.0.1');
    expect(endpoint.port, 12345);
    expect(adapter.state, CoreState.listenerReady);
    await adapter.stop();
    expect(adapter.state, CoreState.offline);
    expect(calls, ['startLoopback', 'stopLoopback']);
  });

  test('unsafe response rolls back and never reports readiness', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'startLoopback') {
        return {'host': '0.0.0.0', 'port': 12345, 'ready': true,
          'tunEnabled': false};
      }
      return null;
    });
    final adapter = ChannelCoreAdapter(channel: channel);
    await expectLater(adapter.start(profile, selectedNode: 'test'), throwsStateError);
    expect(adapter.state, CoreState.failed);
    expect(calls, ['startLoopback', 'stopLoopback']);
  });

  test('missing platform handler remains failed', () async {
    final adapter = ChannelCoreAdapter(channel: channel);
    await expectLater(adapter.start(profile, selectedNode: 'test'), throwsStateError);
    expect(adapter.state, CoreState.failed);
  });

  test('local access requires exact strict rule and native mode acknowledgement', () async {
    final grant = LocalAccessGrant.parse('http://localhost:8080/path')!;
    expect(grant.target, '127.0.0.1:8080');
    expect(grant.origin.toString(), 'http://localhost:8080');
    expect(LocalAccessGrant.parse('http://example.com'), isNull);
    expect(LocalAccessGrant.parse('http://[::1]:8080')?.target, '[::1]:8080');
    expect(LocalAccessGrant.parse('http://192.168.1.1')?.target, '192.168.1.1:80');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method != 'startLoopback') return null;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      expect(args['localTargets'], ['127.0.0.1:8080']);
      final cfg = jsonDecode(args['configJson'] as String) as Map;
      expect(cfg['routingMode'], 'strict');
      expect(cfg['rules'], ['IP-CIDR,127.0.0.1/32,DIRECT,no-resolve', 'MATCH,REJECT']);
      return {'host': '127.0.0.1', 'port': 12345, 'ready': true,
        'tunEnabled': false, 'localOnly': true};
    });
    final adapter = ChannelCoreAdapter(channel: channel);
    final endpoint = await adapter.startLocalAccess(profile, selectedNode: 'test', grant: grant);
    expect(endpoint.localOnly, isTrue);
    await expectLater(adapter.startLocalAccess(profile, selectedNode: 'test', grant: grant), throwsStateError);
    await adapter.stop();
    expect(calls, ['startLoopback', 'stopLoopback']);
  });

  test('local grant is restricted to its exact origin', () {
    final grant = LocalAccessGrant.parse('http://localhost:8080/path')!;
    expect(grant.permits('http://localhost:8080/next', proxyPort: 12345), isTrue);
    for (final input in ['https://localhost:8080', 'http://127.0.0.1:8080',
      'http://localhost:8081', 'http://example.com', 'localhost:8080',
      'http://user@localhost:8080', 'http://localhost.:8080']) {
      expect(grant.permits(input, proxyPort: 12345), isFalse, reason: input);
    }
    expect(grant.permits('http://localhost:8080', proxyPort: 8080), isFalse);
  });

  test('public session rejects unexpected local-only acknowledgement', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method != 'startLoopback') return null;
      return {'host': '127.0.0.1', 'port': 12345, 'ready': true,
        'tunEnabled': false, 'localOnly': true};
    });
    final adapter = ChannelCoreAdapter(channel: channel);
    await expectLater(adapter.start(profile, selectedNode: 'test'), throwsStateError);
    expect(adapter.state, CoreState.failed);
    expect(calls, ['startLoopback', 'stopLoopback']);
  });

  test('missing local-only native acknowledgement rolls back', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method != 'startLoopback') return null;
      return {'host': '127.0.0.1', 'port': 12345, 'ready': true, 'tunEnabled': false};
    });
    final adapter = ChannelCoreAdapter(channel: channel);
    await expectLater(adapter.startLocalAccess(profile, selectedNode: 'test',
        grant: LocalAccessGrant.parse('http://127.0.0.1:8080')!), throwsStateError);
    expect(adapter.state, CoreState.failed);
    expect(calls, ['startLoopback', 'stopLoopback']);
  });
}
