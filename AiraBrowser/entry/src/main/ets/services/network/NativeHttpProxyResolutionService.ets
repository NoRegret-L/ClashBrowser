import { connection } from '@kit.NetworkKit';
import { BrowserExperimentSettings } from '../../common/models/BrowserModels';
import { PreferencesRepository } from '../../data/preferences/PreferencesRepository';
import { sharedMihomoBrowserProxyRuntime } from '../proxy/MihomoBrowserProxyRuntime';
import { sharedMihomoProxySessionStore } from '../proxy/MihomoProxySessionStore';

export interface NativeHttpProxyResolution {
  enabled: boolean;
  scheme: string;
  host: string;
  port: number;
  hasCredentials: boolean;
  signature: string;
  usingProxy?: connection.HttpProxy;
}

export interface DownloadNativeProxyConfig {
  scheme: string;
  host: string;
  port: number;
  username: string;
  password: string;
  noProxy: string;
}

export class NativeHttpProxyResolutionService {
  constructor(_preferencesRepository?: PreferencesRepository) {}

  resolveFromCurrentPreferences(): NativeHttpProxyResolution {
    return this.resolveFromExperimentSettings(undefined);
  }

  resolveDownloadProxy(): DownloadNativeProxyConfig {
    const active = sharedMihomoProxySessionStore.current();
    if (active !== undefined && sharedMihomoBrowserProxyRuntime.isReady()) {
      return { scheme: 'http', host: active.host, port: active.port,
        username: active.username, password: active.password, noProxy: '' };
    }
    // No legacy preference, system proxy or implicit direct fallback.
    return { scheme: 'http', host: '127.0.0.1', port: 1, username: '', password: '', noProxy: '' };
  }

  resolveFromExperimentSettings(_settings: BrowserExperimentSettings | undefined): NativeHttpProxyResolution {
    const proxy = this.resolveDownloadProxy();
    const usingProxy: connection.HttpProxy = { host: proxy.host, port: proxy.port, exclusionList: [] };
    if (proxy.username.length > 0) {
      usingProxy.username = proxy.username;
      usingProxy.password = proxy.password;
    }
    return {
      enabled: true, scheme: proxy.scheme, host: proxy.host, port: proxy.port,
      hasCredentials: proxy.username.length > 0,
      signature: 'mihomo|' + String(proxy.port) + '|' + proxy.username,
      usingProxy: usingProxy
    };
  }
}
