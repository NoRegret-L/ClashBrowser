import 'dart:async';
import 'dart:io';

import 'browser_address.dart';

/// An explicit, credentialed HTTPS HEAD through the existing loopback proxy.
/// Never reuse browser cookies, follow redirects, disable TLS or try DIRECT.
class ProxyProbe {
  static Uri? target(String host) {
    final uri = browserAddress('https://$host/');
    if (uri == null || uri.host != host.toLowerCase() ||
        uri.port != 443 || uri.path != '/' || uri.hasQuery ||
        uri.hasFragment || uri.userInfo.isNotEmpty) return null;
    return uri;
  }

  static Future<String> run({required String host, required int port,
      required String? username, required String? password}) async {
    final uri = target(host);
    if (uri == null || port < 1 || port > 65535 || username != 'browser' ||
        password == null || !RegExp(r'^[a-f0-9]{64}$').hasMatch(password)) {
      return '[P00] 无效测试参数';
    }
    final client = HttpClient();
    var socketConnected = false;
    const deadline = Duration(seconds: 20);
    try {
      // Supply credentials using Dart's documented proxy parser.
      // Independent socket guard prevents direct or alternate connections.
      client.findProxy = (target) => HttpClient.findProxyFromEnvironment(target,
          environment: {'https_proxy': 'browser:$password@127.0.0.1:$port'});
      client.connectionFactory = (target, proxyHost, proxyPort) async {
        if (proxyHost != '127.0.0.1' || proxyPort != port) {
          throw StateError('Unexpected proxy endpoint');
        }
        final task = await Socket.startConnect(InternetAddress.loopbackIPv4, port);
        unawaited(task.socket.then<void>((_) { socketConnected = true; },
            onError: (Object _) {}));
        return task;
      };
      client.connectionTimeout = deadline;
      final status = await (() async {
        final request = await client.headUrl(uri);
        request.followRedirects = false;
        final response = await request.close();
        return response.statusCode;
      })().timeout(deadline);
      return '[P01] HTTPS 响应 HTTP $status；当前 Mihomo 路径可建立 TLS 并收到响应';
    } on TimeoutException {
      return socketConnected ? '[P02] 本地已连接，CONNECT/TLS/HTTP 超时' : '[P03] 本地代理连接超时';
    } on HandshakeException {
      return '[P04] TLS 握手失败';
    } on TlsException {
      return '[P04] TLS 失败';
    } on SocketException catch (error) {
      final code = error.osError?.errorCode.toString() ?? '未知';
      return socketConnected
          ? '[P05] 本地已连接，后续连接断开（系统码 $code）'
          : '[P06] 本地代理 socket 失败（系统码 $code）';
    } on HttpException {
      return '[P07] CONNECT 或 HTTP 协议失败';
    } catch (_) {
      return '[P08] 连接测试失败，未启用直连';
    } finally {
      client.close(force: true);
    }
  }
}
