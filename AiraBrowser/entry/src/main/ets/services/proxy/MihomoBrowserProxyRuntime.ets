import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { sharedBrowserProxyRuntimeRefreshCoordinator } from '../../core/browser/BrowserProxyRuntimeRefreshCoordinator';
import { webview } from '@kit.ArkWeb';
import { MihomoSavedSettings, sharedMihomoSettingsRepository } from '../../data/proxy/MihomoSettingsRepository';
import { MihomoNativeService, MihomoSubscriptionNode, MihomoRouteMatch, MihomoNativeResponse } from './MihomoNativeService';
import { MihomoSecureStorageService } from './MihomoSecureStorageService';
import { MihomoProxyConfigBuilder } from './MihomoProxyConfigBuilder';
import { MihomoProxySession, sharedMihomoProxySessionStore } from './MihomoProxySessionStore';
import { sharedMihomoRuleAssetService } from './MihomoRuleAssetService';

const PROXY_ACK_TIMEOUT_MS: number = 15000;
const DEAD_PROXY_PORT: number = 1;

interface MihomoSavedNodeSnapshot {
  subscriptionUrl: string;
  node: MihomoSubscriptionNode;
}

export class MihomoBrowserProxyRuntime {
  private logStartupPhase(phase: string, startedAt: number): void {
    hilog.info(0x0000, 'ClashBrowserStartup', '%{public}s elapsedMs=%{public}d', phase, Date.now() - startedAt);
  }

  private async readCachedNode(subscriptionUrl: string, selectedName: string): Promise<MihomoSubscriptionNode | undefined> {
    try {
      const raw = await this.secureStorage.read('selected_profile');
      if (raw === undefined) { return undefined; }
      const saved = JSON.parse(raw) as MihomoSavedNodeSnapshot;
      if (saved.subscriptionUrl === subscriptionUrl && saved.node !== undefined &&
        saved.node.name === selectedName && saved.node.config !== undefined) {
        return saved.node;
      }
    } catch (_error) {
      // Old/missing/unreadable assets are cache misses, not startup failures.
    }
    return undefined;
  }

  private async saveCachedNode(node: MihomoSubscriptionNode): Promise<void> {
    // The snapshot is a single atomic encrypted asset. The platform's 1024-byte
    // secret limit is enforced by the existing storage service. Oversized
    // profiles retain the legacy subscription fallback rather than write plaintext.
    await this.secureStorage.remove('selected_profile');
    const subscriptionUrl = await this.secureStorage.read('subscription_url');
    if (subscriptionUrl === undefined) { return; }
    const snapshot: MihomoSavedNodeSnapshot = { subscriptionUrl: subscriptionUrl, node: node };
    try {
      await this.secureStorage.write('selected_profile', JSON.stringify(snapshot));
    } catch (_error) {
      hilog.info(0x0000, 'ClashBrowserStartup', 'selected profile cache unavailable; subscription fallback retained');
    }
  }
  private context?: common.UIAbilityContext;
  private initializationPromise?: Promise<void>;
  private nativeService: MihomoNativeService = new MihomoNativeService();
  private secureStorage: MihomoSecureStorageService = new MihomoSecureStorageService();
  private configBuilder: MihomoProxyConfigBuilder = new MihomoProxyConfigBuilder();
  private session?: MihomoProxySession;
  private proxyReady: boolean = false;
  private lifecycleBusy: boolean = false;
  private intentGeneration: number = 0;
  private proxyApplyInFlight: boolean = false;
  private proxyApplyUncertain: boolean = false;
  private navigationDeferredDuringReapply: boolean = false;
  private state: string = 'initializing';
  private currentNodeName: string = '';
  private cachedNodes: MihomoSubscriptionNode[] = [];

  initialize(context: common.UIAbilityContext): Promise<void> {
    if (this.initializationPromise === undefined) {
      this.initializationPromise = this.initializeOnce(context);
    }
    return this.initializationPromise;
  }

  private async initializeOnce(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    // Acknowledge the closed route before any Web surface is built. The saved
    // profile starts independently; its readiness event unlocks remote tabs.
    try {
      await this.applyProxy(DEAD_PROXY_PORT);
      await sharedMihomoSettingsRepository.initialize(context);
      this.state = 'proxy-not-configured';
      void this.autoStartFromSavedProfile();
    } catch (_error) {
      this.proxyReady = false;
      this.state = 'proxy-init-failed';
    }
  }

