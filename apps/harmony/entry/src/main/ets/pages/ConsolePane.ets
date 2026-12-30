import type { Terminal } from '@xterm/headless';
import { createTerminal } from '../TerminalRuntime';
import { ThreadStream } from '../ThreadStream';
import { TerminalEvent } from '../WorkspaceTypes';
import { accent as blue, danger, dangerSoft, surface } from '../Theme';

@Component
export struct ConsolePane {
  @Require stream: ThreadStream;
  @Require terminalId: string;
  @State private phase: string = 'idle';
  @State private error: string = '';
  @State private output: string = '';
  @State private input: string = '';
  @State private writing: boolean = false;
  @State private following: boolean = true;
  private disposed: boolean = false;
  private columns: number = 38;
  private term?: Terminal;
  private pid?: number;
  private viewport: Scroller = new Scroller();
  private paint: number = -1;
  private scroll: number = -1;
  private timeout: number = -1;

  aboutToDisappear(): void {
    this.disposed = true;
    this.stream.detachTerminal();
    clearTimeout(this.timeout);
    clearTimeout(this.paint);
    clearTimeout(this.scroll);
    this.term?.dispose();
    this.term = undefined;
  }

  private async start(): Promise<void> {
    this.error = '';
    this.phase = 'starting';
    this.following = true;
    this.pid = undefined;
    this.term?.dispose();
    try {
      const cols = this.columns;
      const terminal = await createTerminal(cols);
      if (this.disposed) {
        terminal.dispose();
        return;
      }
      this.term = terminal;
      this.timeout = setTimeout(() => {
        this.stream.detachTerminal();
        this.phase = 'idle';
        this.error = '终端连接超时，请重试。';
      }, 15000);
      this.stream.attachTerminal(this.terminalId, cols, (event: TerminalEvent) => this.receive(event));
    } catch (e) {
      console.error('Terminal initialization: ' + (e as Error).message);
      this.phase = 'idle';
      this.error = '终端初始化失败。';
    }
  }

  private receive(event: TerminalEvent): void {
    if (event.snapshot) {
      clearTimeout(this.timeout);
      const info = event.snapshot;
      this.pid = info.supportsConditionalWrites && info.pid ? info.pid : undefined;
      this.phase = info.status;
      this.output = '';
      this.term?.reset();
      this.append(info.history);
    } else if (event.type === 'output' && event.data) {
      this.append(event.data);
    } else if (event.type === 'cleared') {
      this.term?.clear();
      this.renderBuffer();
    } else if (event.type === 'error' || event.type === 'exited' || event.type === 'closed') {
      clearTimeout(this.timeout);
      this.phase = 'idle';
      if (event.type === 'error') {
        this.error = event.message ?? '终端连接出错';
      } else if (event.type === 'exited') {
        this.error = '进程已退出，退出码 ' + (event.exitCode ?? '未知');
      }
    }
  }

  private append(data: string): void {
    const terminal = this.term;
    terminal?.write(data, () => {
      if (terminal === this.term && this.paint === -1) {
        this.paint = setTimeout(() => {
          this.paint = -1;
          this.renderBuffer();
        }, 60);
      }
    });
  }

  private renderBuffer(): void {
    const buffer = this.term?.buffer.active;
    if (!buffer) {
      return;
    }
    const lines: string[] = [];
    for (let i = 0; i < buffer.length; i++) {
      lines.push(buffer.getLine(i)?.translateToString(true) ?? '');
    }
    this.output = lines.join('\n').trimEnd();
    if (this.following) {
      clearTimeout(this.scroll);
      this.scroll = setTimeout((): void => { this.viewport.scrollEdge(Edge.Bottom); }, 20);
    }
  }

  private async send(data: string, clear: boolean = false): Promise<void> {
    if (this.phase !== 'running' || this.writing) {
      return;
    }
    this.writing = true;
    this.error = '';
    this.following = true;
    try {
      await this.stream.writeTerminal(this.terminalId, data, this.pid);
      if (clear) {
        this.input = '';
      }
    } catch {
      this.error = '未确认终端写入结果，请核对输出后再操作。';
    } finally {
      this.writing = false;
    }
  }

  private async stop(): Promise<void> {
    this.phase = 'closing';
    try {
      await this.stream.closeTerminal(this.terminalId);
      this.stream.detachTerminal();
      this.phase = 'idle';
      this.input = '';
    } catch {
      this.error = '未确认是否关闭，请重新连接核对。';
      this.phase = 'idle';
    }
  }

  @Builder
  keyButton(label: string, data: string) {
    Button(label).height(32).fontSize(13).padding({ left: 11, right: 11 })
      .backgroundColor('#314154').onClick(() => this.send(data))
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(this.phase === 'running' ? '收起后继续运行' : this.phase === 'idle' ? '远程终端' : '连接处理中…')
          .fontSize(14).fontColor(surface).layoutWeight(1)
        if (this.phase === 'running') {
          Button('关闭终端').height(34).fontSize(14).fontColor(danger).backgroundColor(dangerSoft)
            .onClick(() => this.getUIContext().showAlertDialog({
              title: '关闭此终端？', message: '此终端中正在运行的进程也会结束。',
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '关闭', action: () => { this.stop(); } }
            }))
        } else if (this.phase === 'idle') {
          Button('启动终端').height(36).fontSize(14).backgroundColor(blue).onClick(() => this.start())
        }
      }.width('100%')
      if (this.error) {
        Text(this.error).fontColor(danger).fontSize(14)
      }
      Column({ space: 8 }) {
        Scroll(this.viewport) {
          Text(this.output || (this.phase === 'idle' ? '在电脑端会话目录中启动命令行。' : '正在等待输出…'))
            .fontFamily('monospace').fontSize(13).fontColor('#D7E6F6').lineHeight(19)
            .width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
        }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
        .onAreaChange((_previous: Area, area: Area) => {
          this.columns = Math.max(24, Math.min(160, Math.floor(Number(area.width) / 8)));
        })
        .onScrollFrameBegin((offset: number) => {
          if (offset < 0) {
            this.following = false;
          }
          return { offsetRemain: offset };
        }).onReachEnd(() => { this.following = true; })
        if (this.phase === 'running') {
          Scroll() {
            Row({ space: 6 }) {
              this.keyButton('Ctrl+C', '\x03')
              this.keyButton('Tab', '\t')
              this.keyButton('Esc', '\x1b')
              this.keyButton('↑', '\x1b[A')
              this.keyButton('↓', '\x1b[B')
              this.keyButton('←', '\x1b[D')
              this.keyButton('→', '\x1b[C')
              this.keyButton('退格', '\x7f')
              this.keyButton('Ctrl+L', '\x0c')
              this.keyButton('Ctrl+D', '\x04')
            }.enabled(!this.writing)
          }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start).scrollBar(BarState.Off)
        }
      }.layoutWeight(1).width('100%').backgroundColor('#111C2B').borderRadius(18).padding(12)
      if (this.phase === 'running') {
        Row({ space: 8 }) {
          TextInput({ text: this.input, placeholder: '输入命令或按回车' }).layoutWeight(1)
            .fontFamily('monospace').enterKeyType(EnterKeyType.Send).enabled(!this.writing)
            .onChange((text: string) => { this.input = text; })
            .onSubmit(() => this.send(this.input + '\r', true))
          Button('回车').backgroundColor(blue).enabled(!this.writing).onClick(() => this.send(this.input + '\r', true))
        }.width('100%')
      }
    }.width('100%').height('100%')
  }
}
