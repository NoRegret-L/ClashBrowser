import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core_adapter.dart';
import 'proxy_probe.dart';
import 'native_loopback.dart';
import 'ohos_view.dart';
import 'ohos_control.dart';
import 'browser_address.dart';
import 'browser_library.dart';
import 'browser_tabs.dart';

export 'browser_address.dart';

const browserViewType = 'clashbrowser/webview/v2';
const ohosExperimentalJavaScript = bool.fromEnvironment('CLASHBROWSER_OHOS_EXPERIMENTAL_JS');


class BrowserBridge {
  static Future<bool> open(
    BuildContext context,
    CoreEndpoint endpoint, {
    String? policyLabel,
    String? initialUrl,
    bool modernRequested = false,
    bool chromeCompatibility = false,
  }) async {
    if (endpoint.localOnly) {
      throw StateError('Local WebView access is not validated on this platform');
    }
    if (endpoint.username != 'browser' ||
        endpoint.password == null || endpoint.password!.isEmpty) {
      throw StateError('Proxy authentication unavailable');
    }
    final isOhos = Platform.operatingSystem == 'ohos' ||
        Platform.operatingSystem == 'harmonyos';
    final useModern = isOhos && ohosExperimentalJavaScript && modernRequested;
    final useChromeCompatibility = useModern && chromeCompatibility;
    final library = await BrowserLibrary.open();
    if (!context.mounted) return false;
    return await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => BrowserScreen(
        endpoint: endpoint,
        library: library,
        policyLabel: policyLabel,
        initialUrl: initialUrl,
        modernRequested: useModern,
        chromeCompatibility: useChromeCompatibility,
      ),
    )) ?? false;
  }
}

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, required this.endpoint, this.library, this.policyLabel,
      this.initialUrl, this.modernRequested = false, this.chromeCompatibility = false});
  final String? initialUrl;
  final bool modernRequested;
  final bool chromeCompatibility;
  final String? policyLabel;
  final BrowserLibrary? library;
  final CoreEndpoint endpoint;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _addressFocus = FocusNode();
  bool _addressEdited = false;
  bool _controlsExpanded = true;

  void _toggleControls() {
    if (_controlsExpanded) _addressFocus.unfocus();
    setState(() => _controlsExpanded = !_controlsExpanded);
  }
  String? _nativeSecurityMode;
  bool get _isOhos => Platform.operatingSystem == 'ohos' || Platform.operatingSystem == 'harmonyos';
  MethodChannel? _channel;
  final _tabs = BrowserTabs();
  late final _library = widget.library ?? BrowserLibrary();
  int _generation = 0;
  Timer? _proxyDeadline;
  bool _proxyTerminal = false;
  String? _ohosLastState;
  // UI watchdog includes platform-view creation and native's 15s ACK deadline.
  static const _ohosStartupDeadline = Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initial = widget.initialUrl == null ? null : browserAddress(widget.initialUrl!);
    if (initial != null) {
      _restoreUrl = initial.toString();
      _address.text = initial.toString();
    }
    _armOhosDeadline();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isOhos && (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive)) {
      unawaited(_persistSession());
    }
  }

  Future<void> _persistSession() async {
    if (!_ready || _closing || _switching) return;
    try {
      await _channel?.invokeMethod<bool>('persistSession');
    } catch (_) {
      // No cookie extraction or relaxed security fallback.
    }
  }

  void _armOhosDeadline() {
    _proxyDeadline?.cancel();
    _proxyTerminal = false;
    _ohosLastState = null;
    if (!_isOhos) return;
    final generation = _generation;
    _proxyDeadline = Timer(_ohosStartupDeadline, () {
      if (!mounted || _closing || generation != _generation || _ready || _proxyTerminal) return;
      _update(ohosStartupFailure(_ohosLastState, viewCreated: _channel != null));
    });
  }
  bool _switching = false;
  bool _navigationFailed = false;
  String? _restoreUrl;
  String? _lastRouteTarget;
  bool get _canSwitch => !_closing && !_switching && _channel != null && (_ready || (!_isOhos && _status == '代理不可用，禁止导航'));

  Future<void> _switch(void Function() change) async {
    if (!_canSwitch) return;
    setState(() { _switching = true; _ready = false; });
    final old = _channel!;
    try {
      if (await old.invokeMethod<bool>('close') != true) throw StateError('Close failed');
      if (!mounted) return;
      old.setMethodCallHandler(null);
      _channel = null;
      setState(() {
        change();
        _generation++;
        _nativeSecurityMode = null;
        _restoreUrl = _tabs.active.url;
        _lastRouteTarget = null;
        _addressEdited = false;
        _address.text = _restoreUrl ?? '';
        _status = '正在配置应用内代理…';
        _switching = false;
        _navigationFailed = false;
      });
      _armOhosDeadline();
    } catch (_) {
      if (mounted) setState(() {
        _switching = false;
        _status = '代理不可用，禁止导航';
      });
    }
  }

  Future<void> _saveBookmark() async {
    final url = _tabs.active.url;
    if (url == null || _switching || _closing) return;
    await _library.toggleBookmark(url);
    if (mounted) setState(() {});
  }

  Future<void> _showLibrary(bool favorites) async {
    if (_closing || _switching) return;
    final selected = await showModalBottomSheet<String>(context: context,
      builder: (sheet) => StatefulBuilder(builder: (context, redraw) {
        final urls = favorites ? _library.bookmarks : _library.history.map((v) => v.url).toList();
        return SafeArea(child: Column(children: [
          ListTile(title: Text(favorites ? '收藏夹' : '浏览历史'),
            subtitle: Text(_library.persistent ? '仅保存在本机，不保存查询参数和片段' : '仅当前会话：本地存储不可用'),
            trailing: favorites ? null : TextButton(onPressed: () async {
              await _library.clearHistory();
              if (context.mounted) redraw(() {});
            }, child: const Text('清空历史'))),
          Expanded(child: urls.isEmpty ? const Center(child: Text('暂无记录')) :
            ListView.builder(itemCount: urls.length, itemBuilder: (_, index) {
              final url = urls[index];
              return ListTile(title: Text(url, maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: _ready ? () => Navigator.pop(sheet, url) : null,
                trailing: favorites ? IconButton(tooltip: '移除收藏', icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    await _library.removeBookmark(url);
                    if (context.mounted) redraw(() {});
                  }) : null);
            })),
        ]));
      }));
    if (!mounted) return;
    setState(() {});
    if (selected != null && _ready && !_closing && !_switching) {
      _address.text = selected;
      _go();
    }
  }
  String _status = '正在配置应用内代理…';
  bool _ready = false;
  bool _closing = false;
  bool _allowPop = false;
  late final String _params = jsonEncode({
    'port': widget.endpoint.port,
    'localOnly': widget.endpoint.localOnly,
    'username': widget.endpoint.username,
    'password': widget.endpoint.password,
    'experimentalJavaScript': _isOhos && ohosExperimentalJavaScript && widget.modernRequested,
    'chromeCompatibility': _isOhos && ohosExperimentalJavaScript && widget.modernRequested && widget.chromeCompatibility,
  });

  void _update(String? state) {
    if (!mounted || _closing || _switching || (_isOhos && _proxyTerminal)) return;
    if (_isOhos && (state?.startsWith('pending') ?? false) && !_ready) _ohosLastState = state;
    if (_isOhos && (state == 'failed' || (state?.startsWith('failed:') ?? false))) {
      _proxyTerminal = true;
      _proxyDeadline?.cancel();
    }
    if (_isOhos && state == 'ready') _proxyDeadline?.cancel();
    // An older status reply must not regress a callback-confirmed session.
    if (_isOhos && _ready && (state?.startsWith('pending') ?? false)) return;
    setState(() {
      if (state == 'ready') {
        _ready = true;
        _status = '应用内代理 · 实验模式';
      } else if (state == 'pending' || (state?.startsWith('pending:') ?? false)) {
        _ready = false;
        _status = switch (state) {
          'pending:controller' => '等待 ArkWeb 控制器 [OH01]',
          'pending:bridge' => '等待 Flutter 桥接 [OH02]',
          'pending:apply' => '等待系统代理确认 [OH03]',
          'pending:registry' => '等待原生视图注册 [OH04]',
          'pending:mount' => '等待 ArkUI Web 组件进入视图树 [OH05]',
          _ => '正在配置应用内代理…',
        };
      } else if (state == 'failed' || (state?.startsWith('failed:') ?? false)) {
        _ready = false;
        _status = switch (state) {
          'failed:arguments' => '代理参数无效 [OH11]',
          'failed:proxy-api' => '系统代理 API 调用失败 [OH12]，请重启应用',
          'failed:proxy-timeout' => '系统代理未确认 [OH13]，请重启应用',
          'failed:view-timeout' => 'ArkWeb 视图创建超时 [OH14]',
          'failed:bridge-timeout' => 'ArkWeb 桥接超时 [OH15]',
          'failed:restart' => '上次代理状态未确认 [OH16]，请重启应用',
          'failed:control-missing' => '鸿蒙插件通信通道未注册 [OH21]',
          'failed:control-error' => '鸿蒙原生方法调用失败 [OH22]',
          'failed:control-timeout' => '鸿蒙插件响应超时 [OH23]',
          'failed:registry' => '原生视图未进入注册表 [OH24]',
          'failed:controller' => 'ArkUI 已构建，但 ArkWeb 未确认绑定 [OH25]',
          'failed:mount' => 'ArkUI Web 组件未进入视图树 [OH26]',
          'failed:controller-identity' => 'ArkWeb 控制器实例不一致 [OH27]',
          'failed:controller-id' => 'ArkWeb 控制器无有效 Web ID [OH28]',
          _ => '代理不可用，禁止导航',
        };
      } else if (state == 'loading') {
        _navigationFailed = false;
        _status = '正在加载网页…';
      } else if (state == 'loadError' || (_isOhos && (state?.startsWith('loadError:') ?? false))) {
        if (!_isOhos || !_navigationFailed) {
          _navigationFailed = true;
          _status = _isOhos ? ohosNavigationFailure(state!) : '网页加载失败（无直连回退）';
        }
      } else if (state == 'authError') {
        _navigationFailed = true;
        _status = '代理认证失败或不兼容';
      }
    });
    if (state == 'ready' && _restoreUrl != null) {
      final url = _restoreUrl!;
      _restoreUrl = null;
      _command('load', url);
    }
  }

  Future<void> _created(int id, int generation) async {
    final eventName = '$browserViewType/$id';
    final channel = _isOhos ? OhosControlChannel(eventName, id) : MethodChannel(eventName);
    if (!mounted || generation != _generation || _closing || _switching || (_isOhos && _proxyTerminal)) {
      try { await channel.invokeMethod<bool>('close').timeout(const Duration(seconds: 3)); } catch (_) {}
      return;
    }
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted || generation != _generation || _channel != channel || _closing || _switching) return;
      if (call.method == 'state') _update(call.arguments as String?);
      if (call.method == 'url' && _ready && !_navigationFailed &&
          call.arguments is String && browserAddress(call.arguments as String) != null) {
        final url = call.arguments as String;
        setState(() {
          // A late page-finished callback must never replace a user's draft.
          if (!_addressEdited && !_addressFocus.hasFocus) _address.text = url;
          _tabs.visited(url);
          _lastRouteTarget = Uri.parse(url).host;
          _status = '网页加载完成 · 应用内代理';
        });
        await _library.record(url);
        if (mounted) setState(() {});
      }
    });
    try {
      if (channel is OhosControlChannel) {
        bool active() => mounted && generation == _generation && _channel == channel &&
            !_closing && !_switching && !_proxyTerminal;
        final ping = await channel.ping().timeout(_ohosStartupDeadline);
        if (!active()) return;
        if (ping != 'ohos-control-v1') {
          _update('failed:control-error'); return;
        }
        // Static builds do not require securityMode before proxy startup.
        // Poll the native snapshot until actual apply ACK; never infer ready
        // from a successful method transport or missing asynchronous event.
        while (active() && !_ready) {
          final state = await channel.invokeMethod<String>('status').timeout(_ohosStartupDeadline);
          if (!active()) return;
          if (state == null) { _update('failed:control-error'); return; }
          _update(state);
          if (!active() || _ready) break;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        if (active() && _ready && ohosExperimentalJavaScript) {
          final mode = await channel.invokeMethod<String>('securityMode').timeout(_ohosStartupDeadline);
          if (active()) setState(() => _nativeSecurityMode = mode);
        }
      } else {
        final state = await channel.invokeMethod<String>('status');
        if (mounted && generation == _generation && _channel == channel) _update(state);
      }
    } catch (error) {
      if (mounted && generation == _generation && _channel == channel) {
        _update(_isOhos ? ohosBridgeFailure(error) : 'failed');
      }
    }
  }

  Future<void> _command(String method, [String? value]) async {
    if (!_ready || _closing || _switching || _channel == null) return;
    final channel = _channel!;
    if (method != 'stop') _navigationFailed = false;
    if (method == 'load' && value != null) {
      setState(() => _lastRouteTarget = Uri.parse(value).host);
    }
    try {
      final ok = await channel.invokeMethod<bool>(method, value);
      if (ok != true && mounted && channel == _channel && !_switching) {
        setState(() => _status = '操作未完成或没有可用记录');
      }
    } catch (_) {
      if (channel == _channel) _update(_isOhos ? 'loadError:bridge' : 'loadError');
    }
  }

  void _go() {
    final url = browserAddress(_address.text);
    if (url == null) {
      setState(() => _status = '请输入有效的 HTTPS 网址或搜索内容');
      return;
    }
    _addressEdited = false;
    _addressFocus.unfocus();
    _address.text = url.toString();
    setState(() {
      _status = '正在加载网页…';
      _controlsExpanded = false;
    });
    _command('load', url.toString());
  }

  Future<void> _showObservedRoute() async {
    final host = _lastRouteTarget;
    if (host == null || _closing || _switching) return;
    String message = '暂无该域名的原生路由记录';
    try {
      final result = await NativeLoopback.command({'action': 'observedRoute', 'host': host});
      if (result['observed'] == true) {
        final matches = result['matches'] as List;
        message = matches.map((m) => '${m['policy']} · ${m['rule']} · ${m['payload']}').join('\n');
      }
    } catch (_) { message = '原生连接信息不可用'; }
    if (!mounted || _closing || _switching || _lastRouteTarget != host) return;
    final probeRequested = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(host), content: Text('$message\n\n显示当前代理会话最近的真实路由决策，包含已结束连接及 REJECT；不代表请求成功，也不是单个网页的完整流量清单。\n\n连接测试仅通过当前代理向该域名 HTTPS 443 发起 HEAD 请求，不跟随重定向。'),
      actions: [
        if (_isOhos && _ready && !widget.endpoint.localOnly)
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('测试代理连接')),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('关闭')),
      ],
    ));
    if (probeRequested != true || !mounted || _closing || _switching ||
        !_ready || _lastRouteTarget != host) return;
    await _showProxyProbe(host);
  }

  Future<void> _showProxyProbe(String host) async {
    final result = ProxyProbe.run(host: host, port: widget.endpoint.port,
        username: widget.endpoint.username, password: widget.endpoint.password);
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('代理连接测试'),
      content: FutureBuilder<String>(future: result, builder: (_, snapshot) {
        return SelectableText(snapshot.hasData
            ? '$host\n' + snapshot.data!
            : '正在测试当前代理连接…');
      }),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
    ));
  }

  Future<void> _close({bool editPolicy = false}) async {
    if (_closing || _switching) return;
    setState(() { _closing = true; _ready = false; });
    try {
      final channel = _channel;
      if (channel != null && await channel.invokeMethod<bool>('close').timeout(const Duration(seconds: 5)) != true) {
        throw StateError('Native close not acknowledged');
      }
      await _library.flush();
      if (!mounted) return;
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.of(context).pop(editPolicy);
    } catch (_) {
      if (mounted) setState(() {
        _closing = false;
        _status = '原生视图关闭失败，请重试关闭';
      });
    }
  }

  Widget _surface() {
    final generation = _generation;
    void created(int id) { _created(id, generation); }
    if (Platform.isAndroid) {
      return AndroidView(viewType: browserViewType, creationParams: _params,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: created);
    }
    if (Platform.isIOS) {
      return UiKitView(viewType: browserViewType, creationParams: _params,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: created);
    }
    if (Platform.operatingSystem == 'ohos' || Platform.operatingSystem == 'harmonyos') {
      return buildOhosView(browserViewType, _params, created);
    }
    return const Center(child: Text('当前平台不支持浏览器'));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _proxyDeadline?.cancel();
    _channel?.setMethodCallHandler(null);
    _addressFocus.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.endpoint.localOnly) {
      return const Scaffold(body: Center(child: Text('本地访问尚未完成原生安全验证')));
    }
    final tabs = _tabs.tabs;
    final activeId = _tabs.active.id;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _close(); },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_controlsExpanded ? 'ClashBrowser' :
                (_tabs.active.url == null ? 'ClashBrowser' : Uri.parse(_tabs.active.url!).host),
              maxLines: 1, overflow: TextOverflow.ellipsis),
            if (!_controlsExpanded && _isOhos && ohosExperimentalJavaScript)
              Text(_nativeSecurityMode == 'modern-m144:ua-unconfirmed'
                ? 'UA 未确认 [OH43] · 隔离待验证' : '隔离待验证 · $_status',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall),
          ]),
          actions: [
            IconButton(
              tooltip: _controlsExpanded ? '收起浏览器工具栏' : '展开浏览器工具栏',
              onPressed: _closing ? null : _toggleControls,
              icon: Icon(_controlsExpanded ? Icons.expand_less : Icons.expand_more)),
            IconButton(tooltip: '关闭浏览器',
              onPressed: _closing || _switching ? null : () => _close(), icon: const Icon(Icons.close)),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            // Keep the platform view in the same child slot when chrome changes.
            // No overlay, gesture interception, or proxy/view recreation.
            Column(children: [
            if (_isOhos && _proxyTerminal) Padding(
              padding: const EdgeInsets.all(8),
              child: SelectableText('$_status；未开启直连回退。请复制此诊断码反馈。'),
            ),
            if (!_controlsExpanded && !_proxyTerminal && (!_ready || _navigationFailed))
              Text(_status, key: const Key('browser-collapsed-status'),
                style: Theme.of(context).textTheme.bodySmall),
            if (_controlsExpanded) ...[
            Wrap(alignment: WrapAlignment.end, children: [
            if (widget.policyLabel != null) IconButton(tooltip: '切换代理策略：${widget.policyLabel}',
              onPressed: _closing || _switching || _channel == null ? null : () => _close(editPolicy: true), icon: const Icon(Icons.tune)),
            IconButton(tooltip: '当前域名实际命中', onPressed: _closing || _switching || _lastRouteTarget == null ? null : _showObservedRoute, icon: const Icon(Icons.route)),
            IconButton(tooltip: '浏览历史', onPressed: _closing || _switching ? null : () => _showLibrary(false), icon: const Icon(Icons.history)),
            IconButton(tooltip: '收藏夹', onPressed: _closing || _switching ? null : () => _showLibrary(true), icon: const Icon(Icons.bookmarks_outlined)),
            ]),
            Row(children: [
              Expanded(child: SizedBox(height: 46, child: ListView.builder(
                scrollDirection: Axis.horizontal, itemCount: tabs.length,
                itemBuilder: (_, index) {
                  final tab = tabs[index];
                  return Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: InputChip(
                    label: Text(tab.url == null ? '新标签页' : Uri.parse(tab.url!).host),
                    selected: tab.id == activeId,
                    onPressed: !_canSwitch || tab.id == activeId ? null : () => _switch(() => _tabs.activate(tab.id)),
                    onDeleted: !_canSwitch ? null : () {
                      if (tab.id == _tabs.active.id) { _switch(() => _tabs.close(tab.id)); }
                      else { setState(() => _tabs.close(tab.id)); }
                    },
                  ));
                },
              ))),
              IconButton(tooltip: '新建标签页', onPressed: _canSwitch ? () => _switch(_tabs.add) : null, icon: const Icon(Icons.add)),
            ]),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                Expanded(child: TextField(
                  key: const Key('browser-address'), controller: _address,
                  focusNode: _addressFocus,
                  onChanged: (_) => _addressEdited = true,
                  enabled: !_closing, keyboardType: TextInputType.url,
                  autocorrect: false, enableSuggestions: false,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) { if (_ready) _go(); },
                  decoration: const InputDecoration(hintText: 'https://example.com'),
                )),
                IconButton(tooltip: '收藏当前网页', onPressed: _tabs.active.url == null || _switching || _closing ? null : _saveBookmark,
                  icon: Icon(_library.containsBookmark(_tabs.active.url ?? '') ? Icons.star : Icons.star_border)),
                IconButton(tooltip: '打开', onPressed: _ready ? _go : null,
                  icon: const Icon(Icons.arrow_forward)),
              ])),
            Row(children: [
              IconButton(tooltip: '刷新', onPressed: _ready ? () => _command('reload') : null,
                icon: const Icon(Icons.refresh)),
              IconButton(tooltip: '停止加载', onPressed: _ready ? () => _command('stop') : null,
                icon: const Icon(Icons.stop)),
              Expanded(child: Text(_status, key: const Key('browser-status'), style: Theme.of(context).textTheme.bodySmall)),
            ]),
            if (_isOhos && ohosExperimentalJavaScript)
              Text(switch (_nativeSecurityMode) {
                  'modern-m144' => 'M144 · JavaScript / DOM Storage · 原生 UA · 隔离待验证',
                  'modern-m144:chrome-ua' => 'M144 · Chrome 兼容 UA · JS / DOM Storage · 隔离待验证',
                  'modern-m144:ua-unconfirmed' => 'M144 · UA 设置未确认 [OH43] · 隔离待验证',
                  'static:engine' => '静态模式 · 非 M144 常青内核 [OH41]',
                  'static:setup-unavailable' => '静态模式 · 高级安全门禁不可用 [OH42]',
                  'static:requested' => '静态模式 · JavaScript / DOM Storage 已关闭',
                  _ => '等待原生模式确认',
                },
                style: Theme.of(context).textTheme.bodySmall),
            ],
            const Divider(height: 1),
            ]),
            Expanded(child: KeyedSubtree(key: ValueKey(_generation), child: _surface())),
          ]),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: BottomAppBar(
          height: 62,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                tooltip: '后退',
                onPressed: _ready ? () => _command('back') : null,
                icon: const Icon(Icons.arrow_back),
              ),
              IconButton(
                tooltip: '前进',
                onPressed: _ready ? () => _command('forward') : null,
                icon: const Icon(Icons.arrow_forward),
              ),
              IconButton(
                tooltip: '浏览器首页',
                onPressed: _closing || _switching ? null : () => _close(),
                icon: const Icon(Icons.home_outlined),
              ),
              IconButton(
                tooltip: '标签页与地址栏',
                onPressed: _closing ? null : _toggleControls,
                icon: const Icon(Icons.tab),
              ),
              PopupMenuButton<String>(
                tooltip: '更多',
                onSelected: (value) {
                  switch (value) {
                    case 'history':
                      _showLibrary(false);
                      break;
                    case 'bookmarks':
                      _showLibrary(true);
                      break;
                    case 'route':
                      _showObservedRoute();
                      break;
                    case 'policy':
                      _close(editPolicy: true);
                      break;
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'history', child: Text('浏览历史')),
                  PopupMenuItem(value: 'bookmarks', child: Text('收藏夹')),
                  PopupMenuItem(value: 'route', child: Text('当前域名路由')),
                  PopupMenuItem(value: 'policy', child: Text('代理策略')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
