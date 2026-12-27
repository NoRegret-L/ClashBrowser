import { sharedMihomoBrowserProxyRuntime } from '../../../services/proxy/MihomoBrowserProxyRuntime';
import { MihomoSubscriptionImportError, MihomoSubscriptionNode } from '../../../services/proxy/MihomoNativeService';
import { MihomoSavedSettings, MihomoRoutingMode } from '../../../data/proxy/MihomoSettingsRepository';
import { SettingsHdsScaffold } from './SettingsHdsScaffold';
import { SettingsNavigationCoordinator } from '../../router/SettingsNavigationCoordinator';
import {
  BROWSER_THEME_STORAGE_PAGE_BACKGROUND_KEY,
  BROWSER_THEME_STORAGE_TEXT_PRIMARY_KEY,
  BROWSER_THEME_STORAGE_TEXT_SECONDARY_KEY
} from '../../../core/theme/BrowserThemeStorageKeys';

export type AppProxySettingsPresentationMode = 'page' | 'native_tab';

@Component
export struct AppProxySettingsScreen {
  @Prop presentationMode: AppProxySettingsPresentationMode = 'page';
  @Prop settingsWorkspacePresentation: boolean = false;
  @Prop embeddedDataScope: string = '';
  @Prop embeddedPrivacyMode: string = '';
  @Prop embeddedBoundarySource: string = '';
  @Prop @Watch('refreshState') refreshRevision: number = 0;
  onWorkspaceBack?: () => void;
  private navigationCoordinator: SettingsNavigationCoordinator = new SettingsNavigationCoordinator();
  @StorageProp(BROWSER_THEME_STORAGE_PAGE_BACKGROUND_KEY) private pageBackground: string = '#FFFFFF';
  @StorageProp(BROWSER_THEME_STORAGE_TEXT_PRIMARY_KEY) private primaryText: string = '#111318';
  @StorageProp(BROWSER_THEME_STORAGE_TEXT_SECONDARY_KEY) private secondaryText: string = '#5F6875';
  @State private subscription: string = '';
  @State private nodes: MihomoSubscriptionNode[] = [];
  @State private selectedIndex: number = -1;
  @State private mode: MihomoRoutingMode = 'global';
  @State private adBlock: boolean = true;
  @State private customRules: string = '';
  @State private localTargets: string = '';
  @State private busy: boolean = false;
  @State private ready: boolean = false;
  @State private activeNode: string = '';
  @State private message: string = '';
  @State private statusText: string = '';

  aboutToAppear(): void {
    this.refreshState();
  }

  private refreshState(): void {
    void this.loadSaved();
  }

  private syncRuntime(): void {
    this.ready = sharedMihomoBrowserProxyRuntime.isReady();
    this.activeNode = sharedMihomoBrowserProxyRuntime.activeNodeName();
    this.statusText = sharedMihomoBrowserProxyRuntime.status();
  }

