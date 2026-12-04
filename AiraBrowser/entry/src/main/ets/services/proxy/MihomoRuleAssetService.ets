import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

const BUILTIN_RULE_FILES: string[] = [
  'manifest.json',
  'reject.mrs',
  'private.mrs',
  'icloud.mrs',
  'apple.mrs',
  'google.mrs',
  'proxy.mrs',
  'direct.mrs',
  'lancidr.mrs',
  'cncidr.mrs',
  'telegramcidr.mrs'
];

export class MihomoRuleAssetService {
  // True means disk assets were reused. The native core must still verify
  // every rule's SHA-256 against the manifest before opening its listener.
  async stage(context: common.UIAbilityContext, homeDir: string, force: boolean = false): Promise<boolean> {
    const rulesDirectory = homeDir + '/rules';
    if (!force && await this.matchesPackagedManifest(context, rulesDirectory)) { return true; }
    try {
      fileIo.mkdirSync(rulesDirectory, true);
    } catch (_error) {
      // The directory may already exist from a previous app session.
    }
    // Publish the manifest last; interrupted staging cannot advertise the new
    // package's complete rule set before all rule files have been written.
    const orderedFiles = BUILTIN_RULE_FILES.filter((name: string) => name !== 'manifest.json');
    orderedFiles.push('manifest.json');
    for (const name of orderedFiles) {
      let data: Uint8Array;
      try {
        data = await context.resourceManager.getRawFileContent('clashbrowser/rules/' + name);
      } catch (_error) {
        throw new Error('内置分流规则资源缺失：' + name);
      }
      const target = rulesDirectory + '/' + name;
      let file: fileIo.File | undefined;
      try {
        file = await fileIo.open(
          target,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC
        );
        const bytes = new ArrayBuffer(data.byteLength);
        new Uint8Array(bytes).set(data);
        const written = await fileIo.write(file.fd, bytes);
        if (written !== data.byteLength) {
          throw new Error('Incomplete builtin rule write.');
        }
      } catch (_error) {
        throw new Error('无法准备内置分流规则：' + name);
      } finally {
        if (file !== undefined) {
          await fileIo.close(file);
        }
      }
    }
    return false;
  }

  private async matchesPackagedManifest(context: common.UIAbilityContext, directory: string): Promise<boolean> {
    try {
      const packaged = await context.resourceManager.getRawFileContent('clashbrowser/rules/manifest.json');
      const expected = util.TextDecoder.create('utf-8').decodeToString(packaged, { stream: false });
      if (await fileIo.readText(directory + '/manifest.json') !== expected) { return false; }
      for (const name of BUILTIN_RULE_FILES) {
        if (!await fileIo.access(directory + '/' + name)) { return false; }
      }
      return true;
    } catch (_error) {
      return false;
    }
  }
}

export const sharedMihomoRuleAssetService: MihomoRuleAssetService = new MihomoRuleAssetService();
