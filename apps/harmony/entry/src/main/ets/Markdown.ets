import { t } from './Appearance';
import { accent, bg, codeBg, codeInlineText, codeText, muted, quoteBg, surfaceAlt, tableHead, tableRow, text } from './Theme';
import { webview } from '@kit.ArkWeb';

interface Piece {
  text: string;
  color: ResourceColor;
  bold: boolean;
  mono: boolean;
  italic: boolean;
  link: string;
}

interface Block {
  kind: string;
  label: string;
  pieces: Piece[];
  rows?: string[][];
}

export function quoteMenu(content: () => string, quote?: (value: string) => void): EditMenuOptions {
  const id = TextMenuItemId.of('t3-quote');
  return {
    onCreateMenu: (items: TextMenuItem[]): TextMenuItem[] => {
      if (quote) items.unshift({ id, content: t('引用', 'Quote') });
      return items;
    },
    onMenuItemClick: (item: TextMenuItem, range: TextRange): boolean => {
      if (!item.id.equals(id) || !quote) return false;
      const start = range.start ?? -1;
      const end = range.end ?? -1;
      if (start >= 0 && end > start) quote(content().slice(start, end));
      return true;
    }
  };
}

function cells(line: string): string[] {
  return line.trim().replace(/^\||\|$/g, '').split('|')
    .map((cell: string) => cell.trim().replace(/\x60([^\x60]+)\x60/g, '$1').replace(/\*\*([^*]+)\*\*/g, '$1'));
}

function tokens(text: string, code: boolean): Piece[] {
  const parts: Piece[] = [];
  const pattern = code ?
    /("[^"\n]*"|'[^'\n]*'|\x60[^\x60\n]*\x60|\/\/[^\n]*|#[^\n]*|\/\*[\s\S]*?\*\/|\b(?:const|let|var|class|interface|function|def|fn|return|import|from|export|if|else|for|while|in|of|new|async|await|try|catch|throw|public|private|static|void|int|string|number|boolean|true|false|null|None|True|False|self|this|type|struct|package|func|yield|break|continue)\b|\b\d+(?:\.\d+)?\b)/g :
    /(\*\*[^*\n]+\*\*|\x60[^\x60\n]+\x60|\*[^*\n]+\*|\[[^\]\n]+\]\([^)\s]+\))/g;
  const chunks = text.split(pattern);
  for (let i = 0; i < chunks.length; i++) {
    const raw = chunks[i];
    if (!raw) {
      continue;
    }
    const match = i % 2 === 1;
    let value = raw;
    let color: ResourceColor = code ? codeText : text;
    let bold = false;
    let mono = code;
    let italic = false;
    let link = '';
    if (match && code) {
      color = /^[#/]/.test(raw) ? '#93ABBC' : /^['"\x60]/.test(raw) ? '#94E5C3' :
        /^\d/.test(raw) ? '#FEC987' : '#CCB6FF';
    } else if (match) {
      bold = raw.startsWith('**');
      mono = raw.startsWith('\x60');
      italic = !bold && raw.startsWith('*');
      if (raw.startsWith('[')) {
        const close = raw.indexOf('](');
        value = raw.slice(1, close > 0 ? close : -1);
        link = raw.endsWith(')') ? raw.slice(close + 2, -1) : '';
      } else {
        value = bold ? raw.slice(2, -2) : raw.slice(1, -1);
      }
      if (raw.startsWith('[')) {
        color = accent;
      } else if (mono) {
        color = codeInlineText;
      }
    }
    parts.push({ text: value, color, bold, mono, italic, link });
  }
  return parts;
}

