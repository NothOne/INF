import common from '@ohos.app.ability.common';
import deviceInfo from '@ohos.deviceInfo';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import Any from '@ohos/flutter_ohos/src/main/ets/plugin/common/Any';
import { BinaryMessenger } from '@ohos/flutter_ohos/src/main/ets/plugin/common/BinaryMessenger';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import StandardMessageCodec from '@ohos/flutter_ohos/src/main/ets/plugin/common/StandardMessageCodec';
import PlatformView, { Params } from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformView';
import PlatformViewFactory from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformViewFactory';
import Log from '@ohos/flutter_ohos/src/main/ets/util/Log';

const TAG = 'HdrImageView';
const MAX_PROBE_BYTES = 64 * 1024 * 1024;
const MAX_TEXTURE_SIDE = 8192 * 0.95;

export const HDR_IMAGE_VIEW_TYPE = 'app.inf.flutter/hdr_image';

@Observed
export class HdrImageState {
  pixelMap: image.PixelMap | null = null;
  imageWidth: number = 0;
  imageHeight: number = 0;
  dstX: number = 0;
  dstY: number = 0;
  dstW: number = 0;
  dstH: number = 0;
  hasRect: boolean = false;
  fit: string = 'contain';
  topAligned: boolean = false;
}

function readParam(params: Any, key: string): Any {
  if (params instanceof Map) {
    return (params as Map<string, Any>).get(key);
  }
  return undefined;
}

function readRect(raw: Any): number[] | null {
  if (raw instanceof Float64Array && raw.length === 4) {
    return [raw[0], raw[1], raw[2], raw[3]];
  }
  if (Array.isArray(raw) && raw.length === 4) {
    const out: number[] = [];
    for (let i = 0; i < 4; i++) {
      const v: Any = raw[i];
      if (typeof v !== 'number') {
        return null;
      }
      out.push(v);
    }
    return out;
  }
  return null;
}

@Component
struct HdrImageComponent {
  @ObjectLink state: HdrImageState;
  @State private viewW: number = 0;
  @State private viewH: number = 0;

  private computeLayout(): number[] {
    const dw = this.state.imageWidth;
    const dh = this.state.imageHeight;
    if (dw <= 0 || dh <= 0) {
      return [0, 0, 0, 0];
    }
    let dstX = 0;
    let dstY = 0;
    let dstW = this.viewW;
    let dstH = this.viewH;
    if (this.state.hasRect) {
      dstX = this.state.dstX;
      dstY = this.state.dstY;
      dstW = this.state.dstW;
      dstH = this.state.dstH;
    }
    if (dstW <= 0 || dstH <= 0) {
      return [0, 0, 0, 0];
    }
    const scale = this.state.fit === 'cover'
      ? Math.max(dstW / dw, dstH / dh)
      : Math.min(dstW / dw, dstH / dh);
    const drawW = dw * scale;
    const drawH = dh * scale;
    const dx = dstX + (dstW - drawW) * 0.5;
    // Match Flutter SmartImage's Alignment.topCenter for cover / long top-aligned images.
    const dy = (this.state.topAligned || this.state.fit === 'cover')
      ? dstY
      : dstY + (dstH - drawH) * 0.5;
    return [px2vp(dx), px2vp(dy), px2vp(drawW), px2vp(drawH)];
  }

  build() {
    Stack() {
      if (this.state.pixelMap !== null && this.state.imageWidth > 0 && this.state.imageHeight > 0) {
        Image(this.state.pixelMap)
          .width(this.computeLayout()[2])
          .height(this.computeLayout()[3])
          .position({ x: this.computeLayout()[0], y: this.computeLayout()[1] })
          .objectFit(ImageFit.Fill)
          .dynamicRangeMode(DynamicRangeMode.HIGH)
          .syncLoad(true)
          .draggable(false)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      this.viewW = vp2px(Number(newArea.width));
      this.viewH = vp2px(Number(newArea.height));
    })
  }
}

@Builder
function buildHdrImage(params: Params) {
  HdrImageComponent({ state: (params.platformView as HdrImageView).state })
}

export class HdrImageViewFactory extends PlatformViewFactory {
  private messenger: BinaryMessenger;

  constructor(messenger: BinaryMessenger) {
    super(StandardMessageCodec.INSTANCE);
    this.messenger = messenger;
  }

  public create(_context: common.Context, viewId: number, args: Any): PlatformView {
    const rawPath: Any = readParam(args, 'path');
    const rawFit: Any = readParam(args, 'fit');
    const rawTopAligned: Any = readParam(args, 'topAligned');
    const rawMaxWidth: Any = readParam(args, 'maxWidth');
    const rawRect: Any = readParam(args, 'rect');

    const path = typeof rawPath === 'string' ? rawPath : '';
    const fit = typeof rawFit === 'string' ? rawFit : 'contain';
    const topAligned = rawTopAligned === true;
    const maxWidth = typeof rawMaxWidth === 'number' ? Math.floor(rawMaxWidth) : 0;
    const initialRect = readRect(rawRect);
    return new HdrImageView(this.messenger, viewId, path, fit, topAligned, maxWidth, initialRect);
  }
}

