import { FlutterPlugin, FlutterPluginBinding, MethodChannel, MethodCall, MethodResult } from '@ohos/flutter_ohos';
import PlatformView, { Params } from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformView';
import PlatformViewFactory from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformViewFactory';
import StandardMessageCodec from '@ohos/flutter_ohos/src/main/ets/plugin/common/StandardMessageCodec';
import { BinaryMessenger } from '@ohos/flutter_ohos/src/main/ets/plugin/common/BinaryMessenger';
import common from '@ohos.app.ability.common';
import { webview } from '@kit.ArkWeb';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

// Store subscription URL and last-node snapshot as separate encrypted assets.
// Fixed aliases, no cloud synchronization or persistence after uninstall.
async function handleSubscriptionAsset(call: MethodCall, result: MethodResult): Promise<void> {
  const query: asset.AssetMap = new Map();
  const encoder = new util.TextEncoder();
  const nodeAsset = call.method === 'lastNodeRead' || call.method === 'lastNodeSave' ||
    call.method === 'lastNodeDelete';
  query.set(asset.Tag.ALIAS, encoder.encodeInto(nodeAsset ?
    'clashbrowser.last-node.v1' : 'clashbrowser.last-subscription.v1'));
  try {
    if ((call.method === 'subscriptionRead' || call.method === 'lastNodeRead')) {
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const rows = await asset.query(query);
      if (rows.length !== 1) { result.error('SUB_STORAGE', 'Secure storage unavailable', null); return; }
      const secret = rows[0].get(asset.Tag.SECRET) as Uint8Array;
      result.success(util.TextDecoder.create('utf-8').decodeToString(secret, { stream: false }));
    } else if ((call.method === 'subscriptionSave' || call.method === 'lastNodeSave')) {
      if (typeof call.args !== 'string') { result.error('SUB_STORAGE', 'Invalid secret', null); return; }
      const secret = encoder.encodeInto(call.args as string);
      // Asset Store Kit has a documented 1024-byte secret limit.
      if (secret.length < 1 || secret.length > 1024) {
        result.error('SUB_STORAGE', 'Secret exceeds system storage limits', null); return;
      }
      query.set(asset.Tag.SECRET, secret);
      query.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      query.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
      query.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      await asset.add(query);
      result.success(true);
    } else if ((call.method === 'subscriptionDelete' || call.method === 'lastNodeDelete')) {
      await asset.remove(query);
      result.success(true);
    } else {
      result.notImplemented();
    }
  } catch (error) {
    if ((error as BusinessError).code === 24000002) {
      if ((call.method === 'subscriptionRead' || call.method === 'lastNodeRead')) { result.success(null); return; }
      if ((call.method === 'subscriptionDelete' || call.method === 'lastNodeDelete')) { result.success(true); return; }
    }
    result.error('SUB_STORAGE', 'Secure storage unavailable', null);
  }
}

const VIEW_TYPE: string = 'clashbrowser/webview/v2';
const CONTROL_CHANNEL: string = 'clashbrowser/ohos-control/v1';

class BrowserControlRequest {
  id: number = -1;
  value?: string;
}

// App-process global, before any Web component is created. Never retry a late
// configuration call; the API is void and cannot attest packet-level isolation.
let securityAttempted: boolean = false;
let securityConfigured: boolean = false;
let securityDiagnostic: string = 'static:setup-unavailable';
// Proxy override is process-global. Never overlap an unacknowledged apply.
let proxyApplyInFlight: boolean = false;
let proxyApplyUncertain: boolean = false;
const PROXY_ACK_TIMEOUT_MS: number = 15000;
function configureAdvancedSecurity(): void {
  if (securityAttempted) return;
  securityAttempted = true;
  try {
    // The new API was introduced in SDK 26.0.0 / M144. Older or legacy
    // kernels must remain in the existing no-JavaScript mode.
    if (!webview.WebviewController.isActiveWebEngineEvergreen() ||
        webview.WebviewController.getActiveWebEngineVersion() !== webview.ArkWebEngineVersion.M144) {
      securityDiagnostic = 'static:engine'; return;
    }
    webview.WebviewController.setAutoPreconnect(false);
    webview.WebviewController.enableAdvancedSecurityMode({
      disableNonProxyUDP: true,
      disableServiceWorker: true,
    });
    webview.WebviewController.initializeWebEngine();
    securityConfigured = !webview.WebviewController.isAutoPreconnectEnabled() &&
      webview.WebviewController.isActiveWebEngineEvergreen() &&
      webview.WebviewController.getActiveWebEngineVersion() ===
      webview.ArkWebEngineVersion.M144;
    securityDiagnostic = securityConfigured ? 'modern-m144' : 'static:setup-unavailable';
  } catch (_) {
    securityConfigured = false;
  }
}

