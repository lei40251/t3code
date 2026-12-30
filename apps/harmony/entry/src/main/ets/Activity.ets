import { Approval, RuntimeRequest } from './ChatOptions';

interface AnswerOption {
  label: string;
  value?: string;
  description: string;
}

export interface Question {
  id: string;
  header: string;
  question: string;
  options: AnswerOption[];
  multiSelect?: boolean;
  required?: boolean;
  minSelections?: number;
  allowCustomAnswer?: boolean;
  initialAnswer?: string;
}

export interface Prompt {
  requestId: string;
  questions: Question[];
}

interface Step {
  status: string;
  text: string;
}

export interface Item {
  id: string;
  type: string;
  ordinal: number;
  updatedAt: string;
  status: string;
  title?: string;
  requestId?: string;
  requestKind?: string;
  questions?: Question[];
  input?: Object;
  output?: Object;
  outputOmitted?: boolean;
  exitCode?: number;
  fileName?: string;
  diffStr?: string;
  toolName?: string;
  pattern?: string;
  patterns?: string[];
  markdown?: string;
  planId?: string;
  streaming?: boolean;
  steps?: Step[];
  explanation?: string;
  message?: string;
  description?: string;
  subagentId?: string;
  result?: string;
}

interface TaskRef {
  strength: string;
  nativeId?: string;
}

export interface Agent {
  id: string;
  origin: string;
  runId?: string;
  title?: string;
  driver: string;
  status: string;
  childThreadId?: string;
  nativeTaskRef?: TaskRef;
}

export interface Task {
  taskId: string;
  runId?: string;
  kind: string;
  description?: string;
  childThreadId?: string;
}

interface TokenUsage {
  usedTokens: number;
  maxTokens?: number | null;
}

export interface ProviderTurn {
  tokenUsage?: TokenUsage;
  id: string;
  pendingBackgroundTasks?: Task[];
}

export interface QueueEntry {
  id: string;
  text: string;
  held: boolean;
}

export interface Work {
  context?: string;
  items: Item[];
  tasks: Task[];
  agents: Agent[];
  prompts: Prompt[];
  approvals: Approval[];
}

export function canStopAgent(a: Agent): boolean {
  return a.origin === 'provider_native' && !!a.runId && ['running', 'waiting', 'pending'].includes(a.status) &&
    ['claudeAgent', 'githubCopilot'].includes(a.driver) && a.nativeTaskRef?.strength === 'strong' && !!a.nativeTaskRef.nativeId;
}

const labels: Record<string, string> = {
  'command_execution': '命令', 'dynamic_tool': '工具', 'file_change': '文件变更', 'web_search': '网络搜索',
  'file_search': '文件搜索', 'proposed_plan': '建议计划', 'todo_list': '任务清单', 'subagent': '子代理',
  'system_notice': '通知', 'error': '错误', 'compaction': '上下文压缩'
};

const labelsEn: Record<string, string> = {
  'command_execution': 'Command', 'dynamic_tool': 'Tool', 'file_change': 'File change', 'web_search': 'Web search',
  'file_search': 'File search', 'proposed_plan': 'Proposed plan', 'todo_list': 'Todo list', 'subagent': 'Subagent',
  'system_notice': 'Notice', 'error': 'Error', 'compaction': 'Compaction'
};

export function activityTitle(item: Item): string {
  const detail = item.fileName || item.toolName || item.title || item.description || item.pattern ||
    item.patterns?.join(' ') || (typeof item.input === 'string' ? item.input : '');
  const map = AppStorage.get<string>('lang') === 'en' ? labelsEn : labels;
  return map[item.type] + (detail ? ' · ' + detail : '');
}

function display(value?: Object): string {
  return typeof value === 'string' ? value : value ? JSON.stringify(value, null, 2) : '';
}

export function activityBody(item: Item): string {
  return [item.explanation, item.steps?.map((s: Step) =>
    (s.status === 'completed' ? '✓ ' : s.status === 'running' ? '▶ ' : '○ ') + s.text).join('\n'),
    display(item.input), display(item.output), item.diffStr, item.message, item.result,
    item.exitCode !== undefined ? '退出码 ' + item.exitCode : ''].filter((s?: string) => !!s).join('\n');
}

export class Activity {
  private items = new Map<string, Item>();
  private requests = new Map<string, RuntimeRequest>();
  private prompts = new Map<string, Prompt>();
  private approvals = new Map<string, Approval>();
  private agents = new Map<string, Agent>();
  private turns = new Map<string, Task[]>();
  private cached?: Work;
  private context: string = '';

  request(r: RuntimeRequest): void {
    this.requests.set(r.id, r);
    this.cached = undefined;
  }

  update(item: Item): boolean {
    if (item.type === 'approval_request' && item.requestId) {
      this.approvals.set(item.requestId, item as Approval);
    } else if (item.type === 'user_input_request' && item.requestId && item.questions?.length) {
      this.prompts.set(item.requestId, { requestId: item.requestId, questions: item.questions });
    } else if (Object.keys(labels).includes(item.type)) {
      this.items.set(item.id, item);
    } else {
      return false;
    }
    this.cached = undefined;
    return true;
  }

  agent(a: Agent): void {
    this.agents.set(a.id, a);
    this.cached = undefined;
  }

  turn(t: ProviderTurn): void {
    const usage = t.tokenUsage;
    if (usage) {
      this.context = String(usage.usedTokens) + (usage.maxTokens ? ' / ' + usage.maxTokens : '') + ' tokens';
    }
    if (t.pendingBackgroundTasks?.length) {
      this.turns.set(t.id, t.pendingBackgroundTasks);
    } else {
      this.turns.delete(t.id);
    }
    this.cached = undefined;
  }

  snapshot(): Work {
    if (!this.cached) {
      const prompts = Array.from(this.prompts.values()).filter((p: Prompt) => {
        const r = this.requests.get(p.requestId);
        return r?.status === 'pending' && ['live', 'message'].includes(r.responseCapability.type);
      });
      const approvals = Array.from(this.approvals.values()).filter((a: Approval) => {
        const r = this.requests.get(a.requestId);
        return r?.status === 'pending' && r.responseCapability.type === 'live';
      });
      this.cached = { context: this.context, prompts, approvals, agents: Array.from(this.agents.values()),
        items: Array.from(this.items.values()).reverse(), tasks: Array.from(this.turns.values()).flat() };
    }
    return this.cached;
  }
}
