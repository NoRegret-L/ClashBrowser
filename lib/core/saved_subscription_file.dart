import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class SavedSubscriptionFile {
  SavedSubscriptionFile({File? file}) : _file = file;
  final File? _file;
  static const int maxBytes = 8 * 1024 * 1024;
  static bool get supported =>
      Platform.operatingSystem == 'ohos' ||
      Platform.operatingSystem == 'harmonyos';

  Future<File> _resolveFile() async {
    if (_file != null) return _file!;
    const channel = MethodChannel('clashbrowser/storage/v1');
    final path = await channel.invokeMethod<String>('directory');
    if (path == null || path.isEmpty || !Directory(path).isAbsolute) {
      throw StateError('App-private storage unavailable');
    }
    return File('$path/clashbrowser-subscription-v1.yaml');
  }

  Future<String?> read() async {
    final file = await _resolveFile();
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length < 1 || length > maxBytes) {
      throw const FormatException('Saved subscription file size is invalid');
    }
    return file.readAsString(encoding: utf8);
  }

  Future<void> save(String source) async {
    final bytes = utf8.encode(source);
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Subscription file size is invalid');
    }
    final file = await _resolveFile();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  }

  Future<void> delete() async {
    final file = await _resolveFile();
    final temp = File('${file.path}.tmp');
    if (await file.exists()) await file.delete();
    if (await temp.exists()) await temp.delete();
  }
}