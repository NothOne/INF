import { UIAbility, Want, common, abilityAccessCtrl, PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { geoLocationManager } from '@kit.LocationKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { connection } from '@kit.NetworkKit';
import { vibrator } from '@kit.SensorServiceKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { webview } from '@kit.ArkWeb';
import { display, window } from '@kit.ArkUI';
import { hdrCapability } from '@kit.ArkGraphics2D';
import AbilityAware from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityAware';
import { AbilityPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityPluginBinding';
import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import Log from '@ohos/flutter_ohos/src/main/ets/util/Log';
import HdrImageView, { HDR_IMAGE_VIEW_TYPE, HdrImageViewFactory } from './HdrImageView';
import { HDR_VIDEO_VIEW_TYPE, HdrVideoViewFactory } from './HdrVideoView';

const TAG = 'NativePlugin';
const DEFAULT_URL = 'https://m.weibo.cn/';
const APPROXIMATELY_LOCATION: Permissions = 'ohos.permission.APPROXIMATELY_LOCATION';
const LOCATION_TIMEOUT_MS: number = 4000;

/** Session cookies to expire on sign-out, by host and the parent domain they may be set on. */
const AUTH_HOSTS: string[][] = [
  ['m.weibo.cn', '.weibo.cn'],
  ['weibo.com', '.weibo.com'],
  ['passport.weibo.com', '.passport.weibo.com'],
  ['passport.weibo.cn', '.weibo.cn'],
  ['login.sina.com.cn', '.sina.com.cn'],
  ['passport.sina.cn', '.sina.cn'],
];
const AUTH_NAMES: string[] = ['SUB', 'SUBP', 'ALF', 'ALC', 'SRF', 'SRT', 'SSOLoginState', 'MLOGIN', 'SCF'];

/**
 * HarmonyOS side of `app.inf.flutter/native`, mirroring MainActivity.kt. Picture-in-picture,
 * setting the media volume and Motion Photo files have no public equivalent here, so those
 * report failure or fall back (a live photo is saved as its still image).
 */
export default class NativePlugin implements FlutterPlugin, AbilityAware, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private ability: UIAbility | null = null;

  /** The engine the page asks for a high frame rate while a finger is on it; see [voteFrameRate]. */
  private static engine: FlutterPluginBinding | null = null;

  /** The link a Want brought (`inf://open?url=…` or a Weibo URL), until Dart takes it. */
  private static pendingLink: string | null = null;

  getUniqueClassName(): string {
    return TAG;
  }

  /** Captures an incoming link from EntryAbility's onCreate / onNewWant for `takeLink`. */
  static captureWant(want: Want | undefined): void {
    const link = NativePlugin.extractLink(want?.uri);
    if (link != null) {
      NativePlugin.pendingLink = link;
    }
  }

  private static extractLink(rawUri: string | undefined): string | null {
    if (rawUri == null || rawUri.length === 0) return null;
    const uri = rawUri.trim();
    const lower = uri.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return uri;
    }
    if (lower.startsWith('inf://')) {
      const rest = uri.substring(6);
      const qIndex = rest.indexOf('?');
      if (qIndex < 0) return null;
      const hostAndPath = rest.substring(0, qIndex).toLowerCase();
      if (hostAndPath !== 'open' && hostAndPath !== 'open/') return null;
      const query = rest.substring(qIndex + 1);
      for (const pair of query.split('&')) {
        if (pair.startsWith('url=')) {
          const encoded = pair.substring(4).replace(/\+/g, ' ');
          if (encoded.length === 0) return null;
          try {
            return decodeURIComponent(encoded);
          } catch (_) {
            return encoded;
          }
        }
      }
    }
    return null;
  }

  /**
   * Nudges LTPO to 120 Hz on startup (`peakRefreshRate`). Do not call this during touch drag:
   * `LTPODispatchHighFrameRate` reports `TOUCH_TYPE_UP`, which clears `is_touch_down_` set by the
   * engine's native `OhosTouchProcessor::VsyncVotingTouchValue` hook.
   */
  static voteFrameRate(): void {
    NativePlugin.engine?.getFlutterEngine().getFlutterNapi()?.LTPODispatchHighFrameRate();
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'app.inf.flutter/native');
    this.channel.setMethodCallHandler(this);
    binding.getPlatformViewRegistry().registerViewFactory(
      HDR_IMAGE_VIEW_TYPE,
      new HdrImageViewFactory(binding.getBinaryMessenger()),
    );
    binding.getPlatformViewRegistry().registerViewFactory(
      HDR_VIDEO_VIEW_TYPE,
      new HdrVideoViewFactory(),
    );
    NativePlugin.engine = binding;
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    NativePlugin.engine = null;
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    this.ability = binding.getAbility();
  }

  onDetachedFromAbility(): void {
    this.ability = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.handle(call, result).catch((error: BusinessError) => {
      Log.e(TAG, `${call.method} failed: ${error?.code} ${error?.message}`);
      result.error('native_error', error?.message ?? `${error}`, null);
    });
  }

  private async handle(call: MethodCall, result: MethodResult): Promise<void> {
    switch (call.method) {
      case 'getCookies':
        result.success(webview.WebCookieManager.fetchCookieSync(this.url(call)) ?? '');
        break;
      case 'setCookie':
        webview.WebCookieManager.configCookieSync(this.url(call), this.str(call, 'value') ?? '');
        await webview.WebCookieManager.saveCookieAsync();
        result.success(true);
        break;
      case 'clearCookies':
        webview.WebCookieManager.clearAllCookiesSync();
        await webview.WebCookieManager.saveCookieAsync();
        result.success(true);
        break;
      case 'clearAuthCookies':
        // Like Android, a cookie's Domain is not reported, so expire each name both host-only
        // and on the parent domain.
        for (const host of AUTH_HOSTS) {
          const url = `https://${host[0]}/`;
          for (const name of AUTH_NAMES) {
            webview.WebCookieManager.configCookieSync(url, `${name}=; Max-Age=0; Path=/; Secure`);
            webview.WebCookieManager.configCookieSync(url, `${name}=; Max-Age=0; Path=/; Domain=${host[1]}; Secure`);
          }
        }
        await webview.WebCookieManager.saveCookieAsync();
        result.success(true);
        break;
      case 'userAgent':
        result.success(webview.WebviewController.getDefaultUserAgent());
        break;
      case 'takeLink': {
        const link = NativePlugin.pendingLink;
        NativePlugin.pendingLink = null;
        result.success(link);
        break;
      }
      case 'openUrl':
        result.success(await this.openUrl(this.str(call, 'url')));
        break;
      case 'openDefaultLinkSettings':
        result.success(false);
        break;
      case 'isMetered':
        result.success(this.isMetered());
        break;
      case 'isPipAvailable':
      case 'enterPip':
      case 'setVolume':
        result.success(false);
        break;
      case 'peakRefreshRate':
        // See [voteFrameRate]: the vote is what makes the panel run at its 120 Hz.
        NativePlugin.voteFrameRate();
        result.success(null);
        break;
      case 'sdkInt':
        result.success(null);
        break;
      case 'isHdrSupported':
        result.success(this.isHdrSupported());
        break;
      case 'setHdrMode':
        result.success(await this.setHdrMode(call.argument('enabled') === true));
        break;
      case 'hasHdrGainmap':
        result.success(await HdrImageView.hasGainmapFile(this.str(call, 'path') ?? ''));
        break;
      case 'saveImage':
        result.success(await this.saveToGallery(this.str(call, 'path'), this.str(call, 'name') ?? 'INF-image.jpg',
          photoAccessHelper.PhotoType.IMAGE));
        break;
      case 'saveMotionPhoto':
        result.success(await this.saveToGallery(this.str(call, 'image'), this.str(call, 'name') ?? 'INF-live.jpg',
          photoAccessHelper.PhotoType.IMAGE));
        break;
      case 'saveVideo':
        result.success(await this.saveToGallery(this.str(call, 'path'), this.str(call, 'name') ?? 'INF-video.mp4',
          photoAccessHelper.PhotoType.VIDEO));
        break;
      case 'brightness': {
        const own = (await this.window()).getWindowProperties().brightness;
        result.success(own >= 0 ? own : null);
        break;
      }
      case 'setBrightness': {
        const value = this.num(call, 'value') ?? -1;
        await (await this.window()).setWindowBrightness(value < 0 ? -1 : Math.min(Math.max(value, 0.01), 1));
        result.success(true);
        break;
      }
      case 'volume': {
        const manager = audio.getAudioManager().getVolumeManager().getVolumeGroupManagerSync(audio.DEFAULT_VOLUME_GROUP_ID);
        const max = Math.max(manager.getMaxVolumeSync(audio.AudioVolumeType.MEDIA), 1);
        result.success(manager.getVolumeSync(audio.AudioVolumeType.MEDIA) / max);
        break;
      }
      case 'keepScreenOn':
        await (await this.window()).setWindowKeepScreenOn(call.argument('on') === true);
        result.success(true);
        break;
      case 'haptic':
        result.success(await this.haptic(this.str(call, 'kind')));
        break;
      case 'currentLocation':
        result.success(await this.currentLocation());
        break;
      case 'share':
        await this.share(this.str(call, 'text'), this.str(call, 'path'), this.str(call, 'mime'));
        result.success(true);
        break;
      case 'setAudioFocus':
        result.success(false);
        break;
      case 'installApk':
        // HarmonyOS HAP releases are unsigned and cannot be installed in-app.
        result.success('unsupported');
        break;
      case 'weiboSign':
      case 'weiboI':
      case 'weiboCum':
      case 'clientDeviceInfo':
        // Client login relies on Android arm64 libwbutil.so; HarmonyOS uses web/QR login + CookieVault.
        result.success(null);
        break;
      default:
        result.notImplemented();
    }
  }

  private url(call: MethodCall): string {
    return this.str(call, 'url') ?? DEFAULT_URL;
  }

  private str(call: MethodCall, key: string): string | null {
    const value: Object | null = call.argument(key);
    return typeof value === 'string' && value.length > 0 ? value : null;
  }

  private num(call: MethodCall, key: string): number | null {
    const value: Object | null = call.argument(key);
    return typeof value === 'number' ? value : null;
  }

  private context(): common.UIAbilityContext {
    if (this.ability == null) throw new Error('no ability');
    return this.ability.context;
  }

  private window(): Promise<window.Window> {
    return window.getLastWindow(this.context());
  }

  private async openUrl(url: string | null): Promise<boolean> {
    if (url == null) return false;
    try {
      await this.context().startAbility({
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url,
      });
      return true;
    } catch (error) {
      return false;
    }
  }

  private isHdrSupported(): boolean {
    try {
      const formats = display.getDefaultDisplaySync().hdrFormats ?? [];
      return formats.some((format: hdrCapability.HDRFormat) => format !== hdrCapability.HDRFormat.NONE);
    } catch (_) {
      return false;
    }
  }

  private async setHdrMode(enabled: boolean): Promise<boolean> {
    const supported = this.isHdrSupported();
    try {
      const win = await this.window();
      const wideSupported = await win.isWindowSupportWideGamut();
      const target = enabled && supported && wideSupported
        ? window.ColorSpace.WIDE_GAMUT
        : window.ColorSpace.DEFAULT;
      await win.setWindowColorSpace(target);
    } catch (error) {
      Log.w(TAG, `setHdrMode colorSpace failed: ${JSON.stringify(error)}`);
    }
    return enabled && supported;
  }

  private isMetered(): boolean {
    try {
      const net = connection.getDefaultNetSync();
      if (net.netId === 0) return true;
      const caps = connection.getNetCapabilitiesSync(net).networkCap ?? [];
      return !caps.includes(connection.NetCap.NET_CAPABILITY_NOT_METERED);
    } catch (error) {
      return true;
    }
  }

  /**
   * The system save dialog writes into the gallery without the restricted WRITE_IMAGEVIDEO
   * permission; the user confirms each save. Null when they decline.
   */
  private async saveToGallery(path: string | null, name: string, type: photoAccessHelper.PhotoType): Promise<string | null> {
    if (path == null || !fs.accessSync(path)) throw new Error('missing file');
    const dot = name.lastIndexOf('.');
    const config: photoAccessHelper.PhotoCreationConfig = {
      title: dot > 0 ? name.substring(0, dot) : name,
      fileNameExtension: dot > 0 ? name.substring(dot + 1) : (type === photoAccessHelper.PhotoType.VIDEO ? 'mp4' : 'jpg'),
      photoType: type,
    };
    const helper = photoAccessHelper.getPhotoAccessHelper(this.context());
    try {
      const targets = await helper.showAssetsCreationDialog([fileUri.getUriFromPath(path)], [config]);
      if (targets.length === 0) return null;
      const source = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const target = fs.openSync(targets[0], fs.OpenMode.WRITE_ONLY);
      try {
        fs.copyFileSync(source.fd, target.fd);
      } finally {
        fs.closeSync(source);
        fs.closeSync(target);
      }
      return type === photoAccessHelper.PhotoType.VIDEO ? `Movies/${name}` : `Pictures/${name}`;
    } finally {
      helper.release();
    }
  }

  /** System presets, tuned per motor; the touch usage honours the system haptics switch. */
  private async haptic(kind: string | null): Promise<boolean> {
    const preferred: string[] = kind === 'longPress' || kind === 'error' ? ['haptic.effect.hard', 'haptic.clock.timer']
      : kind === 'success' || kind === 'toggleOn' || kind === 'threshold' ? ['haptic.effect.sharp', 'haptic.clock.timer']
        : ['haptic.effect.soft', 'haptic.clock.timer'];
    for (const effectId of preferred) {
      try {
        if (!vibrator.isSupportEffectSync(effectId)) continue;
        await vibrator.startVibration({ type: 'preset', effectId: effectId, count: 1 }, { usage: 'touch' });
        return true;
      } catch (error) {
        continue;
      }
    }
    return false;
  }

  /**
   * The device's city, coarsely: LOW_POWER asks for a network fix, not GPS. A refusal answers null
   * as well — the picker offers the manual list either way.
   */
  private async currentLocation(): Promise<Map<string, Object> | null> {
    try {
      const granted: PermissionRequestResult = await abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(this.context(), [APPROXIMATELY_LOCATION]);
      if (granted.authResults.length === 0 || granted.authResults[0] !== 0) return null;
      const request: geoLocationManager.CurrentLocationRequest = {
        priority: geoLocationManager.LocationRequestPriority.LOW_POWER,
        scenario: geoLocationManager.LocationRequestScenario.UNSET,
        timeoutMs: LOCATION_TIMEOUT_MS,
      };
      return NativePlugin.coordinates(await geoLocationManager.getCurrentLocation(request));
    } catch (error) {
      // No fix in time, or the location switch is off: what the device last knew still names a city.
      try {
        return NativePlugin.coordinates(geoLocationManager.getLastLocation());
      } catch (_) {
        return null;
      }
    }
  }

  /** The two numbers Dart reads; anything else the system reports about the fix is not needed. */
  private static coordinates(location: geoLocationManager.Location): Map<string, Object> {
    return new Map<string, Object>([['lat', location.latitude], ['lon', location.longitude]]);
  }

  private async share(text: string | null, path: string | null, mime: string | null): Promise<void> {
    let data: systemShare.SharedData;
    if (path != null) {
      const type = mime != null ? utd.getUniformDataTypeByMIMEType(mime) : utd.UniformDataType.FILE;
      data = new systemShare.SharedData({ utd: type, uri: fileUri.getUriFromPath(path) });
    } else {
      data = new systemShare.SharedData({ utd: utd.UniformDataType.PLAIN_TEXT, content: text ?? '' });
    }
    await new systemShare.ShareController(data).show(this.context(), {
      selectionMode: systemShare.SelectionMode.SINGLE,
      previewMode: systemShare.SharePreviewMode.DEFAULT,
    });
  }
}
