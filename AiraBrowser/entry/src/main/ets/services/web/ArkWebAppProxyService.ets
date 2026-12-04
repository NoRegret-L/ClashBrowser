import { BrowserExperimentSettings } from '../../common/models/BrowserModels';
import { AppProxyHostResolutionService, sharedAppProxyHostResolutionService } from './AppProxyHostResolutionService';
import { sharedMihomoBrowserProxyRuntime } from '../proxy/MihomoBrowserProxyRuntime';
import { sharedMihomoProxySessionStore } from '../proxy/MihomoProxySessionStore';

export type ArkWebAppProxyApplyStatus = 'applied' | 'removed' | 'skipped_invalid' | 'failed';

export interface ArkWebAppProxyApplyResult {
  status: ArkWebAppProxyApplyStatus;
  message: string;
  proxyRule: string;
}

// Compatibility facade for Aira consumers. The Mihomo runtime alone owns
// ProxyController. Legacy preference callbacks must never remove its override.
export class ArkWebAppProxyService {
  constructor(_hostResolutionService: AppProxyHostResolutionService = sharedAppProxyHostResolutionService) {}

  applyFromExperimentSettings(settings: BrowserExperimentSettings): Promise<ArkWebAppProxyApplyResult> {
    return Promise.resolve(this.snapshot(settings));
  }

  forceApplyFromExperimentSettings(settings: BrowserExperimentSettings): Promise<ArkWebAppProxyApplyResult> {
    return Promise.resolve(this.snapshot(settings));
  }

  buildProxyRule(_settings: BrowserExperimentSettings): string {
    const active = sharedMihomoProxySessionStore.current();
    return active !== undefined && sharedMihomoBrowserProxyRuntime.isReady() ?
      'http://' + active.host + ':' + String(active.port) : '';
  }

  private snapshot(settings: BrowserExperimentSettings): ArkWebAppProxyApplyResult {
    const rule = this.buildProxyRule(settings);
    return {
      status: rule.length > 0 ? 'applied' : 'skipped_invalid',
      message: rule.length > 0 ? 'Mihomo 代理已连接。' : '请在 Mihomo 代理页面配置连接；网页访问保持阻止。',
      proxyRule: rule
    };
  }
}
