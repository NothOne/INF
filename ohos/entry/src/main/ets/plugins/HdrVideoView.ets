import common from '@ohos.app.ability.common';
import Any from '@ohos/flutter_ohos/src/main/ets/plugin/common/Any';
import StandardMessageCodec from '@ohos/flutter_ohos/src/main/ets/plugin/common/StandardMessageCodec';
import PlatformView, { Params } from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformView';
import PlatformViewFactory from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformViewFactory';
import VideoPlayerPlugin from 'video_player_ohos';

export const HDR_VIDEO_VIEW_TYPE = 'app.inf.flutter/hdr_video';

function readPlayerId(params: Any): number {
  if (params instanceof Map) {
    const raw: Any = (params as Map<string, Any>).get('playerId');
    if (typeof raw === 'number') {
      return Math.floor(raw);
    }
  }
  return -1;
}

@Component
struct HdrVideoComponent {
  view!: HdrVideoView;
  private controller: XComponentController = new XComponentController();

  build() {
    XComponent({
      id: `hdr_video_${this.view.viewId}`,
      type: XComponentType.SURFACE,
      controller: this.controller,
    })
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onLoad(() => {
        const surfaceId = this.controller.getXComponentSurfaceId();
        this.view.onSurfaceReady(surfaceId);
      })
      .onDestroy(() => {
        this.view.onSurfaceDestroyed();
      })
  }
}

@Builder
function buildHdrVideo(params: Params) {
  HdrVideoComponent({ view: params.platformView as HdrVideoView })
}

export class HdrVideoViewFactory extends PlatformViewFactory {
  constructor() {
    super(StandardMessageCodec.INSTANCE);
  }

  public create(_context: common.Context, viewId: number, args: Any): PlatformView {
    return new HdrVideoView(viewId, readPlayerId(args));
  }
}

/**
 * Native ArkUI XComponent surface hosted via HCPP (`RENDER_TYPE_DISPLAY`).
 * Attaches its surfaceId directly to the matching `video_player_ohos` AVPlayer instance so HDR
 * streams (HLG / HDR10 / HDR Vivid) composite through RenderService instead of Flutter's SDR
 * texture pipeline, and restores the Flutter texture surface on dispose (e.g. mini window).
 */
export default class HdrVideoView extends PlatformView {
  readonly viewId: number;
  private readonly playerId: number;
  private surfaceId: string | null = null;
  private disposed: boolean = false;

  constructor(viewId: number, playerId: number) {
    super();
    this.viewId = viewId;
    this.playerId = playerId;
  }

  getType(): string {
    return HDR_VIDEO_VIEW_TYPE;
  }

  getView(): WrappedBuilder<[Params]> {
    return new WrappedBuilder(buildHdrVideo);
  }

  onSurfaceReady(surfaceId: string): void {
    if (this.disposed || this.playerId < 0 || surfaceId.length === 0) {
      return;
    }
    this.surfaceId = surfaceId;
    VideoPlayerPlugin.setExternalSurface(this.playerId, surfaceId);
  }

  onSurfaceDestroyed(): void {
    if (this.playerId >= 0 && this.surfaceId !== null) {
      const old = this.surfaceId;
      this.surfaceId = null;
      VideoPlayerPlugin.clearExternalSurface(this.playerId, old);
    }
  }

  dispose(): void {
    this.disposed = true;
    if (this.playerId >= 0 && this.surfaceId !== null) {
      const old = this.surfaceId;
      this.surfaceId = null;
      VideoPlayerPlugin.clearExternalSurface(this.playerId, old);
    }
  }
}
