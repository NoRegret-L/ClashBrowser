import 'package:flutter/material.dart';

import 'core/subscription.dart';
import 'core/native_probe.dart';
import 'core/core_adapter.dart';
import 'core/subscription_link.dart';
import 'core/saved_subscription.dart';
import 'core/saved_subscription_file.dart';
import 'core/saved_node.dart';
import 'core/browser.dart';
import 'core/update_link.dart';
import 'core/routing_policy.dart';
import 'core/routing_policy_page.dart';

void main() => runApp(const ClashBrowser());

class ClashBrowser extends StatelessWidget {
  const ClashBrowser({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ClashBrowser',
    theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
    home: const SubscriptionScreen(),
  );
}

class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key, this.savedNode, this.core, this.policyStore});
  final SavedNode? savedNode;
  final CoreAdapter? core;
  final RoutingPolicyStore? policyStore;

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  final _yaml = TextEditingController();
  final _url = TextEditingController();
  late final CoreAdapter _core = widget.core ?? ChannelCoreAdapter();
  late final SavedNode _savedNode = widget.savedNode ?? SavedNode();
  bool get _nodeStorageSupported => widget.savedNode != null || SavedNode.supported;
  bool _restoringNode = false;
  String? _savedNodeSnapshot;
  String? _nodeNotice;
  RoutingPolicy _policy = RoutingPolicy();
  RoutingPolicyStore? _policyStore;
  bool _editingPolicy = false;
  final _savedSubscription = SavedSubscriptionLink();
  final _savedSubscriptionFile = SavedSubscriptionFile();
  int? _savedProfileIndex;
  bool _restoringLink = false;
  bool _hasSavedLink = false;
  bool _hasSavedFile = false;
  String? _storageNotice;

  @override
  void initState() {
    super.initState();
    if (_nodeStorageSupported) {
      _restoringNode = true;
      if (SavedSubscriptionLink.supported) _restoringLink = true;
      _restoreStartup();
    } else {
      _restorePolicy();
    }
  }

  Future<void> _restoreStartup() async {
    try {
      // Policy must be restored before any listener can be started.
      await _restorePolicy();
      if (!mounted) return;
      if (SavedSubscriptionLink.supported) await _restoreSubscription();
      if (!mounted) return;
      if (SavedSubscriptionFile.supported) await _restoreSavedSubscriptionFile();
      if (!mounted) return;
      final saved = await _savedNode.read();
      if (!mounted || saved == null) return;
      final lastNode = SubscriptionProfile.restoreStartupSnapshot(saved);
      final lastName = lastNode.nodeNames.single;
      final savedIndex = _savedProfileIndex;
      if (savedIndex != null && _profiles[savedIndex].nodeNames.contains(lastName)) {
        setState(() {
          _savedNodeSnapshot = saved;
          _active = savedIndex;
          _selected = lastName;
        });
      } else {
        setState(() {
          _savedNodeSnapshot = saved;
          _profiles.add(lastNode);
          _active = _profiles.length - 1;
          _selected = lastName;
        });
      }
      if (_policyStore == null || !_policyStore!.persistent || _policyStore!.corrupt) {
        setState(() => _nodeNotice = '策略存储不可用，未自动启动；请检查代理策略。');
        return;
      }
      _endpoint = await _startCore();
      if (mounted) setState(() => _nodeNotice = '已自动启动上次使用的节点');
    } catch (_) {
      if (mounted) setState(() {
        _endpoint = null;
        _nodeNotice = '上次节点恢复失败，请检查节点或手动重试；未开启直连回退。';
      });
    } finally {
      if (mounted) setState(() => _restoringNode = false);
    }
  }

  Future<void> _rememberStartedNode() async {
    if (!_nodeStorageSupported) return;
    final snapshot = _profiles[_active!].startupSnapshot(_selected!);
    try {
      await _savedNode.save(snapshot);
      if (mounted) setState(() {
        _savedNodeSnapshot = snapshot;
        _nodeNotice = '已记住此节点，下次打开自动启动。';
      });
    } catch (_) {
      // Never silently retain a different old node after a failed replacement.
      try {
        await _savedNode.delete();
        if (mounted) setState(() {
          _savedNodeSnapshot = null;
          _nodeNotice = '节点已启动，但无法安全保存；下次需手动启动。';
        });
      } catch (_) {
        if (mounted) setState(() => _nodeNotice =
            '节点已启动，但无法更新或清除旧记录；下次可能恢复旧节点，请检查安全存储。');
      }
    }
  }

  Future<void> _forgetSavedNode() async {
    if (_restoringNode || _changingCore || _editingPolicy || _openingBrowser) return;
    setState(() => _restoringNode = true);
    try {
      await _savedNode.delete();
      if (mounted) setState(() {
        _savedNodeSnapshot = null;
        _nodeNotice = '已取消下次自动启动；当前连接不受影响。';
      });
    } catch (_) {
      if (mounted) setState(() => _nodeNotice = '清除自动启动记录失败，请重试。');
    } finally {
      if (mounted) setState(() => _restoringNode = false);
    }
  }

  Future<void> _restoreSubscription() async {
    try {
      final saved = await _savedSubscription.read();
      if (mounted && saved != null) setState(() {
        _url.text = saved;
        _hasSavedLink = true;
      });
    } catch (_) {
      if (mounted) setState(() => _storageNotice = '安全存储不可用，请手动导入。');
    } finally {
      if (mounted) setState(() => _restoringLink = false);
    }
  }

  Future<void> _restoreSavedSubscriptionFile() async {
    try {
      final source = await _savedSubscriptionFile.read();
      if (source == null) return;
      final profile = SubscriptionProfile.parse(source);
      if (!mounted) return;
      setState(() {
        _profiles.add(profile);
        _savedProfileIndex = _profiles.length - 1;
        _active = _savedProfileIndex;
        _selected = profile.nodeNames.first;
        _hasSavedFile = true;
      });
    } catch (_) {
      if (mounted) setState(() =>
          _storageNotice = '本地订阅文件读取或校验失败；未自动联网刷新。');
    }
  }

  Future<void> _forgetSubscription() async {
    if (_restoringLink || _downloading || _locked) return;
    setState(() { _restoringLink = true; _storageNotice = null; });
    final savedIndex = _savedProfileIndex;
    try {
      if (_nodeStorageSupported) await _savedNode.delete();
      if (SavedSubscriptionFile.supported) await _savedSubscriptionFile.delete();
      if (SavedSubscriptionLink.supported) await _savedSubscription.delete();
      if (!mounted) return;
      setState(() {
        if (savedIndex != null && savedIndex < _profiles.length) {
          _profiles.removeAt(savedIndex);
          if (_active == savedIndex) {
            _active = _profiles.isEmpty ? null : 0;
            _selected = _profiles.isEmpty ? null : _profiles.first.nodeNames.first;
          } else if (_active != null && _active! > savedIndex) {
            _active = _active! - 1;
          }
        }
        _savedProfileIndex = null;
        _savedNodeSnapshot = null;
        _hasSavedLink = false;
        _hasSavedFile = false;
        _url.clear();
      });
    } catch (_) {
      if (mounted) setState(() =>
          _storageNotice = '删除订阅文件或安全存储记录失败；请重试并检查本机存储。');
    } finally {
      if (mounted) setState(() => _restoringLink = false);
    }
  }

  Future<void> _restorePolicy() async {
    final store = widget.policyStore ?? await RoutingPolicyStore.open();
    final policy = await store.restore();
    if (mounted) setState(() { _policy = policy; _policyStore = store; });
  }

  Future<void> _editPolicy() async {
    final store = _policyStore;
    if (store == null || _restoringNode || _editingPolicy || _changingCore || _openingBrowser || _downloading) return;
    setState(() => _editingPolicy = true);
    try {
      final next = await Navigator.push<RoutingPolicy>(context, MaterialPageRoute(
          builder: (_) => RoutingPolicyPage(policy: _policy, store: store)));
      if (!mounted || next == null) return;
      final restart = _core.state == CoreState.listenerReady;
      setState(() { _policy = next; _endpoint = null; _error = null; });
      if (restart) {
        await _core.stop();
        _endpoint = await _startCore();
      }
    } catch (_) {
      if (mounted) setState(() => _error = '策略已保存但代理重启失败，网页保持禁用。');
    } finally {
      if (mounted) setState(() => _editingPolicy = false);
    }
  }

  Future<CoreEndpoint> _startCore() => _core.start(_profiles[_active!],
      selectedNode: _selected!, routingMode: _policy.mode,
      adBlock: _policy.adBlock, customRules: _policy.rules);
  bool _downloading = false;
  bool _changingCore = false;
  bool _openingBrowser = false;
  CoreEndpoint? _endpoint;

  Future<void> _openBrowser() async {
    final endpoint = _endpoint;
    if (endpoint == null || _core.state != CoreState.listenerReady || _openingBrowser || _restoringNode) return;
    setState(() { _openingBrowser = true; _error = null; });
    var editRequested = false;
    try {
      editRequested = await BrowserBridge.open(context, endpoint, policyLabel: _policy.mode.label);
    } catch (_) {
      if (mounted) setState(() => _error = '浏览器打开失败：原生代理未就绪或不兼容。');
    } finally {
      if (mounted) setState(() => _openingBrowser = false);
    }
    if (mounted && editRequested) await _editPolicy();
  }
  bool get _locked => _restoringNode || _changingCore || _editingPolicy || _core.state != CoreState.offline;

  Future<void> _download() => _loadSubscription(refresh: false);

  Future<void> _refreshSubscription() => _loadSubscription(refresh: true);

  Future<void> _loadSubscription({required bool refresh}) async {
    if (_downloading) return;
    setState(() { _downloading = true; _error = null; });
    var linkSaved = false;
    var fileSaved = false;
    String? input;
    try {
      input = refresh
          ? (await _savedSubscription.read() ?? _url.text.trim())
          : _url.text.trim();
      final source = await SubscriptionLink.fetchSource(input);
      final profile = SubscriptionProfile.parse(source);
      if (SavedSubscriptionLink.supported) {
        await _savedSubscription.save(input);
        linkSaved = true;
      }
      // Clear a removed last node before replacing the saved source. If this
      // secure deletion fails, retain the old file rather than restore stale credentials.
      if (_savedNodeSnapshot != null) {
        final previousName = SubscriptionProfile
            .restoreStartupSnapshot(_savedNodeSnapshot!).nodeNames.single;
        if (!profile.nodeNames.contains(previousName)) {
          if (_nodeStorageSupported) await _savedNode.delete();
          _savedNodeSnapshot = null;
        }
      }
      if (SavedSubscriptionFile.supported) {
        await _savedSubscriptionFile.save(source);
        fileSaved = true;
      }
      if (!mounted) return;
      setState(() {
        final savedIndex = _savedProfileIndex;
        if (refresh && savedIndex != null && savedIndex < _profiles.length) {
          final previousSelection = _active == savedIndex ? _selected : null;
          _profiles[savedIndex] = profile;
          if (_active == savedIndex) {
            _selected = previousSelection != null && profile.nodeNames.contains(previousSelection)
                ? previousSelection : profile.nodeNames.first;
          }
        } else {
          _profiles.add(profile);
          _savedProfileIndex = _profiles.length - 1;
          _active = _savedProfileIndex;
          _selected = profile.nodeNames.first;
        }
        _url.text = input!;
        _hasSavedLink = linkSaved || (refresh && _hasSavedLink);
        _hasSavedFile = fileSaved || (refresh && _hasSavedFile);
        if (SavedSubscriptionFile.supported && !fileSaved) {
          _storageNotice = '完整订阅文件未能保存；当前节点仅在本次运行中可用。';
        } else if (SavedSubscriptionLink.supported && !_hasSavedLink) {
          _storageNotice = '订阅文件已保存，但订阅链接未能安全保存；下次刷新需重新输入链接。';
        } else {
          _storageNotice = null;
        }
      });
    } catch (_) {
      if (mounted) setState(() {
        if (linkSaved && input != null) {
          _hasSavedLink = true;
          _url.text = input!;
        }
        if (linkSaved && SavedSubscriptionFile.supported && !fileSaved) {
          _storageNotice = '订阅链接已保存，但完整订阅文件写入失败；请再次手动刷新。';
        }
        _error = '订阅下载、校验或保存失败；原有本地订阅保持不变。';
      });
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _toggleCore() async {
    if (_restoringNode || _changingCore || _editingPolicy || _openingBrowser || _downloading) return;
    setState(() { _changingCore = true; _error = null; });
    try {
      if (_core.state == CoreState.offline) {
        _endpoint = await _startCore();
        if (mounted) await _rememberStartedNode();
      } else {
        _endpoint = null;
        await _core.stop();
      }
    } catch (_) {
      if (mounted) setState(() => _error = '内核操作失败，网页保持禁用。');
    } finally { if (mounted) setState(() => _changingCore = false); }
  }
  final _profiles = <SubscriptionProfile>[];
  int? _active;
  String? _selected;
  String? _error;
  String? _nativeStatus;
  bool _probing = false;

  Future<void> _probe() async {
    setState(() => _probing = true);
    final result = await NativeCoreProbe.inspect();
    if (!mounted) return;
    setState(() {
      _nativeStatus = result;
      _probing = false;
    });
  }

  @override
  void dispose() {
    _yaml.dispose();
    _url.dispose();
    super.dispose();
  }

  void _import() {
    try {
      final profile = SubscriptionProfile.parse(_yaml.text);
      setState(() {
        _profiles.add(profile);
        _active = _profiles.length - 1;
        _selected = profile.nodeNames.first;
        _error = null;
        _yaml.clear();
      });
    } on FormatException {
      setState(() => _error = '导入失败：格式、节点类型或选项不受支持。');
    }
  }

  Future<void> _remove() async {
    final active = _active;
    if (active == null || _locked) return;
    if (_savedProfileIndex == active) {
      await _forgetSubscription();
      return;
    }
    final saved = _savedNodeSnapshot;
    if (saved != null && _profiles[active].nodeNames.any((name) =>
        _profiles[active].startupSnapshot(name) == saved)) {
      await _forgetSavedNode();
      if (!mounted || _savedNodeSnapshot != null) return;
    }
    setState(() {
      _profiles.removeAt(active);
      if (_savedProfileIndex != null && _savedProfileIndex! > active) {
        _savedProfileIndex = _savedProfileIndex! - 1;
      }
      _active = _profiles.isEmpty ? null : 0;
      _selected = _profiles.isEmpty ? null : _profiles.first.nodeNames.first;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final profile = _active == null ? null : _profiles[_active!];
    return Scaffold(
      appBar: AppBar(title: const Text('ClashBrowser'), actions: [
        if (isHarmonyUpdatePlatform)
          IconButton(tooltip: '应用更新', icon: const Icon(Icons.system_update_alt),
            onPressed: () => showHarmonyUpdate(context)),
        IconButton(tooltip: '代理策略', icon: const Icon(Icons.tune),
          onPressed: _policyStore == null || _restoringNode || _editingPolicy || _changingCore || _openingBrowser || _downloading ? null : _editPolicy),
      ]),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('当前策略：${_policy.mode.label}'),
            if (_restoringNode) const Text('正在恢复上次节点…'),
            if (_nodeNotice != null) Text(_nodeNotice!),
            if (_savedNodeSnapshot != null)
              TextButton(onPressed: _restoringNode || _changingCore || _editingPolicy || _openingBrowser ? null : _forgetSavedNode,
                child: const Text('取消下次自动启动')),
            if (_policyStore?.corrupt == true) const Text('策略文件损坏，已回退严格模式，请检查配置。'),
            if (_core.state != CoreState.listenerReady || _endpoint == null)
              const Text('代理未就绪 · 浏览器网络已禁用')
            else ...[
              const Text('本地代理已启动 · 浏览器实验模式（仅 HTTPS）'),
              const Text('需真机验证代理认证及流量隔离；不要用于敏感会话。'),
              FilledButton(onPressed: _restoringNode || _openingBrowser || _changingCore || _editingPolicy ? null : _openBrowser,
                child: const Text('打开实验浏览器')),
            ],
            OutlinedButton(
              onPressed: _probing ? null : _probe,
              child: const Text('检查原生内核'),
            ),
            if (_nativeStatus != null) Text(_nativeStatus!),
            const SizedBox(height: 16),
            const Text('仅导入 Clash YAML 中的节点，不应用原订阅规则或网络设置。'),
            Text(SavedSubscriptionFile.supported
                ? '完整订阅文件保存在本机应用私有目录；订阅链接和上次启动节点使用系统安全存储。重启后可离线恢复全部节点。'
                : '订阅和节点仅保存在当前会话。'),
            const Text('切换已保存订阅中的节点只读取本地文件，不重新下载。只有手动刷新才请求订阅服务器。'),
            const Text('订阅下载使用直连 HTTPS，不经过浏览器代理；原订阅规则和网络设置不会导入。'),
            if (_storageNotice != null) Text(_storageNotice!),
            TextField(controller: _url, enabled: !_locked && !_downloading && !_restoringLink,
              obscureText: true, autocorrect: false, enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Clash HTTPS 订阅链接')),
            FilledButton(onPressed: _locked || _downloading || _restoringLink ? null : _download,
              child: Text(_downloading ? '下载中' : '下载并保存订阅')),
            if (_hasSavedLink) OutlinedButton(
              onPressed: _locked || _downloading || _restoringLink ? null : _refreshSubscription,
              child: const Text('手动刷新订阅')),
            if (_hasSavedLink || _hasSavedFile) TextButton(
              onPressed: _locked || _downloading || _restoringLink ? null : _forgetSubscription,
              child: const Text('忘记保存的订阅')),
            TextField(
              key: const Key('yaml-input'),
              controller: _yaml,
              enabled: !_locked && !_downloading,
              minLines: 3,
              maxLines: 6,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: '粘贴 Clash YAML'),
            ),
            FilledButton(onPressed: _locked || _downloading ? null : _import, child: const Text('导入节点')),
            if (_error != null) Text(_error!),
            if (profile != null) ...[
              DropdownButton<int>(
                value: _active,
                isExpanded: true,
                items: [
                  for (var i = 0; i < _profiles.length; i++)
                    DropdownMenuItem(value: i, child: Text('配置 ${i + 1}')),
                ],
                onChanged: _locked || _downloading ? null : (i) {
                  if (i == null) return;
                  setState(() {
                    _active = i;
                    _selected = _profiles[i].nodeNames.first;
                  });
                },
              ),
              Text('已导入 ${profile.nodeNames.length} 个节点'),
              if (profile.ignoredSections.isNotEmpty)
                const Text('已忽略原订阅的非节点设置；使用应用内置规则。'),
              DropdownButton<String>(
                key: const Key('node-select'),
                value: _selected,
                isExpanded: true,
                items: [
                  for (final name in profile.nodeNames)
                    DropdownMenuItem(value: name, child: Text(name,
                      overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _locked || _downloading ? null : (name) => setState(() => _selected = name),
              ),
              OutlinedButton(onPressed: _locked || _downloading ? null : _remove, child: const Text('删除配置')),
              FilledButton(onPressed: _policyStore == null || _restoringNode || _editingPolicy || _changingCore || _downloading || _openingBrowser ? null : _toggleCore,
                child: Text(_core.state == CoreState.offline ? '启动本地代理' : '停止本地代理')),
            ],
          ],
        ),
      ),
    );
  }
}
