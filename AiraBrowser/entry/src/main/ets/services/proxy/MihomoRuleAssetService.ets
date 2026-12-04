import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';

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
  async stage(context: common.UIAbilityContext, homeDir: string): Promise<void> {
    const rulesDirectory = homeDir + '/rules';
    try {
      fileIo.mkdirSync(rulesDirectory, true);
    } catch (_error) {
      // The directory may already exist from a previous app session.
    }
    for (const name of BUILTIN_RULE_FILES) {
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
  }
}

export const sharedMihomoRuleAssetService: MihomoRuleAssetService = new MihomoRuleAssetService();
