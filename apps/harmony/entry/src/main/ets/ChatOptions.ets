import { Model } from './T3Client';

export interface Option {
  id: string;
  value: string | boolean;
}

export interface Choice {
  id: string;
  label: string;
  description?: string;
  isDefault?: boolean;
}

export interface Descriptor {
  id: string;
  type: string;
  label?: string;
  description?: string;
  role?: string;
  options?: Choice[];
  currentValue?: string;
}

interface Capabilities {
  optionDescriptors?: Descriptor[];
}

export interface CatalogModel {
  slug: string;
  name: string;
  aliases?: string[];
  subProvider?: string;
  notice?: string;
  capabilities?: Capabilities;
}

export interface SlashCommand {
  name: string;
  description?: string;
}

export interface ProviderAuth {
  status?: string;
  type?: string;
  label?: string;
  email?: string;
}

export interface Provider {
  slashCommands?: SlashCommand[];
  instanceId: string;
  driver?: string;
  displayName: string;
  auth?: ProviderAuth;
  enabled: boolean;
  status: string;
  models: CatalogModel[];
}

export function providerAccount(provider: Provider): string {
  const email = provider.auth?.email?.trim();
  const label = provider.auth?.label?.trim();
  if (email && label) {
    return email + ' · ' + label;
  }
  return email || label || provider.instanceId;
}

export interface ConfigSnapshot {
  providers?: Provider[];
}

export function usableProviders(config: ConfigSnapshot): Provider[] {
  return (config.providers ?? []).filter((p: Provider) => p.enabled && p.status === 'ready' && p.models.length > 0);
}

export function effortFor(providers: Provider[], model: Model): Descriptor | undefined {
  const provider = providers.find((p: Provider) => p.instanceId === model.instanceId);
  const item = provider?.models.find((m: CatalogModel) =>
    m.slug === model.model || !!m.aliases?.includes(model.model));
  const ids = ['reasoningEffort', 'effort', 'reasoning', 'variant', 'reasoning_effort',
    'thinking_level', 'thought_level', 'thinking'];
  return item?.capabilities?.optionDescriptors?.find((d: Descriptor) => d.type === 'select' &&
    !!d.options?.length && (d.role === 'reasoning' || ids.includes(d.id)));
}

export function effortName(selection: Model, descriptor: Descriptor): string {
  const saved = selection.options?.find((o: Option) => o.id === descriptor.id)?.value;
  const value = saved ?? descriptor.currentValue ?? descriptor.options?.find((c: Choice) => c.isDefault)?.id;
  const labels: Record<string, string> = { 'low': '低', 'medium': '中', 'high': '高', 'xhigh': '极高',
    'max': '最大', 'minimal': '最低', 'ultra': '超高', 'none': '关闭' };
  return labels[String(value)] ?? descriptor.options?.find((c: Choice) => c.id === value)?.label ?? '默认';
}

export interface ApprovalChoice {
  decision: string;
  label: string;
  warning?: string;
  scope?: string;
}

export interface Approval {
  type: string;
  requestId: string;
  requestKind: string;
  prompt?: string;
  reason?: string;
  appName?: string;
  options?: ApprovalChoice[];
}

interface ResponseCapability {
  type: string;
}

export interface RuntimeRequest {
  id: string;
  status: string;
  responseCapability: ResponseCapability;
}

export function decisions(item: Approval): ApprovalChoice[] {
  if (item.options?.length) {
    return item.options;
  }
  return [{ decision: 'accept', label: '允许一次' }, { decision: 'decline', label: '拒绝' }];
}

export interface Attachment {
  type: string;
  id: string;
  name: string;
  mimeType: string;
  sizeBytes: number;
}

export interface Upload {
  type: string;
  name: string;
  mimeType: string;
  sizeBytes: number;
  uri: string;
}
