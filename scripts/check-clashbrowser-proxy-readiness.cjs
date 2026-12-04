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

// Run the actual small state-machine classes with the ArkWeb/native boundary mocked.
function loadClass(source, name, globals = {}) {
  const code = source.replace(/^import [^\n]+;\n/gm, '').replace(/^export /gm, '');
  return vm.runInNewContext(stripTypeScriptTypes(code) + '\n' + name, globals);
}
function newRuntime() {
  class Stub {}
  const Runtime = loadClass(runtime, 'MihomoBrowserProxyRuntime', {
    MihomoNativeService: Stub, MihomoSecureStorageService: Stub, MihomoProxyConfigBuilder: Stub,
    sharedMihomoSettingsRepository: { initialize: async () => {} },
    sharedBrowserProxyRuntimeRefreshCoordinator: { requestRefresh: () => {} }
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
