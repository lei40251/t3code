function feedStore(stream) {
  if (!stream.feedCache) stream.feedCache = {};
  return stream.feedCache;
}

export function feedCached(stream, tab, state) {
  const hit = feedStore(stream)[tab + ':' + state];
  return hit ? hit.rows : undefined;
}

export async function workspaceFeed(stream, tab, state, force = false) {
  const store = feedStore(stream);
  const key = tab + ':' + state;
  const hit = store[key];
  if (!force && hit && Date.now() - hit.at < 60000) {
    return hit.rows;
  }
  let rows;
  if (tab === 'usage') {
    const config = await stream.call('server.getConfig', {});
    rows = config.providers.filter(p => p.enabled).flatMap(p => {
      const windows = p.usageLimits?.windows || [];
      const title = p.displayName || p.instanceId;
      return windows.length ? windows.map(w => ({
        title: title + ' · ' + w.label,
        detail: w.usedPercent + '%' + (w.resetsAt ? '   ↻ ' + new Date(w.resetsAt).toLocaleString() : ''),
        percent: w.usedPercent
      })) : [{ title, detail: p.auth?.label || p.status }];
    });
  } else {
    const result = await stream.call(tab === 'issues' ? 'issues.list' : 'pullRequests.list', { state, limit: 50 });
    rows = result.entries.map(e => ({
      title: e.title, detail: [e.repository || e.scope, e.displayKey || '#' + e.number, e.state].join('  ·  '),
      url: /^https?:\/\//i.test(e.url) ? e.url : undefined,
      ref: tab === 'issues' ? {
        tab: 'issues', projectId: e.projectId, host: e.host, tracker: e.tracker, scope: e.scope,
        key: e.key, title: e.title, state: e.state && e.state.name
      } : {
        tab: 'pull', projectId: e.projectId, host: e.host, repository: e.repository,
        number: e.number, title: e.title, state: e.state
      }
    }));
    for (const err of result.errors) rows.push({ title: err.projectTitle || err.projectId, detail: err.message || err.reason || '—', error: true });
  }
  store[key] = { rows, at: Date.now() };
  return rows;
}

function scopePayload(ref) {
  const payload = { projectId: ref.projectId };
  if (ref.host) payload.host = ref.host;
  return payload;
}

function issuePayload(ref) {
  return { ...scopePayload(ref), tracker: ref.tracker, scope: ref.scope, key: ref.key };
}

function prPayload(ref) {
  return { ...scopePayload(ref), repository: ref.repository, number: ref.number };
}

export async function feedDetail(stream, ref) {
  if (ref.tab === 'issues') {
    const d = await stream.call('issues.detail', { ...issuePayload(ref), refresh: false });
    const labels = (d.labels || []).map(l => l.name).join(', ');
    const assignees = (d.assignees || []).map(a => a.login || a.name).filter(Boolean).join(', ');
    return {
      title: d.title, subtitle: [d.tracker, d.displayKey, d.state && d.state.name, d.author && d.author.login]
        .filter(Boolean).join('  ·  '),
      body: d.body || '', url: d.url || '',
      meta: [labels ? 'labels: ' + labels : '', assignees ? 'assignees: ' + assignees : '',
        d.commentCount !== undefined ? d.commentCount + ' comments' : ''].filter(Boolean),
      states: (d.states || []).map(s => s.name), currentState: d.state ? d.state.name : '',
      verdicts: [], headSha: '', actions: [],
      canComment: d.viewerPermissions ? d.viewerPermissions.comment !== false : false,
      canState: !!d.writable && !!d.viewerPermissions && d.viewerPermissions.setState !== false && (d.states || []).length > 0
    };
  }
  const d = await stream.call('pullRequests.detail', prPayload(ref));
  return {
    title: d.title, subtitle: [d.repository, '#' + d.number, d.state, d.isDraft ? 'draft' : '',
      d.author && d.author.login].filter(Boolean).join('  ·  '),
    body: d.body || '', url: d.url || '',
    meta: [d.headBranch + ' → ' + d.baseBranch,
      '+' + d.additions + ' / -' + d.deletions + ' · ' + d.changedFiles + ' files',
      d.reviewDecision ? 'review: ' + d.reviewDecision : '',
      d.mergeability ? 'mergeable: ' + JSON.stringify(d.mergeability) : ''].filter(Boolean),
    states: [], currentState: d.state || '', verdicts: d.viewerPermissions ? d.viewerPermissions.verdicts || [] : [],
    headSha: d.headSha || '', actions: d.viewerPermissions ? d.viewerPermissions.actions || [] : [],
    canComment: d.viewerPermissions ? d.viewerPermissions.comment !== false : false,
    canState: false
  };
}

export async function feedReview(stream, ref, detail, verdict, body) {
  const payload = { ...prPayload(ref), verdict, body: body || '', comments: [] };
  if (detail.headSha) payload.expectedHeadSha = detail.headSha;
  await stream.call('pullRequests.submitReview', payload);
}

export async function feedComment(stream, ref, body) {
  if (ref.tab === 'issues') {
    await stream.call('issues.comment', { ...issuePayload(ref), body });
  } else {
    await stream.call('pullRequests.comment', { ...prPayload(ref), body });
  }
}

export async function feedSetState(stream, ref, state) {
  await stream.call('issues.setState', { ...issuePayload(ref), state });
}

export async function feedAction(stream, ref, detail, action) {
  const payload = { ...prPayload(ref), action };
  if (detail.headSha) payload.expectedHeadSha = detail.headSha;
  await stream.call('pullRequests.runAction', payload);
}

function scheduleText(s, english) {
  if (!s) return '';
  if (s.type === 'interval') return (english ? 'Every ' : '每 ') + Math.round(s.everyMs / 60000) + (english ? ' min' : ' 分钟');
  if (s.type === 'fixed_time') {
    const days = english ? ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'] : ['周日','周一','周二','周三','周四','周五','周六'];
    return (s.weekdays?.length ? s.weekdays.map(i => days[i]).join(' ') : english ? 'Daily' : '每天') + ' ' + s.timeOfDay;
  }
  if (s.type === 'once') return (english ? 'Once ' : '单次 ') + new Date(s.runAt).toLocaleString();
  if (s.type === 'webhook') return 'webhook';
  return s.type || '';
}

export async function loadScheduled(stream, english) {
  const result = await stream.one('scheduledTasks.subscribe', {});
  return { timeZone: result.timeZone || '', tasks: (result.tasks || []).map(task => ({
    id: task.id, title: task.title, prompt: task.prompt, enabled: !!task.enabled,
    scheduleText: scheduleText(task.schedule, english), nextRunAt: task.nextRunAt || '',
    lastRunAt: task.lastRunAt || '', lastRunStatus: task.lastRunQueued ? 'queued' :
      task.lastRunInProgress ? 'running' : task.lastRunStatus || 'never',
    lastRunError: task.lastRunError || '', model: task.modelSelection?.model || '',
    projectId: task.projectId, threadId: task.threadId || ''
  })) };
}

export async function scheduledAction(stream, action, id, enabled) {
  if (action === 'toggle') await stream.call('scheduledTasks.setEnabled', { id, enabled: !!enabled });
  else if (action === 'run') await stream.call('scheduledTasks.runNow', { id });
  else if (action === 'delete') await stream.call('scheduledTasks.delete', { id });
}