  private async loadSaved(): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    try {
      this.subscription = await sharedMihomoBrowserProxyRuntime.readSavedSubscriptionUrl();
      const settings = await sharedMihomoBrowserProxyRuntime.readSavedSettings();
      this.mode = settings.routingMode;
      this.adBlock = settings.adBlockEnabled;
      this.customRules = settings.customRules;
      this.localTargets = settings.localTargets;
    } catch (_error) {
      this.message = '读取代理设置失败，请返回后重试。';
    } finally {
      this.syncRuntime();
      this.busy = false;
    }
  }

  private settings(): MihomoSavedSettings {
    return {
      routingMode: this.mode,
      adBlockEnabled: this.adBlock,
      customRules: this.customRules,
      localTargets: this.localTargets,
      autoStart: false
    };
  }

  private async importSubscription(): Promise<void> {
    if (this.busy || this.ready) { return; }
    this.busy = true;
    this.message = '';
    this.nodes = [];
    this.selectedIndex = -1;
    try {
      this.nodes = await sharedMihomoBrowserProxyRuntime.fetchNodes(this.subscription);
      this.message = '已保存订阅，共 ' + String(this.nodes.length) + ' 个节点。请选择节点。';
    } catch (error) {
      this.message = error instanceof MihomoSubscriptionImportError ? error.message :
        '订阅导入失败，请检查 HTTPS 地址、网络和安全存储。';
    } finally {
      this.syncRuntime();
      this.busy = false;
    }
  }

  private async connect(): Promise<void> {
    if (this.busy || this.ready || this.selectedIndex < 0 || this.selectedIndex >= this.nodes.length) { return; }
    this.busy = true;
    this.message = '';
    try {
      await sharedMihomoBrowserProxyRuntime.startSelectedNode(this.nodes[this.selectedIndex], this.settings());
      this.message = '代理已连接，返回浏览器即可使用。下次启动自动恢复。';
    } catch (_error) {
      this.message = '连接失败，网页访问仍被阻止。请检查节点和分流设置。';
    } finally {
      this.syncRuntime();
      this.busy = false;
    }
  }

  private async disconnect(): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    try {
      await sharedMihomoBrowserProxyRuntime.stop();
      this.message = '代理已停止，网页访问保持阻止。';
    } catch (_error) {
      this.message = '停止失败，请重启应用。';
    } finally {
      this.syncRuntime();
      this.busy = false;
    }
  }

  @Builder
  private modeButton(label: string, value: MihomoRoutingMode) {
    Button(label)
      .type(ButtonType.Normal)
      .layoutWeight(1)
      .backgroundColor(this.mode === value ? '#0A59F7' : '#68717F')
      .fontColor(Color.White)
      .enabled(!this.busy && !this.ready)
      .onClick(() => { this.mode = value; })
  }

  build() {
    SettingsHdsScaffold({
      title: 'Mihomo 代理',
      pageBackground: this.pageBackground,
      primaryTextColor: this.primaryText,
      showBackButton: true,
      useTopSafeInset: this.presentationMode !== 'native_tab',
      onBack: () => {
        if (this.settingsWorkspacePresentation) {
          this.onWorkspaceBack?.();
        } else {
          this.navigationCoordinator.back();
        }
      }
    }) {
      Scroll() {
        Column({ space: 12 }) {
          Text(this.ready ? '已连接：' + this.activeNode : '未连接 · 网页访问受保护')
            .fontSize(19).fontWeight(FontWeight.Medium).fontColor(this.primaryText)
          Text(this.statusText).fontSize(12).fontColor(this.secondaryText)
          Button('刷新连接状态').enabled(!this.busy).onClick(() => { this.syncRuntime(); })
          Text('订阅地址').fontColor(this.primaryText)
          TextInput({ text: this.subscription, placeholder: 'HTTPS 订阅链接' })
            .type(InputType.Password)
            .enabled(!this.busy && !this.ready)
            .onChange((value: string) => { this.subscription = value; })
          Button('导入 / 刷新订阅')
            .width('100%').enabled(!this.busy && !this.ready && this.subscription.trim().length > 0)
            .onClick(() => { void this.importSubscription(); })
          Text('分流模式').fontColor(this.primaryText)
          if (this.mode === 'strict') {
            Text('严格模式仅允许自定义白名单规则。未配置规则时普通网页将被拒绝；日常浏览请选择全局或智能。')
              .fontSize(13).fontColor(this.secondaryText)
          }
          Row({ space: 6 }) {
            this.modeButton('严格', 'strict')
            this.modeButton('智能', 'smart')
            this.modeButton('全局', 'global')
          }.width('100%')
          Row() {
            Text('规则广告拦截').fontColor(this.primaryText).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.adBlock })
              .enabled(!this.busy && !this.ready)
              .onChange((value: boolean) => { this.adBlock = value; })
          }.width('100%')
          TextArea({ text: this.customRules, placeholder: '自定义规则（每行一条，可留空）' })
            .enabled(!this.busy && !this.ready)
            .onChange((value: string) => { this.customRules = value; })
          if (this.mode === 'strict') {
            TextArea({ text: this.localTargets, placeholder: '局域网白名单 IP:端口（每行一条）' })
              .enabled(!this.busy && !this.ready)
              .onChange((value: string) => { this.localTargets = value; })
          }
          Text('选择节点').fontColor(this.primaryText)
          ForEach(this.nodes, (node: MihomoSubscriptionNode, index: number) => {
            Button((this.selectedIndex === index ? '已选 · ' : '') + node.name + ' · ' + node.type)
              .type(ButtonType.Normal)
              .width('100%')
              .backgroundColor(this.selectedIndex === index ? '#0A59F7' : '#68717F')
              .fontColor(Color.White)
              .enabled(!this.busy && !this.ready)
              .onClick(() => { this.selectedIndex = index; })
          }, (node: MihomoSubscriptionNode, index: number) => String(index) + ':' + node.name)
          Button('连接所选节点')
            .width('100%').enabled(!this.busy && !this.ready && this.selectedIndex >= 0)
            .onClick(() => { void this.connect(); })
          Button('停止代理')
            .width('100%').enabled(!this.busy)
            .onClick(() => { void this.disconnect(); })
          if (this.busy) { LoadingProgress().width(28).height(28) }
          Text(this.message).fontSize(14).fontColor(this.secondaryText)
        }
        .width('100%').padding(16).alignItems(HorizontalAlign.Start)
      }.width('100%').height('100%')
    }
  }
}
