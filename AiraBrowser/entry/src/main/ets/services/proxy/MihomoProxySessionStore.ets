export interface MihomoProxySession {
  host: string;
  port: number;
  username: string;
  password: string;
  realm: string;
}

export interface MihomoProxyCredentials {
  username: string;
  password: string;
}

export class MihomoProxySessionStore {
  private session?: MihomoProxySession;

  set(session: MihomoProxySession): void {
    this.session = {
      host: session.host,
      port: session.port,
      username: session.username,
      password: session.password,
      realm: session.realm
    };
  }

  clear(): void {
    this.session = undefined;
  }

  current(): MihomoProxySession | undefined {
    if (this.session === undefined) {
      return undefined;
    }
    return {
      host: this.session.host,
      port: this.session.port,
      username: this.session.username,
      password: this.session.password,
      realm: this.session.realm
    };
  }

  resolveCredentials(requestHostValue: string, requestRealm: string): MihomoProxyCredentials | undefined {
    const active = this.session;
    if (active === undefined || requestRealm !== active.realm) {
      return undefined;
    }
    const requestHost = requestHostValue.trim().toLowerCase();
    const expected = active.host.toLowerCase() + ':' + String(active.port);
    if (requestHost !== active.host && requestHost !== expected && requestHost !== 'http://' + expected &&
      requestHost !== 'https://' + expected) {
      return undefined;
    }
    return {
      username: active.username,
      password: active.password
    };
  }
}

export const sharedMihomoProxySessionStore: MihomoProxySessionStore = new MihomoProxySessionStore();
