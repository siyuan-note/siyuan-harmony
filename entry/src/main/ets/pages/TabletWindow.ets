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
    return ui.px2vp(rect.width) < 600 || (floating && rect.width < rect.height) ? 'mobile' : 'desktop';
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

  constructor(wnd: window.Window, ui: UIContext, updateTop: (top: number) => void) {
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
    } catch (error) {
      this.logFailure(error as BusinessError);
    }
    this.refresh();
  }

  dispose(): void {
    this.active = false;
    this.setPage(undefined);
    try {
      this.wnd.off('windowSizeChange', this.refresh);
      this.wnd.off('windowStatusChange', this.refresh);
      this.wnd.off('avoidAreaChange', this.refresh);
      if (deviceInfo.sdkApiVersion >= 22) {
        this.wnd.off('freeWindowModeChange', this.refresh);
      }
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

  setPage(publish?: (layout: string) => void): void {
    clearTimeout(this.layoutTimer);
    this.publish = publish;
    this.published = '';
    if (publish) this.refresh();
  }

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
    try {
      const status = this.wnd.getWindowStatus();
      const floating = status === window.WindowStatusType.FLOATING && !isFreeWindow(this.wnd);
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
    this.updateTop(top);
    this.scheduleLayout(layout);
  };

  private logFailure(error: BusinessError): void {
    hilog.warn(0x0000, 'siyuan', 'update tablet window failed: ' + error.message);
  }
}
