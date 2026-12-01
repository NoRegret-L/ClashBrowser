import 'package:clashbrowser/core/proxy_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('probe accepts only the HTTPS domain origin', () {
    expect(ProxyProbe.target('example.com').toString(), 'https://example.com/');
    for (final host in ['127.0.0.1', 'localhost', 'example.com:444',
        'example.com/path', 'example.com?token=x', 'a@example.com']) {
      expect(ProxyProbe.target(host), isNull);
    }
  });
  test('invalid credentials fail before creating a socket', () async {
    expect(await ProxyProbe.run(host: 'example.com', port: 1,
        username: 'browser', password: 'bad'), startsWith('[P00]'));
  });
}
