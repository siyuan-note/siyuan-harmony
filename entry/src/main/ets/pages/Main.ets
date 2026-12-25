/*
 * SiYuan - From thought to insight, with agents
 * Copyright (c) 2020-present, b3log.org
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError, deviceInfo, emitter } from '@kit.BasicServicesKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { http } from '@kit.NetworkKit';
import napi from 'libentry.so';
import { getLocalAssetDownloadPath, isNativeTextSelectionMenuDisabled, JSHarmony, SaveExportFileResultEventData } from './JSHarmony';
import { Utils } from './Utils';
import { window } from '@kit.ArkUI';
import { inputMethod } from '@kit.IMEKit';
import inputDevice from '@ohos.multimodalInput.inputDevice';
import { LANSyncMDNS } from './LANSyncMDNS';
import { kernelStartup } from "./KernelStartup";
import { TabletWindow } from './TabletWindow';
import { MainWindowControls } from './MainWindowControls';
import {
  createEditorBridgeCapability, EDITOR_ORIGIN, EditorBridge, editorBridgeBootstrap, isEditorOrigin, isEditorPage,
  tabletViewportScript
} from "./EditorBridge";

interface WorkspaceChoice {
  name: string;
  recent: boolean;
}

interface BootProgressData {
  progress: number;
}

interface BootProgressResponse {
  data?: BootProgressData;
}

interface FrontendStartupStatus {
  ready: boolean;
  failed: boolean;
  stage: string;
}

const MAIN_PAGE_LOAD_TIMEOUT: number = 30000;

/**
 * 主程序。
 *
 * @author <a href="https://88250.b3log.org">Liang Ding</a>
 * @version 1.2.0.2, Jul 27, 2026
 * @since 3.1.14
 */
@Entry
@Component
struct Main {
  controller: webview.WebviewController = new webview.WebviewController();
  private bootController: webview.WebviewController = new webview.WebviewController();
  private bootWebViewAttached: boolean = false;
  private pendingBootURL: string = "";
  @State private showBootPage: boolean = true;
  jsHarmony: JSHarmony = new JSHarmony();
  private readonly editorBridgeCapability: string = createEditorBridgeCapability();
  private editorBridge?: EditorBridge;
  private windowControls?: MainWindowControls;
  private tabletWindow?: TabletWindow;
  @State private tabletTop: number = 0;
  @State private useDeviceViewport: boolean = Utils.isTablet() || Utils.isPhone();
  private webViewAttached: boolean = false;
  @State isFocusable: boolean = false;
  @State keyBoards: Map<number, inputDevice.KeyboardType> = new Map();
  @State mediaPlaybackRequiresUserGesture: boolean = false;
  @State kernelPortWaiting: boolean = false;
  @State private workspaceChoices: WorkspaceChoice[] = [];
  @State private workspaceRetry: boolean = false;
  @State editMenuOptions: EditMenuOptions = {
    onCreateMenu: this.onCreateMenu,
    onMenuItemClick: this.onMenuItemClick
  };
  private bootProgressRequest?: http.HttpRequest;
  private bootProgressMonitorActive: boolean = false;
  private kernelBootCompleted: boolean = false;
  private mainPageNavigationStarted: boolean = false;
  private mainPageReady: boolean = false;
  private webViewRecoveryScheduled: boolean = false;
  private forceDefaultBootAppearance: boolean = false;
  private pageActive: boolean = true;
  private bootProgressMonitorGeneration: number = 0;
  private bootProgressPollTimerID: number = -1;
  private mainPageWatchdogID: number = -1;
  private mainPageReadinessGeneration: number = 0;
  private mainPageReadinessTimerID: number = -1;
  private mainPageStartupStage: string = "";
  private kernelStartInProgress: boolean = false;

  private deliverOIDCCallback(): void {
    const callback = AppStorage.get<string>('oidcCallback') ?? '';
    if (!callback) {
      return;
    }
    const script = "(() => { if (typeof window.handleOIDCCallback !== 'function') { return 'pending'; } " +
      'window.handleOIDCCallback(' + JSON.stringify(callback) + "); return 'handled'; })()";
    this.controller.runJavaScript(script).then((result: string) => {
      if (result === "handled") {
        AppStorage.delete('oidcCallback');
      }
    }).catch((error: BusinessError) => {
      hilog.error(0x0000, 'siyuan', 'deliver OIDC callback failed: ' + error.message);
    });
  }

  onCreateMenu(menuItems: Array<TextMenuItem>): Array<TextMenuItem> {
    return isNativeTextSelectionMenuDisabled() ? [] : menuItems;
  }

