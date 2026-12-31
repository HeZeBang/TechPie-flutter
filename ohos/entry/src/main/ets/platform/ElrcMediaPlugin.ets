import { webview } from '@kit.ArkWeb';
import { BusinessError } from '@kit.BasicServicesKit';
import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';

export class ElrcMediaPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;

  getUniqueClassName(): string { return 'ElrcMediaPlugin'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'techpie/elrc_media');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method !== 'cookiesForUrl') {
      result.notImplemented();
      return;
    }
    const rawUrl: Object | null = call.args;
    if (typeof rawUrl !== 'string') {
      result.error('INVALID_ELRC_URL', 'Expected an ELRC HTTPS URL', null);
      return;
    }
    const url: string = rawUrl as string;
    if (!/^https:\/\/elrc\.shanghaitech\.edu\.cn(?::443)?(?:[/?]|$)/.test(url) ||
        /[\u0000-\u0020\u007f\\#]/.test(url)) {
      result.error('INVALID_ELRC_URL', 'Expected an ELRC HTTPS URL', null);
      return;
    }

    try {
      const cookies = webview.WebCookieManager.fetchCookieSync(url, false);
      result.success(cookies.length > 0 ? cookies : null);
    } catch (error) {
      if ((error as BusinessError).code === 17100002) {
        result.success(null);
      } else {
        result.error('ELRC_COOKIE_ERROR', 'Cannot read ELRC session', null);
      }
    }
  }
}
