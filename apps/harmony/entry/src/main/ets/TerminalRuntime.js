// The headless build probes browser globals when no Node process is present.
export async function createTerminal(cols) {
  const needsNavigator = typeof globalThis.navigator === 'undefined';
  const needsWindow = typeof globalThis.window === 'undefined';
  if (needsWindow) {
    globalThis.window = {};
  }
  if (needsNavigator) {
    globalThis.navigator = { platform: 'HarmonyOS', userAgent: 'HarmonyOS' };
  }
  globalThis.performance ??= { now: () => Date.now() };
  globalThis.queueMicrotask ??= (callback) => Promise.resolve().then(callback);
  try {
    const { Terminal } = await import('@xterm/headless/lib-headless/xterm-headless.mjs');
    return new Terminal({ cols, rows: 24, scrollback: 500, allowProposedApi: true });
  } finally {
    if (needsNavigator) {
      delete globalThis.navigator;
    }
    if (needsWindow) {
      delete globalThis.window;
    }
  }
}
