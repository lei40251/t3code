import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { read, store } from './Connections';

const base = new util.Base64Helper();
const encoder = new util.TextEncoder();
const keyName = 't3-proof-v1';

interface Keys {
  pub: string;
  pri: string;
}

interface Claims {
  htm: string;
  htu: string;
  jti: string;
  iat: number;
  ath?: string;
}

function encode(bytes: Uint8Array): string {
  return base.encodeToStringSync(bytes, util.Type.BASIC_URL_SAFE).replace(/=+$/, '');
}

async function digest(text: string): Promise<string> {
  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: encoder.encodeInto(text) });
  return encode((await md.digest()).data);
}

async function loadKeyPair(): Promise<cryptoFramework.KeyPair> {
  const generator = cryptoFramework.createAsyKeyGenerator('ECC256');
  const raw = await read(keyName);
  if (raw) {
    const keys = JSON.parse(raw) as Keys;
    return generator.convertKey({ data: base.decodeSync(keys.pub) }, { data: base.decodeSync(keys.pri) });
  }
  const pair = await generator.generateKeyPair();
  const keys: Keys = { pub: base.encodeToStringSync(pair.pubKey.getEncoded().data),
    pri: base.encodeToStringSync(pair.priKey.getEncoded().data) };
  await store(keyName, JSON.stringify(keys));
  return pair;
}

// Secure-storage reads and key conversion are slow; every DPoP proof reuses the same device key.
let keyTask: Promise<cryptoFramework.KeyPair> | undefined = undefined;

async function keyPair(): Promise<cryptoFramework.KeyPair> {
  if (!keyTask) {
    keyTask = loadKeyPair().catch((e: Error) => {
      keyTask = undefined;
      throw e;
    });
  }
  return keyTask;
}

function jwk(pair: cryptoFramework.KeyPair): string {
  const point = pair.pubKey.getEncoded().data.slice(-65);
  if (point[0] !== 4) {
    throw new Error('设备密钥格式错误');
  }
  return JSON.stringify({ crv: 'P-256', kty: 'EC', x: encode(point.slice(1, 33)), y: encode(point.slice(33)) });
}

export async function fingerprint(): Promise<string> {
  return digest(jwk(await keyPair()));
}

export async function deviceCode(): Promise<string> {
  const text = await fingerprint();
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  let code = '';
  for (let i = 0; i < 8; i++) {
    code += '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'.charAt(alphabet.indexOf(text.charAt(i)) % 32);
  }
  return code.slice(0, 4) + '-' + code.slice(4);
}

// CryptoFramework returns an ASN.1 sequence. ES256 on the wire uses two fixed-width integers.
function jose(signature: Uint8Array): Uint8Array {
  const result = new Uint8Array(64);
  let pos = 2;
  for (let i = 0; i < 2; i++) {
    const size = signature[pos + 1];
    if (signature[pos] !== 2 || size < 1 || size > 33 || pos + 2 + size > signature.length) {
      throw new Error('签名格式错误');
    }
    pos += 2 + size;
    const n = Math.min(32, size);
    result.set(signature.slice(pos - n, pos), (i + 1) * 32 - n);
  }
  return result;
}

export async function proof(method: string, endpoint: string, token?: string): Promise<string> {
  const pair = await keyPair();
  const header = '{"typ":"dpop+jwt","alg":"ES256","jwk":' + jwk(pair) + '}';
  const data: Claims = { htm: method, htu: endpoint.split('?')[0], jti: util.generateRandomUUID(),
    iat: Math.floor(Date.now() / 1000) };
  if (token) {
    data.ath = await digest(token);
  }
  const text = encode(encoder.encodeInto(header)) + '.' + encode(encoder.encodeInto(JSON.stringify(data)));
  const signer = cryptoFramework.createSign('ECC|SHA256');
  await signer.init(pair.priKey);
  const signature = await signer.sign({ data: encoder.encodeInto(text) });
  return text + '.' + encode(jose(signature.data));
}
