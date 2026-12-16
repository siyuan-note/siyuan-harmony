import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';

function isFreeWindow(wnd: window.Window): boolean {
  // 旧版系统没有自由多窗状态接口，沿用原生三键区域判断。
  if (deviceInfo.sdkApiVersion >= 22) {
    try {
      return wnd.isInFreeWindowMode();
    } catch {
      // 窗口切换时可能暂时读不到状态，继续检查三键区域。
    }
  }
  try {
    const rect = wnd.getTitleButtonRect();
    return rect.width > 0 && rect.height > 0;
  } catch {
    return false;
  }
}

// 智慧悬浮窗可能由系统整体缩放，竖向窗口的逻辑宽度仍可达到平板宽度。
function getLayout(wnd: window.Window, ui: UIContext, status: window.WindowStatusType, floating: boolean): string {
  if (status === window.WindowStatusType.FULL_SCREEN || status === window.WindowStatusType.MAXIMIZE) {
    return 'desktop';
  }
  if (!floating && status !== window.WindowStatusType.SPLIT_SCREEN) {
    return status === window.WindowStatusType.FLOATING ? 'desktop' : '';
  }
  try {
    const rect = wnd.getWindowProperties().windowRect;
    if (rect.width <= 0 || rect.height <= 0) return '';
    // 布局断点始终以系统密度为基准，不能让密度补偿反过来触发布局切换。
    let width = ui.px2vp(rect.width);
    try {
      const system = wnd.getWindowDensityInfo().systemDensity;
      if (system > 0) width = rect.width / system;
    } catch {
      // 无密度信息时保持系统换算。
    }
    return width < 600 || (floating && rect.width < rect.height) ? 'mobile' : 'desktop';
  } catch {
    // 尺寸暂不可用时保留当前界面，仍需独立处理系统避让区。
    return '';
  }
}

export class TabletWindow {
  private wnd: window.Window;
  private ui: UIContext;
  private updateTop: (top: number) => void;
  private contentTop: number = 0;
  private active: boolean = false;
  private publish?: (layout: string) => void;
  private layoutTimer: number = -1;
  private published: string = '';
  private stage?: window.WindowStage;
  private updateViewport?: (scale: number) => void;
  private density: number = -1;
  private scale: number = 1;
  private scaleTimer: number = -1;

  constructor(wnd: window.Window, ui: UIContext, updateTop: (top: number) => void,
    stage?: window.WindowStage) {
    this.stage = stage;
    this.wnd = wnd;
    this.ui = ui;
    this.updateTop = updateTop;
  }

  start(): void {
    this.active = true;
    try {
      this.wnd.on('windowSizeChange', this.refresh);
      this.wnd.on('windowStatusChange', this.refresh);
      this.wnd.on('avoidAreaChange', this.refresh);
      if (deviceInfo.sdkApiVersion >= 22) {
        this.wnd.on('freeWindowModeChange', this.refresh);
      }
      this.wnd.on('windowRectChange', this.scheduleScale);
      this.wnd.on('systemDensityChange', this.refresh);
    } catch (error) {
      this.logFailure(error as BusinessError);
    }
    this.refresh();
  }

  dispose(): void {
    this.active = false;
    clearTimeout(this.scaleTimer);
    this.setDensity(-1);
    this.setPage(undefined);
    try {
      this.wnd.off('windowSizeChange', this.refresh);
      this.wnd.off('windowStatusChange', this.refresh);
      this.wnd.off('avoidAreaChange', this.refresh);
      if (deviceInfo.sdkApiVersion >= 22) {
        this.wnd.off('freeWindowModeChange', this.refresh);
      }
      this.wnd.off('windowRectChange', this.scheduleScale);
      this.wnd.off('systemDensityChange', this.refresh);
    } catch (error) {
      this.logFailure(error as BusinessError);
    }
  }

  setContentTop(top: number): void {
    if (Number.isFinite(top) && top !== this.contentTop) {
      this.contentTop = top;
      this.refresh();
    }
  }

  setPage(publish?: (layout: string) => void, updateViewport?: (scale: number) => void): void {
    clearTimeout(this.layoutTimer);
    this.updateViewport = updateViewport;
    this.scale = 1;
    this.publish = publish;
    this.published = '';
    if (publish) this.refresh();
  }

  private setDensity(density: number): void {
    if (density === this.density || !this.stage) return;
    try {
      this.stage.setCustomDensity(density);
      this.density = density;
    } catch (error) {
      this.logFailure(error as BusinessError);
    }
  }

  private setScale(scale: number): void {
    if (this.scale === scale) return;
    this.updateViewport?.(scale);
    this.scale = scale;
  }

  // 拖动时系统可能只改变显示矩形，布局尺寸不变。合并连续事件，避免每帧重排 Web。
  private scheduleScale = (): void => {
    if (!this.active) return;
    clearTimeout(this.scaleTimer);
    this.scaleTimer = setTimeout(() => {
      if (!this.active) return;
      try {
        if (this.wnd.getWindowStatus() === window.WindowStatusType.FLOATING && !isFreeWindow(this.wnd)) {
          const logical = this.wnd.getWindowProperties().windowRect;
          const actual = this.wnd.getGlobalRect();
          const system = this.wnd.getWindowDensityInfo().systemDensity;
          if (logical.width > 0 && logical.height > 0 && actual.width > 0 && actual.height > 0 &&
            system >= 0.5 && system <= 4 && actual.width < logical.width * 0.99) {
            const needed = system * logical.width / actual.width;
            this.setDensity(Math.min(4, Math.round(needed * 100) / 100));
            const remaining = needed / (this.density > 0 ? this.density : system);
            this.setScale(remaining > 1.01 ? Math.min(4, Math.round(remaining * 1000) / 1000) : 1);
            return;
          }
        }
      } catch (error) {
        this.logFailure(error as BusinessError);
      }
      this.setDensity(-1);
      this.setScale(1);
    }, 100);
  };

  private scheduleLayout(layout: string): void {
    clearTimeout(this.layoutTimer);
    if (!this.publish || layout === this.published) return;
    // 及时撤销上一次请求，避免在保存或等待输入结束期间切换到过期的布局。
    if (this.published) {
      this.published = '';
      this.publish('');
    }
    if (!layout) return;
    this.layoutTimer = setTimeout(() => {
      this.published = layout;
      this.publish?.(layout);
    }, 300);
  }

  private refresh = (): void => {
    if (!this.active) return;
    let top = 0;
    let layout = '';
    let floating = false;
    try {
      const status = this.wnd.getWindowStatus();
      floating = status === window.WindowStatusType.FLOATING && !isFreeWindow(this.wnd);
      if (this.publish) layout = getLayout(this.wnd, this.ui, status, floating);
      if (floating || status === window.WindowStatusType.SPLIT_SCREEN) {
        const rect = this.wnd.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect;
        if (rect.height > 0) {
          // 避让区使用窗口像素坐标，扣除 ArkUI 已经避让的部分。
          top = Math.max(0, this.ui.px2vp(rect.top + rect.height) - this.contentTop);
        }
      }
    } catch (error) {
      this.logFailure(error as BusinessError);
    }
    if (floating) {
      this.scheduleScale();
    } else {
      clearTimeout(this.scaleTimer);
      this.setDensity(-1);
      this.setScale(1);
    }
    this.updateTop(top);
    this.scheduleLayout(layout);
  };

  private logFailure(error: BusinessError): void {
    hilog.warn(0x0000, 'siyuan', 'update tablet window failed: ' + error.message);
  }
}