class BrowserArgs {
  port: number = 0;
  username: string = '';
  password: string = '';
  experimentalJavaScript: boolean = false;
  chromeCompatibility: boolean = false;
  localOnly?: boolean;
}

export class BrowserPlugin implements FlutterPlugin {
  private storage: MethodChannel | undefined;
  private control: MethodChannel | undefined;
  private factory: BrowserFactory | undefined;
  private abilityContext: common.UIAbilityContext;
  constructor(context: common.UIAbilityContext) { this.abilityContext = context; }
  private async openUpdateLink(call: MethodCall, result: MethodResult): Promise<void> {
    const url = call.args as string;
    const base = 'https://github.com/NoRegret-L/ClashBrowser/releases';
    const officialVersioned = typeof url === 'string' &&
      /^https:\/\/github\.com\/NoRegret-L\/ClashBrowser\/releases\/download\/v\d+\.\d+\.\d+\/clashbrowser-unsigned\.hap$/.test(url);
    const accelerated = typeof url === 'string' && url.length <= 2048 &&
      /^https:\/\/tvv\.tw\/github\.com\/NoRegret-L\/ClashBrowser\/releases\/download\/v\d+\.\d+\.\d+\/clashbrowser-unsigned\.hap$/.test(url);
    if (typeof url !== 'string' || (url !== base &&
        url !== base + '/latest/download/clashbrowser-unsigned.hap' &&
        !officialVersioned && !accelerated)) {
      result.success(false); return;
    }
    try {
      await this.abilityContext.openLink(url, { appLinkingOnly: false });
      result.success(true);
    } catch (_) { result.success(false); }
  }
  getUniqueClassName(): string { return 'ClashBrowserPlugin'; }
  onAttachedToEngine(binding: FlutterPluginBinding): void {
    configureAdvancedSecurity();
    webview.WebviewController.setWebDebuggingAccess(false);
    const directory = binding.getApplicationContext().filesDir;
    this.storage = new MethodChannel(binding.getBinaryMessenger(), 'clashbrowser/storage/v1');
    this.storage.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method === 'directory') result.success(directory);
        else if (call.method === 'openUpdateLink') this.openUpdateLink(call, result);
        else handleSubscriptionAsset(call, result);
      }
    });
    const factory = new BrowserFactory(binding.getBinaryMessenger());
    this.factory = factory;
    binding.getPlatformViewRegistry().registerViewFactory(VIEW_TYPE, factory);
    this.control = new MethodChannel(binding.getBinaryMessenger(), CONTROL_CHANNEL);
    this.control.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method === 'ping') { result.success('ohos-control-v1'); return; }
        let request: BrowserControlRequest;
        try {
          request = JSON.parse(call.args as string) as BrowserControlRequest;
          if (!Number.isInteger(request.id) || request.id < 0) {
            result.error('OH21', 'Invalid view id', null); return;
          }
        } catch (_) { result.error('OH21', 'Invalid control request', null); return; }
        const view = factory.find(request.id);
        if (!view) {
          if (call.method === 'status') result.success('pending:registry');
          else result.error('OH24', 'Native view not registered', null);
          return;
        }
        view.handle(call.method, request.value ?? '', result);
      }
    });
  }
  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.storage?.setMethodCallHandler(null);
    this.storage = undefined;
    this.control?.setMethodCallHandler(null);
    this.control = undefined;
    this.factory?.closeAll();
    this.factory = undefined;
  }
}

class BrowserFactory extends PlatformViewFactory {
  private messenger: BinaryMessenger;
  private views: Map<number, BrowserView> = new Map<number, BrowserView>();
  constructor(messenger: BinaryMessenger) {
    super(StandardMessageCodec.INSTANCE);
    this.messenger = messenger;
  }
  create(context: common.Context, viewId: number, args: ESObject): PlatformView {
    const view = new BrowserView(viewId, args as string, this.messenger, () => {
      this.views.delete(viewId);
    });
    this.views.set(viewId, view);
    return view;
  }
  find(id: number): BrowserView | undefined { return this.views.get(id); }
  closeAll(): void {
    this.views.forEach((view: BrowserView) => { view.dispose(); });
    this.views.clear();
  }
}

