import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export type MihomoRoutingMode = 'strict' | 'smart' | 'global';

export interface MihomoSavedSettings {
  routingMode: MihomoRoutingMode;
  adBlockEnabled: boolean;
  customRules: string;
  localTargets: string;
  autoStart: boolean;
}

const PREFERENCES_NAME: string = 'clashbrowser-mihomo-v1';
const DEFAULT_SETTINGS: MihomoSavedSettings = {
  routingMode: 'global',
  adBlockEnabled: true,
  customRules: '',
  localTargets: '',
  autoStart: false
};

export class MihomoSettingsRepository {
  private store?: preferences.Preferences;
  private storePromise?: Promise<preferences.Preferences>;

  async initialize(context: common.UIAbilityContext): Promise<void> {
    await this.getStore(context);
  }

  async read(context: common.UIAbilityContext): Promise<MihomoSavedSettings> {
    const store = await this.getStore(context);
    const modeValue = String(store.getSync('routingMode', DEFAULT_SETTINGS.routingMode));
    const routingMode: MihomoRoutingMode =
      modeValue === 'smart' || modeValue === 'global' ? modeValue : 'strict';
    return {
      routingMode: routingMode,
      adBlockEnabled: Boolean(store.getSync('adBlockEnabled', DEFAULT_SETTINGS.adBlockEnabled)),
      customRules: String(store.getSync('customRules', DEFAULT_SETTINGS.customRules)),
      localTargets: String(store.getSync('localTargets', DEFAULT_SETTINGS.localTargets)),
      autoStart: Boolean(store.getSync('autoStart', DEFAULT_SETTINGS.autoStart))
    };
  }

  async write(context: common.UIAbilityContext, settings: MihomoSavedSettings): Promise<void> {
    const store = await this.getStore(context);
    store.putSync('routingMode', settings.routingMode);
    store.putSync('adBlockEnabled', settings.adBlockEnabled);
    store.putSync('customRules', settings.customRules);
    store.putSync('localTargets', settings.localTargets);
    store.putSync('autoStart', settings.autoStart);
    await store.flush();
  }

  private async getStore(context: common.UIAbilityContext): Promise<preferences.Preferences> {
    if (this.store !== undefined) {
      return this.store;
    }
    if (this.storePromise === undefined) {
      this.storePromise = preferences.getPreferences(context.getApplicationContext(), PREFERENCES_NAME)
        .then((store: preferences.Preferences): preferences.Preferences => {
          this.store = store;
          return store;
        })
        .catch((_error: Error): preferences.Preferences => {
          this.storePromise = undefined;
          throw new Error('Mihomo preferences are unavailable.');
        });
    }
    return this.storePromise;
  }
}

export const sharedMihomoSettingsRepository: MihomoSettingsRepository = new MihomoSettingsRepository();
