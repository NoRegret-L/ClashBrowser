import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:clashbrowser/core/ohos_control.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('OHOS stable control routes requests by view id, preserving event name', () async {
    const control = MethodChannel('test/ohos/control');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(control, (call) async {
      calls.add(call);
      if (call.method == 'ping') return 'ohos-control-v1';
      if (call.method == 'status') return 'pending:controller';
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(control, null));
    final channel = OhosControlChannel('test/events/7', 7, control: control);
    expect(channel.name, 'test/events/7');
    expect(await channel.ping(), 'ohos-control-v1');
    expect(await channel.invokeMethod<String>('status'), 'pending:controller');
    expect(await channel.invokeMethod<bool>('load', 'https://example.com'), true);
    expect(jsonDecode(calls[1].arguments as String), {'id': 7});
    expect(jsonDecode(calls[2].arguments as String), {'id': 7, 'value': 'https://example.com'});
  });
  test('OHOS navigation diagnostics keep exact codes and exclude raw details', () {
    expect(ohosNavigationFailure('loadError:net:-130'), contains('[OH30:-130]'));
    expect(ohosNavigationFailure('loadError:net:-106'), contains('[OH30:-106]'));
    expect(ohosNavigationFailure('loadError:tls'), contains('[OH31]'));
    expect(ohosNavigationFailure('loadError:bridge'), contains('[OH32]'));
    expect(ohosNavigationFailure('loadError:net:https://example.com/secret'),
        '网页加载失败 [OH39]（无直连回退）');
  });
  test('OH15 is not a generic diagnosis; exact failure phases remain distinct', () {
    expect(ohosBridgeFailure(MissingPluginException()), 'failed:control-missing');
    expect(ohosBridgeFailure(PlatformException(code: 'error')), 'failed:control-error');
    expect(ohosStartupFailure(null, viewCreated: false), 'failed:view-timeout');
    expect(ohosStartupFailure('pending:registry', viewCreated: true), 'failed:registry');
    expect(ohosStartupFailure('pending:controller', viewCreated: true), 'failed:controller');
    expect(ohosStartupFailure('pending:mount', viewCreated: true), 'failed:mount');
    expect(ohosStartupFailure('pending:apply', viewCreated: true), 'failed:proxy-timeout');
  });
}
