import { speechRecognizer } from '@kit.CoreSpeechKit';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';

export class VoiceInput {
  onText?: (text: string, final: boolean) => void;
  onError?: (message: string) => void;
  onState?: (listening: boolean) => void;

  private engine?: speechRecognizer.SpeechRecognitionEngine;
  private capturer?: audio.AudioCapturer;
  private active: boolean = false;
  private sessionId: string = '';
  private chunk: Uint8Array = new Uint8Array(1280);

  async start(context: common.UIAbilityContext): Promise<void> {
    if (this.active) {
      return;
    }
    const manager = abilityAccessCtrl.createAtManager();
    const permissions = await manager.requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
    if (!permissions.authResults.length || permissions.authResults[0] !== 0) {
      throw new Error('需要麦克风权限');
    }
    if (!this.engine) {
      const engine = await speechRecognizer.createEngine({ language: 'zh-CN', online: 1 });
      engine.setListener({
        onStart: (_sessionId: string, _eventMessage: string) => {},
        onEvent: (_sessionId: string, _eventCode: number, _eventMessage: string) => {},
        onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
          if (this.active && sessionId === this.sessionId) {
            this.onText?.(result.result, result.isFinal);
          }
        },
        onComplete: (sessionId: string, _eventMessage: string) => {
          if (sessionId === this.sessionId) {
            this.finish(false);
          }
        },
        onError: (sessionId: string, errorCode: number, errorMessage: string) => {
          if (sessionId === this.sessionId || this.active) {
            this.finish(false);
            this.onError?.(errorMessage || ('错误 ' + errorCode));
          }
        }
      });
      this.engine = engine;
    }
    const capturer = await audio.createAudioCapturer({
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: { source: audio.SourceType.SOURCE_TYPE_MIC, capturerFlags: 0 }
    });
    this.sessionId = 'voice-' + Date.now();
    this.chunk = new Uint8Array(1280);
    try {
      await capturer.start();
      this.engine.startListening({
        sessionId: this.sessionId,
        audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 }
      });
    } catch (e) {
      await capturer.release().catch(() => {});
      throw new Error((e as Error).message || '无法开始语音识别');
    }
    this.capturer = capturer;
    this.active = true;
    this.onState?.(true);
    this.pump(capturer);
  }

  private async pump(capturer: audio.AudioCapturer): Promise<void> {
    let filled = 0;
    while (this.active && this.capturer === capturer) {
      try {
        const data = await capturer.read(1280, true);
        if (!this.active || this.capturer !== capturer || !data || !data.byteLength) {
          continue;
        }
        const source = new Uint8Array(data);
        let offset = 0;
        while (offset < source.length && this.active) {
          const take = Math.min(1280 - filled, source.length - offset);
          this.chunk.set(source.subarray(offset, offset + take), filled);
          filled += take;
          offset += take;
          if (filled === 1280) {
            try {
              this.engine?.writeAudio(this.sessionId, this.chunk);
            } catch {
              // The engine may have ended recognition between chunks.
            }
            this.chunk = new Uint8Array(1280);
            filled = 0;
          }
        }
      } catch (e) {
        if (this.active && this.capturer === capturer) {
          this.finish(false);
          this.onError?.((e as Error).message || '录音中断');
        }
        return;
      }
    }
  }

  private finish(notify: boolean): void {
    const wasActive = this.active;
    this.active = false;
    const capturer = this.capturer;
    this.capturer = undefined;
    if (capturer) {
      capturer.stop().catch(() => {});
      capturer.release().catch(() => {});
    }
    if (notify && wasActive) {
      this.onState?.(false);
    } else if (wasActive) {
      this.onState?.(false);
    }
  }

  async stop(): Promise<void> {
    if (!this.active) {
      return;
    }
    const engine = this.engine;
    this.finish(true);
    if (engine) {
      try {
        engine.finish(this.sessionId);
      } catch {
        // Recognition may already be finished.
      }
    }
  }
}
