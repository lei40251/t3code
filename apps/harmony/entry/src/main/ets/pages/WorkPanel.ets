import { activityBody, activityTitle, Agent, canStopAgent, Item, QueueEntry, Task, Work } from '../Activity';
import { Action, ThreadStream } from '../ThreadStream';
import { Markdown } from '../Markdown';
import { accentSoft, accent as blue, bg, danger, muted, surface, surfaceAlt, text as ink } from '../Theme';

function label(status: string): string {
  const names: Record<string, string> = { 'completed': '已完成', 'running': '运行中', 'pending': '等待中',
    'failed': '失败', 'waiting': '等待中', 'interrupted': '已中断', 'cancelled': '已取消', 'idle': '空闲',
    'in_progress': '进行中', 'stopped': '已停止', 'closed': '已关闭' };
  return names[status] ?? status;
}

@Component
struct ToolRow {
  @Require item: Item;
  @Require stream: ThreadStream;
  @Require implement: (item: Item) => void;
  @Require @Prop locked: boolean;
  @State private expanded: boolean = false;
  @State private body: string = '';

  private async toggle(): Promise<void> {
    this.expanded = !this.expanded;
    if (!this.expanded || this.item.markdown) {
      return;
    }
    this.body = activityBody(this.item);
    if (this.item.outputOmitted) {
      this.body += '\n正在读取输出…';
      try {
        const full = await this.stream.detail(this.item.id);
        this.body = full ? activityBody(full) : '输出不可用';
      } catch {
        this.body = activityBody(this.item) + '\n读取失败，收起后可重试';
      }
    }
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text((this.expanded ? '⌄ ' : '› ') + activityTitle(this.item)).layoutWeight(1)
          .fontSize(15).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(label(this.item.status)).fontSize(13).fontColor(this.item.status === 'failed' ? danger : muted)
      }.width('100%').onClick(() => this.toggle())
      if (this.expanded) {
        if (this.item.markdown) {
          Markdown({ source: this.item.markdown })
          if (!this.item.streaming && this.item.planId && !this.locked) {
            Button('按此计划起草指令').onClick(() => this.implement(this.item))
          }
        } else {
          Text(this.body || '无更多详情').fontSize(13).fontFamily('monospace')
            .copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_ALL)
        }
      }
    }.padding(14).alignItems(HorizontalAlign.Start).width('100%').backgroundColor(surfaceAlt).borderRadius(18)
  }
}

@Component
export struct WorkPanel {
  @Require stream: ThreadStream;
  @Require @Prop work: Work;
  @Require @Prop queue: QueueEntry[];
  @Require @Prop active: string;
  @Require @Prop locked: boolean;
  @Require act: (action: Action) => void;
  @Require implement: (item: Item) => void;
  @Require child: (id: string, title: string) => void;
  @State private editing: string = '';
  @State private text: string = '';

