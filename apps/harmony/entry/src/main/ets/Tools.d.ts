interface ShellStream {
  call(tag: string, payload: object): Promise<object>;
  one(tag: string, payload: object, timeoutMs?: number): Promise<object>;
}
interface T3Client {
  hasScope(name: string): boolean;
}

export interface ToolAction {
  label: string;
  fields: string[];
  secret?: boolean;
  run: (first: string, second: string) => Promise<ToolRow | undefined>;
}
export interface ToolRow {
  kind?: 'addMcp' | 'emptyMcp';
  title: string;
  detail: string;
  actions: ToolAction[];
  path?: string;
}
export function loadTools(stream: ShellStream, client: T3Client, tab: number, cwd: string,
  root: string, english: boolean, mcpProject?: string): Promise<ToolRow[]>;
export interface FeedRef {
  tab: string;
  projectId: string;
  host?: string;
  tracker?: string;
  scope?: string;
  key?: string;
  repository?: string;
  number?: number;
  title: string;
  state?: string;
}
export interface FeedItem {
  title: string;
  detail: string;
  url?: string;
  percent?: number;
  error?: boolean;
  ref?: FeedRef;
}
export interface FeedDetail {
  title: string;
  subtitle: string;
  body: string;
  url: string;
  meta: string[];
  states: string[];
  currentState: string;
  verdicts: string[];
  headSha: string;
  actions: string[];
  canComment: boolean;
  canState: boolean;
}
export function workspaceFeed(stream: ShellStream, tab: string, state: string, force?: boolean): Promise<FeedItem[]>;
export function feedCached(stream: ShellStream, tab: string, state: string): FeedItem[] | undefined;
export function feedDetail(stream: ShellStream, ref: FeedRef): Promise<FeedDetail>;
export function feedReview(stream: ShellStream, ref: FeedRef, detail: FeedDetail, verdict: string,
  body: string): Promise<void>;
export function feedComment(stream: ShellStream, ref: FeedRef, body: string): Promise<void>;
export function feedSetState(stream: ShellStream, ref: FeedRef, state: string): Promise<void>;
export function feedAction(stream: ShellStream, ref: FeedRef, detail: FeedDetail, action: string): Promise<void>;
export interface ScheduledRow {
  id: string;
  title: string;
  prompt: string;
  enabled: boolean;
  scheduleText: string;
  nextRunAt: string;
  lastRunAt: string;
  lastRunStatus: string;
  lastRunError: string;
  model: string;
  projectId: string;
  threadId: string;
}
export interface ScheduledList {
  timeZone: string;
  tasks: ScheduledRow[];
}
export interface Schedule {
  type: string;
  runAt?: string;
  everyMs?: number;
  weekdays?: number[];
  timeOfDay?: string;
}
export function loadScheduled(stream: ShellStream, english: boolean): Promise<ScheduledList>;
export function scheduledAction(stream: ShellStream, action: string, id: string, enabled?: boolean): Promise<void>;
export function createScheduled(stream: ShellStream, projectId: string, title: string, prompt: string,
  schedule: Schedule, model: object, threadMode: string, runtimeMode: string): Promise<void>;
