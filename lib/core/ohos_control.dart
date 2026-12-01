import 'dart:convert';
import 'package:flutter/services.dart';

/// Stable plugin-scoped command transport; events remain view-scoped.
/// The native registry resolves the platform view id inside the same engine.
class OhosControlChannel extends MethodChannel {
  OhosControlChannel(String eventName, this.viewId,
      {MethodChannel control = const MethodChannel('clashbrowser/ohos-control/v1')})
      : _control = control, super(eventName);
  final int viewId;
  final MethodChannel _control;

  Future<String?> ping() => _control.invokeMethod<String>('ping');

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) =>
      _control.invokeMethod<T>(method, jsonEncode({
        'id': viewId,
        if (arguments != null) 'value': arguments,
      }));
}

/// Preserve exact failure stage rather than classifying every exception OH15.
String ohosBridgeFailure(Object error) {
  if (error is MissingPluginException) return 'failed:control-missing';
  if (error is PlatformException) return 'failed:control-error';
  return 'failed:control-timeout';
}

String ohosStartupFailure(String? lastState, {required bool viewCreated}) {
  if (!viewCreated) return 'failed:view-timeout';
  return switch (lastState) {
    'pending:registry' => 'failed:registry',
    'pending:controller' => 'failed:controller',
    'pending:mount' => 'failed:mount',
    'pending:bridge' => 'failed:bridge-timeout',
    'pending:apply' => 'failed:proxy-timeout',
    _ => 'failed:control-timeout',
  };
}