  private stop(action: Action, detail: string): void {
    this.getUIContext().showAlertDialog({ title: '停止任务？', message: detail,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '停止', action: () => this.act(action) } });
  }

  @Builder
  control(name: string, run: () => void) {
    Button(name).height(32).fontSize(13).fontColor(blue).backgroundColor(accentSoft)
      .padding({ left: 11, right: 11 }).onClick(run)
  }

  @Builder
  queued(q: QueueEntry, i: number) {
    Column({ space: 10 }) {
      if (this.editing === q.id) {
        TextArea({ text: this.text }).onChange((value: string) => { this.text = value; })
        Row({ space: 8 }) {
          this.control('取消编辑', () => { this.editing = ''; })
          Button('保存').enabled(!this.locked && !!this.text.trim()).onClick(() => {
            this.act({ type: 'queued-run.edit', runId: q.id, text: this.text.trim() })
            this.editing = ''
          })
        }
      } else {
        Text((i + 1) + '. ' + (q.text || '附件消息')).fontSize(15).maxLines(5)
        if (!this.locked) {
          Flex({ wrap: FlexWrap.Wrap }) {
            this.control('编辑', () => { this.text = q.text; this.editing = q.id; })
            if (i > 0) {
              this.control('上移', () => this.act({ type: 'queued-run.reorder', runId: q.id, beforeRunId: this.queue[i - 1].id }))
            }
            if (this.active) {
              this.control('立即追加', () => this.act({ type: 'queued-message.promote-to-steer',
                queuedRunId: q.id, targetRunId: this.active }))
            } else {
              this.control('开始', () => this.act({ type: 'queued-run.start', runId: q.id }))
            }
            this.control('移除', () => this.act({ type: 'queued-run.cancel', runId: q.id }))
          }
        }
      }
    }.width('100%').padding(14).backgroundColor(surfaceAlt).borderRadius(18).alignItems(HorizontalAlign.Start)
  }

  @Builder
  agent(a: Agent) {
    Column({ space: 8 }) {
      Text((a.title || '子代理') + ' · ' + label(a.status)).fontSize(15)
      Row({ space: 8 }) {
        if (a.childThreadId) {
          this.control('查看会话与审批', () => this.child(a.childThreadId!, a.title || '子代理'))
        }
        if (!this.locked && canStopAgent(a)) {
          this.control('停止子代理', () => this.stop({ type: 'subagent.stop', runId: a.runId,
            subagentId: a.id }, '只停止此子代理。'))
        }
      }
    }.padding(12).width('100%').backgroundColor(surfaceAlt).borderRadius(18).alignItems(HorizontalAlign.Start)
  }

  @Builder
  task(t: Task) {
    Column({ space: 8 }) {
      Text(t.description || t.kind).fontSize(15)
      Row({ space: 8 }) {
        if (t.childThreadId) {
          this.control('查看子会话', () => this.child(t.childThreadId!, t.description ?? '子会话'))
        }
        if (!this.locked && t.runId) {
          this.control('停止本轮', () => this.stop({ type: 'run.interrupt', runId: t.runId },
            '这会中断该轮及其后台任务。'))
        }
      }
    }.padding(12).width('100%').backgroundColor(surfaceAlt).borderRadius(18).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      Text('活动').fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink).width('100%')
      List({ space: 10 }) {
      if (this.queue.length) {
        ListItem() {
          Row({ space: 10 }) {
            Text('消息队列 · ' + this.queue.length).fontWeight(FontWeight.Bold)
            if (!this.locked && this.queue.some((q: QueueEntry) => q.held)) {
              this.control('继续队列', () => this.act({ type: 'queue.resume' }))
            }
          }
        }
        ForEach(this.queue, (q: QueueEntry, i: number) => {
          ListItem() { this.queued(q, i) }
        }, (q: QueueEntry, i: number) => JSON.stringify([q.id, q.text, i, q.held]))
      }
      if (this.work.tasks.length) {
        ListItem() { Text('后台任务').fontWeight(FontWeight.Bold) }
        ForEach(this.work.tasks, (t: Task) => {
          ListItem() { this.task(t) }
        }, (t: Task) => t.taskId + ':' + (t.runId ?? ''))
      }
      if (this.work.agents.length) {
        ListItem() { Text('子代理').fontWeight(FontWeight.Bold) }
        ForEach(this.work.agents, (a: Agent) => {
          ListItem() { this.agent(a) }
        }, (a: Agent) => JSON.stringify([a.id, a.status, a.childThreadId, a.title]))
      }
      ListItem() {
        Text(this.work.items.length ? '工具与计划 · 最新在前' : '暂无工具调用').fontWeight(FontWeight.Bold)
      }
      ForEach(this.work.items, (item: Item) => {
        ListItem() {
          ToolRow({ item, stream: this.stream, locked: this.locked || !!this.active, implement: this.implement })
        }
      }, (item: Item) => JSON.stringify([item.id, item.updatedAt, item.status]))
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 18, bottom: 20 }).backgroundColor(bg)
  }
}
