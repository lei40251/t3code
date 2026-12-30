import { textToSpeech } from '@kit.CoreSpeechKit';

export function extractHtml(source: string): string {
  const match = /```(?:html|htm)\s*\n([\s\S]*?)```/i.exec(source);
  return match ? match[1].trim() : '';
}

export class Reader {
  private engine?: textToSpeech.TextToSpeechEngine;
  private requestId = '';
  speakingId = '';
  onEnd?: () => void;
  onError?: (message: string) => void;

  private async create(): Promise<textToSpeech.TextToSpeechEngine> {
    if (this.engine) {
      return this.engine;
    }
    const engine = await textToSpeech.createEngine({
      language: 'zh-CN',
      person: 0,
      online: 1,
      extraParams: {
        style: 'interaction-broadcast',
        locate: 'CN',
        name: 'tts-reader',
        isBackStage: false
      }
    });
    engine.setListener({
      onStart: (_requestId: string, _response: textToSpeech.StartResponse) => {},
      onComplete: (requestId: string, _response: textToSpeech.CompleteResponse) => {
        this.finish(requestId);
      },
      onStop: (requestId: string, _response: textToSpeech.StopResponse) => {
        this.finish(requestId);
      },
      onError: (requestId: string, _code: number, message: string) => {
        if (requestId === this.requestId) {
          this.speakingId = '';
          this.onError?.(message || '朗读失败');
        }
      }
    });
    this.engine = engine;
    return engine;
  }

  private finish(requestId: string): void {
    if (requestId === this.requestId) {
      this.requestId = '';
      this.speakingId = '';
      this.onEnd?.();
    }
  }

  async speak(id: string, text: string): Promise<void> {
    await this.stop();
    const engine = await this.create();
    const requestId = 'r' + Date.now();
    this.requestId = requestId;
    this.speakingId = id;
    const content = text.length > 10000 ? text.slice(0, 10000) : text;
    engine.speak(content, {
      requestId,
      extraParams: {
        queueMode: 0,
        speed: 1,
        volume: 2,
        pitch: 1,
        languageContext: 'zh-CN',
        audioType: 'pcm',
        playType: 1
      }
    });
  }

  stop(): void {
    this.requestId = '';
    this.speakingId = '';
    try {
      this.engine?.stop();
    } catch {
      // The engine may already be stopped or shut down.
    }
  }

  dispose(): void {
    this.stop();
    try {
      this.engine?.shutdown();
    } catch {
      // Ignore engines that never finished starting.
    }
    this.engine = undefined;
  }
}
