import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';

export interface Host {
  id: string;
  origin: string;
  name: string;
  environmentId: string;
  tunnel: string;
}

export interface Catalog {
  hosts: Host[];
  active: string;
}

export interface Session {
  expiresAt?: number;
  token: string;
  proof?: boolean;
  cloud?: boolean;
  accountId?: string;
  scope: string;
}

const indexKey = 't3-hosts-v1';

function attributes(key: string): asset.AssetMap {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(key));
  return query;
}

export async function store(key: string, value: string): Promise<void> {
  const data = attributes(key);
  data.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(value));
  data.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
  data.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  try {
    await asset.add(data);
  } catch {
    throw new Error('无法写入安全存储');
  }
}

export async function read(key: string): Promise<string> {
  const query = attributes(key);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const records = await asset.query(query);
    return util.TextDecoder.create().decodeToString(records[0].get(asset.Tag.SECRET) as Uint8Array);
  } catch (e) {
    if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return '';
    }
    throw new Error('请解锁设备后重试，或重新配对。');
  }
}

export async function catalog(): Promise<Catalog> {
  const raw = await read(indexKey);
  if (raw) {
    return JSON.parse(raw) as Catalog;
  }
  return { hosts: [], active: '' };
}

export async function session(id: string): Promise<Session> {
  return JSON.parse(await read('session-' + id)) as Session;
}

export async function saveHosts(hosts: Host[], active: string): Promise<void> {
  const data: Catalog = { hosts, active };
  await store(indexKey, JSON.stringify(data));
}

export async function remember(host: Host, auth: Session, hosts: Host[]): Promise<Host[]> {
  const next = [host, ...hosts.filter((h: Host) => h.id !== host.id)];
  await store('session-' + host.id, JSON.stringify(auth));
  await saveHosts(next, host.id);
  return next;
}

export async function erase(key: string): Promise<void> {
  try {
    await asset.remove(attributes(key));
  } catch (e) {
    if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
      throw new Error('无法移除本机凭据');
    }
  }
}

export async function forget(host: Host, hosts: Host[]): Promise<Host[]> {
  const next = hosts.filter((h: Host) => h.id !== host.id);
  await erase('session-' + host.id);
  await saveHosts(next, '');
  return next;
}