export async function createScheduled(stream, projectId, title, prompt, schedule, model, threadMode, runtimeMode) {
  if (!projectId) throw new Error('请选择项目');
  if (!model) throw new Error('请先在电脑端为项目设置默认模型。');
  await stream.call('scheduledTasks.upsert', {
    title: title.trim(), prompt: prompt.trim(), enabled: true,
    schedule, projectId, threadMode,
    workspaceStrategy: { type: 'root' }, modelSelection: model,
    runtimeMode, interactionMode: 'default'
  });
}

function questionView(question) {
  const request = question.request;
  const text = value => typeof value === 'string' ? value.trim() : '';
  const choices = Array.isArray(request?.choices) ? request.choices : [];
  const details = Array.isArray(request?.choiceDetails) ? request.choiceDetails : [];
  return {
    name: question.name, title: text(request?.title) || question.name, body: text(request?.data?.body),
    choices: choices.filter(value => typeof value === 'string' && value.trim()).map(value => {
      const detail = details.find(entry => entry?.value === value);
      return { value, description: text(detail?.description), requireReason: detail?.requireReason === true };
    })
  };
}

export async function workflowDetail(stream, runId) {
  const detail = await stream.call('workflows.get', { runId });
  if (detail.run?.runId !== runId) throw Error('工作流已变更，请刷新。');
  const result = detail.run.result;
  return {
    steps: detail.steps.map(step => ({ name: step.name, status: step.status, detail: step.detail || step.said || '' })),
    result: typeof result === 'string' ? result : result == null ? '' : JSON.stringify(result, null, 2)
  };
}

export async function answerWorkflow(stream, runId, name, choice, reason) {
  await stream.call('workflows.answer', { runId, name, choice, reason: reason.trim() || undefined });
}

export async function loadWorkflows(stream) {
  const result = await stream.one('workflows.subscribe', {});
  return (result.runs || []).map(run => {
    const progress = run.progress;
    const step = progress && progress.step ? progress.step.name + ' · ' + progress.step.status : '';
    return {
      runId: run.runId, workflow: run.workflow, title: run.title, status: run.status, retired: !!run.retired,
      detail: [run.detail || '', progress ? progress.done + ' done' + (progress.failed ? ' / ' + progress.failed + ' failed' : '') : '', step]
        .filter(Boolean).join('  ·  '),
      startedAt: run.startedAt || '', endedAt: run.endedAt || '',
      questions: (result.questions || []).filter(q => q.runId === run.runId).map(questionView)
    };
  });
}

export async function workflowAction(stream, action, runId) {
  if (action === 'cancel') await stream.call('workflows.cancel', { runId });
  else if (action === 'resume') await stream.call('workflows.resume', { runId });
}

export function lineRef(lines, index) {
  let oldLine, newLine;
  for (let i = 0; i <= index; i++) {
    const line = lines[i];
    const match = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(line);
    if (match) {
      oldLine = Number(match[1]);
      newLine = Number(match[2]);
    } else if (line.startsWith('diff --git')) {
      oldLine = undefined;
    } else if (oldLine !== undefined && /^[ +\-]/.test(line)) {
      if (i === index) return line[0] === '-' ? '-' + oldLine : '+' + newLine;
      if (line[0] !== '+') oldLine++;
      if (line[0] !== '-') newLine++;
    }
  }
  return '';
}

