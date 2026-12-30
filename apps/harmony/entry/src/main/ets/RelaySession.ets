import { webview } from '@kit.ArkWeb';
import { util } from '@kit.ArkTS';

const accounts = 'https://accounts.t3.codes';
export const signInPage = accounts + '/sign-in?redirect_url=' + encodeURIComponent(accounts + '/user');

// The CLI OAuth grant can list computers, but only Clerk's audience-bound template can connect.
// Ask the official SDK in this login view. No cookie access or proxy exposed to other pages.
export async function relayToken(controller: webview.WebviewController): Promise<string> {
  if (!controller.getUrl().startsWith(accounts + '/')) throw new Error('T3 Connect 登录页已关闭。');
  const id = util.generateRandomUUID();
  const ready = await controller.runJavaScript(`(() => {
    if (location.origin !== '${accounts}' || !window.Clerk?.session) return false;
    const session = window.Clerk.session;
    const receive = async event => {
      if (event.data !== '${id}' || !event.ports[0]) return;
      window.removeEventListener('message', receive);
      const port = event.ports[0];
      try {
        const token = await session.getToken({ template: 't3-relay', skipCache: true });
        port.postMessage(window.Clerk.session === session ? token || '' : '');
      } catch { port.postMessage(''); }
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
    return await new Promise<string>((resolve, reject) => {
      timer = setTimeout(() => reject(new Error('中继登录超时，请重试。')), 15000);
      ports[1].onMessageEvent((value: webview.WebMessage) => {
        if (typeof value === 'string' && value.split('.').length === 3) {
          resolve(value);
        } else {
          reject(new Error('中继登录授权失败，请重新登录。'));
        }
      });
      controller.postMessage(id, [ports[0]], accounts);
    });
  } finally {
    clearTimeout(timer);
    ports[1].close();
  }
}
