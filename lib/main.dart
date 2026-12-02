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
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2458C7)),
      useMaterial3: true,
      scaffoldBackgroundColor: const Color(0xFFF5F7FB),
      appBarTheme: const AppBarTheme(centerTitle: false),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(18)),
          borderSide: BorderSide.none,
        ),
      ),
    ),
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
  final _homeAddress = TextEditingController();
  bool _settingsVisible = false;
  late final CoreAdapter _core = widget.core ?? ChannelCoreAdapter();
  late final SavedNode _savedNode = widget.savedNode ?? SavedNode();
  bool get _nodeStorageSupported => widget.savedNode != null || SavedNode.supported;
  bool _restoringNode = false;
  bool _autoStartDisabled = false;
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
      if (!mounted) return;
      if (saved == SavedNode.autoStartDisabledMarker) {
        setState(() {
          _autoStartDisabled = true;
          _nodeNotice = '已关闭自动启动；下次打开不会自动启动代理。';
        });
        return;
      }
      if (saved != null) {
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
      } else if (_savedProfileIndex != null) {
        // A saved subscription without a saved node starts its first valid
        // node once; the successful choice is then persisted for next launch.
        final index = _savedProfileIndex!;
        setState(() {
          _active = index;
          _selected = _profiles[index].nodeNames.first;
        });
      } else {
        return;
      }
      if (_policyStore == null || !_policyStore!.persistent || _policyStore!.corrupt) {
        setState(() => _nodeNotice = '策略存储不可用，代理保持关闭；请检查代理策略。');
        return;
      }
      _endpoint = await _startCore();
      if (saved == null) {
        await _rememberStartedNode();
      } else if (mounted) {
        setState(() => _nodeNotice = '已自动启动上次使用的节点');
      }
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
    if (!_nodeStorageSupported || _autoStartDisabled) return;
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
      await _savedNode.disableAutoStart();
      if (mounted) setState(() {
        _savedNodeSnapshot = null;
        _autoStartDisabled = true;
        _nodeNotice = '已取消下次自动启动；当前连接不受影响。';
      });
    } catch (_) {
      if (mounted) setState(() => _nodeNotice = '清除自动启动记录失败，请重试。');
    } finally {
      if (mounted) setState(() => _restoringNode = false);
    }
  }

  Future<void> _enableAutoStart() async {
    if (_restoringNode || _changingCore || _editingPolicy || _openingBrowser || _downloading) return;
    setState(() => _restoringNode = true);
    try {
      if (_active == null || _selected == null) {
        await _savedNode.delete();
        if (mounted) setState(() {
          _autoStartDisabled = false;
          _nodeNotice = '已恢复自动启动；保存订阅后将自动启动首个节点。';
        });
        return;
      }
      final snapshot = _profiles[_active!].startupSnapshot(_selected!);
      await _savedNode.save(snapshot);
      if (mounted) setState(() {
        _savedNodeSnapshot = snapshot;
        _autoStartDisabled = false;
        _nodeNotice = '已恢复自动启动；下次启动将恢复当前节点。';
      });
    } catch (_) {
      if (mounted) setState(() => _nodeNotice = '恢复自动启动失败，请检查安全存储。');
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
        _autoStartDisabled = false;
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

  Future<void> _openBrowser({
    String? initialUrl,
    bool modernRequested = false,
    bool chromeCompatibility = false,
  }) async {
    final endpoint = _endpoint;
    if (endpoint == null || _core.state != CoreState.listenerReady) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('代理尚未就绪；网页访问保持关闭，不会直连。')),
        );
      }
      return;
    }
    if (_openingBrowser || _restoringNode) return;
    setState(() {
      _openingBrowser = true;
      _error = null;
      _settingsVisible = false;
    });
    var editRequested = false;
    try {
      editRequested = await BrowserBridge.open(
        context,
        endpoint,
        policyLabel: _policy.mode.label,
        initialUrl: initialUrl,
        modernRequested: modernRequested,
        chromeCompatibility: chromeCompatibility,
      );
    } catch (_) {
      if (mounted) setState(() => _error = '浏览器打开失败：原生代理未就绪或不兼容。');
    } finally {
      if (mounted) setState(() => _openingBrowser = false);
    }
    if (mounted && editRequested) await _editPolicy();
  }

  void _openSettings() {
    if (_settingsVisible) return;
    setState(() => _settingsVisible = true);
  }

  void _returnHome() {
    if (!_settingsVisible) return;
    setState(() => _settingsVisible = false);
  }

  Future<void> _openHomeAddress() async {
    final uri = browserAddress(_homeAddress.text);
    if (uri == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入有效的 HTTPS 网址或搜索内容。')),
      );
      return;
    }
    if (_endpoint == null || _core.state != CoreState.listenerReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先导入订阅并启动代理；当前不会尝试直连。')),
      );
      return;
    }
    await _openBrowser(initialUrl: uri.toString());
  }

  Future<void> _openQuickLink(String url) async {
    _homeAddress.text = url;
    await _openHomeAddress();
  }

  Widget _quickSite(IconData icon, String label, String url) {
    return SizedBox(
      width: 76,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _openQuickLink(url),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: Theme.of(context).colorScheme.onPrimaryContainer),
              ),
              const SizedBox(height: 7),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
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
      // A newly imported or refreshed saved subscription is ready to use
      // immediately. Startup still goes through the normal authenticated core
      // and persisted routing policy; failures leave browser navigation closed.
      if (mounted && !_autoStartDisabled && _core.state == CoreState.offline &&
          _policyStore != null && _policyStore!.persistent && !_policyStore!.corrupt) {
        try {
          _endpoint = await _startCore();
          await _rememberStartedNode();
          if (mounted) setState(() => _settingsVisible = false);
        } catch (_) {
          if (mounted) setState(() =>
              _nodeNotice = '订阅已保存，但代理自动启动失败；网页仍保持关闭，请检查节点。');
        }
      }
    } catch (_) {
      if (mounted) setState(() {
        if (linkSaved && input != null) {
          _hasSavedLink = true;
          _url.text = input;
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
    } finally {
      if (mounted) setState(() {
        _changingCore = false;
        if (_core.state == CoreState.listenerReady) _settingsVisible = false;
      });
    }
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
    _homeAddress.dispose();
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

  Widget _buildSettingsPage() {
    final profile = _active == null ? null : _profiles[_active!];
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: '返回浏览器', onPressed: _returnHome, icon: const Icon(Icons.arrow_back)),
        title: const Text('订阅与代理设置'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('当前策略：${_policy.mode.label}'),
            OutlinedButton.icon(
              onPressed: _policyStore == null || _restoringNode || _editingPolicy ||
                      _changingCore || _openingBrowser || _downloading
                  ? null
                  : _editPolicy,
              icon: const Icon(Icons.tune),
              label: const Text('编辑代理策略'),
            ),
            if (isHarmonyUpdatePlatform)
              OutlinedButton.icon(
                onPressed: () => showHarmonyUpdate(context),
                icon: const Icon(Icons.system_update_alt),
                label: const Text('检查应用更新'),
              ),
            if (_restoringNode) const Text('正在恢复上次节点…'),
            if (_nodeNotice != null) Text(_nodeNotice!),
            if (_autoStartDisabled)
              TextButton(
                onPressed: _restoringNode || _changingCore || _editingPolicy || _openingBrowser || _downloading
                    ? null : _enableAutoStart,
                child: const Text('恢复自动启动'),
              )
            else if (_savedNodeSnapshot != null)
              TextButton(
                onPressed: _restoringNode || _changingCore || _editingPolicy || _openingBrowser
                    ? null : _forgetSavedNode,
                child: const Text('取消下次自动启动'),
              ),
            if (_policyStore?.corrupt == true) const Text('策略文件损坏，已回退严格模式，请检查配置。'),
            if (_core.state != CoreState.listenerReady || _endpoint == null)
              const Text('代理未就绪 · 浏览器网络已禁用')
            else ...[
              const Text('代理内核已启动 · 浏览器仅接受 HTTPS 网页'),
              const Text('网页只在 ArkWeb 原生代理确认后加载；失败时不会直连。'),
              FilledButton(onPressed: _restoringNode || _openingBrowser || _changingCore || _editingPolicy ? null : _openBrowser,
                child: const Text('打开浏览器')),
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
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              minLines: 3,
              maxLines: null,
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

  Widget _buildHomePage() {
    final ready = _endpoint != null && _core.state == CoreState.listenerReady;
    final hasProfile = _profiles.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Image.asset('assets/icons/clashbrowser.png', width: 32, height: 32),
            const SizedBox(width: 10),
            const Expanded(child: Text('ClashBrowser', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '订阅与节点管理',
            onPressed: _openSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (value) {
              switch (value) {
                case 'settings':
                  _openSettings();
                  break;
                case 'policy':
                  _editPolicy();
                  break;
                case 'modern-native':
                  _openBrowser(modernRequested: true);
                  break;
                case 'modern-chrome':
                  _openBrowser(modernRequested: true, chromeCompatibility: true);
                  break;
                case 'update':
                  if (isHarmonyUpdatePlatform) showHarmonyUpdate(context);
                  break;
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'settings', child: Text('订阅与节点管理')),
              const PopupMenuItem(value: 'policy', child: Text('代理策略')),
              if (ohosExperimentalJavaScript)
                const PopupMenuItem(value: 'modern-native', child: Text('现代网页模式 · 鸿蒙 UA（实验）')),
              if (ohosExperimentalJavaScript)
                const PopupMenuItem(value: 'modern-chrome', child: Text('现代网页模式 · Chrome 移动 UA（实验）')),
              if (isHarmonyUpdatePlatform)
                const PopupMenuItem(value: 'update', child: Text('检查应用更新')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            Card(
              elevation: 0,
              color: ready
                  ? const Color(0xFFEAF6EF)
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(
                      ready ? Icons.shield_rounded : Icons.shield_outlined,
                      size: 34,
                      color: ready ? const Color(0xFF16834A) : Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _restoringNode
                                ? '正在恢复代理'
                                : ready ? '代理内核已就绪' : '代理未就绪',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            ready
                                ? (_selected ?? '已连接') + ' · 网页在原生代理确认后加载'
                                : '网页访问保持关闭；不会自动切换到直连',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (_restoringNode)
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      IconButton(
                        tooltip: '代理设置',
                        onPressed: _openSettings,
                        icon: const Icon(Icons.tune),
                      ),
                  ],
                ),
              ),
            ),
            if (_nodeNotice != null) ...[
              const SizedBox(height: 8),
              Text(_nodeNotice!, style: Theme.of(context).textTheme.bodySmall),
            ],
            if (_policyStore?.corrupt == true)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('代理策略文件异常，已保持严格关闭。请进入设置检查。'),
              ),
            const SizedBox(height: 24),
            Text('搜索或输入网址', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: TextField(
                  key: const Key('home-address'),
                  controller: _homeAddress,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _openHomeAddress(),
                  decoration: InputDecoration(
                    hintText: '输入网址或搜索内容',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: '清空输入',
                      onPressed: _homeAddress.clear,
                      icon: const Icon(Icons.close),
                    ),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: ready ? _openHomeAddress : null,
              icon: const Icon(Icons.open_in_browser),
              label: const Text('打开网页'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
            if (!ready) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _openSettings,
                icon: const Icon(Icons.add_link),
                label: Text(hasProfile ? '管理节点并启动代理' : '导入订阅或节点'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ],
            const SizedBox(height: 28),
            Text('常用网站', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                _quickSite(Icons.search, 'Google', 'https://www.google.com'),
                _quickSite(Icons.play_circle_outline, 'YouTube', 'https://www.youtube.com'),
                _quickSite(Icons.code, 'GitHub', 'https://github.com'),
                _quickSite(Icons.menu_book_outlined, 'Wikipedia', 'https://www.wikipedia.org'),
              ],
            ),
            const SizedBox(height: 22),
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.tune),
                    title: const Text('代理策略'),
                    subtitle: Text(_policy.mode.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _editPolicy,
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: const Text('订阅、节点与高级设置'),
                    subtitle: const Text('导入订阅、切换节点、检查原生内核'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _openSettings,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'ClashBrowser 只代理应用内网页流量，不接管设备上的其他应用。代理未确认时不会加载网页。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: 0,
        onDestinationSelected: (index) {
          if (index == 1) _editPolicy();
          if (index == 2) _openSettings();
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.public), label: '浏览'),
          NavigationDestination(icon: Icon(Icons.tune), label: '代理'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: '设置'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_settingsVisible,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _settingsVisible) _returnHome();
      },
      child: _settingsVisible ? _buildSettingsPage() : _buildHomePage(),
    );
  }
}