const USAGE_COLORS = {
  claude: '#D97757', codex: '#10A37F', grok: '#64748B', cursor: '#6366F1', opencode: '#F59E0B',
  antigravity: '#8B5CF6', pi: '#EC4899', muse: '#14B8A6', githubCopilot: '#22C55E'
};
const USAGE_LABELS = {
  claude: 'Claude Code', codex: 'Codex', grok: 'Grok', cursor: 'Cursor', opencode: 'OpenCode',
  antigravity: 'Antigravity', pi: 'Pi', muse: 'Muse Code', githubCopilot: 'GitHub Copilot'
};
const usageKind = driver => {
  const key = String(driver || '');
  if (key === 'claudeAgent') return 'claude';
  if (key === 'github-copilot') return 'githubCopilot';
  return key;
};
const usageLabel = kind => USAGE_LABELS[kind] || (kind ? kind.charAt(0).toUpperCase() + kind.slice(1) : '');
const usageColor = kind => USAGE_COLORS[kind] || '#3B82F6';
const usageDayString = (fmt, date) => {
  const parts = fmt.formatToParts(date);
  const pick = type => (parts.find(p => p.type === type) || {}).value || '';
  return pick('year') + '-' + pick('month') + '-' + pick('day');
};
function usageWindow(days) {
  const now = new Date();
  let zone = Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  let fmt;
  try {
    fmt = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
  } catch (e) {
    zone = 'UTC';
    fmt = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
  }
  if (days === 1) {
    const untilMs = Math.floor(now.getTime() / 60000) * 60000;
    const sinceMs = untilMs - 24 * 3600000;
    return {
      sinceDay: usageDayString(fmt, new Date(sinceMs)), untilDay: usageDayString(fmt, new Date(untilMs)),
      timeZone: zone, resolution: 'hour',
      sinceTime: new Date(sinceMs).toISOString(), untilTime: new Date(untilMs).toISOString(),
      sinceMs, untilMs
    };
  }
  const untilDay = usageDayString(fmt, now);
  const bits = untilDay.split('-').map(Number);
  const start = new Date(Date.UTC(bits[0], bits[1] - 1, bits[2] - (days - 1)));
  return {
    sinceDay: start.toISOString().slice(0, 10), untilDay, timeZone: zone, resolution: 'day',
    sinceMs: 0, untilMs: 0
  };
}
function enumerateUsageKeys(win) {
  const keys = [];
  if (win.resolution === 'hour') {
    for (let t = win.sinceMs; t < win.untilMs; t += 3600000) keys.push(new Date(t).toISOString());
  } else {
    const start = Date.parse(win.sinceDay + 'T00:00:00Z');
    const end = Date.parse(win.untilDay + 'T00:00:00Z');
    for (let t = start; t <= end; t += 86400000) keys.push(new Date(t).toISOString().slice(0, 10));
  }
  return keys;
}
function usageStore(stream) {
  if (!stream.usageCache) stream.usageCache = {};
  return stream.usageCache;
}
export function usageCached(stream, days) {
  const hit = usageStore(stream)[String(days)];
  return hit ? hit.data : undefined;
}
function buildUsage(summary, win, config, now) {
  const color = kind => usageColor(kind);
  const label = kind => usageLabel(kind);
  const providers = new Map();
  const models = new Map();
  const days = new Map();
  const hours = new Map();
  const pointsByKey = new Map();
  let totalCost = 0;
  let uncached = 0, cached = 0, cacheWrite = 0, output = 0, reasoning = 0, records = 0, unpricedRecords = 0;
  let providerReported = 0, cacheSavings = 0, savingsKnown = false, savingsUnknown = false, savingsHasRecords = false;
  const category = { input: 0, cacheRead: 0, cacheWrite: 0, output: 0 };
  const speed = { fast: 0, ultrafast: 0, premium: 0 };
  for (const bucket of (summary.buckets || [])) {
    const t = bucket.totals || {};
    const tokens = (t.uncachedInputTokens || 0) + (t.cachedInputTokens || 0) + (t.cacheCreationTokens || 0) + (t.outputTokens || 0);
    totalCost += bucket.costUsd || 0;
    uncached += t.uncachedInputTokens || 0;
    cached += t.cachedInputTokens || 0;
    cacheWrite += t.cacheCreationTokens || 0;
    output += t.outputTokens || 0;
    reasoning += t.reasoningTokens || 0;
    records += bucket.records || 0;
    unpricedRecords += bucket.unpricedRecords || 0;
    if (bucket.costSource === 'providerReported') providerReported += bucket.records || 0;
    if (bucket.records > 0) savingsHasRecords = true;
    if ((t.cachedInputTokens || 0) > 0) {
      cacheSavings += bucket.cacheSavingsUsd || 0;
      let known;
      if (bucket.pricedCachedInputTokens !== undefined) {
        if (bucket.pricedCachedInputTokens > 0) savingsKnown = true;
        if (bucket.pricedCachedInputTokens < t.cachedInputTokens) savingsUnknown = true;
      } else {
        const cat = bucket.categoryCostUsd;
        known = (bucket.unpricedRecords || 0) === 0 && (cat === undefined ? bucket.costSource === 'modelPriced' :
          (bucket.costUsd || 0) - (cat.input + cat.cacheRead + cat.cacheWrite + cat.output) < 1e-5);
        savingsKnown = savingsKnown || known || (bucket.cacheSavingsUsd || 0) !== 0;
        savingsUnknown = savingsUnknown || !known;
      }
    }
    const cat = bucket.categoryCostUsd;
    if (cat) {
      category.input += cat.input; category.cacheRead += cat.cacheRead;
      category.cacheWrite += cat.cacheWrite; category.output += cat.output;
    }
    speed.fast += bucket.fastCostUsd || 0;
    speed.ultrafast += bucket.ultrafastCostUsd || 0;
    speed.premium += bucket.speedPremiumUsd || 0;
    const p = providers.get(bucket.provider) || { provider: bucket.provider, label: label(bucket.provider), color: color(bucket.provider), costUsd: 0, totalTokens: 0, records: 0, sessions: 0 };
    p.costUsd += bucket.costUsd || 0; p.totalTokens += tokens; p.records += bucket.records || 0;
    providers.set(bucket.provider, p);
    const modelKey = bucket.provider + ' ' + bucket.model;
    const model = models.get(modelKey) || { model: bucket.model, provider: bucket.provider, providerLabel: label(bucket.provider), color: color(bucket.provider), costUsd: 0, totalTokens: 0, records: 0, unpricedRecords: 0 };
    model.costUsd += bucket.costUsd || 0; model.totalTokens += tokens;
    model.records += bucket.records || 0; model.unpricedRecords += bucket.unpricedRecords || 0;
    models.set(modelKey, model);
    const periodKey = bucket.hourStart || bucket.day;
    let bucketMap = bucket.hourStart ? hours : days;
    let point = bucketMap.get(periodKey);
    if (!point) { point = { key: periodKey, costUsd: 0, totalTokens: 0, byProvider: new Map() }; bucketMap.set(periodKey, point); }
    point.costUsd += bucket.costUsd || 0; point.totalTokens += tokens;
    const pv = point.byProvider.get(bucket.provider) || { provider: bucket.provider, label: label(bucket.provider), color: color(bucket.provider), costUsd: 0, totalTokens: 0 };
    pv.costUsd += bucket.costUsd || 0; pv.totalTokens += tokens;
    point.byProvider.set(bucket.provider, pv);
    pointsByKey.set(periodKey, point);
  }
  let totalTokens = uncached + cached + cacheWrite + output;
  for (const p of providers.values()) {
    p.costShare = totalCost === 0 ? 0 : p.costUsd / totalCost;
    p.tokenShare = totalTokens === 0 ? 0 : p.totalTokens / totalTokens;
  }
  const providerList = [...providers.values()].sort((a, b) => b.costUsd - a.costUsd || b.totalTokens - a.totalTokens);
  const modelList = [...models.values()].map(m => ({
    model: m.model, provider: m.provider, providerLabel: m.providerLabel, color: m.color,
    costUsd: m.costUsd, totalTokens: m.totalTokens, costShare: totalCost === 0 ? 0 : m.costUsd / totalCost,
    tokenShare: totalTokens === 0 ? 0 : m.totalTokens / totalTokens,
    unpriced: m.records > 0 && m.unpricedRecords >= m.records
  })).sort((a, b) => b.costUsd - a.costUsd || b.totalTokens - a.totalTokens);
  let sessions = 0;
  const providerSessions = new Map();
  const warnings = [];
  let malformed = 0;
  for (const source of (summary.sources || [])) {
    const provider = (source.fingerprint || {}).provider;
    if (source.status !== 'missing') {
      sessions += source.distinctSessions || 0;
      if (provider) providerSessions.set(provider, (providerSessions.get(provider) || 0) + (source.distinctSessions || 0));
    }
    if (source.malformedRecords > 0) malformed += source.malformedRecords;
    if ((source.status === 'partial' || source.status === 'failed') && source.message) warnings.push(source.message);
  }
  for (const p of providerList) p.sessions = providerSessions.get(p.provider) || 0;
  if (malformed > 0) warnings.push((malformed) + ' malformed records skipped');
  const keys = enumerateUsageKeys(win);
  const points = keys.map(key => {
    const point = pointsByKey.get(key);
    const values = point ? [...point.byProvider.values()] : [];
    return { key, costUsd: point ? point.costUsd : 0, totalTokens: point ? point.totalTokens : 0, values };
  });
  let activePeriods = 0;
  for (const point of points) if (point.totalTokens > 0) activePeriods++;
  let savingsStatus = 'unavailable';
  if (savingsHasRecords) savingsStatus = savingsUnknown ? (savingsKnown ? 'partial' : 'unavailable') : 'complete';
  const limits = collectUsageLimits(config, now);
  return {
    sinceDay: summary.sinceDay || win.sinceDay, untilDay: summary.untilDay || win.untilDay,
    timeZone: summary.timeZone || win.timeZone, isHourly: win.resolution === 'hour',
    costUsd: totalCost, totalTokens, sessions, providers: providerList, models: modelList, points,
    totals: {
      costUsd: totalCost, uncachedInputTokens: uncached, cachedInputTokens: cached,
      cacheCreationTokens: cacheWrite, outputTokens: output, reasoningTokens: reasoning,
      totalTokens, records, sessions, activePeriods,
      providerReportedShare: records === 0 ? 0 : providerReported / records,
      unpricedShare: records === 0 ? 0 : unpricedRecords / records,
      cacheSavingsUsd: cacheSavings, cacheSavingsStatus: savingsStatus,
      category: {
        input: category.input, cacheRead: category.cacheRead, cacheWrite: category.cacheWrite,
        output: category.output,
        unsplit: Math.max(0, totalCost - category.input - category.cacheRead - category.cacheWrite - category.output)
      },
      speed: {
        fast: speed.fast, ultrafast: speed.ultrafast, premium: speed.premium,
        standard: Math.max(0, totalCost - speed.fast - speed.ultrafast)
      }
    },
    warnings, accounts: limits.accounts, pools: limits.pools, limitNotices: limits.limitNotices,
    externalLinks: limits.externalLinks, quotaGroups: limits.quotaGroups,
    usageError: '', refreshing: (summary.sources || []).some(s => s.refreshing === true),
    readAt: summary.readAt || ''
  };
}
function usageNormalizeWindows(lim) {
  return ((lim && lim.windows) || []).map(w => ({
    id: w.id || '', kind: w.kind || 'other', label: w.label || w.id || '',
    usedPercent: Math.max(0, Math.min(100, Number(w.usedPercent) || 0)),
    resetsAt: w.resetsAt || '', windowDurationMins: w.windowDurationMins || 0,
    overageAllowed: !!w.overageAllowed
  }));
}
function usageCredits(lim) {
  return lim && lim.resetCredits && lim.resetCredits.availableCount > 0 ?
    { availableCount: lim.resetCredits.availableCount, nextExpiresAt: lim.resetCredits.nextExpiresAt || '' } : null;
}
function usageNotice(lim, windows, hasExternal) {
  if (!lim) return '';
  if (lim.needsUsageAccess) return '需要允许读取用量才能显示此账号的额度。';
  if (lim.unavailable && lim.unavailable.reason === 'probeFailed') return lim.unavailable.message || '无法读取额度。';
  if (lim.unavailable && lim.unavailable.reason === 'unsupported') {
    return lim.unavailable.message && !hasExternal ? lim.unavailable.message : '';
  }
  if (lim.unavailable && lim.unavailable.message) return lim.unavailable.message;
  return windows.length || hasExternal ? '' : '未报告额度。';
}
const LIMIT_WINDOW_ORDER = { session: 0, weekly: 1, monthly: 2, other: 3 };
function usageResetMillis(w) {
  if (!w || !w.resetsAt) return null;
  const at = Date.parse(w.resetsAt);
  return Number.isFinite(at) ? at : null;
}
function usageElapsedShare(w, now) {
  const at = usageResetMillis(w);
  if (at === null || !w.windowDurationMins) return null;
  const length = w.windowDurationMins * 60000;
  if (length <= 0) return null;
  return Math.max(0, Math.min(1, (length - (at - now)) / length));
}
function usagePaceOfShares(usedPercent, elapsed) {
  const gap = usedPercent - elapsed * 100;
  if (gap > 5) return 'ahead';
  if (gap < -5) return 'under';
  return 'on';
}
const CODEX_PLAN_CAPACITY = {
  'ChatGPT Plus Subscription': 1,
  'ChatGPT Pro 100 Subscription': 5,
  'ChatGPT Pro 200 Subscription': 20
};
const CLAUDE_SESSION_CAPACITY = { Pro: 1, Max: 5, Ultra: 20 };
function usagePlanCapacity(account, kind) {
  if (!account.plan) return undefined;
  if (account.driver === 'codex' && (kind === 'session' || kind === 'weekly')) return CODEX_PLAN_CAPACITY[account.plan];
  if (account.driver === 'claudeAgent' && kind === 'session') return CLAUDE_SESSION_CAPACITY[account.plan];
  return undefined;
}
function usagePoolKey(driver, w) {
  return driver === 'codex' && w.id !== 'individual' ? w.kind : w.kind + ':' + w.id;
}
function usagePoolMember(account, reported, now) {
  let spentWeekly;
  if (reported.kind === 'session') {
    spentWeekly = (account.windows || []).find(w => w.usedPercent >= 100 &&
      (account.driver === 'claudeAgent' ? w.id === 'seven_day' : account.driver === 'codex' && w.kind === 'weekly'));
  }
  if (!spentWeekly) return { account, window: reported, refillPercent: reported.usedPercent };
  const weeklyReset = usageResetMillis(spentWeekly);
  const sessionReset = usageResetMillis(reported);
  const cutoff = Math.max(now, Date.parse(account.checkedAt || '') || 0);
  let resetsAt = '';
  let refillPercent = 0;
  if (weeklyReset !== null && sessionReset !== null && weeklyReset > cutoff && sessionReset > cutoff) {
    if (sessionReset <= weeklyReset) {
      resetsAt = spentWeekly.resetsAt || '';
      refillPercent = 100;
    } else if (reported.usedPercent >= 100) {
      resetsAt = reported.resetsAt || '';
      refillPercent = 100;
    } else {
      resetsAt = spentWeekly.resetsAt || '';
      refillPercent = 100 - Math.max(0, Math.min(100, reported.usedPercent));
    }
  }
  return {
    account,
    window: { ...reported, usedPercent: 100, resetsAt, windowDurationMins: 0 },
    refillPercent
  };
}
function buildLimitPoolWindows(accounts, now) {
  const byKey = new Map();
  for (const account of accounts) {
    for (const reported of account.windows) {
      const member = usagePoolMember(account, reported, now);
      const w = member.window;
      const pooled = usagePoolKey(account.driver, w);
      const existing = byKey.get(pooled);
      const key = existing && existing.some(m => m.account.key === account.key) ? w.kind + ':' + w.id : pooled;
      if (!byKey.has(key)) byKey.set(key, []);
      byKey.get(key).push(member);
    }
  }
  const windows = [];
  for (const [key, members] of byKey) {
    const memberByAccount = new Map(members.map(m => [m.account.key, m]));
    const first = members[0].window;
    const id = members[0].account.driver === 'codex' ? key : first.id;
    const capacities = members.map(m => usagePlanCapacity(m.account, first.kind));
    const weights = capacities.every(c => c !== undefined) ? capacities : members.map(() => 1);
    const weightOf = new Map(members.map((m, i) => [m.account.key, weights[i]]));
    const totalWeight = weights.reduce((sum, weight) => sum + weight, 0);
    const usedPercent = totalWeight > 0 ?
      members.reduce((sum, m) => sum + m.window.usedPercent * weightOf.get(m.account.key), 0) / totalWeight : 0;
    const timed = members.flatMap(m => {
      const share = usageElapsedShare(m.window, now);
      return share === null ? [] : [{ used: m.window.usedPercent, elapsed: share, weight: weightOf.get(m.account.key) }];
    });
    let pace = '';
    let paceRemainingPercent = -1;
    if (timed.length) {
      const timedWeight = timed.reduce((sum, t) => sum + t.weight, 0);
      const timedUsed = timed.reduce((sum, t) => sum + t.used * t.weight, 0) / timedWeight;
      const meanElapsed = timed.reduce((sum, t) => sum + t.elapsed * t.weight, 0) / timedWeight;
      pace = usagePaceOfShares(timedUsed, meanElapsed);
      paceRemainingPercent = Math.round((1 - meanElapsed) * 100);
    }
    const clamped = Math.max(0, Math.min(100, usedPercent));
    const columns = accounts.map(account => {
      const m = memberByAccount.get(account.key);
      return {
        key: account.key,
        name: account.name || account.email || account.providerLabel,
        displayName: account.displayName || '',
        email: account.email || '',
        plan: account.plan || '',
        color: account.color || usageColor(account.kind),
        credits: account.credits || 0,
        hasWindow: !!m,
        usedPercent: m ? m.window.usedPercent : 0,
        remainingPercent: m ? Math.max(0, Math.min(100, Math.round(100 - m.window.usedPercent))) : 0,
        resetsAt: m ? (m.window.resetsAt || '') : '',
        windowDurationMins: m ? (m.window.windowDurationMins || 0) : 0,
        refillPercent: m ? m.refillPercent : 0
      };
    });
    windows.push({
      id, kind: first.kind, label: first.label,
      usedPercent: Math.round(clamped), remainingPercent: Math.round(100 - clamped),
      pace, paceRemainingPercent,
      resetsAt: columns.length === 1 ? columns[0].resetsAt : '',
      columns
    });
  }
  windows.sort((left, right) =>
    (LIMIT_WINDOW_ORDER[left.kind] === undefined ? 3 : LIMIT_WINDOW_ORDER[left.kind]) -
    (LIMIT_WINDOW_ORDER[right.kind] === undefined ? 3 : LIMIT_WINDOW_ORDER[right.kind]));
  return windows;
}
function displayPoolWindows(driver, windows) {
  if (driver !== 'cursor') return windows;
  const hasAuto = windows.some(w => w.id === 'autoPercentUsed');
  const hasApi = windows.some(w => w.id === 'apiPercentUsed');
  if (!hasAuto || !hasApi) return windows;
  const rank = id => {
    if (id === 'totalPercentUsed') return 0;
    if (id === 'autoPercentUsed') return 1;
    if (id === 'apiPercentUsed') return 2;
    return 3;
  };
  return windows.filter(w => w.id !== 'totalPercentUsed').slice().sort((a, b) => rank(a.id) - rank(b.id));
}
function collectUsageLimits(config, now) {
  const empty = { accounts: [], pools: [], limitNotices: [], externalLinks: [], quotaGroups: [] };
  if (!config) return empty;
  const raw = [];
  const notices = [];
  const externalMap = new Map();
  const quotaGroups = [];
  const pushExternal = (driver, label, name, external, message) => {
    if (!external || !external.url) return;
    const key = String(driver || '') + '\0' + external.url;
    let link = externalMap.get(key);
    if (!link) {
      link = { key: String(driver || '') + ':' + external.url, label, url: external.url, accounts: [], message: '' };
      externalMap.set(key, link);
    }
    if (name && !link.accounts.includes(name)) link.accounts.push(name);
    if (!link.message && message) link.message = message;
  };
  for (const p of (config.providers || [])) {
    if (!p.enabled) continue;
    const lim = p.usageLimits;
    if (!lim) continue;
    const kind = usageKind(p.driver);
    const label = usageLabel(kind) || p.driver || '';
    const displayName = String(p.displayName || '').trim();
    const email = (p.auth && p.auth.email) || '';
    const authed = !p.auth || p.auth.status !== 'unauthenticated';
    const external = lim.externalUsage && lim.externalUsage.url && authed ? lim.externalUsage : null;
    const windows = usageNormalizeWindows(lim);
    const notice = usageNotice(lim, windows, !!external);
    const accountName = displayName || email || label;
    if (external) {
      pushExternal(p.driver || '', label, accountName, external, (lim.unavailable && lim.unavailable.message) || '');
    }
    if (notice) {
      const show = windows.length > 0 || lim.needsUsageAccess ||
        (lim.unavailable && (lim.unavailable.reason === 'probeFailed' || lim.unavailable.reason === 'unsupported' || lim.unavailable.message));
      if (show) {
        const subject = displayName && displayName.toLowerCase() !== label.toLowerCase() ? label + ' · ' + displayName : label;
        notices.push(subject + '：' + notice);
      }
      continue;
    }
    if (!windows.length) continue;
    const credits = usageCredits(lim);
    raw.push({
      key: String(p.instanceId || p.driver), driver: p.driver || '', kind, providerLabel: label,
      displayName, name: displayName || label, email, plan: (p.auth && p.auth.label) || '',
      color: usageColor(kind), windows, checkedAt: lim.checkedAt || '',
      credits: credits ? credits.availableCount : 0, resetCredits: credits,
      externalLabel: '', externalUrl: '', sourceLabel: ''
    });
  }
  for (const source of (config.usageLimitSources || [])) {
    const sourceLabel = String(source.label || '额度来源');
    if (source.error) notices.push(sourceLabel + '：' + source.error);
    const hubAccounts = source.accounts || [];
    if (!source.error && !hubAccounts.length && source.unreadProviders && source.unreadProviders.length) {
      notices.push(sourceLabel + '：未使用 ' + source.unreadProviders.join('、'));
    }
    for (const a of hubAccounts) {
      const lim = a.usageLimits || {};
      const windows = usageNormalizeWindows(lim);
      const notice = usageNotice(lim, windows, false);
      const email = a.email || '';
      const displayName = email ? '' : String(a.id || '').replace(/\.json$/i, '');
      const kind = usageKind(a.driver);
      const label = usageLabel(kind) || sourceLabel;
      if (notice) {
        const subject = [email || displayName || label, sourceLabel].filter(Boolean).join(' · ');
        notices.push(subject + '：' + notice);
        continue;
      }
      if (!windows.length) continue;
      const credits = usageCredits(lim);
      raw.push({
        key: 'source:' + String(source.id || sourceLabel) + ':' + String(a.id || ''),
        driver: a.driver || '', kind, providerLabel: label,
        displayName, name: displayName || label, email, plan: a.plan || '',
        color: usageColor(kind), windows, checkedAt: lim.checkedAt || '',
        credits: credits ? credits.availableCount : 0, resetCredits: credits,
        externalLabel: '', externalUrl: '', sourceLabel
      });
    }
    const quotas = source.quotaAccounts || [];
    if (quotas.length) {
      const accounts = quotas.map(q => ({
        id: String(q.id || ''), label: String(q.label || q.id || ''),
        windows: usageNormalizeWindows({ windows: q.windows }).map(w => ({ ...w, windowDurationMins: 0, overageAllowed: false }))
      })).filter(a => a.windows.length);
      if (accounts.length) quotaGroups.push({ key: 'quota:' + String(source.id || sourceLabel), label: sourceLabel, accounts });
    } else if (!source.error && !hubAccounts.length && (!source.unreadProviders || !source.unreadProviders.length) && source.kind === 'http') {
      notices.push(sourceLabel + '：未报告账号。');
    }
  }
  const merged = new Map();
  for (const a of raw) {
    const emailKey = (a.email || '').trim().toLowerCase();
    const key = a.driver && emailKey ? a.driver + ':' + emailKey : a.key;
    const prev = merged.get(key);
    if (!prev) {
      merged.set(key, { ...a, key });
      continue;
    }
    const prevAt = Date.parse(prev.checkedAt || '') || 0;
    const nextAt = Date.parse(a.checkedAt || '') || 0;
    const fresher = nextAt > prevAt ? a : prev;
    const isDriverName = name => !name || name.toLowerCase() === (prev.providerLabel || '').toLowerCase() ||
      name.toLowerCase() === (a.providerLabel || '').toLowerCase();
    const displayName = !isDriverName(prev.displayName) ? prev.displayName :
      (!isDriverName(a.displayName) ? a.displayName : (prev.displayName || a.displayName || ''));
    const creditOwner = fresher.resetCredits ? fresher : (prev.resetCredits ? prev : (a.resetCredits ? a : null));
    const credits = creditOwner ? creditOwner.resetCredits : null;
    merged.set(key, {
      ...fresher, key, displayName, name: displayName || fresher.name,
      email: prev.email || a.email, plan: fresher.plan || prev.plan || a.plan,
      color: prev.color || a.color,
      credits: credits ? credits.availableCount : 0, resetCredits: credits,
      externalLabel: prev.externalLabel || a.externalLabel,
      externalUrl: prev.externalUrl || a.externalUrl,
      sourceLabel: prev.sourceLabel || a.sourceLabel
    });
  }
  const grouped = new Map();
  for (const account of merged.values()) {
    const driver = account.driver || account.kind || 'other';
    if (!grouped.has(driver)) grouped.set(driver, []);
    grouped.get(driver).push(account);
  }
  const pools = [];
  for (const [driver, members] of grouped) {
    const sorted = members.slice().sort((left, right) => {
      const leftReset = Math.min(...left.windows.map(w => usageResetMillis(w) || Number.POSITIVE_INFINITY));
      const rightReset = Math.min(...right.windows.map(w => usageResetMillis(w) || Number.POSITIVE_INFINITY));
      if (leftReset !== rightReset) return leftReset - rightReset;
      return String(left.name || left.key).localeCompare(String(right.name || right.key));
    });
    const first = sorted[0];
    const kind = first.kind || usageKind(driver);
    pools.push({
      driver, kind, label: first.providerLabel || usageLabel(kind) || driver,
      color: first.color || usageColor(kind),
      accounts: sorted.map(a => ({
        key: a.key, displayName: a.displayName || '', name: a.name || '', email: a.email || '',
        plan: a.plan || '', color: a.color || usageColor(a.kind), credits: a.credits || 0,
        resetCredits: a.resetCredits || null, externalLabel: a.externalLabel || '',
        externalUrl: a.externalUrl || '', sourceLabel: a.sourceLabel || ''
      })),
      windows: displayPoolWindows(driver, buildLimitPoolWindows(sorted, now))
    });
  }
  return {
    accounts: [...merged.values()],
    pools,
    limitNotices: notices,
    externalLinks: [...externalMap.values()],
    quotaGroups
  };
}
export async function loadUsage(stream, days, force = false) {
  const store = usageStore(stream);
  const key = String(days);
  const hit = store[key];
  if (!force && hit && Date.now() - hit.at < 30000) return hit.data;
  const win = usageWindow(days);
  let config = null;
  if (!force && stream.usageConfigCache && Date.now() - stream.usageConfigCache.at < 60000) {
    config = stream.usageConfigCache.config;
  }
  const configPromise = config ? Promise.resolve(config) :
    stream.call('server.getConfig', {}).then(value => {
      stream.usageConfigCache = { config: value, at: Date.now() };
      return value;
    }).catch(() => null);
  const summaryPromise = stream.call('server.getUsageSummary', {
    sinceDay: win.sinceDay, untilDay: win.untilDay, timeZone: win.timeZone,
    resolution: win.resolution,
    ...(win.resolution === 'hour' ? { sinceTime: win.sinceTime, untilTime: win.untilTime } : {}),
    provisional: !force
  }).then(value => ({ value })).catch(error => ({ error: error && error.message ? error.message : String(error) }));
  const [summaryResult, configResult] = await Promise.all([summaryPromise, configPromise]);
  config = configResult;
  if (summaryResult.error && !config) throw new Error(summaryResult.error);
  const now = Date.now();
  let data;
  if (summaryResult.error) {
    const emptyWin = win;
    const limits = collectUsageLimits(config, now);
    data = {
      sinceDay: emptyWin.sinceDay, untilDay: emptyWin.untilDay, timeZone: emptyWin.timeZone,
      isHourly: win.resolution === 'hour', costUsd: 0, totalTokens: 0, sessions: 0,
      providers: [], models: [], points: [], warnings: [],
      totals: {
        costUsd: 0, uncachedInputTokens: 0, cachedInputTokens: 0, cacheCreationTokens: 0,
        outputTokens: 0, reasoningTokens: 0, totalTokens: 0, records: 0, sessions: 0, activePeriods: 0,
        providerReportedShare: 0, unpricedShare: 0, cacheSavingsUsd: 0, cacheSavingsStatus: 'unavailable',
        category: { input: 0, cacheRead: 0, cacheWrite: 0, output: 0, unsplit: 0 },
        speed: { standard: 0, fast: 0, ultrafast: 0, premium: 0 }
      },
      warnings: [], accounts: limits.accounts, pools: limits.pools, limitNotices: limits.limitNotices,
      externalLinks: limits.externalLinks, quotaGroups: limits.quotaGroups,
      usageError: summaryResult.error, refreshing: false, readAt: ''
    };
  } else {
    data = buildUsage(summaryResult.value, win, config, now);
  }
  store[key] = { data, at: Date.now() };
  return data;
}

