const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const root = path.resolve(__dirname, '../AiraBrowser/entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const runtime = read('services/proxy/MihomoBrowserProxyRuntime.ets');
const boot = read('app/bootstrap/BrowserAppRuntime.ets');
const host = read('core/browser/BrowserWebHostCoordinator.ets');
const node = read('core/web/HostedWebNode.ets');
const shell = read('core/browser/BrowserShellLifecycleCoordinator.ets');
const refresh = read('core/browser/BrowserProxyRuntimeRefreshCoordinator.ets');
const policy = read('services/password/HttpAuthCredentialPolicyService.ets');
const store = read('services/proxy/MihomoProxySessionStore.ets');
const prompt = read('core/browser/BrowserWebCapabilityPromptApplicationCoordinator.ets');

// Run the actual small state-machine classes with the ArkWeb/native boundary mocked.
function loadClass(source, name, globals = {}) {
  const code = source.replace(/^import [\s\S]*?;\r?\n/gm, '').replace(/^export /gm, '');
  return vm.runInNewContext(stripTypeScriptTypes(code) + '\n' + name, globals);
}
function newRuntime(requestRefresh = () => {}, settingsRepository = { initialize: async () => {} }) {
  class Stub {}
  const Runtime = loadClass(runtime, 'MihomoBrowserProxyRuntime', {
    MihomoNativeService: Stub, MihomoSecureStorageService: Stub, MihomoProxyConfigBuilder: Stub,
    hilog: { info: () => {} },
    sharedMihomoSettingsRepository: settingsRepository,
    sharedBrowserProxyRuntimeRefreshCoordinator: { requestRefresh }
  });
  return new Runtime();
}
test('cold start gates network until readiness; local URLs stay usable', async () => {
  const r = newRuntime();
  let acknowledge;
  let starts = 0;
  const ports = [];
  r.applyProxy = port => { ports.push(port); return new Promise(resolve => { acknowledge = resolve; }); };
  r.autoStartFromSavedProfile = async () => { starts++; };
  const first = r.initialize({});
  assert.equal(r.initialize({}), first);
  await r.restoreAfterForeground();
  assert.equal(ports.length, 1);
  assert.equal(r.canStartWebNavigation('HTTPS://example.com'), false);
  assert.equal(r.canLoadUrl('https://example.com'), false);
  assert.equal(r.canStartWebNavigation('file:///local'), true);
  assert.equal(starts, 0);
  acknowledge();
  await first;
  assert.equal(starts, 1);
  assert.equal(r.canStartWebNavigation('https://example.com'), false);
  r.session = { port: 12345 };
  r.proxyReady = true;
  assert.equal(r.canStartWebNavigation('https://example.com'), true);
  r.proxyApplyUncertain = true;
  assert.equal(r.canStartWebNavigation('https://example.com'), false);
});
test('initial proxy failure remains closed and does not start saved profile', async () => {
  const r = newRuntime();
  r.applyProxy = async () => { throw Error('mock acknowledgement failed'); };
  r.autoStartFromSavedProfile = async () => { assert.fail('must not auto-start'); };
  await r.initialize({});
  assert.equal(r.status(), 'proxy-init-failed');
  assert.equal(r.canLoadUrl('https://example.com'), false);
});
test('foreground acknowledgement failure closes the navigation gate', async () => {
  const r = newRuntime();
  r.session = { port: 12345 };
  r.proxyReady = true;
  r.applyProxy = async port => { assert.equal(port, 12345); throw Error('mock failure'); };
  await r.restoreAfterForeground();
  assert.equal(r.canStartWebNavigation('https://example.com'), false);
  assert.equal(r.status(), 'proxy-restore-uncertain');
});
test('refresh generations are visible to late and independent subscribers', () => {
  const Coordinator = loadClass(refresh, 'BrowserProxyRuntimeRefreshCoordinator');
  const r = new Coordinator();
  r.requestRefresh();
  assert.equal(r.getGeneration(), 1);
  let seen = 0;
  r.subscribe(() => { throw Error('detached shell'); });
  const key = r.subscribe(() => { seen = r.getGeneration(); });
  r.requestRefresh();
  assert.equal(seen, 2);
  assert.equal(r.getGeneration(), 2);
  r.unsubscribe(key);
  r.requestRefresh();
  assert.equal(seen, 2);
  assert.equal(r.getGeneration(), 3);
});
test('real lifecycle hooks enforce the gate before building active and preview WebViews', () => {
  for (const [method, tab] of [['syncActive(input:', 'activeTab'], ['syncPreview(input:', 'previewTab']]) {
    const body = host.slice(host.indexOf(method));
    const gate = body.indexOf('canStartWebNavigation(');
    const ensure = body.indexOf('this.ensureController(');
    assert.ok(gate >= 0 && gate < ensure);
    assert.ok(body.slice(gate, ensure).includes(tab + '.pendingUrl'));
  }
  assert.ok(boot.indexOf('sharedMihomoBrowserProxyRuntime.initialize(abilityContext)') <
    boot.indexOf('export function initializeBrowserAppRuntime('));
  assert.match(node, /config\.networkInterceptEnabled === false &&\s*sharedMihomoBrowserProxyRuntime\.isReady\(\)/);
  assert.match(shell, /this\.bindProxyRuntimeRefreshUpdates\(\);\s*this\.consumePendingProxyRuntimeRefresh\(\);/);
  assert.match(shell, /generation <= this\.lastProxyRuntimeRefreshGeneration/);
  assert.ok(runtime.indexOf('this.proxyReady = true;') < runtime.indexOf('sharedBrowserProxyRuntimeRefreshCoordinator.requestRefresh();'));
});

test('each independent matching Mihomo challenge gets credentials, never a realm-wide quota', () => {
  const Store = loadClass(store, 'MihomoProxySessionStore');
  const session = new Store();
  session.set({ host: '127.0.0.1', port: 12345, username: 'test-user', password: 'test-secret', realm: 'test-realm' });
  const Policy = loadClass(policy, 'HttpAuthCredentialPolicyService', {
    sharedMihomoProxySessionStore: session, sharedAppProxyHostResolutionService: {}
  });
  const p = new Policy();
  for (const host of ['127.0.0.1', '127.0.0.1:12345', 'http://127.0.0.1:12345', '127.0.0.1']) {
    const d = p.resolveProxyCredentialDecision(host, 'test-realm', {});
    assert.equal(d.shouldAutoConfirm, true);
    assert.equal(d.username, 'test-user');
    assert.equal(d.password, 'test-secret');
  }
  for (const [host, realm] of [['example.com', 'test-realm'], ['127.0.0.1:9999', 'test-realm'], ['127.0.0.1', 'wrong-realm']]) {
    const d = p.resolveProxyCredentialDecision(host, realm, {});
    assert.equal(d.shouldAutoConfirm, false);
    assert.equal(d.password, '');
  }
  session.clear();
  assert.equal(p.resolveProxyCredentialDecision('127.0.0.1', 'test-realm', {}).shouldAutoConfirm, false);
  session.set({host: '127.0.0.1', port: 12346, username: 'new-user', password: 'new-secret', realm: 'new-realm'});
  assert.equal(p.resolveProxyCredentialDecision('127.0.0.1', 'test-realm', {}).shouldAutoConfirm, false);
  assert.equal(p.resolveProxyCredentialDecision('127.0.0.1', 'new-realm', {}).password, 'new-secret');
  assert.match(prompt, /if \(!event\.handler\.confirm\(credentialDecision\.username, credentialDecision\.password\)\) \{\s*event\.handler\.cancel\(\)/);
});
test('foreground reapply blocks early requests, joins lifecycle exclusion, and refreshes only on demand', async () => {
  let refreshes = 0;
  const r = newRuntime(() => refreshes++);
  r.session = { port: 12345 };
  r.proxyReady = true;
  let acknowledge;
  r.applyProxy = port => {
    assert.equal(port, 12345);
    r.proxyApplyInFlight = true;
    return new Promise(resolve => { acknowledge = () => { r.proxyApplyInFlight = false; resolve(); }; });
  };
  let pending = r.restoreAfterForeground();
  assert.equal(r.isReady(), false);
  assert.equal(r.canStartWebNavigation('https://example.com'), false);
  assert.equal(r.canLoadUrl('https://example.com'), false);
  assert.equal(r.canStartWebNavigation('file:///local'), true);
  await assert.rejects(r.stop(), /代理操作正在进行/);
  acknowledge();
  await pending;
  assert.equal(r.isReady(), true);
  assert.equal(refreshes, 1);
  pending = r.restoreAfterForeground();
  acknowledge();
  await pending;
  assert.equal(refreshes, 1);
});

test('warm profile cold start uses one encrypted node with zero subscription requests and zero selection writes', async () => {
  const settings = { autoStart: true, routingMode: 'strict' };
  const r = newRuntime(() => {}, { read: async () => settings });
  r.context = {};
  const node = { name: 'node', type: 'http', server: 'proxy.example', port: 443, config: {name:'node'} };
  const values = new Map([['subscription_url','https://example.com/sub'],['selected_node','node'],
    ['selected_profile', JSON.stringify({subscriptionUrl:'https://example.com/sub', node})]]);
  r.secureStorage = { read: async key => values.get(key), write: async () => assert.fail('cache-hit write') };
  r.nativeService = { fetchSubscription: async () => assert.fail('cache-hit fetch'), parseSubscription: async () => assert.fail('cache-hit parse') };
  let calls = 0;
  r.startSession = async (n,s,persist) => { calls++; assert.equal(n.name,'node'); assert.equal(s,settings); assert.equal(persist,false); };
  await r.autoStartFromSavedProfile();
  assert.equal(calls,1);
});
test('legacy, corrupt and mismatched profiles fetch once and persist a validated selected node', async () => {
  for (const snapshot of [undefined, '{', JSON.stringify({subscriptionUrl:'https://old.example/sub',node:{name:'node',config:{}}})]) {
    const settings = {autoStart:true,routingMode:'strict'};
    const r = newRuntime(() => {}, {read:async()=>settings});
    r.context = {};
    const values = new Map([['subscription_url','https://example.com/sub'],['selected_node','node'],['selected_profile',snapshot]]);
    r.secureStorage = {read:async key=>values.get(key)};
    let fetches=0, parses=0, starts=0;
    r.nativeService={fetchSubscription:async()=>{fetches++;return 'source'},parseSubscription:async()=>{parses++;return [{name:'node',config:{}}]}};
    r.startSession=async (node,s,persist)=>{starts++;assert.equal(node.name,'node');assert.equal(persist,true)};
    await r.autoStartFromSavedProfile();
    assert.equal(fetches,1);assert.equal(parses,1);assert.equal(starts,1);
  }
});
test('subscription refresh invalidates encrypted snapshot before updating URL', async () => {
  const r = newRuntime();
  const changes=[];
  r.secureStorage={read:async()=> 'https://old.example/sub',remove:async key=>changes.push('remove:'+key),write:async key=>changes.push('write:'+key)};
  r.nativeService={fetchSubscription:async()=> 'source',parseSubscription:async()=>[{name:'node',config:{}}]};
  await r.fetchNodes('https://example.com/sub');
  assert.deepEqual(changes,['remove:selected_profile','remove:selected_node','write:subscription_url']);
});
test('oversized profile never falls back to a plaintext file', async () => {
  const r = newRuntime();
  const operations=[];
  r.secureStorage={read:async()=> 'https://example.com/sub',remove:async key=>operations.push('remove:'+key),write:async key=>{operations.push('write:'+key);throw Error('asset size')}};
  await r.saveCachedNode({name:'node',config:{password:'secret'}});
  assert.deepEqual(operations,['remove:selected_profile','write:selected_profile']);
});
test('rule reuse is package-manifest bound and native repair is bounded', () => {
  const rules=read('services/proxy/MihomoRuleAssetService.ets');
  assert.match(rules,/getRawFileContent\('clashbrowser\/rules\/manifest.json'\)/);
  assert.match(rules,/fileIo\.readText\(directory \+ '\/manifest.json'\) !== expected/);
  assert.match(rules,/orderedFiles\.push\('manifest.json'\)/);
  assert.match(runtime,/if \(!reusedRules\) \{ throw new Error\('Mihomo 原生启动失败。'\); \}[\s\S]*stage\(context, homeDir, true\)/);
});
