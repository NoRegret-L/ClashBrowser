import { MihomoSubscriptionNode } from './MihomoNativeService';
import { MihomoSavedSettings } from '../../data/proxy/MihomoSettingsRepository';

export interface MihomoBuiltConfig {
  configJson: string;
  localTargets: string[];
}

export class MihomoProxyConfigBuilder {
  build(node: MihomoSubscriptionNode, settings: MihomoSavedSettings): MihomoBuiltConfig {
    if (node.name.trim().length <= 0) {
      throw new Error('未选择有效节点。');
    }
    const localTargets = this.parseLocalTargets(settings.localTargets);
    if (localTargets.length > 0 && settings.routingMode !== 'strict') {
      throw new Error('精确局域网白名单目前只允许在严格模式下使用。');
    }

    const rules = this.parseCustomRules(settings.customRules);
    localTargets.forEach((target: string) => {
      const address = this.resolveTargetAddress(target);
      const ruleType = address.indexOf(':') >= 0 ? 'IP-CIDR6' : 'IP-CIDR';
      const prefix = address.indexOf(':') >= 0 ? 128 : 32;
      rules.push(ruleType + ',' + address + '/' + String(prefix) + ',DIRECT,no-resolve');
    });
    rules.push('MATCH,REJECT');

    return {
      configJson: JSON.stringify({
        proxies: [node.config],
        rules: rules,
        routingMode: settings.routingMode,
        adBlock: settings.adBlockEnabled
      }),
      localTargets: localTargets
    };
  }

  private parseCustomRules(source: string): string[] {
    const result: string[] = [];
    source.split(/\r?\n/).forEach((line: string) => {
      const rule = line.trim();
      if (rule.length === 0 || rule.startsWith('#')) {
        return;
      }
      if (rule.length > 512 || result.length >= 256) {
        throw new Error('自定义规则数量或长度超过限制。');
      }
      result.push(rule);
    });
    return result;
  }

  private parseLocalTargets(source: string): string[] {
    const result: string[] = [];
    const seen = new Set<string>();
    source.split(/\r?\n/).forEach((line: string) => {
      const target = line.trim();
      if (target.length === 0 || target.startsWith('#')) {
        return;
      }
      if (target.length > 64 || result.length >= 64 || seen.has(target)) {
        throw new Error('局域网目标重复或超过限制。');
      }
      this.resolveTargetAddress(target);
      seen.add(target);
      result.push(target);
    });
    return result;
  }

  private resolveTargetAddress(target: string): string {
    let address = '';
    let portText = '';
    if (target.startsWith('[')) {
      const close = target.indexOf(']');
      if (close <= 1 || target.charAt(close + 1) !== ':') {
        throw new Error('局域网目标必须使用 IP:端口 格式。');
      }
      address = target.substring(1, close);
      portText = target.substring(close + 2);
      if (!/^[0-9a-f:]+$/i.test(address)) {
        throw new Error('IPv6 局域网目标无效。');
      }
    } else {
      const separator = target.lastIndexOf(':');
      if (separator <= 0) {
        throw new Error('局域网目标必须使用 IP:端口 格式。');
      }
      address = target.substring(0, separator);
      portText = target.substring(separator + 1);
      if (!/^[0-9.]+$/.test(address)) {
        throw new Error('IPv4 局域网目标无效。');
      }
      const octets = address.split('.');
      if (octets.length !== 4 || octets.some((part: string) =>
        part.length === 0 || Number(part) < 0 || Number(part) > 255)) {
        throw new Error('IPv4 局域网目标无效。');
      }
    }
    const port = Number(portText);
    if (!Number.isInteger(port) || port < 1 || port > 65535) {
      throw new Error('局域网目标端口无效。');
    }
    return address;
  }
}

export const sharedMihomoProxyConfigBuilder: MihomoProxyConfigBuilder = new MihomoProxyConfigBuilder();