const row = (title, detail = '', actions = [], path) =>
  ({ title, detail, actions: actions.filter(Boolean), path });
const action = (label, run, ...fields) => ({ label, run, fields });
const slug = model => typeof model === 'string' ? model : model.slug;
const samePath = (a, b) => a.replace(/\\/g, '/').replace(/\/$/, '') === b.replace(/\\/g, '/').replace(/\/$/, '');

export async function loadTools(stream, client, tab, cwd, root, english, mcpProject = '') {
  const t = (zh, en) => english ? en : zh;
  const call = (tag, payload = {}) => stream.call(tag, payload);
  const can = scope => client.hasScope(scope);
  const command = (label, method, payload) => action(label, async () => { await call(method, payload); });
  const out = [];
  const settings = can('settings:write');
  const manage = can('providers:manage');
  const maintain = can('environment:maintain');
  const write = can('source-control:write');
  const invalid = () => { throw Error(t('请检查输入，地址中不能包含凭据。', 'Check input and omit credentials from URLs.')); };
  const callback = t('粘贴授权后的回调地址', 'Paste redirect URL');
  const locked = row(t('权限不足', 'Permission required'), t('请重新配对并勾选相应权限。', 'Pair again with the required permissions.'));
  if (tab === 0) {
    if (!write) out.push(locked);
    if (write) out.push(row(t('克隆到服务器', 'Clone on server'), '', [
      action(t('克隆', 'Clone'), async (remoteUrl, destinationPath) => {
        if (!/^(https:\/\/[^/@?#\s]+\/[^?#\s]+|git@[\w.-]+:[^\s?#]+)$/.test(remoteUrl)) invalid();
        await call('sourceControl.cloneRepository', { remoteUrl, destinationPath });
        return row(t('已克隆', 'Cloned'), destinationPath);
      }, t('HTTPS 或 SSH 仓库地址', 'HTTPS or SSH repository'), t('服务器目标路径', 'Destination path'))
    ]));
    if (!cwd) return [...out, row(t('暂无项目', 'No project'))];
    const status = await call('vcs.refreshStatus', { cwd });
    if (!status.isRepo) return [...out, row(t('该目录不是 Git 仓库', 'No Git repository here'))];
    const files = status.workingTree?.files || [];
    const expectedBranch = status.refName;
    const stacked = async (action, commitMessage, filePaths) => {
      const current = await call('vcs.refreshStatus', { cwd });
      if (current.refName !== expectedBranch || current.headSha !== status.headSha) {
        throw Error(t('分支或提交已变化，请刷新。', 'Branch or HEAD changed. Refresh first.'));
      }
      const result = await call('git.runStackedAction', {
        actionId: 'harmony-' + Date.now(), action, cwd, expectedBranch, commitMessage, filePaths
      });
      return row(expectedBranch, [result?.[action]?.status, result?.commit?.commitSha].filter(Boolean).join(' · ') ||
        t('操作已结束，请核对状态', 'Finished. Check status.'));
    };
    const branch = t('新分支名', 'New branch');
    const message = t('提交说明', 'Commit message');
    out.unshift(row(expectedBranch || 'HEAD', cwd + '\n↑ ' + status.aheadCount + '   ↓ ' + status.behindCount +
      '   ·   ' + files.length + t(' 个文件', ' files'), write ? [
      expectedBranch && command(t('拉取', 'Pull'), 'vcs.pull', { cwd }),
      expectedBranch && action(t('推送', 'Push'), () => stacked('push')),
      action(t('新建并切换', 'Create & switch'), async refName => {
        await call('vcs.createRef', { cwd, refName, switchRef: true });
      }, branch)
    ] : []));
    for (const file of files) out.push(row(file.path, '+' + file.insertions + '  −' + file.deletions,
      write && expectedBranch ? [action(t('提交此文件', 'Commit file'),
        msg => stacked('commit', msg, [file.path]), message)] : []));
    let cursor;
    let pages = 0;
    do {
      const page = await call('vcs.listRefs', { cwd, limit: 100, cursor });
      for (const ref of page.refs) {
        const refName = ref.name;
        const path = ref.worktreePath;
        out.push(row((ref.current ? '✓ ' : '') + refName, path || '', write ? [
          !path && !ref.isRemote && command(t('切换', 'Switch'), 'vcs.switchRef', { cwd, refName }),
          action(t('新工作树', 'New worktree'), async newRefName => {
            await call('vcs.createWorktree', { cwd, refName, newRefName, path: null });
          }, branch),
          path && !ref.current && samePath(cwd, root) && !samePath(root, path) &&
            command(t('移除工作树', 'Remove worktree'), 'vcs.removeWorktree', { cwd, path, force: false })
        ] : [], path && !ref.current ? path : undefined));
      }
      cursor = page.nextCursor;
    } while (cursor && ++pages < 5);
    if (cursor) out.push(row(t('仅显示前 500 个分支', 'First 500 branches only')));
    return out;
  }

  if (tab === 1) {
    const discovery = await call('server.discoverSourceControl');
    if (!settings) out.push(locked);
    for (const item of discovery.sourceControlProviders) {
      const auth = item.auth || {};
      const input = { provider: item.kind, host: auth.host?.value || 'github.com' };
      const accounts = (auth.accounts || []).map(a => a.account);
      out.push(row(item.label, [item.status, auth.status, auth.account?.value, ...accounts].filter(Boolean).join(' · '),
        settings && item.kind === 'github' ? [action(t('设备登录', 'Device login'), async () => {
          const res = await call('sourceControl.signInStart', input);
          return row(res.userCode, res.verificationUri, [
            action(t('已授权', 'Authorized'), async () => {
              const result = await call('sourceControl.signInWait', input);
              return row(result.account);
            }), command(t('取消登录', 'Cancel login'), 'sourceControl.signInCancel', input)
          ]);
        })] : []));
    }
    return out;
  }

  if (tab === 4) {
    if (!can('diagnostics:read')) return [locked];
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
    const date = d => [d.getFullYear(), String(d.getMonth()+1).padStart(2,'0'), String(d.getDate()).padStart(2,'0')].join('-');
    const since = new Date();
    since.setDate(since.getDate() - 29);
    const range = { sinceDay: date(since), untilDay: date(new Date()), timeZone: zone };
    const usage = await call('server.getUsageSummary', range);
    const totals = new Map();
    for (const bucket of usage.buckets) {
      const key = bucket.provider + ' · ' + bucket.model;
      const value = totals.get(key) || { input: 0, output: 0, cost: 0, priced: true };
      const n = bucket.totals;
      value.input += n.uncachedInputTokens + n.cachedInputTokens + n.cacheCreationTokens;
      value.output += n.outputTokens;
      value.cost += bucket.costUsd ?? 0;
      value.priced &&= bucket.costUsd != null;
      totals.set(key, value);
    }
    out.push(row(range.sinceDay + ' — ' + range.untilDay, totals.size ? zone : t('暂无用量', 'No usage')));
    totals.forEach((n, key) => out.push(row(key, 'IN ' + n.input + '   OUT ' + n.output +
      (n.priced ? '   ≈ $' + n.cost.toFixed(3) : ''))));
    return out;
  }

  const config = await call('server.getConfig');
  if (tab === 3) {
    const scope = mcpProject ? { projectId: mcpProject } : {};
    const gateway = await call('mcpGateway.servers', scope);
    if (mcpProject && gateway.projectId !== mcpProject) {
      throw Error(t('这台电脑不支持按项目查看工具。', 'Project tools are unavailable on this computer.'));
    }
    const serverSettings = settings => mcpProject ?
      settings.projectSettingsOverrides?.[mcpProject]?.mcpServers || {} : settings.mcpServers || {};
    const servers = serverSettings(config.settings);
    const editable = settings && manage && (!mcpProject || config.environment?.capabilities?.projectMcpServerEdits === true);
    if (!gateway.enabled) out.push(row(t('MCP 网关未启用', 'MCP gateway is off')));
    const states = {
      'signed-in': t('已登录', 'Signed in'), 'signed-out': t('未登录', 'Signed out'),
      'no-sign-in': t('无需登录', 'No sign-in'), unreachable: t('无法连接', 'Unreachable'),
      'turned-off': t('已禁用', 'Disabled'), 'labs-off': t('网关未启用', 'Gateway off'),
      'runs-locally': t('本地运行', 'Runs locally'), 'insecure-address': t('地址不安全', 'Insecure address')
    };
    const save = async (name, value) => {
      const latest = serverSettings((await call('server.getConfig')).settings)[name];
      if (JSON.stringify(latest) !== JSON.stringify(servers[name])) {
        throw Error(t('设置已变化，请刷新后重试。', 'Settings changed. Refresh first.'));
      }
      const patch = !mcpProject ? { mcpServers: { [name]: value } } : value === null ?
        { removeProjectMcpServer: { projectId: mcpProject, name } } :
        { setProjectMcpServer: { projectId: mcpProject, name, server: value } };
      await call('server.updateSettings', { patch });
    };
    if (!mcpProject && (!settings || !manage)) out.push(locked);
    else if (!mcpProject) out.push({ kind: 'addMcp', ...row('MCP · HTTPS', '', [action(t('添加服务', 'Add server'), async (name, url) => {
      if (!/^[\w.-]+$/.test(name) || name in servers || !/^https:\/\/[^/@?#\s]+(\/[^?#\s]*)?$/.test(url)) invalid();
      await save(name, { enabled: true, transport: { type: 'http', url, headers: [] } });
    }, t('服务名', 'Name'), 'https://…')]) });
    const names = new Set([...Object.keys(servers).filter(name => servers[name]?.transport), ...gateway.servers.map(x => x.name)]);
    if (!names.size) out.push({ kind: 'emptyMcp', ...row(t('暂无 MCP 服务', 'No MCP servers')) });
    for (const name of names) {
      const entry = Object.hasOwn(servers, name) && servers[name]?.transport ? servers[name] : undefined;
      const live = gateway.servers.find(x => x.name === name);
      const state = live?.unreachableReason === 'untrusted-certificate' ? t('证书不受信任', 'Untrusted certificate') :
        states[live?.unavailable || live?.signIn] || (entry?.enabled ? t('已启用', 'Enabled') : t('未启用', 'Disabled'));
      out.push(row(name, [state, live?.summary].filter(Boolean).join(' · '), [
        editable && entry && action(entry.enabled ? t('禁用', 'Disable') : t('启用', 'Enable'),
          () => save(name, { ...entry, enabled: !entry.enabled })),
        manage && gateway.enabled && !live?.unavailable && live?.signIn === 'signed-out' && action(t('登录', 'Sign in'), async () => {
          const res = await call('mcpGateway.signIn.start', { ...scope, server: name });
          return row(name, res.authorizationUrl, [action(t('完成登录', 'Complete'), async callbackUrl => {
            await call('mcpGateway.signIn.complete', { ...scope, server: name, callbackUrl });
          }, callback)]);
        }),
        manage && live?.signIn === 'signed-in' && command(t('退出', 'Sign out'), 'mcpGateway.signOut', { ...scope, server: name }),
        editable && entry && action(t('删除', 'Delete'), () => save(name, null))
      ]));
    }
    return out;
  }

  if (tab === 5) {
    if (!maintain) out.push(locked);
    out.push(row('T3 Code · ' + config.environment.serverVersion, t('更新可能重启服务器', 'Updating may restart the server'),
      maintain ? [action(t('更新服务器', 'Update server'), async targetVersion => {
        if (!/^\d+\.\d+\.\d+(-[\w.-]+)?$/.test(targetVersion)) invalid();
        await call('server.updateServer', { targetVersion });
      }, t('目标版本号', 'Target version'))] : []));
  } else if (!manage || !settings) out.push(locked);
  for (const p of config.providers) {
    const { instanceId, driver } = p;
    const title = (p.displayName || driver) + ' · ' + instanceId;
    if (tab === 5) {
      const v = p.versionAdvisory;
      out.push(row(title, [p.version, v?.latestVersion].filter(Boolean).join(' → ') || p.status,
        manage && v?.canUpdate ? [command(t('更新', 'Update'), 'server.updateProvider',
          { provider: driver, instanceId, targetVersion: v.latestVersion })] : []));
      continue;
    }
    const existing = config.settings.providerInstances?.[instanceId] || { driver, enabled: p.enabled, config: {} };
    const custom = existing.config?.customModels || [];
    const update = async patch => {
      const latest = (await call('server.getConfig')).settings.providerInstances?.[instanceId];
      if (JSON.stringify(latest) !== JSON.stringify(config.settings.providerInstances?.[instanceId])) {
        throw Error(t('设置已变化，请刷新后重试。', 'Settings changed. Refresh first.'));
      }
      await call('server.updateSettings', { patch: {}, providerInstanceMutation: {
        operation: 'upsert', instanceId, instance: { ...existing, ...patch }
      } });
    };
    const models = customModels => update({ config: { ...existing.config, customModels } });
    const authState = async (method, args = {}) => {
      const state = await call('provider.auth.' + method, { instanceId, ...args });
      const { phase, flowId, interaction: step } = state;
      const start = methodId => authState('start', { callbackMode: 'client', methodId });
      if (method === 'subscribe' && (!flowId || ['idle', 'failed', 'cancelled', 'succeeded'].includes(phase))) {
        const methods = state.methods || [];
        return row(title, state.message || phase, methods.length ?
          methods.map(m => action(m.name, () => start(m.id))) : [action(t('开始登录', 'Start login'), () => start())]);
      }
      const actions = [];
      const info = [state.message, step?.url || state.authorizationUrl, step?.userCode];
      const respond = response => authState('respond', { flowId, interactionId: step.id, response });
      if (flowId && ['waiting', 'starting', 'verifying'].includes(phase)) {
        if (step?.type === 'browser' && step.requiresConsent) {
          actions.push(action(t('允许授权', 'Allow authorization'), () => respond({ type: 'browser', action: 'accept' })));
        } else if ((step?.type === 'browser' && step.acceptsCallback !== false) || (!step && state.authorizationUrl)) {
          actions.push(action(t('完成登录', 'Complete'), callbackUrl => authState('complete', { flowId, callbackUrl }),
            step?.callbackKind === 'code' ? t('一次性验证码', 'One-time code') : callback));
        } else if (step?.type === 'credentials' && step.fields.length <= 2 && client.origin.startsWith('https://')) {
          actions.push({ ...action(t('提交凭据', 'Submit credentials'), (...values) => respond({
            type: 'credentials', values: Object.fromEntries(step.fields.map((f, i) => [f.name, values[i]]))
          }), ...step.fields.map(f => f.label)), secret: true });
        } else if (step && !['browser', 'deviceCode'].includes(step.type)) {
          info.push(t('请在电脑端完成此授权步骤。', 'Complete this authorization step on the computer.'));
        }
        actions.push(action(t('检查登录状态', 'Check status'), () => authState('subscribe')),
          command(t('取消登录', 'Cancel login'), 'provider.auth.cancel', { instanceId, flowId }));
      }
      return row(title + ' · ' + phase, info.filter(Boolean).join('\n'), actions);
    };
    const limits = (p.usageLimits?.windows || []).map(w => w.label + ' · ' + w.usedPercent + '%' +
      (w.resetsAt ? ' ↻ ' + new Date(w.resetsAt).toLocaleString() : ''));
    out.push(row(title, [p.status, p.auth?.status, p.auth?.label || p.auth?.email, ...limits].filter(Boolean).join('\n'), [
      manage && settings && action(p.enabled ? t('禁用', 'Disable') : t('启用', 'Enable'), () => update({ enabled: !p.enabled })),
      manage && settings && action(t('改名', 'Rename'), displayName => update({ displayName }), t('显示名称', 'Display name')),
      manage && p.setup?.canAuthenticate && action(t('登录', 'Sign in'), () => authState('subscribe')),
      manage && p.setup?.canAuthenticate && command(t('退出', 'Sign out'), 'provider.auth.logout', { instanceId }),
      settings && manage && action(t('添加模型', 'Add model'), async id => {
        if (custom.some(m => slug(m) === id)) throw Error(t('模型已存在', 'Duplicate model'));
        await models([...custom, id]);
      }, t('模型 ID', 'Model ID'))
    ]));
    for (const model of custom) out.push(row(slug(model), instanceId, settings && manage ?
      [action(t('移除模型', 'Remove model'), () => models(custom.filter(m => slug(m) !== slug(model))))] : []));
  }
  return out;
}
