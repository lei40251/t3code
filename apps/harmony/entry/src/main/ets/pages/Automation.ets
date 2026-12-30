import { RefreshButton, CenteredLoading } from './Loading';
import { ShellStream } from '../ShellStream';
import { Model, Project, Thread } from '../T3Client';
import {
  createScheduled, loadScheduled, loadWorkflows, ScheduledRow, scheduledAction, workflowAction, WorkflowRow
} from '../Tools';
import { t } from '../Appearance';
import { EmptyState, Notice } from '../Notice';
import { accent, accentSoft, bg, danger, muted, surface, surfaceAlt, text as ink, track } from '../Theme';

@Component
export struct Automation {
  @Require stream: ShellStream;
  @Require projects: Project[];
  @Require threads: Thread[];
  @State private refreshing: boolean = false;
  @State private tab: number = 0;
  @State private tasks: ScheduledRow[] = [];
  @State private workflows: WorkflowRow[] = [];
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
    this.projectId = this.projects[0]?.id ?? '';
    this.load();
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private async load(refresh: boolean = false): Promise<void> {
    this.refreshing = refresh;
    this.loading = true;
    this.error = '';
    try {
      if (this.tab === 0) {
        const tasks = await loadScheduled(this.stream);
        if (this.alive) this.tasks = tasks;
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
    if (this.busy) return;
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
    const latest = this.threads.filter((thread: Thread) => thread.projectId === project.id)
      .sort((a: Thread, b: Thread) => b.updatedAt.localeCompare(a.updatedAt))[0];
    return project.defaultModelSelection ?? latest?.modelSelection;
  }

  private submit(): void {
    const projectId = this.projectId;
    const project = this.projects.find((p: Project) => p.id === projectId);
    const model = project ? this.modelFor(project) : undefined;
    if (!project || !model) {
      this.error = t('请先选择已配置默认模型的项目。', 'Choose a project with a default model.');
      return;
    }
    if (!this.title.trim() || !this.prompt.trim()) {
      this.error = t('请填写标题和指令。', 'Title and prompt are required.');
      return;
    }
    const minutes = Number(this.minutes);
    if (!Number.isFinite(minutes) || minutes < 1) {
      this.error = t('间隔至少为 1 分钟。', 'Interval must be at least 1 minute.');
      return;
    }
    const title = this.title.trim();
    const prompt = this.prompt.trim();
    this.run(async () => {
      await createScheduled(this.stream, projectId, title, prompt, minutes, model);
      if (this.alive) {
        this.creating = false;
        this.title = '';
        this.prompt = '';
        this.minutes = '60';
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
  createForm() {
    Column({ space: 8 }) {
      Text(t('新建定时任务', 'New scheduled task')).fontSize(16).fontWeight(FontWeight.Bold).fontColor(ink)
      TextInput({ text: this.title, placeholder: t('标题', 'Title') }).fontColor(ink).backgroundColor(bg)
        .onChange((value: string) => { this.title = value; })
      TextArea({ text: this.prompt, placeholder: t('要执行的指令', 'Prompt to run') }).fontColor(ink)
        .constraintSize({ minHeight: 70, maxHeight: 140 }).backgroundColor(bg)
        .onChange((value: string) => { this.prompt = value; })
      Row({ space: 8 }) {
        Text(t('每多少分钟', 'Every N minutes')).fontSize(14).fontColor(muted).layoutWeight(1)
        TextInput({ text: this.minutes }).type(InputType.Number).width(96).fontColor(ink).backgroundColor(bg)
          .onChange((value: string) => { this.minutes = value; })
      }.width('100%')
      Text(t('项目', 'Project')).fontSize(13).fontColor(muted)
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.projects, (project: Project) => {
          Button(project.title).height(32).fontSize(13).margin({ right: 6, bottom: 6 })
            .fontColor(this.projectId === project.id ? Color.White : ink)
            .backgroundColor(this.projectId === project.id ? accent : bg)
            .onClick(() => { this.projectId = project.id; })
        }, (project: Project) => project.id)
      }.width('100%')
      Row({ space: 8 }) {
        Button(t('取消', 'Cancel')).layoutWeight(1).height(36).fontColor(muted).backgroundColor(bg)
          .onClick(() => { this.creating = false; this.error = ''; })
        Button(t('创建', 'Create')).layoutWeight(1).height(36).backgroundColor(accent).fontColor(Color.White)
          .enabled(!this.busy).onClick(() => this.submit())
      }.width('100%')
    }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  taskCard(task: ScheduledRow) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(task.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
        Text(task.enabled ? t('已启用', 'Enabled') : t('已暂停', 'Paused')).fontSize(12)
          .fontColor(task.enabled ? accent : muted)
      }.width('100%')
      Text(task.scheduleText + (task.nextRunAt ? t(' · 下次 ', ' · next ') + task.nextRunAt : ''))
        .fontSize(13).fontColor(muted)
      Text(t('上次 ', 'Last ') + task.lastRunStatus + (task.lastRunAt ? ' · ' + task.lastRunAt : ''))
        .fontSize(13).fontColor(muted)
      Row({ space: 6 }) {
        Button(task.enabled ? t('暂停', 'Pause') : t('启用', 'Enable')).height(32).fontSize(13)
          .backgroundColor(accentSoft).fontColor(accent).enabled(!this.busy)
          .onClick(() => {
            this.run(() => scheduledAction(this.stream, 'toggle', task.id, !task.enabled),
              task.enabled ? t('已暂停', 'Paused') : t('已启用', 'Enabled'));
          })
        Button(t('立即运行', 'Run now')).height(32).fontSize(13).backgroundColor(surface).fontColor(ink)
          .enabled(!this.busy).onClick(() => {
            this.run(() => scheduledAction(this.stream, 'run', task.id), t('已触发运行', 'Run triggered'));
          })
        Button(t('删除', 'Delete')).height(32).fontSize(13).backgroundColor(surface).fontColor(danger)
          .enabled(!this.busy).onClick(() => this.confirmDelete(task))
      }.width('100%')
    }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  workflowCard(run: WorkflowRow) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(run.title || run.workflow).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
        Text(run.status).fontSize(12).fontColor(accent)
      }.width('100%')
      Text(run.workflow + ' · ' + run.startedAt).fontSize(13).fontColor(muted)
      if (run.detail) {
        Text(run.detail).fontSize(13).fontColor(muted)
      }
      if (run.questions.length) {
        Text(t('待处理问题：', 'Open questions: ') + run.questions.join(', ')).fontSize(13).fontColor(danger)
      }
      Row({ space: 6 }) {
        if (['running', 'waiting', 'paused'].includes(run.status)) {
          Button(t('取消', 'Cancel')).height(32).fontSize(13).backgroundColor(surface).fontColor(danger)
            .enabled(!this.busy)
            .onClick(() => {
              this.run(() => workflowAction(this.stream, 'cancel', run.runId), t('已取消工作流', 'Workflow cancelled'));
            })
        }
        if (run.status === 'paused' || run.status === 'waiting') {
          Button(t('恢复', 'Resume')).height(32).fontSize(13).backgroundColor(accentSoft).fontColor(accent)
            .enabled(!this.busy)
            .onClick(() => {
              this.run(() => workflowAction(this.stream, 'resume', run.runId), t('已恢复工作流', 'Workflow resumed'));
            })
        }
      }.width('100%')
    }.width('100%').padding(14).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(t('自动化', 'Automation')).fontSize(24).fontWeight(FontWeight.Bold).fontColor(ink).layoutWeight(1)
        RefreshButton({ loading: this.refreshing, disabled: this.loading || this.busy, tap: () => { this.load(true); } })
      }.width('100%').padding({ right: 56 })
      Row() {
        Button(t('定时任务', 'Scheduled')).layoutWeight(1).height(34).fontSize(14).padding(0).borderRadius(17)
          .backgroundColor(this.tab === 0 ? accent : Color.Transparent).fontColor(this.tab === 0 ? Color.White : ink)
          .onClick(() => { this.switchTab(0); })
        Button(t('工作流', 'Workflows')).layoutWeight(1).height(34).fontSize(14).padding(0).borderRadius(17)
          .backgroundColor(this.tab === 1 ? accent : Color.Transparent).fontColor(this.tab === 1 ? Color.White : ink)
          .onClick(() => { this.switchTab(1); })
      }.width('100%').height(40).padding(3).backgroundColor(surfaceAlt).borderRadius(20)
      if (this.error) {
        Notice({ message: this.error, tone: 'danger' })
      } else if (this.notice) {
        Notice({ message: this.notice, tone: 'info' })
      }
      if (this.loading && !this.refreshing) {
        CenteredLoading()
      } else {
        Scroll() {
          Column({ space: 10 }) {
            if (this.tab === 0) {
              if (!this.creating) {
                Button(t('新建定时任务', 'New scheduled task')).width('100%').height(38).backgroundColor(accent)
                  .fontColor(Color.White).onClick(() => { this.error = ''; this.creating = true; })
              } else {
                this.createForm()
              }
              if (!this.tasks.length) {
                EmptyState({ title: t('暂无定时任务', 'No scheduled tasks'),
                  detail: t('用固定间隔自动运行指令，结果会出现在会话列表。', 'Run prompts on a fixed interval; results show up as threads.') })
              }
              ForEach(this.tasks, (task: ScheduledRow) => {
                this.taskCard(task)
              }, (task: ScheduledRow) => task.id + task.enabled + task.scheduleText + task.lastRunStatus)
            } else {
              if (!this.workflows.length) {
                EmptyState({ title: t('暂无工作流运行', 'No workflow runs'),
                  detail: t('从电脑端触发工作流后，可以在这里查看进度。', 'Start a workflow on your computer to track it here.') })
              }
              ForEach(this.workflows, (run: WorkflowRow) => {
                this.workflowCard(run)
              }, (run: WorkflowRow) => run.runId + run.status + run.detail)
            }
          }.width('100%').padding({ bottom: 30 })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off).enabled(!this.loading)
      }
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 16 }).backgroundColor(bg)
  }
}