  onMenuItemClick(menuItem: TextMenuItem, textRange: TextRange): boolean {
    return false;
  }

  private async handlePermissionRequest(event: OnPermissionRequestEvent) {
    const request = event.request;
    const origin = request.getOrigin();
    const resources = request.getAccessibleResource();
    if ((origin !== "http://127.0.0.1:6806" && origin !== "http://127.0.0.1:6806/") ||
      resources.length !== 1 || resources[0] !== ProtectedResourceType.AUDIO_CAPTURE) {
      hilog.warn(0x0000, "siyuan",
        "deny web permission request from origin [" + origin + "], resources [" + JSON.stringify(resources) + "]");
      request.deny();
      return;
    }

    try {
      if (await Utils.requestPermissions(["ohos.permission.MICROPHONE"])) {
        request.grant(resources);
      } else {
        request.deny();
      }
    } catch (e) {
      hilog.error(0x0000, "siyuan", "request microphone permission failed: " + e);
      request.deny();
    }
  }

  build() {
    Stack() {
      Web({ src: '', controller: this.controller })
        .editMenuOptions(this.editMenuOptions)
        .darkMode(WebDarkMode.Auto)
        .javaScriptAccess(true)
        .javaScriptOnDocumentStart([
          { script: editorBridgeBootstrap(this.editorBridgeCapability), scriptRules: [EDITOR_ORIGIN] }
        ])
        .domStorageAccess(true)
        .imageAccess(true)
        .onlineImageAccess(true)
        .cacheMode(CacheMode.Online)
        .mediaPlayGestureAccess(this.mediaPlaybackRequiresUserGesture)
        .mixedMode(MixedMode.None)
        .zoomAccess(false)
        // 平板始终按页面声明的设备宽度排版。切换时关闭视口解析会让 ArkWeb 在恢复全屏后沿用缩小比例。
        .metaViewport(this.useDeviceViewport)
        .textZoomRatio(100)
        .backgroundColor($r('app.color.bgColor'))
        .focusable(this.isFocusable)
        .onPermissionRequest((event) => {
          if (event) {
            this.handlePermissionRequest(event);
          }
        })
        .onPageBegin((event) => {
          this.jsHarmony.setReviewFullscreen(false);
          this.tabletWindow?.setPage(undefined);
          this.windowControls?.disconnect();
          const url = event?.url;
          if (url && url.startsWith("http://127.0.0.1:6806/") &&
            0 > url.indexOf("/appearance/boot/")) {
            this.mediaPlaybackRequiresUserGesture = true;
            this.mainPageNavigationStarted = true;
            this.mainPageReady = false;
            this.mainPageStartupStage = "";
            this.scheduleMainPageWatchdog();
          }
        })
        .onPageEnd((event) => {
          const url = event?.url;
          if (this.isReadyMainPage(url)) {
            if (url?.startsWith(EDITOR_ORIGIN + "/stage/build/")) {
              this.tabletWindow?.setPage((layout: string) => {
                const script = "document.documentElement.setAttribute('data-harmony-window-layout'," +
                  JSON.stringify(layout) + ")";
                this.controller.runJavaScript(script).catch((error: BusinessError) => {
                  hilog.warn(0x0000, 'siyuan', 'send tablet layout failed: ' + error.message);
                });
              }, (scale: number) => {
                this.controller.runJavaScript(tabletViewportScript(scale)).catch((error: BusinessError) => {
                  hilog.warn(0x0000, 'siyuan', 'update tablet viewport failed: ' + error.message);
                });
              });
            }
            this.stopBootProgressMonitor();
            this.kernelBootCompleted = true;
            this.mainPageNavigationStarted = true;
            this.forceDefaultBootAppearance = false;
          }
        })
        .onErrorReceive((event) => {
          if (event && event.request.isMainFrame()) {
            hilog.error(0x0000, "siyuan",
              "main frame load failed [url=" + event.request.getRequestUrl() + "]");
            this.forceDefaultBootAppearance = true;
            this.mainPageReady = false;
            this.scheduleWebViewRecovery();
          }
        })
        .onHttpErrorReceive((event) => {
          if (event && event.request.isMainFrame()) {
            hilog.error(0x0000, "siyuan",
              "main frame HTTP error [url=" + event.request.getRequestUrl() + "]");
            this.forceDefaultBootAppearance = true;
            this.mainPageReady = false;
            this.scheduleWebViewRecovery();
          }
        })
        .onRenderExited(() => {
          this.jsHarmony.setReviewFullscreen(false);
          this.tabletWindow?.setPage(undefined);
          this.windowControls?.disconnect();
          hilog.error(0x0000, "siyuan", "web render process exited");
          this.forceDefaultBootAppearance = true;
          this.mainPageNavigationStarted = false;
          this.mainPageReady = false;
          this.scheduleWebViewRecovery();
        })
        .onRenderProcessNotResponding((data) => {
          if (this.mainPageReady || this.webViewRecoveryScheduled) {
            return;
          }
          hilog.error(0x0000, "siyuan", "web render process is not responding during startup [process=" +
            data.pid + ", reason=" + data.reason + "]");
          this.forceDefaultBootAppearance = true;
          this.mainPageNavigationStarted = false;
          this.mainPageReady = false;
          try {
            this.controller.terminateRenderProcess();
          } catch (e) {
            hilog.error(0x0000, "siyuan", "terminate unresponsive web render process failed: " + e);
          }
          this.scheduleWebViewRecovery();
        })
        .onControllerAttached(() => {
          const context = Utils.getContext();
          const filesDir = context.filesDir;
          const appDir = filesDir;
          const workspaceBaseDir = filesDir + "/workspaces"

          const ua =
            "SiYuan/" + Utils.appVer + " https://b3log.org/siyuan Harmony " + this.controller.getUserAgent();
          this.controller.setCustomUserAgent(ua);
          this.useDeviceViewport = Utils.isTablet() || ua.includes('Mobile');
          this.webViewAttached = true;
          const mainWindow = AppStorage.get<window.Window>('workspaceMainWindow');
          if (mainWindow) {
            try {
              this.windowControls = new MainWindowControls(mainWindow, this.controller, this.getUIContext());
              this.windowControls.register();
            } catch (error) {
              this.windowControls = undefined;
              hilog.warn(0x0000, 'siyuan', 'register native window controls failed: ' + error);
            }
          }
          this.editorBridge = new EditorBridge(this.jsHarmony, this.controller, this.editorBridgeCapability);
          this.editorBridge.register();

          emitter.on("isFocusableTrue", () => {
            this.isFocusable = true;
          });

          emitter.on("isFocusableFalse", () => {
            this.isFocusable = false;
            try {
              inputMethod.getController().stopInputSession();
            } catch (e) {
              hilog.error(0x0000, "siyuan", "stop input method session failed: " + e)
            }
          });

          emitter.on("systemLocked", () => {
            this.controller.runJavaScript("javascript:window.lockscreenByMode && window.lockscreenByMode()");
          });

          emitter.on("oidcCallback", () => {
            this.deliverOIDCCallback();
          });

          this.deliverOIDCCallback();

          emitter.on<SaveExportFileResultEventData>("saveExportFileResult", (eventData) => {
            const requestID = eventData.data?.requestID;
            const resultJSON = eventData.data?.resultJSON;
            if (!requestID || !resultJSON) {
              return;
            }
            const argumentsJSON = JSON.stringify([requestID, resultJSON]);
            this.controller.runJavaScript(
              "javascript:window.handleSaveExportFileResult && " +
                "window.handleSaveExportFileResult.apply(null," + argumentsJSON + ");");
          });

          hilog.info(0x0000, "siyuan",
            "appDir [" + appDir + "], workspaceBaseDir [" + workspaceBaseDir + "], ua [" + ua + "], isPhone [" +
            Utils.isPhone() + "]");
          void this.startKernel(appDir, workspaceBaseDir);
        })
        .onDownloadStart((event) => {
          if (!event) {
            return;
          }
          const assetPath = getLocalAssetDownloadPath(event.url);
          if (assetPath) {
            this.jsHarmony.saveExportFile(assetPath);
          }
        })
        .onOverrideUrlLoading((webResourceRequest) => {
          const url = webResourceRequest.getRequestUrl();
          if (!webResourceRequest.isMainFrame() || isEditorOrigin(url)) {
            return false;
          }
          const lowerURL = url.toLowerCase();
          if (lowerURL.startsWith("http://") || lowerURL.startsWith("https://")) {
            Utils.openByDefaultBrowser(url);
          }
          return true;
        })
        .onInterceptRequest((event) => {
          // POST 导航不会触发 onOverrideUrlLoading。
          if (event.request.isMainFrame() && !isEditorOrigin(event.request.getRequestUrl())) {
            const response = new WebResourceResponse();
            response.setResponseCode(403);
            response.setReasonMessage("Forbidden");
            response.setResponseData("");
            return response;
          }
          // SDK 用 null 表示继续加载，其返回类型未包含 null。
          return JSON.parse("null") as WebResourceResponse;
        })
        .onTouch((event: TouchEvent) => {
          if (!this.showBootPage) {
            this.windowControls?.handleTouch(event);
          }
          // 手指抬起时通知前端，用于清除长按多选定时器
          if (event.type === TouchType.Up) {
            this.controller.runJavaScript("javascript:window.dispatchEvent(new Event('nativePhysicalTouchUp'))");
          }
        })
      if (this.showBootPage) {
        // 启动页覆盖在主 WebView 上方，前端完成绘制后再销毁。
        Web({ src: '', controller: this.bootController })
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .imageAccess(true)
          .cacheMode(CacheMode.Online)
          .mediaPlayGestureAccess(false)
          .zoomAccess(false)
          .backgroundColor($r('app.color.bgColor'))
          .onControllerAttached(() => {
            this.bootWebViewAttached = true;
            this.bootController.setCustomUserAgent(
              "SiYuan/" + Utils.appVer + " https://b3log.org/siyuan Harmony " + this.bootController.getUserAgent());
            if (this.pendingBootURL) this.bootController.loadUrl(this.pendingBootURL);
          })
          .onOverrideUrlLoading((request) => {
            const url = request.getRequestUrl();
            if (request.isMainFrame() && url.startsWith("http://127.0.0.1:6806/") &&
              !url.startsWith("http://127.0.0.1:6806/appearance/boot/")) {
              this.kernelBootCompleted = true;
              this.stopBootProgressMonitor();
              this.navigateToMainPage();
              return true;
            }
            return request.isMainFrame() && !url.startsWith("http://127.0.0.1:6806/appearance/boot/");
          })
          .onErrorReceive((event) => {
            if (!event?.request.isMainFrame()) return;
            if (!this.forceDefaultBootAppearance) {
              this.forceDefaultBootAppearance = true;
              this.loadBootPage();
            } else {
              this.removeBootPage();
            }
          })
          .onRenderExited(() => {
            this.removeBootPage();
          })
      }
      if (this.workspaceChoices.length > 0 || this.workspaceRetry) {
        Scroll() {
          Column({ space: 32 }) {
            Image($r("app.media.startIcon"))
              .width(72)
              .height(72)
              .objectFit(ImageFit.Contain)
              .accessibilityText($r("app.string.workspace_choice"))
            Column() {
              if (this.workspaceRetry) {
                Text($r("app.string.workspace_choice_error"))
                  .fontSize(17)
                  .fontColor($r("sys.color.ohos_id_color_text_primary"))
                  .padding(16)
                Button($r("app.string.workspace_default"))
                  .margin({ bottom: 12 })
                  .onClick(() => {
                    const filesDir = Utils.getContext().filesDir;
                    void this.startKernel(filesDir, filesDir + "/workspaces", "", true);
                  })
                Button($r("app.string.workspace_reload"))
                  .margin({ bottom: 16 })
                  .onClick(() => {
                    const filesDir = Utils.getContext().filesDir;
                    void this.startKernel(filesDir, filesDir + "/workspaces");
                  })
              }
              ForEach(this.workspaceChoices, (choice: WorkspaceChoice, index: number) => {
                if (index > 0) {
                  Divider().color($r("sys.color.ohos_id_color_list_separator")).padding({ left: 56 })
                }
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 12 }) {
                    SymbolGlyph($r("sys.symbol.folder"))
                      .fontSize(22)
                      .fontColor([$r("sys.color.ohos_id_color_text_primary_activated")])
                    Text(choice.name)
                      .fontSize(17)
                      .fontColor($r("sys.color.ohos_id_color_text_primary"))
                      .layoutWeight(1)
                    if (choice.recent) {
                      Text($r("app.string.workspace_recent"))
                        .fontSize(12)
                        .fontColor($r("sys.color.ohos_id_color_text_primary_activated"))
                        .backgroundColor("#203B82F6")
                        .borderRadius(10)
                        .constraintSize({ maxWidth: "38%" })
                        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    }
                    SymbolGlyph($r("sys.symbol.chevron_right"))
                      .fontSize(16)
                      .fontColor([$r("sys.color.ohos_id_color_text_secondary")])
                  }
                  .width("100%")
                  .constraintSize({ minHeight: 68 })
                  .padding({ left: 16, right: 16, top: 14, bottom: 14 })
                }
                .width("100%")
                .backgroundColor(Color.Transparent)
                .onClick(() => {
                  const filesDir = Utils.getContext().filesDir;
                  void this.startKernel(filesDir, filesDir + "/workspaces", choice.name);
                })
              }, (choice: WorkspaceChoice) => choice.name)
            }
            .width("100%")
            .borderRadius(16)
            .clip(true)
            .backgroundColor($r("app.color.workspace_list"))
          }
          .width("100%")
          .constraintSize({ maxWidth: 556 })
          .padding({ top: 80, left: 18, right: 18, bottom: 48 })
        }
        .width("100%")
        .height("100%")
        .align(Alignment.Top)
        .backgroundColor($r("app.color.workspace_background"))
      }
      if (this.kernelPortWaiting) {
        Column() {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(32)
              .height(32)
              .color($r("app.color.start_main_color"))
              .margin({ bottom: 8 })
            Text($r("app.string.kernel_start_wait"))
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor($r("sys.color.ohos_id_color_text_primary"))
              .lineHeight(26)
              .textAlign(TextAlign.Center)
              .width("100%")
            Text($r("app.string.kernel_start_wait_hint"))
              .fontSize(14)
              .fontColor($r("sys.color.ohos_id_color_text_secondary"))
              .lineHeight(22)
              .textAlign(TextAlign.Center)
              .width("100%")
          }
          .width("100%")
          .constraintSize({ maxWidth: 360 })
        }
        .justifyContent(FlexAlign.Center)
        .width("100%")
        .height("100%")
        .padding({ left: 32, right: 32, top: 24, bottom: 24 })
        .backgroundColor($r("app.color.bgColor"))
      }
    }
    .width("100%")
    .padding({ top: this.tabletTop })
    .onAreaChange((_oldArea: Area, area: Area) => {
      this.tabletWindow?.setContentTop(Number(area.globalPosition.y));
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM]);
  }

  async aboutToAppear() {
    this.pageActive = true;
    const mainWindow = AppStorage.get<window.Window>('workspaceMainWindow');
    if (mainWindow && Utils.isTablet()) {
      this.tabletWindow = new TabletWindow(mainWindow, this.getUIContext(), (top: number) => {
        this.tabletTop = top;
      }, AppStorage.get<window.WindowStage>('workspaceWindowStage'));
      this.tabletWindow.start();
    }
    try {
      Utils.setUIContext(this.getUIContext());
    } catch (e) {
      hilog.error(0x0000, "siyuan", "set ui context failed: " + e);
    }

    await Utils.requestPermissions(["ohos.permission.READ_PASTEBOARD"]);

    if (!Utils.isPhone()) {
      this.isFocusable = true;
    }

    inputDevice.getDeviceList().then(data => {
      for (let i = 0; i < data.length; ++i) {
        inputDevice.getKeyboardType(data[i]).then(type => {
          if (type === inputDevice.KeyboardType.ALPHABETIC_KEYBOARD) {
            this.keyBoards.set(data[i], type);
            this.isFocusable = true;
          }
        });
      }
    });

    inputDevice.on("change", (data) => {
      inputDevice.getKeyboardType(data.deviceId).then((type) => {
        if (type === inputDevice.KeyboardType.ALPHABETIC_KEYBOARD && data.type === 'add') {
          this.keyBoards.set(data.deviceId, type);
          this.isFocusable = true;
        }
      });
      if (this.keyBoards.get(data.deviceId) === inputDevice.KeyboardType.ALPHABETIC_KEYBOARD &&
        data.type === 'remove') {
        this.keyBoards.delete(data.deviceId);
      }
    });

    if (napi.isHttpServing()) {
      if (this.kernelBootCompleted) {
        this.mainPageNavigationStarted = false;
        this.navigateToMainPage();
      } else {
        if (this.forceDefaultBootAppearance) {
          this.loadBootPage();
        }
        this.startBootProgressMonitor();
      }
    } else if (this.webViewAttached) {
      const filesDir = Utils.getContext().filesDir;
      void this.startKernel(filesDir, filesDir + "/workspaces");
    }
  }

  aboutToDisappear(): void {
    this.pageActive = false;
    this.tabletWindow?.dispose();
    this.tabletWindow = undefined;
    try {
      this.editorBridge?.dispose();
    } catch (error) {
      hilog.warn(0x0000, "siyuan", "dispose editor bridge failed: " + error);
    }
    this.editorBridge = undefined;
    try {
      this.windowControls?.dispose();
    } catch (error) {
      hilog.warn(0x0000, 'siyuan', 'dispose native window controls failed: ' + error);
    }
    this.cancelMainPageWatchdog();
    this.stopBootProgressMonitor();
  }

  private stopBootProgressMonitor(): void {
    this.bootProgressMonitorActive = false;
    this.bootProgressMonitorGeneration++;
    if (0 <= this.bootProgressPollTimerID) {
      clearTimeout(this.bootProgressPollTimerID);
      this.bootProgressPollTimerID = -1;
    }
    const request = this.bootProgressRequest;
    this.bootProgressRequest = undefined;
    if (request) {
      try {
        request.destroy();
      } catch (e) {
        hilog.debug(0x0000, "siyuan", "destroy boot progress request failed: " + e);
      }
    }
  }

  // 移动端容器启用桌面模式时，前端加载的是桌面 bundle（/stage/build/desktop/），
  // 它依赖 WebView 自身管理软键盘，不会调用 showKeyboard 桥接。此时不能禁用 WebView 焦点，
  // 否则软键盘收起一次后就再也无法重新获取焦点。https://github.com/siyuan-note/siyuan/issues/18028
  private isDesktopMode(): boolean {
    try {
      const url = this.controller.getUrl();
      return null != url && -1 < url.indexOf("/stage/build/desktop/");
    } catch (e) {
      return false;
    }
  }

  private listenKeyboard() {
    if (!Utils.isPhone()) {
      return;
    }

    if (0 < this.keyBoards.size) {
      return;
    }

    window.getLastWindow(this.getUIContext().getHostContext()).then(currentWindow => {
      currentWindow.on('keyboardHeightChange', (height) => {
        if (window.WindowStatusType.FLOATING === currentWindow.getWindowStatus()) {
          return;
        }

        if (height > 0) {
          this.controller.runJavaScript("javascript:showKeyboardToolbar()");
          this.isFocusable = true;
        } else {
          this.controller.runJavaScript("javascript:hideKeyboardToolbar()")
          // 桌面模式和物理键盘输入依赖 WebView 保持焦点，否则软键盘收起后无法继续输入
          if (1 > this.keyBoards.size && !this.isDesktopMode()) {
            this.isFocusable = false;
          }
        }
      });
    });
  }

  private async startKernel(appDir: string, workspaceBaseDir: string, selected: string = "",
    useDefault: boolean = false): Promise<void> {
    if (this.kernelStartInProgress || !this.canStartKernel()) {
      return;
    }
    this.kernelStartInProgress = true;
    try {
      if (!kernelStartup.hasStarted()) {
        // 在申请后台运行和开始启动计时前选择工作空间，恢复页面时不重复启动。
        if (!selected && !useDefault && this.loadWorkspaceChoices(workspaceBaseDir)) {
          return;
        }
        this.workspaceChoices = [];
        this.workspaceRetry = false;
        const context = getContext(this) as common.UIAbilityContext;
        const wantAgentInfo: wantAgent.WantAgentInfo = {
          wants: [{ bundleName: Utils.bundleName, abilityName: "EntryAbility" }],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: 0,
          actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        };
        hilog.info(0x0000, "siyuan", "start kernel in background");
        const wantAgentObj: WantAgent = await wantAgent.getWantAgent(wantAgentInfo);
        if (!this.canStartKernel()) {
          return;
        }
        await backgroundTaskManager.startBackgroundRunning(context,
          backgroundTaskManager.BackgroundMode.DATA_TRANSFER, wantAgentObj);
        if (!this.canStartKernel()) {
          return;
        }
        const localIPs = Utils.getIPAddressList();
        hilog.info(0x0000, "siyuan", "get local ips [" + localIPs + "]");
        const osVer: string = deviceInfo.osFullName.replace("OpenHarmony-", "");
        const started = await kernelStartup.start((): boolean => {
          // 旧进程退出时会重新写入当前工作空间，必须等端口释放后再确认选择并立即启动。
          // 等待端口期间其他页面可能已进入选择流程，旧的自动启动请求不能跳过选择。
          if (!selected && !useDefault && kernelStartup.workspaceChoiceRequired) {
            this.loadWorkspaceChoices(workspaceBaseDir);
            return false;
          }
          const chosen = useDefault ? napi.chooseDefaultWorkspace(workspaceBaseDir) :
            !selected || napi.chooseWorkspace(workspaceBaseDir, selected);
          if (!chosen) {
            this.getUIContext().getPromptAction().showToast({ message: $r("app.string.workspace_choice_error") });
            kernelStartup.workspaceChoiceRequired = true;
            this.loadWorkspaceChoices(workspaceBaseDir);
            return false;
          }
          napi.startKernel(appDir, workspaceBaseDir, localIPs, osVer);
          return true;
        }, () => this.canStartKernel(), (waiting: boolean) => {
          this.kernelPortWaiting = waiting;
        });
        if (!started || !this.canStartKernel()) {
          if ((this.workspaceChoices.length > 0 || this.workspaceRetry) && this.canStartKernel()) {
            await backgroundTaskManager.stopBackgroundRunning(context);
          }
          return;
        }
        LANSyncMDNS.shared.start(context);
        hilog.info(0x0000, "siyuan",
          "started kernel [appDir=" + appDir + ", workspaceBaseDir=" + workspaceBaseDir + ", localIPs=" + localIPs +
            ", osVer=" + osVer + "]");
      }
      if (!await this.waitFotKernelHttpServing()) {
        return;
      }
      this.loadBootPage();
      this.startBootProgressMonitor();
      hilog.info(0x0000, "siyuan", "load boot page");
      this.listenKeyboard();
    } catch (err) {
      hilog.error(0x0000, "siyuan", "start kernel in background failed: " + err);
      if (this.canStartKernel()) {
        void Utils.exit();
      }
    } finally {
      this.kernelStartInProgress = false;
      this.kernelPortWaiting = false;
    }
  }

  private loadWorkspaceChoices(base: string): boolean {
    try {
      this.workspaceChoices = JSON.parse(napi.workspaceChoices(base)) as WorkspaceChoice[];
      if (this.workspaceChoices.length > 0) {
        kernelStartup.workspaceChoiceRequired = true;
      }
    } catch (err) {
      hilog.error(0x0000, "siyuan", "load workspace choices failed: " + err);
      this.workspaceChoices = [];
      kernelStartup.workspaceChoiceRequired = true;
    }
    this.workspaceRetry = kernelStartup.workspaceChoiceRequired && this.workspaceChoices.length === 0;
    return kernelStartup.workspaceChoiceRequired;
  }

  private canStartKernel(): boolean {
    return this.pageActive && !Utils.isTerminating();
  }

  private loadBootPage(): void {
    this.mediaPlaybackRequiresUserGesture = false;
    this.mainPageNavigationStarted = false;
    this.mainPageReady = false;
    const safeParameter = this.forceDefaultBootAppearance ? "&appearance=0" : "";
    try {
      this.pendingBootURL = "http://127.0.0.1:6806/appearance/boot/index.html?v=" + Utils.appVer + safeParameter;
      this.showBootPage = true;
      if (this.bootWebViewAttached) this.bootController.loadUrl(this.pendingBootURL);
    } catch (e) {
      hilog.error(0x0000, "siyuan", "load boot page failed: " + e);
      this.forceDefaultBootAppearance = true;
      this.scheduleWebViewRecovery();
    }
  }

  private removeBootPage(): void {
    this.showBootPage = false;
    this.bootWebViewAttached = false;
    this.pendingBootURL = "";
  }

  private startBootProgressMonitor(): void {
    if (!this.pageActive) {
      return;
    }
    if (this.kernelBootCompleted) {
      this.navigateToMainPage();
      return;
    }
    if (this.bootProgressMonitorActive) {
      return;
    }

    this.bootProgressMonitorActive = true;
    const generation = ++this.bootProgressMonitorGeneration;
    this.pollBootProgress(generation);
  }

  private pollBootProgress(generation: number): void {
    if (!this.bootProgressMonitorActive || generation !== this.bootProgressMonitorGeneration) {
      return;
    }

    const request = http.createHttp();
    this.bootProgressRequest = request;
    request.request("http://127.0.0.1:6806/api/system/bootProgress", {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: 1000,
      readTimeout: 1000
    }, (error: BusinessError, response: http.HttpResponse) => {
      if (this.bootProgressRequest === request) {
        this.bootProgressRequest = undefined;
      }
      try {
        request.destroy();
      } catch (e) {
        hilog.debug(0x0000, "siyuan", "destroy boot progress request failed: " + e);
      }

      let completed = false;
      if (!error && 200 === response.responseCode && typeof response.result === "string") {
        try {
          const result = JSON.parse(response.result) as BootProgressResponse;
          completed = (result.data?.progress ?? 0) >= 100;
        } catch (e) {
          completed = false;
        }
      }

      if (!this.bootProgressMonitorActive || generation !== this.bootProgressMonitorGeneration) {
        return;
      }
      if (completed) {
        this.stopBootProgressMonitor();
        this.kernelBootCompleted = true;
        this.navigateToMainPage();
        return;
      }
      this.bootProgressPollTimerID = setTimeout(() => {
        this.bootProgressPollTimerID = -1;
        this.pollBootProgress(generation);
      }, 200);
    });
  }

  private navigateToMainPage(): void {
    if (!this.kernelBootCompleted || !this.pageActive) {
      return;
    }
    this.scheduleMainPageWatchdog();
    if (this.mainPageReady) {
      this.mainPageNavigationStarted = true;
      this.cancelMainPageWatchdog();
      return;
    }
    if (this.mainPageNavigationStarted) {
      return;
    }

    this.mediaPlaybackRequiresUserGesture = true;
    this.mainPageNavigationStarted = true;
    this.mainPageReady = false;
    this.forceDefaultBootAppearance = false;
    try {
      this.controller.loadUrl(EDITOR_ORIGIN + "/");
    } catch (e) {
      hilog.error(0x0000, "siyuan", "load main page failed: " + e);
      this.mainPageNavigationStarted = false;
      this.scheduleWebViewRecovery();
    }
  }

  private isReadyMainPage(url?: string): boolean {
    return !!url && isEditorPage(url);
  }

  private scheduleMainPageWatchdog(): void {
    if (!this.kernelBootCompleted || !this.pageActive) {
      return;
    }
    this.cancelMainPageWatchdog();
    this.mainPageWatchdogID = setTimeout(() => {
      this.mainPageWatchdogID = -1;
      if (!this.kernelBootCompleted || !this.pageActive) {
        return;
      }
      if (this.mainPageReady) {
        return;
      }

      hilog.error(0x0000, "siyuan", "main page load timed out, reload it");
      this.mainPageNavigationStarted = false;
      this.navigateToMainPage();
    }, MAIN_PAGE_LOAD_TIMEOUT);
    this.pollMainPageReadiness(this.mainPageReadinessGeneration);
  }

  private cancelMainPageWatchdog(): void {
    this.mainPageReadinessGeneration++;
    if (0 <= this.mainPageReadinessTimerID) {
      clearTimeout(this.mainPageReadinessTimerID);
      this.mainPageReadinessTimerID = -1;
    }
    if (0 <= this.mainPageWatchdogID) {
      clearTimeout(this.mainPageWatchdogID);
      this.mainPageWatchdogID = -1;
    }
  }

  private pollMainPageReadiness(generation: number): void {
    if (generation !== this.mainPageReadinessGeneration || !this.pageActive) return;
    const script = `JSON.stringify({
      ready: Boolean(window.siyuan && window.siyuan.isReady) || location.pathname === '/check-auth',
      failed: document.documentElement.getAttribute('data-startup-state') === 'failed',
      stage: document.documentElement.getAttribute('data-startup-stage') || ''
    })`;
    try {
      this.controller.runJavaScript(script).then((result: string) => {
        if (generation !== this.mainPageReadinessGeneration || !this.pageActive) return;
        const decoded = JSON.parse(result) as FrontendStartupStatus | string;
        const status = typeof decoded === "string" ? JSON.parse(decoded) as FrontendStartupStatus : decoded;
        if (status.ready || status.failed) {
          this.mainPageReady = status.ready;
          this.removeBootPage();
          this.cancelMainPageWatchdog();
          return;
        }
        if (status.stage && status.stage !== this.mainPageStartupStage) {
          this.mainPageStartupStage = status.stage;
          this.scheduleMainPageWatchdog();
          return;
        }
        this.scheduleReadinessPoll(generation);
      }).catch(() => {
        // 导航期间脚本未就绪时保留启动页，继续轮询直到成功或触发超时恢复。
        this.scheduleReadinessPoll(generation);
      });
    } catch (e) {
      this.scheduleReadinessPoll(generation);
    }
  }

  private scheduleReadinessPoll(generation: number): void {
    if (generation !== this.mainPageReadinessGeneration || !this.pageActive) return;
    this.mainPageReadinessTimerID = setTimeout(() => {
      this.mainPageReadinessTimerID = -1;
      this.pollMainPageReadiness(generation);
    }, 250);
  }

  private scheduleWebViewRecovery(): void {
    if (this.webViewRecoveryScheduled) {
      return;
    }
    this.mainPageReady = false;
    this.webViewRecoveryScheduled = true;
    setTimeout(() => {
      this.webViewRecoveryScheduled = false;
      if (!this.canStartKernel() || !napi.isHttpServing()) {
        return;
      }
      if (this.kernelBootCompleted) {
        this.mainPageNavigationStarted = false;
        this.navigateToMainPage();
      } else {
        this.mainPageNavigationStarted = false;
        this.forceDefaultBootAppearance = true;
        this.loadBootPage();
        this.startBootProgressMonitor();
      }
    }, 300);
  }

  async waitFotKernelHttpServing(): Promise<boolean> {
    while (this.canStartKernel()) {
      await this.sleep(10);
      if (!this.canStartKernel()) {
        return false;
      }
      const ok = napi.isHttpServing();
      hilog.debug(0x0000, "siyuan", "http serving [" + ok + "]");
      if (ok) {
        return true;
      }
    }
    return false;
  }

  async sleep(mills: number) {
    await new Promise<void>(resolve => setTimeout(resolve, mills))
  }

  onBackPress(): boolean | void {
    hilog.debug(0x0000, "siyuan", "on back pressed")
    this.controller.runJavaScript("javascript:window.goBack ? window.goBack() : window.history.back()");
    return true;
  }
}
