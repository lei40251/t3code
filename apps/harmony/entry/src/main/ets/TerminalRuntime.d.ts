import type { Terminal } from '@xterm/headless';

export function createTerminal(cols: number): Promise<Terminal>;
