import { PanelChoice, PanelHeader } from './PanelControls';
import { CenteredLoading } from './Loading';
import { ShellStream } from '../ShellStream';
import { Model, Project, Thread } from '../T3Client';
import { ConfigSnapshot, Provider, usableProviders } from '../ChatOptions';
import { ModelSheet } from './ChatControls';
import {
  createScheduled, loadScheduled, loadWorkflows, Schedule, ScheduledRow, scheduledAction, workflowAction, WorkflowRow,
  answerWorkflow, workflowDetail, WorkflowChoice, WorkflowDetail, WorkflowQuestion, WorkflowStep
} from '../Tools';
import { t } from '../Appearance';
import { Notice } from '../Notice';
import { accent, accentSoft, optionInk, danger, muted, surface, surfaceAlt, text as ink, track } from '../Theme';

@Component
export struct Automation {
  @Require stream: ShellStream;
  @Require projects: Project[];
  @Require threads: Thread[];
  @Require canOperate: boolean;
  selectedProject: string = '';
  @State private zone: string = '';
  @State private frequency: number = 0;
  @State private clock: string = '09:00';
  @State private date: string = '';
  @State private selectedModel?: Model = undefined;
  @State private choosingModel: boolean = false;
  @State private providers: Provider[] = [];
  @State private threadMode: number = 0;
  @State private supervised: boolean = false;
  @State private refreshing: boolean = false;
  @State private tab: number = 0;
  @State private tasks: ScheduledRow[] = [];
  @State private workflows: WorkflowRow[] = [];
  @State private expandedRun: string = '';
  @State private detail?: WorkflowDetail = undefined;
  @State private answering: string = '';
  @State private reason: string = '';
  @State private loading: boolean = true;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private creating: boolean = false;
  @State private title: string = '';
  @State private prompt: string = '';
  @State private minutes: string = '60';
  @State private projectId: string = '';
  private alive: boolean = true;

