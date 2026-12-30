import { url } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { proof, fingerprint } from './Proof';
import { request, Pairing } from './T3Client';

const relay = 'https://relay.t3.codes';

interface Token {
  access_token: string;
  token_type: string;
  scope: string;
}

interface Endpoint {
  httpBaseUrl: string;
}

export interface Computer extends RoutedDevice {
  environmentId: string;
  label: string;
}

interface Computers {
  environments: Computer[];
}

interface Bootstrap extends RoutedDevice {
  environmentId: string;
  credential: string;
}

export async function computers(token: string): Promise<Computer[]> {
  const data = await request(relay + '/v1/environments', { method: http.RequestMethod.GET,
    header: { 'Authorization': 'Bearer ' + token } }, '读取设备列表');
  return (JSON.parse(data) as Computers).environments;
}

interface RoutedDevice {
  endpoint: Endpoint;
}

export function address(computer: RoutedDevice): string {
  const origin = url.URL.parseURL(computer.endpoint.httpBaseUrl);
  if (origin.protocol !== 'https:' || origin.username || origin.password || !origin.hostname ||
    (origin.pathname && origin.pathname !== '/') || origin.search || origin.hash) {
    throw new Error('无效的隧道地址');
  }
  return 'https://' + origin.host;
}

export async function bootstrap(token: string, computer: Computer): Promise<Pairing> {
  const endpoint = relay + '/v1/client/dpop-token';
  const form = new url.URLParams();
  form.append('grant_type', 'urn:ietf:params:oauth:grant-type:token-exchange');
  form.append('subject_token', token);
  form.append('subject_token_type', 'urn:ietf:params:oauth:token-type:jwt');
  form.append('requested_token_type', 'urn:ietf:params:oauth:token-type:access_token');
  form.append('resource', relay);
  form.append('scope', 'environment:connect');
  form.append('client_id', 't3-mobile');
  const response = await request(endpoint, { method: http.RequestMethod.POST,
    header: { 'Content-Type': 'application/x-www-form-urlencoded', 'DPoP': await proof('POST', endpoint) },
    extraData: form.toString() }, '中继令牌交换');
  const access = JSON.parse(response) as Token;
  if (access.token_type !== 'DPoP' || !access.access_token || access.scope !== 'environment:connect') {
    throw new Error('中继授权失败');
  }
  const target = relay + '/v1/environments/' + encodeURIComponent(computer.environmentId) + '/connect';
  const data = await request(target, { method: http.RequestMethod.POST,
    header: { 'Content-Type': 'application/json', 'Authorization': 'DPoP ' + access.access_token,
      'DPoP': await proof('POST', target, access.access_token) },
    extraData: JSON.stringify({ clientKeyThumbprint: await fingerprint() }) }, '连接中继设备');
  const connection = JSON.parse(data) as Bootstrap;
  if (connection.environmentId !== computer.environmentId || !connection.credential ||
    address(connection) !== address(computer)) {
    throw new Error('服务器地址已变化，请重新选择。');
  }
  return { origin: address(computer), credential: connection.credential };
}
