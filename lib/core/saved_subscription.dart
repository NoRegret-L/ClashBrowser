import 'dart:io';
import 'package:flutter/services.dart';
import 'subscription_link.dart';

/// OHOS Asset Store Kit only. No file or plaintext fallback.
class SavedSubscriptionLink {
  SavedSubscriptionLink({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('clashbrowser/storage/v1');
  final MethodChannel _channel;
  static bool get supported => Platform.operatingSystem == 'ohos' ||
      Platform.operatingSystem == 'harmonyos';

  Future<String?> read() async {
    final value = await _channel.invokeMethod<String>('subscriptionRead');
    if (value == null) return null;
    SubscriptionLink.validate(value);
    return value;
  }

  Future<void> save(String value) async {
    final input = value.trim();
    SubscriptionLink.validate(input);
    if (await _channel.invokeMethod<bool>('subscriptionSave', input) != true) {
      throw StateError('Secure storage unavailable');
    }
  }

  Future<void> delete() async {
    if (await _channel.invokeMethod<bool>('subscriptionDelete') != true) {
      throw StateError('Secure storage unavailable');
    }
  }
}
