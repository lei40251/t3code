import { webview } from '@kit.ArkWeb';
import { util } from '@kit.ArkTS';
import { erase, read, store } from './Connections';

const accounts = 'https://accounts.t3.codes';
const cookieKey = 'relay-cookies-v1';
export const signInPage = accounts + '/sign-in?redirect_url=' + encodeURIComponent(accounts + '/user');

export async function saveRelayCookies(): Promise<void> {
  try {
    await webview.WebCookieManager.saveCookieAsync();
    const cookies = await webview.WebCookieManager.fetchAllCookies(false);
    const kept: string[] = [];
    for (const cookie of cookies) {
      const domain = cookie.domain.toLowerCase();
      if (domain !== 'accounts.t3.codes' && domain !== '.accounts.t3.codes' &&
        domain !== 't3.codes' && domain !== '.t3.codes') continue;
      let line = cookie.name + '=' + cookie.value + '; Path=' + (cookie.path || '/');
      if (domain !== 'accounts.t3.codes') line += '; Domain=' + domain;
      if (cookie.isSecure) line += '; Secure';
      if (cookie.isHttpOnly) line += '; HttpOnly';
      kept.push(line);
    }
    if (kept.length) await store(cookieKey, JSON.stringify(kept));
  } catch {
    // The WebView still keeps its own cookie store; a failed backup must not break renewal.
  }
}

export async function restoreRelayCookies(): Promise<void> {
  try {
    const raw = await read(cookieKey);
    if (!raw) return;
    const lines = JSON.parse(raw) as string[];
    for (const line of lines) {
      try {
        webview.WebCookieManager.configCookieSync(accounts + '/', line, false, true);
      } catch {
        // Skip a cookie ArkWeb no longer accepts.
      }
    }
  } catch {
    // A missing or unreadable backup is the same as a fresh sign-in.
  }
}

export async function clearRelayCookies(): Promise<void> {
  try {
    await erase(cookieKey);
  } catch {
    // Clearing the local backup should not block sign-out.
  }
}

// Wait for Clerk to hydrate its own cookies. A network timeout does not mean the user signed out.
export async function restoredToken(controller: webview.WebviewController, accountId: string,
  active: () => boolean): Promise<string> {
  const deadline = Date.now() + 15000;
  while (active() && Date.now() < deadline) {
    let state = '';
    try {
      state = await controller.runJavaScript(
        "location.origin === 'https://accounts.t3.codes' && window.Clerk?.loaded ? " +
        "(window.Clerk.session?.status === 'active' ? 'ready' : 'signed-out') : 'loading'");
    } catch {
      // ArkWeb may still be attaching or navigating to the account page.
    }
    if (!active()) break;
    if (state === '"ready"' || state === 'ready') return relayToken(controller, accountId);
    if (state === '"signed-out"' || state === 'signed-out') throw new Error('T3 Connect 会话已结束，请重新登录。');
    await new Promise<void>((resolve) => setTimeout(resolve, 300));
  }
  throw new Error('中继登录超时，请重试。');
}

export async function currentAccount(controller: webview.WebviewController): Promise<string> {
  const result = await controller.runJavaScript(
    "location.origin === 'https://accounts.t3.codes' ? window.Clerk?.session?.user?.id : ''");
  const id = result.replace(/^"|"$/g, '');
  if (!/^user_[A-Za-z0-9_-]+$/.test(id)) throw new Error('T3 Connect 会话已结束，请重新登录。');
  return id;
}

// The CLI OAuth grant can list computers, but only Clerk's audience-bound template can connect.
// Ask the official SDK in this login view. No cookie access or proxy exposed to other pages.
export async function relayToken(controller: webview.WebviewController, accountId: string = ''): Promise<string> {
  if (!controller.getUrl().startsWith(accounts + '/')) throw new Error('T3 Connect 登录页已关闭。');
  const id = util.generateRandomUUID();
  const ready = await controller.runJavaScript(`(() => {
    if (location.origin !== '${accounts}' || !window.Clerk?.session) return false;
    const session = window.Clerk.session;
    const expected = ${JSON.stringify(accountId)};
    if (expected && session.user?.id !== expected) return false;
    const receive = async event => {
      if (event.data !== '${id}' || !event.ports[0]) return;
      window.removeEventListener('message', receive);
      const port = event.ports[0];
      try {
        const token = await session.getToken({ template: 't3-relay', skipCache: true });
        port.postMessage(window.Clerk.session === session ? token || '' : '');
      } catch { port.postMessage('retry'); }
      port.close();
    };
    window.addEventListener('message', receive);
    setTimeout(() => window.removeEventListener('message', receive), 15000);
    return true;
  })()`);
  if (ready !== 'true') throw new Error('T3 Connect 会话已结束，请重新登录。');
  const ports = controller.createWebMessagePorts();
  let timer = -1;
  try {
    const token = await new Promise<string>((resolve, reject) => {
      timer = setTimeout(() => reject(new Error('中继登录超时，请重试。')), 15000);
      ports[1].onMessageEvent((value: webview.WebMessage) => {
        if (typeof value === 'string' && value.split('.').length === 3) {
          resolve(value);
        } else if (value === 'retry') {
          reject(new Error('中继令牌暂时不可用，请重试。'));
        } else {
          reject(new Error('中继登录授权失败，请重新登录。'));
        }
      });
      controller.postMessage(id, [ports[0]], accounts);
    });
    await saveRelayCookies();
    return token;
  } finally {
    clearTimeout(timer);
    ports[1].close();
  }
}
