import { common } from '@kit.AbilityKit';
import { BrowserWebLoadDataPayload } from '../../core/browser/BrowserWebLoadCoordinator';
import { MarkdownDocumentTheme, MarkdownDocumentViewerService } from '../markdown/MarkdownDocumentViewerService';

export const SYNC_DESKTOP_BOOKMARK_GUIDE_TITLE: ResourceStr = '跨设备同步';
export interface SyncDesktopBookmarkGuideLinkCopyResult {
  ok: boolean;
  message: string;
}

export class SyncDesktopBookmarkGuideMarkdownService {
  private markdownViewerService: MarkdownDocumentViewerService = new MarkdownDocumentViewerService();

  async buildPayload(_context: common.Context, theme?: MarkdownDocumentTheme): Promise<BrowserWebLoadDataPayload> {
    return this.markdownViewerService.buildPayloadFromMarkdown({
      title: '跨设备同步',
      sourceUri: 'https://clashbrowser.local/settings/sync-guide',
      markdown: '# 跨设备同步\n\nClashBrowser 不再分发 Aira 桌面扩展安装教程。原有本地数据不会被删除。',
      baseUrl: 'https://clashbrowser.local/settings/',
      historyUrl: 'https://clashbrowser.local/settings/sync-guide',
      theme: theme
    });
  }

  shouldCopyGuideLink(_url: string): boolean { return false; }

  async copyGuideLink(_url: string): Promise<SyncDesktopBookmarkGuideLinkCopyResult> {
    return { ok: false, message: 'ClashBrowser 不分发此扩展。' };
  }
}