function parseBlocks(source: string): Block[] {
  const result: Block[] = [];
  let fence = '';
  let label = '';
  let lines: string[] = [];
  const flush = (): void => {
    if (lines.length || fence) {
      result.push({ kind: fence ? 'code' : 'body', label, pieces: tokens(lines.join('\n'), !!fence) });
      lines = [];
    }
  };
  const input = source.replace(/\r\n/g, '\n').split('\n');
  for (let index = 0; index < input.length; index++) {
    const line = input[index];
    const trim = line.trim();
    if (fence) {
      if (trim === fence) {
        flush();
        fence = '';
        label = '';
      } else {
        lines.push(line);
      }
    } else if (trim.startsWith('\x60\x60\x60') || trim.startsWith('~~~')) {
      flush();
      fence = trim.slice(0, 3);
      label = trim.slice(3).trim();
    } else if (trim.includes('|') && index + 1 < input.length && input[index + 1].includes('|') &&
      cells(input[index + 1]).every((s: string) => /^:?-{3,}:?$/.test(s))) {
      flush();
      const rows: string[][] = [cells(trim)];
      index++;
      while (index + 1 < input.length && input[index + 1].includes('|')) {
        rows.push(cells(input[++index]));
      }
      result.push({ kind: 'table', label: '', pieces: [], rows });
    } else if (!trim) {
      flush();
    } else if (/^#{1,6}\s/.test(trim) || trim.startsWith('> ')) {
      flush();
      result.push({ kind: trim.startsWith('>') ? 'quote' : 'title', label: '',
        pieces: tokens(trim.replace(/^(#{1,6}|>)\s+/, ''), false) });
    } else {
      lines.push(line.replace(/^(\s*)[-*+]\s+/, '$1• '));
    }
  }
  flush();
  return result;
}

@Component
export struct Markdown {
  @Require @Prop source: string;
  quote?: (value: string) => void;
  @State private browserOpen: boolean = false;
  @State private browserUrl: string = '';
  private browser: webview.WebviewController = new webview.WebviewController();
  private blocks: Block[] = [];

  aboutToAppear(): void {
    this.blocks = parseBlocks(this.source);
  }

  private openLink(link: string): void {
    if (!/^https?:\/\//i.test(link)) {
      return;
    }
    try {
      this.browser = new webview.WebviewController();
    } catch {
      // Keep the existing controller if a new one cannot be created.
    }
    this.browserUrl = link;
    this.browserOpen = true;
  }

  private nav(kind: string): void {
    try {
      if (kind === 'back') {
        this.browser.backward();
      } else if (kind === 'forward') {
        this.browser.forward();
      } else {
        this.browser.refresh();
      }
    } catch {
      // Navigation history may be empty.
    }
  }

  @Builder
  browserSheet() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Button('‹').width(36).height(36).fontSize(22).padding(0).fontColor(text).backgroundColor(surfaceAlt)
          .onClick(() => this.nav('back'))
        Button('›').width(36).height(36).fontSize(22).padding(0).fontColor(text).backgroundColor(surfaceAlt)
          .onClick(() => this.nav('forward'))
        Button('↻').width(36).height(36).fontSize(17).padding(0).fontColor(text).backgroundColor(surfaceAlt)
          .onClick(() => this.nav('reload'))
        Text(this.browserUrl).fontSize(12).fontColor(muted).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button(t('关闭', 'Close')).height(34).fontSize(13).fontColor(accent).backgroundColor(surfaceAlt)
          .onClick(() => { this.browserOpen = false; })
      }.width('100%')
      Web({ src: this.browserUrl, controller: this.browser }).layoutWeight(1).width('100%')
        .javaScriptAccess(true).domStorageAccess(true).fileAccess(false).mixedMode(MixedMode.None)
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 12, bottom: 12 }).backgroundColor(bg)
  }

  @Builder
  table(rows: string[][]) {
    Scroll() {
      Column({ space: 1 }) {
        ForEach(rows, (row: string[], rowIndex: number) => {
          Row({ space: 1 }) {
            ForEach(rows[0], (_name: string, col: number) => {
              Text(row[col] ?? '').width(112).padding(8).fontSize(14).fontColor(text)
                .fontWeight(rowIndex === 0 ? FontWeight.Bold : FontWeight.Normal)
                .copyOption(CopyOptions.LocalDevice)
                .editMenuOptions(quoteMenu(() => row[col] ?? '', this.quote))
            }, (_cell: string, col: number) => String(col))
          }.backgroundColor(rowIndex === 0 ? tableHead : tableRow)
        }, (_row: string[], i: number) => String(i))
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start).borderRadius(8)
  }

  build() {
    Column({ space: 10 }) {
      ForEach(this.blocks, (block: Block) => {
        if (block.rows) {
          this.table(block.rows)
        } else {
          Column({ space: 6 }) {
            if (block.kind === 'code' && block.label) {
              Text(block.label).fontSize(12).fontColor('#A5D4E3')
            }
            Text() {
              ForEach(block.pieces, (piece: Piece) => {
                Span(piece.text).fontColor(piece.color)
                  .fontFamily(piece.mono ? 'monospace' : 'HarmonyOS Sans')
                  .fontStyle(piece.italic ? FontStyle.Italic : FontStyle.Normal)
                  .fontWeight(piece.bold || block.kind === 'title' ? FontWeight.Bold : FontWeight.Normal)
                  .onClick(() => { if (piece.link) { this.openLink(piece.link); } })
              }, (_piece: Piece, i: number) => String(i))
            }.fontSize(block.kind === 'title' ? 20 : block.kind === 'code' ? 14 : 16)
            .lineHeight(block.kind === 'title' ? 29 : 24).width('100%').copyOption(CopyOptions.LocalDevice)
            .editMenuOptions(quoteMenu(() => block.pieces.map((piece: Piece) => piece.text).join(''), this.quote))
          }.alignItems(HorizontalAlign.Start).width('100%').borderRadius(10)
          .padding(block.kind === 'code' || block.kind === 'quote' ? 12 : 0)
          .backgroundColor(block.kind === 'code' ? codeBg : block.kind === 'quote' ? quoteBg : Color.Transparent)
        }
      }, (_block: Block, i: number) => String(i))
    }.alignItems(HorizontalAlign.Start).width('100%')
    .bindSheet($$this.browserOpen, this.browserSheet(), { height: '92%', showClose: true })
  }
}