  status(): string {
    return this.state;
  }

  activeNodeName(): string {
    return this.currentNodeName;
  }

  isReady(): boolean {
    return this.proxyReady && this.session !== undefined && !this.proxyApplyUncertain && !this.proxyApplyInFlight;
  }

  // Only network navigation needs to wait; local documents keep Aira's URL policy.
  canStartWebNavigation(url: string): boolean {
    const normalized = url.trim().toLowerCase();
    return (!normalized.startsWith('http://') && !normalized.startsWith('https://')) || this.allowNetworkNavigation();
  }

  private allowNetworkNavigation(): boolean {
    const ready = this.isReady();
    if (!ready && this.proxyReady && this.proxyApplyInFlight && !this.proxyApplyUncertain) {
      this.navigationDeferredDuringReapply = true;
    }
    return ready;
  }

  canLoadUrl(url: string): boolean {
    const normalized = url.trim().toLowerCase();
    if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
      return this.allowNetworkNavigation();
    }
    return normalized.startsWith('about:') || normalized.startsWith('data:') ||
      normalized.startsWith('file:') || normalized.startsWith('resource:') ||
      normalized.startsWith('blob:');
  }

  async fetchNodes(subscriptionUrl: string): Promise<MihomoSubscriptionNode[]> {
    const normalizedUrl = subscriptionUrl.trim();
    if (!normalizedUrl.startsWith('https://') || normalizedUrl.length > 1024) {
      throw new Error('请输入有效的 HTTPS 订阅地址。');
    }
    if (this.lifecycleBusy || this.session !== undefined) { throw new Error('请先停止当前代理。'); }
    this.intentGeneration += 1;
    this.lifecycleBusy = true;
    try {
      const source = await this.nativeService.fetchSubscription(normalizedUrl);
      const nodes = await this.nativeService.parseSubscription(source);
      // Invalidate before replacing the subscription, including an explicit
      // refresh of the same URL. No stale credentials survive a refresh.
      await this.secureStorage.remove('selected_profile');
      const previousUrl = await this.secureStorage.read('subscription_url');
      if (previousUrl !== normalizedUrl) {
        await this.secureStorage.remove('selected_node');
      }
      await this.secureStorage.write('subscription_url', normalizedUrl);
      this.cachedNodes = nodes;
      this.state = 'subscription-loaded';
      return nodes;
    } finally {
      this.lifecycleBusy = false;
    }
  }

  async readSavedSubscriptionUrl(): Promise<string> {
    return await this.secureStorage.read('subscription_url') ?? '';
  }

  async readSavedSettings(): Promise<MihomoSavedSettings> {
    return await sharedMihomoSettingsRepository.read(this.requireContext());
  }

  async saveSettings(settings: MihomoSavedSettings): Promise<void> {
    const current = await sharedMihomoSettingsRepository.read(this.requireContext());
    await sharedMihomoSettingsRepository.write(this.requireContext(), {
      routingMode: settings.routingMode,
      adBlockEnabled: settings.adBlockEnabled,
      customRules: settings.customRules,
      localTargets: settings.localTargets,
      autoStart: current.autoStart
    });
  }

  async startSelectedNode(
    node: MihomoSubscriptionNode,
    settings: MihomoSavedSettings,
    persistSelection: boolean = true
  ): Promise<void> {
    if (this.lifecycleBusy) { throw new Error('代理操作正在进行。'); }
    this.intentGeneration += 1;
    this.lifecycleBusy = true;
    try {
      await this.startSession(node, settings, persistSelection);
    } finally {
      this.lifecycleBusy = false;
    }
  }

  private async startSession(node: MihomoSubscriptionNode, settings: MihomoSavedSettings,
    persistSelection: boolean): Promise<void> {
    if (this.proxyApplyUncertain || this.proxyApplyInFlight) {
      throw new Error('ArkWeb 代理状态不确定，请重启应用后重试。');
    }
    if (this.session !== undefined) {
      throw new Error('代理已经运行，请先停止当前会话。');
    }
    const context = this.requireContext();
    const homeDir = context.filesDir + '/mihomo-browser';
    const rulesStartedAt = Date.now();
    let reusedRules = false;
    if (settings.routingMode === 'smart' || settings.routingMode === 'global') {
      reusedRules = await sharedMihomoRuleAssetService.stage(context, homeDir);
    }
    this.logStartupPhase('rules', rulesStartedAt);
    const built = this.configBuilder.build(node, settings);
    this.state = 'starting';
    const nativeStartedAt = Date.now();
    let native: MihomoNativeResponse;
    try {
      try {
        native = await this.nativeService.start(built.configJson, homeDir, built.localTargets);
      } catch (error) {
        if (!reusedRules) { throw new Error('Mihomo 原生启动失败。'); }
        // Native SHA-256 validation is authoritative. Repair reused files once
        // from the signed package assets; never bypass the native check.
        await sharedMihomoRuleAssetService.stage(context, homeDir, true);
        native = await this.nativeService.start(built.configJson, homeDir, built.localTargets);
      }
    } catch (_error) {
      this.state = 'native-start-failed';
      throw new Error('Mihomo 原生启动失败。');
    }
    this.logStartupPhase('native-start', nativeStartedAt);
    const session: MihomoProxySession = {
      host: '127.0.0.1',
      port: native.port as number,
      username: native.username as string,
      password: native.password as string,
      realm: native.realm as string
    };
    this.session = session;
    sharedMihomoProxySessionStore.set(session);
    this.proxyReady = false;
    try {
      const applyStartedAt = Date.now();
      await this.applyProxy(session.port);
      this.logStartupPhase('arkweb-proxy-ack', applyStartedAt);
      if (persistSelection) {
        await this.saveCachedNode(node);
        await this.secureStorage.write('selected_node', node.name);
        await sharedMihomoSettingsRepository.write(context, {
          routingMode: settings.routingMode,
          adBlockEnabled: settings.adBlockEnabled,
          customRules: settings.customRules,
          localTargets: settings.localTargets,
          autoStart: true
        });
      }
      this.proxyReady = true;
      this.currentNodeName = node.name;
      this.state = 'ready';
      sharedBrowserProxyRuntimeRefreshCoordinator.requestRefresh();
    } catch (error) {
      this.proxyReady = false;
      this.state = 'proxy-apply-failed';
      try {
        await this.nativeService.stop();
      } catch (_stopError) {
        // Keep the closed/uncertain proxy route. Never remove the override.
      }
      this.session = undefined;
      sharedMihomoProxySessionStore.clear();
      throw new Error('Mihomo 代理应用或配置保存失败。');
    }
  }

  async stop(): Promise<void> {
    if (this.lifecycleBusy) { throw new Error('代理操作正在进行。'); }
    this.intentGeneration += 1;
    this.lifecycleBusy = true;
    try {
      await this.stopSession();
    } finally {
      this.lifecycleBusy = false;
    }
  }

  private async stopSession(): Promise<void> {
    this.proxyReady = false;
    sharedBrowserProxyRuntimeRefreshCoordinator.requestRefresh();
    if (this.session !== undefined) {
      await this.nativeService.stop();
    }
    this.session = undefined;
    this.currentNodeName = '';
    sharedMihomoProxySessionStore.clear();
    const context = this.requireContext();
    const settings = await sharedMihomoSettingsRepository.read(context);
    settings.autoStart = false;
    await sharedMihomoSettingsRepository.write(context, settings);
    this.state = 'proxy-stopped';
    // Intentionally retain the last loopback override. Its listener is closed,
    // so requests fail closed instead of silently reverting to direct traffic.
  }

  async deleteSubscription(): Promise<void> {
    if (this.lifecycleBusy) { throw new Error('代理操作正在进行。'); }
    this.intentGeneration += 1;
    this.lifecycleBusy = true;
    try {
      await this.stopSession();
      await this.secureStorage.remove('selected_profile');
      await this.secureStorage.remove('subscription_url');
      await this.secureStorage.remove('selected_node');
      this.cachedNodes = [];
      this.state = 'proxy-not-configured';
    } finally {
      this.lifecycleBusy = false;
    }
  }

  async observedRoute(host: string): Promise<MihomoRouteMatch[]> {
    if (!this.isReady()) {
      return [];
    }
    return await this.nativeService.observedRoute(host);
  }

  async restoreAfterForeground(): Promise<void> {
    // Cold launch is owned by initializeOnce. Do not race it by applying a
    // second dead route on the first foreground notification.
    if (this.lifecycleBusy || this.proxyApplyUncertain || this.proxyApplyInFlight ||
      this.session === undefined || !this.proxyReady) {
      return;
    }
    const port = this.session.port;
    this.lifecycleBusy = true;
    this.navigationDeferredDuringReapply = false;
    try {
      await this.applyProxy(port);
      this.proxyReady = this.session !== undefined;
      if (this.session !== undefined) {
        this.state = 'ready';
      }
      // Do not rebuild healthy tabs on every foreground notification. Recover
      // only if a navigation/resource actually encountered the closed gate.
      if (this.navigationDeferredDuringReapply) {
        sharedBrowserProxyRuntimeRefreshCoordinator.requestRefresh();
      }
    } catch (_error) {
      this.proxyReady = false;
      this.state = 'proxy-restore-uncertain';
      sharedBrowserProxyRuntimeRefreshCoordinator.requestRefresh();
    } finally {
      this.navigationDeferredDuringReapply = false;
      this.lifecycleBusy = false;
    }
  }

  private async autoStartFromSavedProfile(): Promise<void> {
    const context = this.context;
    if (context === undefined) {
      return;
    }
    const generation = this.intentGeneration;
    try {
      const settings = await sharedMihomoSettingsRepository.read(context);
      if (!settings.autoStart) {
        return;
      }
      const profileStartedAt = Date.now();
      const subscriptionUrl = await this.secureStorage.read('subscription_url');
      const selectedNodeName = await this.secureStorage.read('selected_node');
      if (subscriptionUrl === undefined || selectedNodeName === undefined) {
        this.state = 'proxy-profile-incomplete';
        return;
      }
      const cached = await this.readCachedNode(subscriptionUrl, selectedNodeName);
      if (generation !== this.intentGeneration || this.lifecycleBusy || this.session !== undefined) { return; }
      if (cached !== undefined) {
        this.logStartupPhase('profile-cache-hit', profileStartedAt);
        await this.startSelectedNode(cached, settings, false);
        return;
      }
      const source = await this.nativeService.fetchSubscription(subscriptionUrl);
      const nodes = await this.nativeService.parseSubscription(source);
      this.logStartupPhase('profile-cache-miss', profileStartedAt);
      const selected = nodes.find((node: MihomoSubscriptionNode) => node.name === selectedNodeName);
      if (selected === undefined) {
        this.state = 'proxy-saved-node-missing';
        return;
      }
      if (generation !== this.intentGeneration || this.lifecycleBusy || this.session !== undefined) { return; }
      await this.startSelectedNode(selected, settings);
    } catch (_error) {
      if (this.session !== undefined || this.lifecycleBusy) { return; }
      this.proxyReady = false;
      if (generation === this.intentGeneration) {
        this.state = 'proxy-autostart-failed';
      }
    }
  }

  private async applyProxy(port: number): Promise<void> {
    if (this.proxyApplyInFlight || this.proxyApplyUncertain) {
      throw new Error('ArkWeb 代理应用状态不确定。');
    }
    this.proxyApplyInFlight = true;
    const config = new webview.ProxyConfig();
    config.insertProxyRule(
      'http://127.0.0.1:' + String(port),
      webview.ProxySchemeFilter.MATCH_ALL_SCHEMES
    );
    config.clearImplicitRules();
    await new Promise<void>((resolve, reject) => {
      let settled = false;
      const timeout = setTimeout(() => {
        if (settled) {
          return;
        }
        settled = true;
        this.proxyApplyInFlight = false;
        this.proxyApplyUncertain = true;
        reject(new Error('ArkWeb 代理应用未在时限内确认。'));
      }, PROXY_ACK_TIMEOUT_MS);
      try {
        webview.ProxyController.applyProxyOverride(config, () => {
          if (settled) {
            return;
          }
          settled = true;
          clearTimeout(timeout);
          this.proxyApplyInFlight = false;
          resolve();
        });
      } catch (_error) {
        if (!settled) {
          settled = true;
          clearTimeout(timeout);
          this.proxyApplyInFlight = false;
          this.proxyApplyUncertain = true;
          reject(new Error('ArkWeb 代理应用失败。'));
        }
      }
    });
  }

  private requireContext(): common.UIAbilityContext {
    if (this.context === undefined) {
      throw new Error('浏览器运行上下文尚未初始化。');
    }
    return this.context;
  }
}

export const sharedMihomoBrowserProxyRuntime: MihomoBrowserProxyRuntime =
  new MihomoBrowserProxyRuntime();
