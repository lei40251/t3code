import { Prompt, Question } from '../Activity';
import { Action } from '../ThreadStream';
import { accent, accentSoft, accentSoftStrong, danger, muted, surface, surfaceAlt, text as ink } from '../Theme';

@Component
export struct QuestionCard {
  @Require prompt: Prompt;
  @Require @Prop locked: boolean;
  @Require reply: (action: Action) => void;
  @State private choices: string[][] = [];
  @State private custom: string[] = [];
  @State private error: string = '';

  aboutToAppear(): void {
    this.choices = this.prompt.questions.map((): string[] => []);
    this.custom = this.prompt.questions.map((q: Question) => q.initialAnswer ?? '');
  }

  private select(i: number, q: Question, option: string): void {
    const old = this.choices[i];
    this.custom[i] = '';
    this.choices[i] = old.includes(option) ? old.filter((x: string) => x !== option) :
      q.multiSelect ? old.concat(option) : [option];
    this.error = '';
  }

  private submit(): void {
    const answers: Record<string, string | string[]> = {};
    for (let i = 0; i < this.prompt.questions.length; i++) {
      const q = this.prompt.questions[i];
      const text = this.custom[i].trim();
      const selected = this.choices[i];
      if (q.id === '__proto__') {
        this.error = '此问题需要在电脑端回答。';
        return;
      }
      if (q.multiSelect && q.minSelections && (selected.length || q.required) &&
        selected.length < q.minSelections) {
        this.error = q.header + '：至少选择 ' + q.minSelections + ' 项';
        return;
      }
      if (text && q.allowCustomAnswer !== false) {
        answers[q.id] = text;
      } else if (selected.length) {
        answers[q.id] = q.multiSelect ? selected : selected[0];
      } else if (q.multiSelect && !q.required) {
        answers[q.id] = [];
      } else if (q.required !== false) {
        this.error = '请回答「' + q.header + '」';
        return;
      }
    }
    this.reply({ type: 'runtime-request.respond', requestId: this.prompt.requestId, answers });
  }

  @Builder
  question(q: Question, i: number) {
    Text(q.question + (q.multiSelect ? '（多选）' : '')).fontSize(16).fontWeight(FontWeight.Bold)
      .fontColor(ink).width('100%')
    ForEach(q.options.map((o) => o.label), (label: string, j: number) => {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(label).fontSize(15).fontColor(ink)
          if (q.options[j].description && q.options[j].description !== label) {
            Text(q.options[j].description).fontSize(13).fontColor(muted)
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.choices[i]?.includes(q.options[j].value ?? label)) {
          Text('✓').fontSize(16).fontWeight(FontWeight.Bold).fontColor(accent)
        }
      }.alignItems(VerticalAlign.Top).width('100%').padding(12).borderRadius(14)
      .backgroundColor(this.choices[i]?.includes(q.options[j].value ?? label) ? accentSoftStrong : surface)
      .onClick(() => this.select(i, q, q.options[j].value ?? label))
    })
    if (q.allowCustomAnswer !== false) {
      TextArea({ text: this.custom[i], placeholder: '输入回答' }).constraintSize({ maxHeight: 100 })
        .backgroundColor(surface).enabled(!this.locked)
        .onChange((v: string) => {
          this.custom[i] = v;
          if (v) {
            this.choices[i] = [];
          }
        })
    }
  }

  build() {
    Column({ space: 10 }) {
      Text('需要你回答').fontSize(12).fontWeight(FontWeight.Medium).fontColor(muted).width('100%')
      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.prompt.questions, (q: Question, i: number) => {
            this.question(q, i)
          }, (q: Question) => q.id)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.constraintSize({ maxHeight: 230 }).scrollBar(BarState.Off)
      if (this.error) {
        Text(this.error).fontColor(danger).fontSize(13)
      }
      Button('提交回答').height(38).width('100%').borderRadius(14).backgroundColor(accent).fontColor(Color.White)
        .enabled(!this.locked).onClick(() => this.submit())
    }.width('100%').padding(14).backgroundColor(surfaceAlt).borderRadius(20).enabled(!this.locked)
  }
}