  aboutToAppear(): void {
    this.projectId = this.selectedProject || this.projects[0]?.id || '';
    this.load();
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private async load(refresh: boolean = false): Promise<void> {
    this.expandedRun = '';
    this.detail = undefined;
    this.answering = '';
    this.reason = '';
    this.refreshing = refresh;
    this.loading = true;
    this.error = '';
    try {
      if (this.tab === 0) {
        const result = await loadScheduled(this.stream, t('zh', 'en') === 'en');
        if (this.alive) {
          this.tasks = result.tasks;
          this.zone = result.timeZone;
        }
      } else {
        const workflows = await loadWorkflows(this.stream);
        if (this.alive) this.workflows = workflows;
      }
    } catch (e) {
      if (this.alive) {
        this.error = (e as Error).message || t('无法加载，请稍后重试。', 'Could not load. Try again.');
      }
    } finally {
      if (this.alive) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  private switchTab(tab: number): void {
    if (this.loading || this.busy || this.tab === tab) return;
    this.tab = tab;
    this.notice = '';
    this.load();
  }

  private async run(fn: () => Promise<void>, message: string): Promise<void> {
    if (!this.canOperate || this.busy) return;
    this.busy = true;
    this.error = '';
    this.notice = '';
    try {
      await fn();
      if (this.alive) {
        this.notice = message;
        await this.load();
      }
    } catch (e) {
      if (this.alive) {
        this.error = (e as Error).message || t('操作未完成，请检查权限。', 'Action failed. Check access.');
      }
    } finally {
      if (this.alive) this.busy = false;
    }
  }

  private modelFor(project: Project): Model | undefined {
    if (this.selectedModel) return this.selectedModel;
    if (project.defaultModelSelection) return project.defaultModelSelection;
    const latest = this.threads.filter((thread: Thread) => thread.projectId === project.id)
      .sort((a: Thread, b: Thread) => b.updatedAt.localeCompare(a.updatedAt))[0];
    return latest?.modelSelection;
  }

  private async pickModel(): Promise<void> {
    const project = this.projects.find((p: Project) => p.id === this.projectId);
    if (!project || this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      const config = await this.stream.call('server.getConfig', {}) as ConfigSnapshot;
      if (!this.alive || this.projectId !== project.id || !this.creating) return;
      this.providers = usableProviders(config, project.workspaceRoot, project.id);
      this.selectedModel = this.modelFor(project);
      this.choosingModel = true;
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  @Builder
  modelPicker() {
    ModelSheet({ providers: this.providers, selection: this.selectedModel ?? { instanceId: '', model: '' }, newTask: true,
      choose: (model: Model) => { this.selectedModel = model; this.choosingModel = false; },
      canFavorite: false, updateModels: async () => {}, setRuntime: () => {} })
  }

  private submit(): void {
    const projectId = this.projectId;
    const project = this.projects.find((p: Project) => p.id === projectId);
    const model = project ? this.modelFor(project) : undefined;
    if (!project || !model) {
      this.error = t('请先选择项目和模型。', 'Choose a project and model.');
      return;
    }
    if (!this.title.trim() || !this.prompt.trim()) {
      this.error = t('请填写标题和指令。', 'Title and prompt are required.');
      return;
    }
    const minutes = Number(this.minutes);
    if (!this.frequency && (!Number.isSafeInteger(minutes * 60000) || !Number.isInteger(minutes) || minutes < 1)) {
      this.error = t('间隔至少为 1 分钟。', 'Interval must be at least 1 minute.');
      return;
    }
    if (this.frequency && !/^([01]\d|2[0-3]):[0-5]\d$/.test(this.clock.trim())) {
      this.error = t('请输入 24 小时制时间，例如 09:30。', 'Enter a time such as 09:30.');
      return;
    }
    const schedule: Schedule = !this.frequency ? { type: 'interval', everyMs: minutes * 60000 } :
      { type: 'fixed_time', timeOfDay: this.clock.trim(), weekdays: this.frequency === 2 ? [1, 2, 3, 4, 5] : undefined };
    if (this.frequency === 3) {
      const date = this.date.trim();
      const at = new Date(date + 'T' + this.clock.trim() + ':00');
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !Number.isFinite(at.getTime()) || at.getTime() <= Date.now() ||
        at.getDate() !== Number(date.slice(-2)) || at.getHours() !== Number(this.clock.trim().slice(0, 2))) {
        this.error = t('请填写有效的未来日期和时间。', 'Enter a valid future date and time.');
        return;
      }
      schedule.type = 'once';
      schedule.timeOfDay = undefined;
      schedule.runAt = at.toISOString();
    }
    const title = this.title.trim();
    const prompt = this.prompt.trim();
    this.run(async () => {
      await createScheduled(this.stream, projectId, title, prompt, schedule, model,
        ['new_thread', 'continue', 'fresh_session'][this.threadMode], this.supervised ? 'approval-required' : 'auto');
      if (this.alive) {
        this.creating = false;
        this.title = '';
        this.prompt = '';
        this.minutes = '60';
        this.frequency = 0;
        this.date = '';
        this.selectedModel = undefined;
        this.threadMode = 0;
        this.supervised = false;
      }
    }, t('已创建定时任务', 'Scheduled task created'));
  }

  private confirmDelete(task: ScheduledRow): void {
    this.getUIContext().showAlertDialog({
      title: t('删除定时任务？', 'Delete scheduled task?'),
      message: task.title,
      primaryButton: { value: t('取消', 'Cancel'), action: () => {} },
      secondaryButton: {
        value: t('删除', 'Delete'),
        action: () => {
          this.run(() => scheduledAction(this.stream, 'delete', task.id), t('已删除', 'Deleted'));
        }
      }
    });
  }

  @Builder
  choices(labels: string[], current: number, change: (index: number) => void) {
    Row({ space: 2 }) {
      ForEach(labels, (label: string, i: number) => {
        Button(label, { type: ButtonType.Normal }).height(36).layoutWeight(1).padding(0).fontSize(13)
          .fontWeight(i === current ? FontWeight.Medium : FontWeight.Regular).borderRadius(10)
          .fontColor(i === current ? optionInk : muted).backgroundColor(i === current ? surface : Color.Transparent)
          .onClick(() => change(i))
      }, (label: string) => label + current)
    }.width('100%').backgroundColor(surfaceAlt).borderRadius(13).padding(3)
  }

  private modelLabel(): string {
    const project = this.projects.find((p: Project) => p.id === this.projectId);
    const model = project ? this.modelFor(project) : undefined;
    return model ? model.model + ' · ' + model.instanceId : t('暂无可用模型', 'No model available');
  }

  private status(value: string): string {
    const labels: Record<string, string> = { 'running': '运行中', 'queued': '排队中', 'never': '尚未运行',
      'failed': '失败', 'succeeded': '成功', 'completed': '已完成', 'waiting': '等待中', 'paused': '已暂停',
      'stopped': '已停止', 'cancelled': '已取消', 'skipped': '已跳过' };
    return t(labels[value] ?? value, value);
  }

  @Builder
  fieldHeading(name: string) {
    Text(name).fontSize(13).fontWeight(FontWeight.Medium).fontColor(muted).margin({ left: 5, top: 6 })
  }

  @Builder
  createForm() {
    Scroll() {
      Column({ space: 9 }) {
        this.fieldHeading(t('任务内容', 'Task'))
        Column() {
          TextInput({ text: this.title, placeholder: t('任务名称', 'Task name') })
            .fontSize(16).fontColor(ink).height(48).padding({ left: 15, right: 15 }).backgroundColor(Color.Transparent)
            .onChange((value: string) => { this.title = value; })
          Divider().color(track).strokeWidth(0.5).margin({ left: 15, right: 15 })
          TextArea({ text: this.prompt, placeholder: t('希望 AI 做什么？例如，汇总昨天的代码变更', 'What should the agent do?') })
            .fontColor(ink).fontSize(15).padding(15).lineHeight(22).constraintSize({ minHeight: 88, maxHeight: 150 })
            .backgroundColor(Color.Transparent).onChange((value: string) => { this.prompt = value; })
        }.width('100%').backgroundColor(surface).borderRadius(16)
        this.fieldHeading(t('执行时间', 'Schedule'))
        Column({ space: 10 }) {
          this.choices([t('间隔', 'Interval'), t('每天', 'Daily'), t('周一至五', 'Mon–Fri'), t('单次', 'Once')],
            this.frequency, (i: number) => { this.frequency = i; })
          if (this.frequency === 3) {
            TextInput({ text: this.date, placeholder: t('日期 YYYY-MM-DD', 'Date YYYY-MM-DD') }).backgroundColor(surfaceAlt)
              .fontColor(ink).borderRadius(10).onChange((date: string) => { this.date = date; })
          }
          Row({ space: 8 }) {
            if (this.frequency === 0) {
              Text(t('重复间隔', 'Repeat every')).fontSize(15).fontColor(ink).layoutWeight(1)
              TextInput({ text: this.minutes }).type(InputType.Number).width(76).height(38).borderRadius(10)
                .fontSize(15).fontColor(ink).textAlign(TextAlign.Center).padding(0).backgroundColor(surfaceAlt)
                .onChange((value: string) => { this.minutes = value; })
              Text(t('分钟', 'min')).fontSize(14).fontColor(muted)
            } else {
              Column({ space: 3 }) {
                Text(this.frequency === 3 ? t('手机时间', 'Phone time') : t('电脑时间', 'Server time')).fontSize(15).fontColor(ink)
                if (this.frequency !== 3 && this.zone) {
                  Text(this.zone).fontSize(12).fontColor(muted)
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              TextInput({ text: this.clock, placeholder: '09:00' }).width(90).height(38).fontSize(15).borderRadius(10)
                .fontColor(ink).textAlign(TextAlign.Center).padding(0).backgroundColor(surfaceAlt)
                .onChange((value: string) => { this.clock = value; })
            }
          }.width('100%').padding({ left: 3, right: 3 })
        }.width('100%').padding(12).borderRadius(16).backgroundColor(surface)
        this.fieldHeading(t('运行设置', 'Run settings'))
        Column() {
          PanelChoice({ label: t('项目', 'Project'), values: this.projects.map((p: Project) => p.title),
            index: this.projects.findIndex((p: Project) => p.id === this.projectId),
            select: (i: number) => {
              if (this.projectId !== this.projects[i].id) this.selectedModel = undefined;
              this.projectId = this.projects[i].id;
            } })
          Divider().color(track).strokeWidth(0.5).margin({ left: 15, right: 15 })
          Row({ space: 12 }) {
            Text(t('模型', 'Model')).fontSize(15).fontColor(ink)
            Text(this.modelLabel()).fontSize(14).fontColor(muted).textAlign(TextAlign.End).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Image($r('app.media.ui_back')).width(13).height(13).rotate({ angle: 180 }).opacity(0.5)
          }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 15, right: 15, top: 6, bottom: 6 })
          .enabled(!this.busy && !!this.projectId).onClick(() => this.pickModel())
          .bindSheet($$this.choosingModel, this.modelPicker(), { height: '85%', showClose: true })
          Divider().color(track).strokeWidth(0.5).margin({ left: 15, right: 15 })
          PanelChoice({ label: t('会话方式', 'Conversation'), values: [t('新建会话', 'New thread'), t('继续会话', 'Continue'),
            t('重置上下文', 'Fresh session')], index: this.threadMode, select: (i: number) => { this.threadMode = i; } })
          Divider().color(track).strokeWidth(0.5).margin({ left: 15, right: 15 })
          PanelChoice({ label: t('运行权限', 'Runtime'), values: [t('需要审批', 'Supervised'), t('自动', 'Auto')],
            index: this.supervised ? 0 : 1, select: (i: number) => { this.supervised = i === 0; } })
        }.width('100%').borderRadius(16).backgroundColor(surface)
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 12 })
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto).enabled(!this.busy)
    Button(t('创建定时任务', 'Create scheduled task')).width('100%').height(46).fontSize(16)
      .fontWeight(FontWeight.Medium).backgroundColor(accent).fontColor(Color.White)
      .enabled(!this.busy).onClick(() => this.submit())
  }

  @Builder
  taskCard(task: ScheduledRow) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(task.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
        Text(task.enabled ? t('已启用', 'Enabled') : t('已暂停', 'Paused')).fontSize(12)
          .fontColor(task.enabled ? optionInk : muted).padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .backgroundColor(task.enabled ? accentSoft : surfaceAlt).borderRadius(8)
      }.width('100%')
      Text((this.projects.find((p: Project) => p.id === task.projectId)?.title ?? task.projectId) + ' · ' + task.model)
        .fontSize(13).fontColor(muted)
      Text(task.prompt).fontSize(14).lineHeight(21).fontColor(ink).copyOption(CopyOptions.LocalDevice)
      Text(task.scheduleText + (task.nextRunAt ? t(' · 下次 ', ' · next ') + new Date(task.nextRunAt).toLocaleString() : ''))
        .fontSize(13).fontColor(muted)
      Text(t('上次 ', 'Last ') + this.status(task.lastRunStatus) + (task.lastRunAt ? ' · ' + new Date(task.lastRunAt).toLocaleString() : ''))
        .fontSize(13).fontColor(muted)
      if (task.lastRunError) {
        Text(task.lastRunError).fontSize(13).fontColor(danger).copyOption(CopyOptions.LocalDevice)
      }
      Divider().color(track).strokeWidth(0.5)
      Row({ space: 6 }) {
        Button(task.enabled ? t('暂停', 'Pause') : t('启用', 'Enable')).height(38).fontSize(14)
          .backgroundColor(accentSoft).fontColor(optionInk).enabled(!this.busy)
          .onClick(() => {
            this.run(() => scheduledAction(this.stream, 'toggle', task.id, !task.enabled),
              task.enabled ? t('已暂停', 'Paused') : t('已启用', 'Enabled'));
          })
        Button(t('立即运行', 'Run now')).height(38).fontSize(14).backgroundColor(surfaceAlt).fontColor(ink)
          .enabled(!this.busy).onClick(() => {
            this.run(() => scheduledAction(this.stream, 'run', task.id), t('已触发运行', 'Run triggered'));
          })
        Button(t('删除', 'Delete')).height(38).fontSize(14).backgroundColor(surface).fontColor(danger)
          .enabled(!this.busy).onClick(() => this.confirmDelete(task))
      }.width('100%').enabled(this.canOperate)
    }.width('100%').padding(16).borderRadius(16).backgroundColor(surface).alignItems(HorizontalAlign.Start)
  }

  private async expand(runId: string): Promise<void> {
    if (this.busy || this.loading) return;
    this.detail = undefined;
    this.expandedRun = this.expandedRun === runId ? '' : runId;
    if (!this.expandedRun) return;
    this.busy = true;
    this.error = '';
    try {
      const detail = await workflowDetail(this.stream, runId);
      if (this.alive) this.detail = detail;
    } catch (e) {
      this.expandedRun = '';
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private answer(run: WorkflowRow, question: WorkflowQuestion, choice: WorkflowChoice): void {
    const reason = this.reason.trim();
    if (choice.requireReason && !reason) return;
    this.getUIContext().showAlertDialog({
      title: t('提交回答？', 'Submit answer?'),
      message: [question.title, choice.value, reason].filter((line: string) => !!line).join('\n'),
      primaryButton: { value: t('取消', 'Cancel'), action: () => {} },
      secondaryButton: { value: t('提交', 'Submit'), action: () => {
        this.run(() => answerWorkflow(this.stream, run.runId, question.name, choice.value, reason),
          t('已提交回答', 'Answer submitted'));
      } }
    });
  }

  @Builder
  questionCard(run: WorkflowRow, question: WorkflowQuestion) {
    Text(question.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor(ink)
    if (question.body) {
      Text(question.body).fontSize(14).fontColor(ink).copyOption(CopyOptions.LocalDevice)
    }
    if (this.canOperate && question.choices.length) {
      if (this.answering === JSON.stringify([run.runId, question.name])) {
        TextInput({ text: this.reason, placeholder: t('补充说明', 'Reason') }).backgroundColor(surface)
          .fontColor(ink).onChange((value: string) => { this.reason = value; })
        ForEach(question.choices, (choice: WorkflowChoice) => {
          Button(choice.value).fontSize(14).backgroundColor(accentSoft).fontColor(optionInk)
            .enabled(!this.busy && (!choice.requireReason || !!this.reason.trim()))
            .onClick(() => this.answer(run, question, choice))
          if (choice.description || choice.requireReason) {
            Text((choice.requireReason ? t('需要填写说明。', 'Reason required. ') : '') + choice.description)
              .fontSize(13).fontColor(muted)
          }
        })
      } else {
        Button(t('回答问题', 'Answer')).fontSize(14).backgroundColor(accentSoft).fontColor(optionInk)
          .onClick(() => { this.reason = ''; this.answering = JSON.stringify([run.runId, question.name]); })
      }
    }
  }

  @Builder
  workflowCard(run: WorkflowRow) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(run.title || run.workflow).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
        Text(this.status(run.status)).fontSize(12).fontColor(optionInk)
      }.width('100%')
      Text(run.workflow + (run.startedAt ? ' · ' + new Date(run.startedAt).toLocaleString() : '')).fontSize(13).fontColor(muted)
      if (run.detail) {
        Text(run.detail).fontSize(13).fontColor(muted)
      }
      ForEach(run.questions, (question: WorkflowQuestion) => {
        this.questionCard(run, question)
      })
      Row({ space: 6 }) {
        Button(this.expandedRun === run.runId ? t('收起', 'Collapse') : t('查看步骤', 'Steps'))
          .height(38).fontSize(14).backgroundColor(surfaceAlt).fontColor(ink)
          .enabled(!this.busy).onClick(() => this.expand(run.runId))
        if (this.canOperate && ['running', 'waiting', 'paused'].includes(run.status)) {
          Button(t('取消', 'Cancel')).height(38).fontSize(14).backgroundColor(surface).fontColor(danger)
            .enabled(!this.busy)
            .onClick(() => {
              this.getUIContext().showAlertDialog({
                title: t('取消工作流？', 'Cancel workflow?'), message: run.title || run.workflow,
                primaryButton: { value: t('返回', 'Back'), action: () => {} },
                secondaryButton: { value: t('确认取消', 'Cancel run'), action: () =>
                  this.run(() => workflowAction(this.stream, 'cancel', run.runId), t('已取消工作流', 'Workflow cancelled')) }
              });
            })
        }
        if (this.canOperate && !run.retired && run.status === 'paused') {
          Button(t('恢复', 'Resume')).height(38).fontSize(14).backgroundColor(accentSoft).fontColor(optionInk)
            .enabled(!this.busy)
            .onClick(() => {
              this.run(() => workflowAction(this.stream, 'resume', run.runId), t('已恢复工作流', 'Workflow resumed'));
            })
        }
      }.width('100%')
      if (this.expandedRun === run.runId && this.detail) {
        ForEach(this.detail.steps, (step: WorkflowStep) => {
          Divider().color(track)
          Text(step.name + ' · ' + this.status(step.status)).fontSize(14).fontColor(ink)
          if (step.detail) {
            Text(step.detail).fontSize(13).fontColor(muted).copyOption(CopyOptions.LocalDevice)
          }
        })
        if (this.detail.result) {
          Text(this.detail.result).fontSize(14).fontColor(ink).copyOption(CopyOptions.LocalDevice)
        } else if (!this.detail.steps.length) {
          Text(t('暂无步骤', 'No steps yet')).fontSize(14).fontColor(muted)
        }
      }
    }.width('100%').padding(16).borderRadius(16).backgroundColor(surface).alignItems(HorizontalAlign.Start)
  }

  @Builder
  category(index: number, label: string) {
    Column({ space: 10 }) {
      Text(label).fontSize(16).fontColor(this.tab === index ? ink : muted)
        .fontWeight(this.tab === index ? FontWeight.Bold : FontWeight.Regular)
      Column().width(24).height(3).borderRadius(2).backgroundColor(this.tab === index ? accent : Color.Transparent)
    }.padding({ top: 10, left: 4, right: 4 }).onClick(() => this.switchTab(index))
  }

  @Builder
  addTask() {
    Button(t('＋ 新建定时任务', '+ New scheduled task')).height(44).fontSize(15)
      .fontWeight(FontWeight.Medium).padding({ left: 22, right: 22 }).backgroundColor(accent).fontColor(Color.White)
      .enabled(!this.busy && !this.loading).onClick(() => { this.error = ''; this.notice = ''; this.creating = true; })
  }

  @Builder
  empty() {
    Scroll() {
      Column({ space: 10 }) {
        Image(this.tab === 0 ? $r('app.media.ui_schedule_empty') : $r('app.media.ui_workflow_empty'))
          .width(132).height(90).margin({ bottom: 10 })
        Text(this.tab === 0 ? t('暂无定时任务', 'No scheduled tasks') : t('暂无工作流记录', 'No workflow runs'))
          .fontSize(19).fontWeight(FontWeight.Bold).fontColor(ink)
        Text(this.tab === 0 ? t('设置执行时间，让 AI 定期检查代码或整理日报。任务在电脑在线时运行。',
          'Schedule code reviews or daily reports. Your computer must be online to run them.') :
          t('在电脑端启动工作流后，可以在这里查看进度、回答问题和查看结果。',
            'Start a workflow on your computer to track steps, answer questions and see results here.'))
          .constraintSize({ maxWidth: 264 }).fontSize(14).lineHeight(22).fontColor(muted).textAlign(TextAlign.Center)
        if (this.tab === 0 && this.canOperate) {
          Blank().height(4)
          this.addTask()
        }
      }.width('100%').padding({ top: 24, bottom: 80 })
    }.layoutWeight(1).width('100%').align(Alignment.Center).scrollBar(BarState.Off)
  }

  build() {
    Column({ space: 12 }) {
      if (this.creating) {
        PanelHeader({ title: t('新建定时任务', 'New scheduled task'), busy: this.busy,
          back: () => { this.creating = false; this.error = ''; } })
      } else {
        PanelHeader({ title: t('自动化', 'Automation'), refreshing: this.refreshing, busy: this.loading || this.busy,
          refresh: () => this.load(true) })
        Row({ space: 22 }) {
          this.category(0, t('定时任务', 'Scheduled'))
          this.category(1, t('工作流', 'Workflows'))
        }.width('100%')
      }
      if (this.error) {
        Notice({ message: this.error, tone: 'danger' })
      } else if (this.notice) {
        Notice({ message: this.notice, tone: 'info' })
      }
      if (this.loading && !this.refreshing) {
        CenteredLoading()
      } else if (this.creating) {
        this.createForm()
      } else {
        if (!this.canOperate && this.tab === 0) {
          Text(t('当前连接只能查看任务。', 'This connection is read-only.')).fontSize(14).fontColor(muted)
        }
        if (this.tab === 0 ? !this.tasks.length : !this.workflows.length) {
          if (!this.error) {
            this.empty()
          }
        } else {
          Scroll() {
            Column({ space: 12 }) {
              if (this.tab === 0) {
                ForEach(this.tasks, (task: ScheduledRow) => {
                  this.taskCard(task)
                }, (task: ScheduledRow) => JSON.stringify(task))
              } else {
                ForEach(this.workflows, (run: WorkflowRow) => {
                  this.workflowCard(run)
                }, (run: WorkflowRow) => JSON.stringify(run))
              }
            }.width('100%').padding({ bottom: 12 })
          }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto).enabled(!this.loading)
          if (this.tab === 0 && this.canOperate) {
            this.addTask()
          }
        }
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16, top: 14, bottom: 16 }).backgroundColor(surfaceAlt)
  }
}