@Observed
class BrowserView extends PlatformView {
  controller: webview.WebviewController = new webview.WebviewController();
  private channel: MethodChannel;
  state: string = 'pending';
  closed: boolean = false;
  private args: BrowserArgs = new BrowserArgs();
  private authAttempted: boolean = false;
  private navigationFailed: boolean = false;
  private controllerAttached: boolean = false;
  private dartAttached: boolean = false;
  private applyStarted: boolean = false;
  private applyTimer: number = -1;
  private detail: string = 'pending:mount';
  private componentMounted: boolean = false;
  private onDispose: () => void;
  javaScriptAllowed: boolean = false;
  private uaAttempted: boolean = false;
  private uaApplied: boolean = false;
  // The initial document is exclusively about:blank; no remote navigation
  // or intercepted network resource is allowed until the proxy ACK.
  modernRequested(): boolean { return this.args.experimentalJavaScript === true; }
  allowResource(url: string): boolean {
    if (url === 'about:blank') return true;
    return !this.closed && this.state === 'ready' && this.safe(url);
  }
  constructor(id: number, args: string, messenger: BinaryMessenger, onDispose: () => void) {
    super();
    this.onDispose = onDispose;
    this.channel = new MethodChannel(messenger, VIEW_TYPE + '/' + id);
    try {
      this.args = JSON.parse(args) as BrowserArgs;
      if ((this.args.localOnly !== undefined && this.args.localOnly !== false) || !Number.isInteger(this.args.port) || this.args.port < 1 || this.args.port > 65535 ||
          this.args.username !== 'browser' || !/^[a-f0-9]{64}$/.test(this.args.password)) {
        this.state = 'failed'; this.detail = 'failed:arguments';
      } else {
        this.javaScriptAllowed = securityConfigured && this.args.experimentalJavaScript === true;
      }
    } catch (_) { this.state = 'failed'; this.detail = 'failed:arguments'; }
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.handle(call.method, call.args as string, result);
      }
    });
  }
  safe(value: string): boolean {
    return /^https:\/\/[a-z0-9-]+(\.[a-z0-9-]+)+(?::[0-9]+)?(?:[\/?#]|$)/i.test(value)
      && !/^https:\/\/[0-9.]+(?::[0-9]+)?(?:[\/?#]|$)/.test(value)
      && !/\.localhost(?::[0-9]+)?(?:[\/?#]|$)/i.test(value);
  }
  private emit(value: string): void {
    if (value === 'ready' || value === 'pending' || value === 'failed') this.state = value;
    if (!this.closed) { try { this.channel.invokeMethod('state', value); } catch (_) {} }
  }
  private report(detail: string): void {
    this.detail = detail;
    if (detail.startsWith('failed:')) this.state = 'failed';
    if (!this.closed) { try { this.channel.invokeMethod('state', detail); } catch (_) {} }
  }
  private clearApplyTimer(): void {
    if (this.applyTimer !== -1) {
      clearTimeout(this.applyTimer);
      this.applyTimer = -1;
    }
  }
  mounted(): void {
    if (this.closed || this.state !== 'pending') return;
    this.componentMounted = true;
    this.maybeConfigure();
  }
  attached(controller: webview.WebviewController): void {
    if (this.closed || this.state !== 'pending') return;
    // The same controller object must own the actual native Web component.
    // This callback (or local page-end) must be followed by a valid web id.
    if (controller !== this.controller) {
      this.report('failed:controller-identity'); return;
    }
    try {
      const webId = controller.getWebId();
      if (!Number.isInteger(webId) || webId < 0) {
        this.report('failed:controller-id'); return;
      }
    } catch (_) { this.report('failed:controller-id'); return; }
    // Use the documented controller-attached stage, before the proxy ACK
    // and before any external navigation. Never alter static/native UA mode.
    if (this.javaScriptAllowed && this.args.chromeCompatibility === true && !this.uaAttempted) {
      this.uaAttempted = true;
      try {
        const original = controller.getUserAgent();
        const version = /(?:^|\s)Chrome\/(144)\.[0-9]+\.[0-9]+\.[0-9]+(?:\s|$)/.exec(original);
        if (version && /(?:^|\s)Mobile(?:\s|$)/.test(original)) {
          // Chromium's documented reduced Android mobile UA shape. The
          // engine major comes from the actual M144 UA, not a newer version.
          const compatible = 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/' +
            version[1] + '.0.0.0 Mobile Safari/537.36';
          controller.setCustomUserAgent(compatible);
          this.uaApplied = controller.getCustomUserAgent() === compatible;
          if (!this.uaApplied) controller.setCustomUserAgent(original);
        }
      } catch (_) {
        this.uaApplied = false;
      }
    }
    this.componentMounted = true;
    this.controllerAttached = true;
    this.maybeConfigure();
  }
  private maybeConfigure(): void {
    if (this.closed || this.state !== 'pending' || this.applyStarted) return;
    if (!this.controllerAttached || !this.dartAttached) {
      this.report(this.controllerAttached ? 'pending:bridge' :
        (this.componentMounted ? 'pending:controller' : 'pending:mount'));
      return;
    }
    if (proxyApplyInFlight || proxyApplyUncertain) {
      this.report('failed:restart');
      return;
    }
    this.applyStarted = true;
    this.report('pending:apply');
    // Both endpoints are attached; schedule after the ArkUI attach callback.
    // Do not load any external URL until the documented success callback.
    setTimeout(() => {
      if (this.closed || this.state !== 'pending') return;
      if (proxyApplyInFlight || proxyApplyUncertain) {
        this.report('failed:restart'); return;
      }
      try {
        const config = new webview.ProxyConfig();
        config.insertProxyRule('http://127.0.0.1:' + this.args.port, webview.ProxySchemeFilter.MATCH_ALL_SCHEMES);
        config.clearImplicitRules();
        proxyApplyInFlight = true;
        this.applyTimer = setTimeout(() => {
          this.applyTimer = -1;
          proxyApplyInFlight = false;
          proxyApplyUncertain = true;
          if (!this.closed && this.state === 'pending') this.report('failed:proxy-timeout');
        }, PROXY_ACK_TIMEOUT_MS);
        webview.ProxyController.applyProxyOverride(config, () => {
          this.clearApplyTimer();
          proxyApplyInFlight = false;
          if (!this.closed && this.state === 'pending' && !proxyApplyUncertain) {
            this.detail = 'ready';
            this.emit('ready');
          }
        });
      } catch (_) {
        this.clearApplyTimer();
        proxyApplyInFlight = false;
        proxyApplyUncertain = true;
        this.report('failed:proxy-api');
      }
    }, 0);
  }
  handle(method: string, value: string, result: MethodResult): void {
    if (method === 'status') {
      this.dartAttached = true;
      this.maybeConfigure();
      result.success(this.detail); return;
    }
    if (method === 'securityMode') {
      if (!this.modernRequested()) { result.success('static:requested'); return; }
      if (this.closed || this.state !== 'ready') { result.success('static:not-ready'); return; }
      if (this.javaScriptAllowed && this.args.chromeCompatibility === true) {
        result.success(this.uaApplied ? 'modern-m144:chrome-ua' : 'modern-m144:ua-unconfirmed'); return;
      }
      result.success(this.javaScriptAllowed ? 'modern-m144' : securityDiagnostic); return;
    }
    if (method === 'close') { this.close(); result.success(true); return; }
    if (method === 'persistSession') { result.success(this.persistCookies()); return; }
    if (this.closed || this.state !== 'ready') { result.success(false); return; }
    try {
      switch (method) {
        case 'load':
          const url = value;
          if (!this.safe(url)) { result.success(false); return; }
          this.authAttempted = false;
          this.navigationFailed = false;
          this.emit('loading');
          this.controller.loadUrl(url); break;
        case 'back':
          if (!this.controller.accessBackward()) { result.success(false); return; }
          this.navigationFailed = false;
          this.emit('loading');
          this.controller.backward(); break;
        case 'forward':
          if (!this.controller.accessForward()) { result.success(false); return; }
          this.navigationFailed = false;
          this.emit('loading');
          this.controller.forward(); break;
        case 'reload':
          if (!this.safe(this.controller.getUrl())) { result.success(false); return; }
          this.authAttempted = false;
          this.navigationFailed = false;
          this.emit('loading');
          this.controller.refresh(); break;
        case 'stop': this.controller.stop(); break;
        default: result.notImplemented(); return;
      }
      result.success(true);
    } catch (_) { result.success(false); }
  }
  auth(event: OnHttpAuthRequestEvent): boolean {
    if (this.closed || this.state !== 'ready' || this.authAttempted ||
        (event.host !== '127.0.0.1' && event.host !== '127.0.0.1:' + this.args.port) ||
        event.realm !== '') {
      this.loadError('authError'); event.handler.cancel(); return false;
    }
    this.authAttempted = true;
    const accepted = event.handler.confirm(this.args.username, this.args.password);
    if (!accepted) this.loadError('authError');
    return accepted;
  }
  private persistCookies(): boolean {
    if (this.closed || this.state !== 'ready') return false;
    try {
      webview.WebCookieManager.saveCookieSync();
      return true;
    } catch (_) { return false; }
  }
  loaded(url: string): void {
    if (!this.closed && !this.navigationFailed && this.safe(url)) {
      // Let ArkWeb persist its own origin-scoped cookie jar. Never export values.
      try {
        webview.WebCookieManager.saveCookieAsync((error: BusinessError) => {
          if (error) return;
        });
      } catch (_) {}
      this.channel.invokeMethod('url', url);
    }
  }
  // Keep the first error of a navigation: a generic Chromium failure can
  // arrive after an authentication or certificate rejection.
  loadError(detail: string = 'loadError'): void {
    if (this.closed || this.state !== 'ready' || this.navigationFailed) return;
    this.navigationFailed = true;
    this.emit(detail);
  }
  private close(): void {
    if (this.closed) return;
    this.persistCookies();
    this.closed = true; this.state = 'failed'; this.detail = 'failed:closed';
    // Do not cancel a process-global in-flight operation or allow overlap.
    // Its callback or deadline will resolve the process guard.
    this.javaScriptAllowed = false;
    try { this.controller.stop(); } catch (_) {}
    // Replace the old active document before a later tab can reuse the
    // process-wide proxy; the resource gate remains closed during teardown.
    if (this.modernRequested()) {
      try { this.controller.loadUrl('about:blank'); } catch (_) {}
    }
    this.args.password = ''; this.args.username = '';
    // Retain the proxy override while the renderer drains.
  }
  getView(): WrappedBuilder<[Params]> { return wrapBuilder(BrowserBuilder); }
  dispose(): void { this.close(); this.channel.setMethodCallHandler(null); this.onDispose(); }
}

@Component
struct BrowserContent {
  @Prop params: Params;
  // Explicit instance wiring, as used by the upstream OHOS inappwebview
  // builder. Avoid evaluating a derived controller from an injected @Prop.
  @Require browser: BrowserView;
  @Require controller: webview.WebviewController;

  aboutToAppear(): void {
    this.browser.mounted();
  }

  build() {
    Column() {
    // The official OHOS webview_flutter uses SYNC_RENDER for the embedded
    // Web component. Keep this texture composition path and do not use
    // the pinned engine's stub hybrid composition branch.
    Web({ src: 'about:blank', controller: this.controller, renderMode: RenderMode.SYNC_RENDER, incognitoMode: false })
      .javaScriptAccess(this.browser.javaScriptAllowed)
      .fileAccess(false)
      .domStorageAccess(this.browser.javaScriptAllowed)
      .mixedMode(MixedMode.None)
      .onControllerAttached(() => { this.browser.attached(this.controller); })
      .onPageEnd((event) => { if (event) {
        if (event.url === 'about:blank') this.browser.attached(this.controller);
        else this.browser.loaded(event.url);
      } })
      .onLoadIntercept((event) => {
        if (!event) return true;
        const url = event.data.getRequestUrl();
        return url !== 'about:blank' &&
          (this.browser.closed || this.browser.state !== 'ready' || !this.browser.safe(url));
      })
      .onInterceptRequest((event) => {
        // Defence in depth for modern mode, including subresources. This
        // callback is not evidence of packet-level isolation (e.g. WebRTC).
        if (!this.browser.modernRequested()) return null;
        if (event && this.browser.allowResource(event.request.getRequestUrl())) return null;
        const response = new WebResourceResponse();
        response.setResponseData('Blocked by ClashBrowser');
        response.setResponseMimeType('text/plain');
        response.setResponseEncoding('utf-8');
        response.setResponseCode(403);
        response.setReasonMessage('Forbidden');
        return response;
      })
      .onHttpAuthRequest((event) => {
        if (!event) return false;
        return this.browser.auth(event);
      })
      .onPermissionRequest((event) => { event?.request.deny(); })
      .onSslErrorEventReceive((event) => {
        event?.handler.handleCancel();
        this.browser.loadError('loadError:tls');
      })
      .onErrorReceive((event) => {
        if (event?.request.isMainFrame()) {
          const code = event.error.getErrorCode();
          this.browser.loadError(Number.isInteger(code) ? 'loadError:net:' + code.toString() : 'loadError');
        }
      })
      .width('100%').height('100%')
    }.width('100%').height('100%')
  }
}

@Builder
function BrowserBuilder(params: Params) {
  BrowserContent({ params: params,
    browser: params.platformView as BrowserView,
    controller: (params.platformView as BrowserView).controller })
}