export interface WorkflowRow {
  retired: boolean;
  runId: string;
  workflow: string;
  title: string;
  status: string;
  detail: string;
  startedAt: string;
  endedAt: string;
  questions: WorkflowQuestion[];
}
export interface WorkflowQuestion {
  name: string;
  title: string;
  body: string;
  choices: WorkflowChoice[];
}
export interface WorkflowChoice {
  value: string;
  description: string;
  requireReason: boolean;
}
export interface WorkflowStep {
  name: string;
  status: string;
  detail: string;
}
export interface WorkflowDetail {
  steps: WorkflowStep[];
  result: string;
}
export function workflowDetail(stream: ShellStream, runId: string): Promise<WorkflowDetail>;
export function answerWorkflow(stream: ShellStream, runId: string, name: string, choice: string, reason: string): Promise<void>;
export function loadWorkflows(stream: ShellStream): Promise<WorkflowRow[]>;
export function workflowAction(stream: ShellStream, action: string, runId: string): Promise<void>;
export function lineRef(lines: string[], index: number): string;
export interface UsageProviderValue {
  provider: string;
  label: string;
  color: string;
  costUsd: number;
  totalTokens: number;
}
export interface UsagePoint {
  key: string;
  costUsd: number;
  totalTokens: number;
  values: UsageProviderValue[];
}
export interface UsageProvider {
  provider: string;
  label: string;
  color: string;
  costUsd: number;
  totalTokens: number;
  records: number;
  sessions: number;
  costShare: number;
  tokenShare: number;
}
export interface UsageModel {
  model: string;
  provider: string;
  providerLabel: string;
  color: string;
  costUsd: number;
  totalTokens: number;
  costShare: number;
  tokenShare: number;
  unpriced: boolean;
}
export interface UsageCategory {
  input: number;
  cacheRead: number;
  cacheWrite: number;
  output: number;
  unsplit: number;
}
export interface UsageSpeed {
  standard: number;
  fast: number;
  ultrafast: number;
  premium: number;
}
export interface UsageTotals {
  costUsd: number;
  uncachedInputTokens: number;
  cachedInputTokens: number;
  cacheCreationTokens: number;
  outputTokens: number;
  reasoningTokens: number;
  totalTokens: number;
  records: number;
  sessions: number;
  activePeriods: number;
  providerReportedShare: number;
  unpricedShare: number;
  cacheSavingsUsd: number;
  cacheSavingsStatus: string;
  category: UsageCategory;
  speed: UsageSpeed;
}
export interface UsageResetCredit {
  availableCount: number;
  nextExpiresAt: string;
}
export interface UsageLimitWindow {
  id: string;
  kind: string;
  label: string;
  usedPercent: number;
  resetsAt: string;
  windowDurationMins: number;
  overageAllowed: boolean;
}
export interface UsageAccount {
  key: string;
  driver: string;
  kind: string;
  provider: string;
  providerLabel: string;
  displayName: string;
  name: string;
  email: string;
  plan: string;
  color: string;
  windows: UsageLimitWindow[];
  notice: string;
  credits: number;
  resetCredits: UsageResetCredit | null;
  externalLabel: string;
  externalUrl: string;
  sourceLabel: string;
}
export interface UsagePoolAccount {
  key: string;
  displayName: string;
  name: string;
  email: string;
  plan: string;
  color: string;
  credits: number;
  resetCredits: UsageResetCredit | null;
  externalLabel: string;
  externalUrl: string;
  sourceLabel: string;
}
export interface UsagePoolColumn {
  key: string;
  name: string;
  displayName: string;
  email: string;
  plan: string;
  color: string;
  credits: number;
  hasWindow: boolean;
  usedPercent: number;
  remainingPercent: number;
  resetsAt: string;
  windowDurationMins: number;
  refillPercent: number;
}
export interface UsagePoolWindow {
  id: string;
  kind: string;
  label: string;
  usedPercent: number;
  remainingPercent: number;
  pace: string;
  paceRemainingPercent: number;
  resetsAt: string;
  columns: UsagePoolColumn[];
}
export interface UsageLimitPool {
  driver: string;
  kind: string;
  label: string;
  color: string;
  accounts: UsagePoolAccount[];
  windows: UsagePoolWindow[];
}
export interface UsageExternalLink {
  key: string;
  label: string;
  url: string;
  accounts: string[];
  message: string;
}
export interface UsageQuotaAccount {
  id: string;
  label: string;
  windows: UsageLimitWindow[];
}
export interface UsageQuotaGroup {
  key: string;
  label: string;
  accounts: UsageQuotaAccount[];
}
export interface UsageData {
  sinceDay: string;
  untilDay: string;
  timeZone: string;
  isHourly: boolean;
  costUsd: number;
  totalTokens: number;
  sessions: number;
  providers: UsageProvider[];
  models: UsageModel[];
  points: UsagePoint[];
  totals: UsageTotals;
  warnings: string[];
  accounts: UsageAccount[];
  pools: UsageLimitPool[];
  limitNotices: string[];
  externalLinks: UsageExternalLink[];
  quotaGroups: UsageQuotaGroup[];
  usageError: string;
  refreshing: boolean;
  readAt: string;
}
export function usageCached(stream: ShellStream, days: number): UsageData | undefined;
export function loadUsage(stream: ShellStream, days: number, force?: boolean): Promise<UsageData>;
