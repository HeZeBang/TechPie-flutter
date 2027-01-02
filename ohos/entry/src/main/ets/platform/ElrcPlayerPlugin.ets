import { audio } from '@kit.AudioKit';
import { window } from '@kit.ArkUI';
import { BusinessError, settings } from '@kit.BasicServicesKit';
import { Context } from '@kit.AbilityKit';
import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';

const VOLUME_LEVEL_KEY = 'techpie.elrc.volumeLevel';
const VOLUME_ACTIVE_KEY = 'techpie.elrc.volumeActive';

interface VolumeRange {
  group: audio.AudioVolumeGroupManager;
  min: number;
  max: number;
}

export class ElrcPlayerPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private context: Context | null = null;
  private cachedRange: VolumeRange | null = null;
  private hideTimer: number = -1;

  getUniqueClassName(): string {
    return 'ElrcPlayerPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.context = binding.getApplicationContext();
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'techpie/player_fullscreen');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.clearHideTimer();
    AppStorage.setOrCreate<boolean>(VOLUME_ACTIVE_KEY, false);
    this.cachedRange = null;
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.context = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'mediaVolume':
        this.readMediaVolume(result);
        return;
      case 'setMediaVolume':
        this.writeMediaVolume(call.args, result);
        return;
      case 'endMediaVolume':
        this.endMediaVolume(result);
        return;
      case 'screenBrightness':
        this.readBrightness(result);
        return;
      case 'setScreenBrightness':
        this.writeBrightness(call.args, result);
        return;
      case 'resetScreenBrightness':
        this.resetBrightness(result);
        return;
      default:
        result.notImplemented();
        return;
    }
  }

  private clearHideTimer(): void {
    if (this.hideTimer !== -1) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
  }

  private scheduleHide(delayMs: number): void {
    this.clearHideTimer();
    this.hideTimer = setTimeout(() => {
      this.hideTimer = -1;
      AppStorage.setOrCreate<boolean>(VOLUME_ACTIVE_KEY, false);
    }, delayMs);
  }

  private async ensureVolumeRange(): Promise<VolumeRange> {
    if (this.cachedRange !== null) {
      return this.cachedRange;
    }
    const volumeManager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
    const group: audio.AudioVolumeGroupManager =
      await volumeManager.getVolumeGroupManager(audio.DEFAULT_VOLUME_GROUP_ID);
    const min: number = await group.getMinVolume(audio.AudioVolumeType.MEDIA);
    const max: number = await group.getMaxVolume(audio.AudioVolumeType.MEDIA);
    if (max <= min) {
      throw new Error('Invalid media volume range');
    }
    const range: VolumeRange = { group: group, min: min, max: max };
    this.cachedRange = range;
    return range;
  }

  private readMediaVolume(result: MethodResult): void {
    this.ensureVolumeRange()
      .then((range: VolumeRange) => {
        return range.group.getVolume(audio.AudioVolumeType.MEDIA).then((current: number) => {
          AppStorage.setOrCreate<number>(VOLUME_LEVEL_KEY, current);
          const normalized: number = Math.min(1, Math.max(0, (current - range.min) / (range.max - range.min)));
          result.success(normalized);
        });
      })
      .catch((_error: BusinessError) => {
        this.cachedRange = null;
        result.error('media_volume', 'Media volume is unavailable on this route.', null);
      });
  }

  private writeMediaVolume(rawArg: Object | null, result: MethodResult): void {
    if (typeof rawArg !== 'number') {
      result.error('media_volume', 'Expected a numeric target volume.', null);
      return;
    }
    const target: number = rawArg as number;
    if (!Number.isFinite(target)) {
      result.error('media_volume', 'Expected a finite target volume.', null);
      return;
    }
    const clamped: number = Math.min(1, Math.max(0, target));
    this.ensureVolumeRange()
      .then((range: VolumeRange) => {
        const index: number = range.min + Math.round(clamped * (range.max - range.min));
        AppStorage.setOrCreate<number>(VOLUME_LEVEL_KEY, index);
        AppStorage.setOrCreate<boolean>(VOLUME_ACTIVE_KEY, true);
        this.scheduleHide(1200);
        const actual: number = Math.min(1, Math.max(0, (index - range.min) / (range.max - range.min)));
        result.success(actual);
      })
      .catch((_error: BusinessError) => {
        this.cachedRange = null;
        result.error('media_volume', 'Media volume is unavailable on this route.', null);
      });
  }

  private endMediaVolume(result: MethodResult): void {
    this.scheduleHide(250);
    result.success(null);
  }

  private readBrightness(result: MethodResult): void {
    const context = this.context;
    if (context === null) {
      result.error('brightness', 'Window context unavailable.', null);
      return;
    }
    window.getLastWindow(context)
      .then((win: window.Window) => {
        const prop: window.WindowProperties = win.getWindowProperties();
        if (prop.brightness >= 0 && prop.brightness <= 1) {
          result.success(prop.brightness);
          return;
        }
        try {
          const raw: string = settings.getValueSync(
            context,
            settings.display.SCREEN_BRIGHTNESS_STATUS,
            '128',
          );
          const parsed: number = Number(raw);
          if (Number.isFinite(parsed)) {
            result.success(Math.min(1, Math.max(0, parsed / 255.0)));
            return;
          }
        } catch (_err) {
          // Fall back to midpoint when system brightness setting cannot be read.
        }
        result.success(0.5);
      })
      .catch((_error: BusinessError) => {
        result.error('brightness', 'Cannot read window brightness.', null);
      });
  }

  private writeBrightness(rawArg: Object | null, result: MethodResult): void {
    const context = this.context;
    if (context === null || typeof rawArg !== 'number') {
      result.error('brightness', 'Invalid brightness target.', null);
      return;
    }
    const target: number = rawArg as number;
    if (!Number.isFinite(target)) {
      result.error('brightness', 'Invalid brightness target.', null);
      return;
    }
    const clamped: number = Math.min(1, Math.max(0, target));
    window.getLastWindow(context)
      .then((win: window.Window) => win.setWindowBrightness(clamped))
      .then(() => {
        result.success(clamped);
      })
      .catch((_error: BusinessError) => {
        result.error('brightness', 'Cannot update window brightness.', null);
      });
  }

  private resetBrightness(result: MethodResult): void {
    const context = this.context;
    if (context === null) {
      result.success(null);
      return;
    }
    window.getLastWindow(context)
      .then((win: window.Window) => win.setWindowBrightness(-1))
      .then(() => {
        result.success(null);
      })
      .catch((_error: BusinessError) => {
        result.success(null);
      });
  }
}
