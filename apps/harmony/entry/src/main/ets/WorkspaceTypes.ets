export interface FileEntry {
  path: string;
  kind: string;
  ignored?: boolean;
}

export interface DiffStat {
  path: string;
  previousPath: string | null;
  changeType?: string;
  additions: number;
  deletions: number;
}

export interface DiffSource {
  kind: string;
  diff: string;
  truncated: boolean;
  files?: DiffStat[];
}

interface DiffTarget {
  path: string;
  previousPath: string | null;
  changeType?: string;
  sourceKind: string;
}

export interface WorkspaceInput {
  cwd?: string;
  directoryPath?: string;
  relativePath?: string;
  sourceKind?: string;
  metadataOnly?: boolean;
  file?: DiffTarget;
  terminalId?: string;
  data?: string;
  expectedPid?: number;
  worktreePath?: string | null;
  cols?: number;
  rows?: number;
  maxHistoryBytes?: number;
  restartIfNotRunning?: boolean;
}

export interface WorkspaceResult {
  entries?: FileEntry[];
  truncated?: boolean;
  contents?: string;
  sources?: DiffSource[];
  incomplete?: boolean;
}

interface TerminalSnapshot {
  history: string;
  status: string;
  pid: number | null;
  supportsConditionalWrites?: boolean;
  cwd: string;
}

export interface TerminalEvent {
  type: string;
  snapshot?: TerminalSnapshot;
  data?: string;
  message?: string;
  exitCode?: number | null;
}
