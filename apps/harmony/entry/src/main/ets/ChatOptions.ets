import { Model } from './T3Client';
import { t } from './Appearance';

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
  currentValue?: string | boolean;
  promptInjectedValues?: string[];
}

interface Capabilities {
  optionDescriptors?: Descriptor[];
}

export interface CatalogModel {
  favoriteNames?: string[];
  isCustom?: boolean;
  hidden?: boolean;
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

interface WorkspaceSnapshot {
  cwd?: string;
  models?: CatalogModel[];
}

export interface Provider {
  supportedRuntimeModes?: string[];
  slashCommands?: SlashCommand[];
  instanceId: string;
  driver?: string;
  displayName: string;
  auth?: ProviderAuth;
  enabled: boolean;
  installed?: boolean;
  availability?: string;
  status: string;
  workspaceSnapshots?: WorkspaceSnapshot[];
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

interface ProviderInstanceSettings {
  enabled?: boolean;
}

interface ProjectSettingsOverride {
  providerInstances?: Record<string, ProviderInstanceSettings>;
}

interface ModelFavorite {
  provider: string;
  model: string;
}

interface ModelPreferences {
  hiddenModels?: string[];
  modelOrder?: string[];
}

interface ServerSettingsSnapshot {
  favorites?: ModelFavorite[];
  providerModelPreferences?: Record<string, ModelPreferences>;
  providerInstances?: Record<string, ProviderInstanceSettings>;
  projectSettingsOverrides?: Record<string, ProjectSettingsOverride>;
}

interface ManagedLimits {
  maxRuntimeMode?: string;
}

interface ManagedPolicy {
  limits?: ManagedLimits;
}

export interface ConfigSnapshot {
  managedPolicy?: ManagedPolicy;
  providers?: Provider[];
  settings?: ServerSettingsSnapshot;
}

function enabledForProject(config: ConfigSnapshot, provider: Provider, projectId?: string): boolean {
  const override = projectId ?
    config.settings?.projectSettingsOverrides?.[projectId]?.providerInstances?.[provider.instanceId]?.enabled : undefined;
  if (override !== undefined) {
    return override;
  }
  const instance = config.settings?.providerInstances?.[provider.instanceId];
  if (instance?.enabled !== undefined) {
    return instance.enabled;
  }
  return provider.enabled;
}

export function usableProviders(config: ConfigSnapshot, cwd?: string, projectId?: string): Provider[] {
  const providers: Provider[] = [];
  for (const provider of config.providers ?? []) {
    if (!enabledForProject(config, provider, projectId) || provider.installed === false ||
      provider.auth?.status === 'unauthenticated' ||
      (provider.driver === 'antigravity' && provider.availability === 'unavailable')) {
      continue;
    }
    const snapshot = cwd ? provider.workspaceSnapshots?.find((item: WorkspaceSnapshot) =>
      item.cwd === cwd && !!item.models?.length) : undefined;
    const catalog = snapshot?.models ?? provider.models;
    const prefs = config.settings?.providerModelPreferences?.[provider.instanceId];
    const hidden = new Set(prefs?.hiddenModels ?? []);
    const order = new Map<string, number>();
    prefs?.modelOrder?.forEach((slug: string, index: number) => { order.set(slug, index); });
    const favorites = config.settings?.favorites?.filter((f: ModelFavorite) => f.provider === provider.instanceId) ?? [];
    const slugs = new Map<string, string>();
    for (const entry of catalog) {
      entry.aliases?.forEach((alias: string) => {
        if (!slugs.has(alias)) slugs.set(alias, entry.slug);
      });
      slugs.set(entry.slug, entry.slug);
    }
    const models: CatalogModel[] = [];
    for (const entry of catalog) {
      const names = favorites.filter((f: ModelFavorite) => slugs.get(f.model) === entry.slug)
        .map((f: ModelFavorite) => f.model);
      models.push({ slug: entry.slug, name: entry.name, aliases: entry.aliases, subProvider: entry.subProvider,
        hidden: !entry.isCustom && hidden.has(entry.slug), isCustom: entry.isCustom,
        notice: entry.notice, capabilities: entry.capabilities, favoriteNames: names });
    }
    if (order.size) {
      models.sort((a: CatalogModel, b: CatalogModel) =>
        (order.get(a.slug) ?? Number.MAX_SAFE_INTEGER) - (order.get(b.slug) ?? Number.MAX_SAFE_INTEGER));
    }
    if (models.length) {
      providers.push({ supportedRuntimeModes: provider.supportedRuntimeModes, instanceId: provider.instanceId, displayName: provider.displayName, driver: provider.driver,
        enabled: provider.enabled, status: provider.status, auth: provider.auth, slashCommands: provider.slashCommands,
        availability: provider.availability, installed: provider.installed, models });
    }
  }
  return providers;
}

export function modelDescriptors(providers: Provider[], model: Model): Descriptor[] {
  const provider = providers.find((p: Provider) => p.instanceId === model.instanceId);
  const item = provider?.models.find((m: CatalogModel) => m.slug === model.model) ??
    provider?.models.find((m: CatalogModel) => m.aliases?.includes(model.model));
  return item?.capabilities?.optionDescriptors ?? [];
}

export function optionValue(model: Model, descriptor: Descriptor): string | boolean {
  const saved = model.options?.find((o: Option) => o.id === descriptor.id)?.value;
  if (descriptor.type === 'boolean') {
    return saved ?? (descriptor.id === 'fastMode' ? false : descriptor.currentValue ?? false);
  }
  return saved ?? descriptor.currentValue ?? descriptor.options?.find((c: Choice) => c.isDefault)?.id ?? '';
}

export function effortFor(providers: Provider[], model: Model): Descriptor | undefined {
  const ids = ['reasoningEffort', 'effort', 'reasoning', 'variant', 'reasoning_effort',
    'thinking_level', 'thought_level', 'thinking'];
  return modelDescriptors(providers, model).find((d: Descriptor) => d.type === 'select' &&
    !!d.options?.length && (d.role === 'reasoning' || ids.includes(d.id)));
}

export function effortLabel(label: string): string {
  const names: Record<string, string> = { 'low': '低', 'medium': '中', 'high': '高', 'xhigh': '极高',
    'max': '最大', 'minimal': '最低', 'ultra': '超高', 'none': '关闭', 'off': '关闭', 'on': '开启',
    'on (default)': '默认开启', 'off (default)': '默认关闭', 'default': '默认', 'deep thinking': '深度思考',
    'permission mode': '权限模式', 'always ask': '始终询问', 'context': '上下文窗口', 'sandbox': '沙箱',
    'local environment': '本地环境', 'sandbox environment': '沙箱环境', 'multitask': '多任务',
    'accept edits': '自动接受编辑', 'plan': '计划模式', 'auto': '自动', "don't ask": '不询问',
    'bypass permissions': '跳过权限检查', 'full access': '完全访问',
    'reasoning effort': '推理强度', 'thinking level': '思考强度', 'fast mode': '快速模式', 'fast': '快速', 'speed': '速度',
    'reasoning': '推理', 'effort': '推理强度', 'context window': '上下文窗口', 'service tier': '服务等级',
    'standard': '标准', 'priority': '优先', 'variant': '变体', 'thinking': '思考', 'extra high': '极高' };
  return t(names[label.toLowerCase()] ?? label, label);
}

export function effortName(selection: Model, descriptor: Descriptor): string {
  const value = optionValue(selection, descriptor);
  const option = descriptor.options?.find((c: Choice) => c.id === value);
  return effortLabel(option?.label || String(value || 'Default'));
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
