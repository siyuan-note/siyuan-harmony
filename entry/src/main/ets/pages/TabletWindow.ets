import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';

function isFreeWindow(wnd: window.Window): boolean {
  // 旧版系统没有自由多窗状态接口，沿用原生三键区域判断。
  if (deviceInfo.sdkApiVersion >= 22) {
    return wnd.isInFreeWindowMode();
  }
  try {
    const rect = wnd.getTitleButtonRect();
    return rect.width > 0 && rect.height > 0;
  } catch {
    return false;
  }
}

export class TabletWindow {
  private wnd: window.Window;
  private ui: UIContext;
  private updateTop: (top: number) => void;
  private contentTop: number = 0;
  private active: boolean = false;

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

  private refresh = (): void => {
    if (!this.active) return;
    let top = 0;
    try {
      const status = this.wnd.getWindowStatus();
      const floating = status === window.WindowStatusType.FLOATING && !isFreeWindow(this.wnd);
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
  };

  private logFailure(error: BusinessError): void {
    hilog.warn(0x0000, 'siyuan', 'update tablet window failed: ' + error.message);
  }
}