/**
 * Native HarmonyOS ArkUI Image view rendered via HCPP (`RENDER_TYPE_DISPLAY`) with
 * `DecodingDynamicRange.HDR` + `DynamicRangeMode.HIGH` so Gain Map / HDR images bypass
 * Flutter's SDR texture compositor and drive hardware HDR headroom in RenderService.
 */
export default class HdrImageView extends PlatformView implements MethodCallHandler {
  readonly state: HdrImageState = new HdrImageState();
  private channel: MethodChannel;
  private disposed: boolean = false;
  private pixelMap: image.PixelMap | null = null;

  constructor(
    messenger: BinaryMessenger,
    viewId: number,
    path: string,
    fit: string,
    topAligned: boolean,
    maxWidth: number,
    initialRect: number[] | null,
  ) {
    super();
    this.state.fit = fit;
    this.state.topAligned = topAligned;
    if (initialRect !== null) {
      this.applyRect(initialRect);
    }
    this.channel = new MethodChannel(messenger, `${HDR_IMAGE_VIEW_TYPE}_${viewId}`);
    this.channel.setMethodCallHandler(this);
    if (path.length > 0 && deviceInfo.sdkApiVersion >= 12) {
      this.decodeAndShow(path, maxWidth);
    }
  }

  getType(): string {
    return HDR_IMAGE_VIEW_TYPE;
  }

  getView(): WrappedBuilder<[Params]> {
    return new WrappedBuilder(buildHdrImage);
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'setRect') {
      const rect = readRect(call.args);
      if (rect !== null) {
        this.applyRect(rect);
      }
      result.success(null);
      return;
    }
    result.notImplemented();
  }

  private applyRect(rect: number[]): void {
    this.state.dstX = rect[0];
    this.state.dstY = rect[1];
    this.state.dstW = rect[2];
    this.state.dstH = rect[3];
    this.state.hasRect = true;
  }

  private async decodeAndShow(path: string, maxWidth: number): Promise<void> {
    if (this.disposed) {
      return;
    }
    let source: image.ImageSource | null = null;
    try {
      if (!fs.accessSync(path)) {
        return;
      }
      source = image.createImageSource(path);
      const info = await source.getImageInfo();
      if (this.disposed || !info.isHdr) {
        return;
      }
      const width = info.size.width;
      const height = info.size.height;
      let targetW = width;
      let targetH = height;
      if (width > 0 && height > 0) {
        if (maxWidth > 0 && targetW > maxWidth) {
          const scale = maxWidth / targetW;
          targetW = maxWidth;
          targetH = Math.max(1, Math.floor(targetH * scale));
        }
        if (targetW > MAX_TEXTURE_SIDE || targetH > MAX_TEXTURE_SIDE) {
          const scale = Math.min(MAX_TEXTURE_SIDE / targetW, MAX_TEXTURE_SIDE / targetH);
          targetW = Math.max(1, Math.floor(targetW * scale));
          targetH = Math.max(1, Math.floor(targetH * scale));
        }
      }
      const options: image.DecodingOptions = {
        desiredDynamicRange: image.DecodingDynamicRange.HDR,
      };
      if (width > 0 && height > 0 && (targetW !== width || targetH !== height)) {
        options.desiredSize = { width: targetW, height: targetH };
      }
      const decoded = await source.createPixelMap(options);
      const decodedInfo = await decoded.getImageInfo();
      if (this.disposed || !decodedInfo.isHdr) {
        await decoded.release();
        return;
      }
      if (this.pixelMap !== null) {
        await this.pixelMap.release();
      }
      this.pixelMap = decoded;
      this.state.imageWidth = decodedInfo.size.width;
      this.state.imageHeight = decodedInfo.size.height;
      this.state.pixelMap = decoded;
      this.channel.invokeMethod('onReady', null);
    } catch (error) {
      Log.w(TAG, `decodeAndShow failed: ${JSON.stringify(error)}`);
    } finally {
      if (source !== null) {
        try {
          await source.release();
        } catch (_) {
        }
      }
    }
  }

  dispose(): void {
    this.disposed = true;
    this.channel.setMethodCallHandler(null);
    this.state.pixelMap = null;
    if (this.pixelMap !== null) {
      const old = this.pixelMap;
      this.pixelMap = null;
      old.release().catch(() => {});
    }
  }

  /** Checks whether [path] carries HDR metadata / gain map via ImageSource header inspection. */
  static async hasGainmapFile(path: string): Promise<boolean> {
    if (deviceInfo.sdkApiVersion < 12 || path.length === 0) {
      return false;
    }
    let source: image.ImageSource | null = null;
    try {
      if (!fs.accessSync(path)) {
        return false;
      }
      const stat = fs.statSync(path);
      if (stat.size <= 4 || stat.size > MAX_PROBE_BYTES) {
        return false;
      }
      source = image.createImageSource(path);
      const info = await source.getImageInfo();
      return info.isHdr === true;
    } catch (_) {
      return false;
    } finally {
      if (source !== null) {
        try {
          await source.release();
        } catch (_) {
        }
      }
    }
  }
}
