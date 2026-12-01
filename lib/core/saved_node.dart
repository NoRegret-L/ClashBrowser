import 'dart:convert';
import 'package:flutter/services.dart';
import 'saved_subscription.dart';
import 'subscription.dart';

/// The last successfully started node, encrypted by OHOS Asset Store Kit.
/// No plaintext fallback, subscription fetch, or partial/truncated credential.
class SavedNode {
  SavedNode({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('clashbrowser/storage/v1');
  final MethodChannel _channel;
  static bool get supported => SavedSubscriptionLink.supported;

  Future<String?> read() async {
    final value = await _channel.invokeMethod<String>('lastNodeRead');
    if (value != null) SubscriptionProfile.restoreStartupSnapshot(value);
    return value;
  }

  Future<void> save(String snapshot) async {
    SubscriptionProfile.restoreStartupSnapshot(snapshot);
    // System API limit, measured in UTF-8 bytes rather than characters.
    if (utf8.encode(snapshot).length > 1024) {
      throw const FormatException('Saved node exceeds secure storage limit');
    }
    if (await _channel.invokeMethod<bool>('lastNodeSave', snapshot) != true) {
      throw StateError('Secure node storage unavailable');
    }
  }

  Future<void> delete() async {
    if (await _channel.invokeMethod<bool>('lastNodeDelete') != true) {
      throw StateError('Secure node storage unavailable');
    }
  }
}
