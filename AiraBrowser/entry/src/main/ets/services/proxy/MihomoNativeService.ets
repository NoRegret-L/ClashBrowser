export interface MihomoSubscriptionNode {
  name: string;
  type: string;
  server: string;
  port: number;
  config: Object;
}

export interface MihomoRouteMatch {
  rule: string;
  payload: string;
  policy: string;
}

export interface MihomoNativeResponse {
  ok?: boolean;
  ready?: boolean;
  stopped?: boolean;
  error?: string;
  source?: string;
  nodes?: MihomoSubscriptionNode[];
  ignoredSections?: string[];
  host?: string;
  port?: number;
  username?: string;
  password?: string;
  realm?: string;
  tunEnabled?: boolean;
  localOnly?: boolean;
  observed?: boolean;
  matches?: MihomoRouteMatch[];
}

interface MihomoNativeRequest {
  action: string;
  url?: string;
  source?: string;
  configJson?: string;
  homeDir?: string;
  localTargets?: string[];
  host?: string;
}

interface MihomoNativeModule {
  command(requestJson: string): Promise<string>;
}

interface MihomoNativeModuleNamespace {
  default: MihomoNativeModule;
}

export class MihomoSubscriptionImportError extends Error {
  constructor(message: string) {
    super(message);
  }
}

export class MihomoNativeService {
  private nativeModule?: MihomoNativeModule;
  private nativeModuleTask?: Promise<MihomoNativeModule>;

  async fetchSubscription(url: string): Promise<string> {
    const response = await this.command({
      action: 'fetchSubscription',
      url: url
    });
    if (response.ok !== true || typeof response.source !== 'string' || response.source.length === 0) {
      throw new MihomoSubscriptionImportError(response.error ?? '订阅下载失败。');
    }
    return response.source;
  }

  async parseSubscription(source: string): Promise<MihomoSubscriptionNode[]> {
    const response = await this.command({
      action: 'parse',
      source: source
    });
    if (response.ok !== true || response.nodes === undefined || response.nodes.length === 0) {
      throw new MihomoSubscriptionImportError('订阅缺少可用节点，请使用服务商提供的 Clash Meta YAML 订阅。');
    }
    return response.nodes;
  }

  async start(configJson: string, homeDir: string, localTargets: string[] = []): Promise<MihomoNativeResponse> {
    const response = await this.command({
      action: 'start',
      configJson: configJson,
      homeDir: homeDir,
      localTargets: localTargets
    });
    if (response.ready !== true || response.tunEnabled === true ||
      response.host !== '127.0.0.1' || response.port === undefined ||
      response.port < 1 || response.port > 65535 ||
      response.username === undefined || response.password === undefined ||
      response.realm === undefined || !response.realm.startsWith('ClashBrowser-')) {
      throw new Error(response.error ?? 'Mihomo 启动失败。');
    }
    return response;
  }

  async stop(): Promise<void> {
    const response = await this.command({ action: 'stop' });
    if (response.stopped !== true) {
      throw new Error(response.error ?? 'Mihomo 停止未得到确认。');
    }
  }

  async observedRoute(host: string): Promise<MihomoRouteMatch[]> {
    const response = await this.command({
      action: 'observedRoute',
      host: host
    });
    if (response.observed !== true || response.matches === undefined) {
      return [];
    }
    return response.matches;
  }

  private async command(request: MihomoNativeRequest): Promise<MihomoNativeResponse> {
    const nativeModule = await this.loadNativeModule();
    let encoded: string;
    try {
      encoded = await nativeModule.command(JSON.stringify(request));
    } catch (_error) {
      throw new Error('Mihomo 原生模块调用失败。');
    }
    try {
      return JSON.parse(encoded) as MihomoNativeResponse;
    } catch (_error) {
      throw new Error('Mihomo 原生模块返回了无效数据。');
    }
  }

  private loadNativeModule(): Promise<MihomoNativeModule> {
    if (this.nativeModule !== undefined) {
      return Promise.resolve(this.nativeModule);
    }
    if (this.nativeModuleTask === undefined) {
      this.nativeModuleTask = import('libaira_mihomo.so')
        .then((module: MihomoNativeModuleNamespace): MihomoNativeModule => {
          this.nativeModule = module.default;
          return module.default;
        })
        .catch((_error: Error): MihomoNativeModule => {
          this.nativeModuleTask = undefined;
          throw new Error('Mihomo 原生模块尚未打包。');
        });
    }
    return this.nativeModuleTask;
  }
}
