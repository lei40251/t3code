import { util } from '@kit.ArkTS';
import { Group, Project, Thread, Model } from '../T3Client';
import { Choice, Destination, Input, Share, ShellStream } from '../ShellStream';
import { accentSoft, accent as blue, bg, danger, dangerSoft, muted, surface, surfaceAlt, text as ink } from '../Theme';
import { Notice } from '../Notice';

const dispatch = 'orchestration.dispatchCommand';

@Component
export struct Management {
  @Require stream: ShellStream;
  @Require threads: Thread[];
  @Require groups: Group[];
  @Require archived: boolean;
  @Require access: boolean;
  @Require done: (action: string) => void;
  project?: Project;
  reminder: boolean = false;
  defaultModel?: Model;
  @State private title: string = '';
  @State private path: string = '';
  @State private groupName: string = '';
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private page: string = '';
  @State private destinations: Destination[] = [];
  @State private link: string = '';
  @State private share?: Share = undefined;

  aboutToAppear(): void {
    if (this.reminder) this.page = '提醒';
    this.title = this.project?.title ?? this.threads[0]?.title ?? '';
  }

  private confirm(title: string, detail: string, action: () => void): void {
    this.getUIContext().showAlertDialog({ title, message: detail,
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '确认', action } });
  }

  private async perform(tag: string, input: Input, action: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    let completed = 0;
    try {
      const count = tag === dispatch ? this.threads.length : 1;
      for (let i = 0; i < count; i++) {
        if ((input.type === 'thread.pin' && this.threads[i].pinnedAt) ||
          (input.type === 'thread.unpin' && !this.threads[i].pinnedAt)) continue;
        if (tag === dispatch || tag === 'projects.mutate') {
          input.commandId = util.generateRandomUUID();
        }
        if (tag === dispatch && input.type !== 'thread.fork') {
          input.threadId = this.threads[i].id;
          if (input.type === 'thread.group.set') {
            input.expectedGroup = this.threads[i].group ?? null;
          }
        }
        const result = await this.stream.call(tag, input);
        completed++;
        if (tag === 'guestShare.create' && result.share && result.url) {
          this.link = result.url;
          this.share = { threadId: this.threads[0].id, shareId: result.share.id, expiresAt: result.share.expiresAt };
          return;
        }
      }
      this.done(action);
    } catch (e) {
      this.error = (completed ? '已完成 ' + completed + ' 项。' : '') + (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private action(name: string): void {
    this.perform(dispatch, { type: 'thread.' + name }, name);
  }

  private changeProject(input: Input): void {
    input.projectId = this.project?.id ?? util.generateRandomUUID();
    this.perform('projects.mutate', input, input.type ?? '');
  }

  private async details(page: string): Promise<void> {
    this.busy = true;
    this.error = '';
    const threadId = this.threads[0].id;
    try {
      if (page === '分享') {
        const data = await this.stream.call('orchestration.getThreadProjection', { threadId, fields: [] });
        const share = data.thread?.guestShare;
        this.share = share && Date.parse(share.expiresAt) > Date.now() ?
          { threadId, shareId: share.id, expiresAt: share.expiresAt } : undefined;
      } else {
        const data = await this.stream.call('threadHandoff.options', { threadId });
        this.destinations = data.options ?? [];
      }
      this.page = page;
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private move(target: Destination, choice?: Choice): void {
    this.confirm('交接到 ' + target.label + '？', (choice ? choice.workspaceRoot + '\n' : '') +
      '当前电脑上的任务将结束，目标电脑将接收会话上下文并接手工作。', () =>
      this.perform('threadHandoff.start', { threadId: this.threads[0].id,
        environmentId: target.environmentId, projectId: choice?.id ?? target.projectId ?? undefined }, 'handoff'));
  }

  private heading(): string {
    if (this.page) {
      return this.page;
    }
    if (this.threads.length === 0) {
      return this.project ? '管理项目' : '添加项目';
    }
    return this.threads.length === 1 ? this.threads[0].title : '批量操作 · ' + this.threads.length;
  }

  private subheading(): string {
    if (this.page === '分享') {
      return '访客链接';
    }
    if (this.page === '交接') {
      return '选择接收的电脑';
    }
    if (this.page === '提醒') {
      return '选择提醒时间';
    }
    if (this.page === '分组') {
      return '整理会话';
    }
    if (this.threads.length === 0) {
      return this.project ? this.project.workspaceRoot : '填写项目名称和电脑上的目录';
    }
    return this.threads.length === 1 ? '管理会话' : '同时管理 ' + this.threads.length + ' 个会话';
  }

  @Builder
  projectForm() {
    Column({ space: 10 }) {
      TextInput({ text: this.title, placeholder: '项目名称' }).height(44).fontColor(ink).backgroundColor(surface)
        .onChange((v: string) => { this.title = v; })
      if (this.project) {
        Text(this.project.workspaceRoot).fontSize(13).fontColor(muted).width('100%').wordBreak(WordBreak.BREAK_ALL)
        Button('保存名称').width('100%').height(42).fontSize(15).borderRadius(14).fontColor(Color.White)
          .backgroundColor(blue).enabled(!!this.title.trim() && !this.busy)
          .onClick(() => this.changeProject({ type: 'project.update', title: this.title.trim() }))
        Row({ space: 10 }) {
          Button(this.project.pinnedAt ? '取消置顶' : '置顶项目').layoutWeight(1).height(42).fontSize(14).borderRadius(14)
            .fontColor(blue).backgroundColor(surface).enabled(!this.busy)
            .onClick(() => this.changeProject({ type: 'project.update', pinned: !this.project?.pinnedAt }))
          Button(this.project.archivedAt ? '恢复项目' : '归档项目').layoutWeight(1).height(42).fontSize(14).borderRadius(14)
            .fontColor(blue).backgroundColor(surface).enabled(!this.busy)
            .onClick(() => this.changeProject({ type: 'project.update', archived: !this.project?.archivedAt }))
        }.width('100%')
        Button('移除空项目').width('100%').height(42).fontSize(15).borderRadius(14).fontColor(danger)
          .backgroundColor(dangerSoft).enabled(!this.busy)
          .onClick(() => this.confirm('移除项目？', '仅移除没有会话的项目，保留电脑上的文件。', () =>
            this.changeProject({ type: 'project.delete' })))
      } else {
        TextInput({ text: this.path, placeholder: '电脑上的已有目录（绝对路径）' }).height(44).fontColor(ink)
          .backgroundColor(surface)
          .onChange((v: string) => { this.path = v; })
        Text('使用当前服务器最近会话的模型，不会创建或修改目录。').fontSize(13).fontColor(muted)
        Button('添加项目').width('100%').height(42).fontSize(15).borderRadius(14).fontColor(Color.White)
          .backgroundColor(blue).enabled(!!this.title.trim() && !!this.path.trim() && !this.busy)
          .onClick(() => this.changeProject({ type: 'project.create', title: this.title.trim(),
            workspaceRoot: this.path.trim(), defaultModelSelection: this.defaultModel }))
      }
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  sharing() {
    Column({ space: 10 }) {
      if (this.share) {
        Text('访客链接有效至 ' + new Date(this.share.expiresAt ?? '').toLocaleString()).fontSize(13).fontColor(muted)
        if (this.link) {
          Text('仅向受信任的人提供此链接。').fontSize(13).fontColor(muted)
          Text(this.link).fontSize(14).fontColor(blue).wordBreak(WordBreak.BREAK_ALL).width('100%')
            .padding(12).borderRadius(14).backgroundColor(surface).copyOption(CopyOptions.LocalDevice)
        }
        Button('关闭分享').width('100%').height(42).fontSize(15).borderRadius(14).fontColor(danger)
          .backgroundColor(dangerSoft).enabled(!this.busy)
          .onClick(() => this.confirm('关闭访客分享？', '此链接将失效，访客无法继续访问。', () =>
            this.perform(dispatch, { type: 'thread.guest-share.close', shareId: this.share?.shareId }, 'close')))
      } else if (this.access) {
        Text('需要电脑已开启 T3 Connect 隧道。访客可以查看此会话并提交消息。').fontSize(13).lineHeight(19).fontColor(muted)
        Button('创建访客链接').width('100%').height(42).fontSize(15).borderRadius(14).fontColor(Color.White)
          .backgroundColor(blue).enabled(!this.busy)
          .onClick(() => this.confirm('允许访客查看会话？', '请先确认会话内容适合分享。链接仅在创建后显示一次。', () =>
            this.perform('guestShare.create', { threadId: this.threads[0].id }, 'share')))
      } else {
        Text('请重新配对并开启设备管理权限以创建访客链接。').fontSize(13).fontColor(muted)
      }
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  handoff() {
    Column({ space: 10 }) {
      if (!this.destinations.length) {
        Text('没有可用的交接目标，请先在电脑端关联其他环境。').fontSize(13).fontColor(muted)
      }
      ForEach(this.destinations, (d: Destination) => {
        Column({ space: 8 }) {
          Text(d.label).fontSize(15).fontWeight(FontWeight.Bold).fontColor(ink)
          if (d.projectSelectionRequired && d.projectChoices?.length) {
            ForEach(d.projectChoices, (p: Choice) => {
              Button(p.title).width('100%').height(40).fontSize(14).borderRadius(14).fontColor(blue)
                .backgroundColor(surface).enabled(!this.busy).onClick(() => this.move(d, p))
            })
          } else if (d.reason || d.projectSelectionRequired) {
            Text(d.reason ?? '没有可选项目').fontSize(13).fontColor(muted)
          } else {
            Button('交接至此电脑').width('100%').height(40).fontSize(14).borderRadius(14).fontColor(blue)
              .backgroundColor(surface).enabled(!this.busy).onClick(() => this.move(d))
          }
        }.width('100%').padding(12).borderRadius(14).backgroundColor(surface)
      })
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  single(t: Thread) {
    Row({ space: 8 }) {
      TextInput({ text: this.title, placeholder: '会话名称' }).layoutWeight(1).height(42).fontColor(ink)
        .backgroundColor(surface).onChange((v: string) => { this.title = v; })
      Button('改名').height(42).fontSize(14).borderRadius(14).fontColor(Color.White).backgroundColor(blue)
        .enabled(!!this.title.trim() && !this.busy)
        .onClick(() => this.perform(dispatch, { type: 'thread.metadata.update', title: this.title.trim() }, 'rename'))
    }.width('100%')
    Row({ space: 8 }) {
      Button(t.pinnedAt ? '取消置顶' : '置顶').layoutWeight(1).height(40).fontSize(14).borderRadius(14)
        .fontColor(blue).backgroundColor(surface).enabled(!this.busy)
        .onClick(() => this.action(t.pinnedAt ? 'unpin' : 'pin'))
      Button('分叉').layoutWeight(1).height(40).fontSize(14).borderRadius(14)
        .fontColor(blue).backgroundColor(surface).enabled(!this.busy)
        .onClick(() => this.perform(dispatch, { type: 'thread.fork',
          sourceThreadId: t.id, targetThreadId: util.generateRandomUUID(), sourcePoint: { type: 'latest_stable' },
          createdBy: 'user', creationSource: 'mobile', title: t.title + ' · 分叉' }, 'fork'))
    }.width('100%')
    Row({ space: 8 }) {
      Button('访客分享').layoutWeight(1).height(40).fontSize(14).borderRadius(14)
        .fontColor(blue).backgroundColor(surface).enabled(!this.busy).onClick(() => this.details('分享'))
      if (t.handoff?.state === 'pending' || t.handoff?.state === 'failed') {
        Button(t.handoff.state === 'pending' ? '取消交接' : '清除失败记录').layoutWeight(1).height(40).fontSize(14)
          .borderRadius(14).fontColor(blue).backgroundColor(surface).enabled(!this.busy)
          .onClick(() => this.confirm('结束此次交接？', t.handoff?.label ?? '', () =>
            this.perform('threadHandoff.cancel', { threadId: t.id, handoffId: t.handoff?.handoffId }, 'cancel')))
      } else {
        Button('交接任务').layoutWeight(1).height(40).fontSize(14).borderRadius(14)
          .fontColor(blue).backgroundColor(surface).enabled(!this.busy).onClick(() => this.details('交接'))
      }
    }.width('100%')
  }

  @Builder
  threadForm() {
    Column({ space: 10 }) {
      if (!this.archived) {
        if (this.threads.length === 1) {
          this.single(this.threads[0])
        } else {
          Row({ space: 8 }) {
            Button('全部置顶').layoutWeight(1).height(40).fontSize(14).borderRadius(14).fontColor(blue).backgroundColor(surface)
              .enabled(!this.busy && this.threads.some((item: Thread) => !item.pinnedAt)).onClick(() => this.action('pin'))
            Button('取消置顶').layoutWeight(1).height(40).fontSize(14).borderRadius(14).fontColor(blue).backgroundColor(surface)
              .enabled(!this.busy && this.threads.some((item: Thread) => !!item.pinnedAt)).onClick(() => this.action('unpin'))
          }.width('100%')
        }
        Row({ space: 8 }) {
          Button('标为已读').layoutWeight(1).height(40).fontSize(14).borderRadius(14).fontColor(blue).backgroundColor(surface)
            .enabled(!this.busy).onClick(() => this.perform(dispatch, {
              type: 'thread.visit', visitedAt: new Date().toISOString() }, 'visit'))
          Button('标为未读').layoutWeight(1).height(40).fontSize(14).borderRadius(14).fontColor(blue).backgroundColor(surface)
            .enabled(!this.busy && this.threads.every((t: Thread) => !!t.latestRunCompletedAt || !!t.lastResultAt))
            .onClick(() => this.action('mark-unread'))
        }.width('100%')
        Row({ space: 8 }) {
          Button('稍后提醒').layoutWeight(1).height(40).fontSize(14).borderRadius(14).fontColor(blue).backgroundColor(surface)
            .enabled(!this.busy).onClick(() => { this.page = '提醒'; })
          Button('分组').layoutWeight(1).height(40).fontSize(14).borderRadius(14).fontColor(blue).backgroundColor(surface)
            .enabled(!this.busy).onClick(() => { this.page = '分组'; })
        }.width('100%')
      }
      Button(this.archived ? '恢复会话' : '归档会话').width('100%').height(42).fontSize(15).borderRadius(14)
        .fontColor(blue).backgroundColor(accentSoft).enabled(!this.busy)
        .onClick(() => this.action(this.archived ? 'unarchive' : 'archive'))
      Button('删除会话').width('100%').height(42).fontSize(15).borderRadius(14)
        .fontColor(danger).backgroundColor(dangerSoft).enabled(!this.busy)
        .onClick(() => this.confirm('永久删除 ' + this.threads.length + ' 个会话？',
          '将删除电脑上的会话记录，无法撤销。', () => this.action('delete')))
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  @Builder
  snoozeForm() {
    Column({ space: 8 }) {
      ForEach([0.5, 1, 4, 24], (hours: number) => {
        Button((hours < 1 ? '30 分钟' : hours === 24 ? '1 天' : hours + ' 小时') + '后').height(42)
          .width('100%').fontSize(15).borderRadius(14).fontColor(blue).backgroundColor(surface)
          .enabled(!this.busy).onClick(() => this.perform(dispatch,
            { type: 'thread.snooze', snoozedUntil: new Date(Date.now() + hours * 3600000).toISOString() }, 'snooze'))
      })
      Button('取消提醒').height(42).width('100%').fontSize(15).borderRadius(14).fontColor(danger)
        .backgroundColor(dangerSoft).enabled(!this.busy)
        .onClick(() => this.perform(dispatch, { type: 'thread.unsnooze', reason: 'user' }, 'unsnooze'))
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt)
  }

  @Builder
  groupForm() {
    Column({ space: 10 }) {
      Text('在电脑端「设置 → 实验室」开启会话分组后可用。').fontSize(13).fontColor(muted)
      TextInput({ text: this.groupName, placeholder: '新分组名称' }).maxLength(80).height(42)
        .fontColor(ink).backgroundColor(surface).onChange((v: string) => { this.groupName = v; })
      Button('新建并加入').height(42).width('100%').fontSize(15).borderRadius(14).fontColor(Color.White)
        .backgroundColor(blue).enabled(!!this.groupName.trim() && !this.busy)
        .onClick(() => this.perform(dispatch,
          { type: 'thread.group.set', group: { id: util.generateRandomUUID(), name: this.groupName.trim() } }, 'group'))
      ForEach(this.groups, (g: Group) => {
        Button(g.name).height(42).width('100%').fontSize(15).borderRadius(14).fontColor(blue)
          .backgroundColor(surface).enabled(!this.busy)
          .onClick(() => this.perform(dispatch, { type: 'thread.group.set', group: g }, 'group'))
      })
      Button('移出分组').height(42).width('100%').fontSize(15).borderRadius(14).fontColor(danger)
        .backgroundColor(dangerSoft).enabled(!this.busy)
        .onClick(() => this.perform(dispatch, { type: 'thread.group.set', group: null }, 'group'))
    }.width('100%').padding(12).borderRadius(18).backgroundColor(surfaceAlt).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 10 }) {
      Column({ space: 4 }) {
        Text(this.heading()).fontSize(22).fontWeight(FontWeight.Bold).fontColor(ink).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subheading()).fontSize(13).fontColor(muted).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ right: 40 })
      if (this.error) {
        Notice({ message: this.error, tone: 'danger' })
      }
      if (this.busy) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color(blue)
          Text('正在处理…').fontSize(13).fontColor(muted)
        }.width('100%').justifyContent(FlexAlign.Center)
      }
      Scroll() {
        Column({ space: 12 }) {
          if (!this.threads.length) {
            if (this.page === '分享') {
              this.sharing()
            } else if (this.page === '交接') {
              this.handoff()
            } else {
              this.projectForm()
            }
          } else if (this.page === '分享') {
            this.sharing()
          } else if (this.page === '交接') {
            this.handoff()
          } else if (this.page === '提醒') {
            this.snoozeForm()
          } else if (this.page === '分组') {
            this.groupForm()
          } else {
            this.threadForm()
          }
          if (this.page) {
            Button('返回').height(40).width('100%').fontSize(14).borderRadius(14).fontColor(blue)
              .backgroundColor(accentSoft).onClick(() => { this.page = ''; })
          }
        }.width('100%').padding({ bottom: 24 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .padding({ left: 20, right: 20, top: 46 }).backgroundColor(bg)
  }
}
