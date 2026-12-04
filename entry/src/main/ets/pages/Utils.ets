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

import { fileUri, fileIo as fs } from '@kit.CoreFileKit';
import {
  abilityAccessCtrl,
  bundleManager,
  common,
  OpenLinkOptions,
  Permissions,
  UIAbility,
  Want
} from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import napi from 'libentry.so';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { PrintParam } from './Print';
import { connection, http } from '@kit.NetworkKit';
import { LANSyncMDNS } from './LANSyncMDNS';
import { webview } from '@kit.ArkWeb';
import { MarkdownLifetime } from '../markdown/MarkdownLifetime';

interface SystemExitResponse {
  code: number;
}

/**
 * 工具类。
 *
 * @author <a href="https://88250.b3log.org">Liang Ding</a>
 * @version 1.4.0.1, Apr 3, 2026
 * @since 3.1.14
 */
@Component
export struct Utils {
  private static terminating: boolean = false;

  static isTerminating(): boolean {
    return Utils.terminating;
  }

  public static appVer =
    bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION).versionName;
  public static appVerCode =
    bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION)
      .versionCode.toString();
  public static bundleName =
    bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION).name;

  private static async checkPermissionGrant(permission: Permissions): Promise<boolean> {
    let atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    let grantStatus: abilityAccessCtrl.GrantStatus = abilityAccessCtrl.GrantStatus.PERMISSION_DENIED;
    let tokenId: number = 0;
    try {
      let bundleInfo: bundleManager.BundleInfo =
        await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      let appInfo: bundleManager.ApplicationInfo = bundleInfo.appInfo;
      tokenId = appInfo.accessTokenId;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      console.error(`Failed to get bundle info for self. Code is ${err.code}, message is ${err.message}`);
    }

    try {
      grantStatus = await atManager.checkAccessToken(tokenId, permission);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      console.error(`Failed to check access token. Code is ${err.code}, message is ${err.message}`);
    }

    return grantStatus == abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  }

  private static async firstReqPermissionFormUser(permissions: Array<Permissions>) {
    let atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    const data = await atManager.requestPermissionsFromUser(Utils.getContext(), permissions)
    let grantStatus: Array<number> = data.authResults;
    return grantStatus.every(s => s == 0)
  }

  private static async reqPermissionsFromUser(permissions: Array<Permissions>) {
    let atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    try {
      const isAuth = await Utils.firstReqPermissionFormUser(permissions)
      if (isAuth) {
        return true
      }

      return await new Promise<boolean>((resolve, reject) => {
        const uiContext = Utils.getUIContext();
        const context = Utils.getContext();
        uiContext.showAlertDialog({
          title: "系统提示",
          message: "必须要授权才能使用，是否前往应用进行授权",
          autoCancel: false,
          primaryButton: {
            value: "取消",
            action: () => {
              resolve(false)
            }
          },
          secondaryButton: {
            value: "前往授权",
            action: async () => {
              const secondAuthResults = await atManager.requestPermissionOnSetting(context, permissions)
              const isSecondAuth =
                secondAuthResults.every(s => s == abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED)
              if (!isSecondAuth) {
                const isAuth = await Utils.firstReqPermissionFormUser(permissions)
                resolve(isAuth)
              } else {
                resolve(true)
              }
            }
          }
        })
      })

    } catch (err) {
      const error = err as BusinessError
      console.error(`Failed to request permissions from user. Code is ${error.code}, message is ${error.message}`);
    }
    return false
  }

  static async requestPermissions(permissions: Permissions[]) {
    const ps = permissions.map((s) => {
      return Utils.checkPermissionGrant(s).then(isSuccess => {
        if (isSuccess) {
          return true
        }
        return Promise.reject(s)
      })
    })

    const s = await Promise.allSettled(ps)
    const rejectedPs = s.filter(item => item.status === "rejected").map(item => {
      return (item as PromiseRejectedResult).reason as Permissions;
    });

    if (rejectedPs.length == 0) {
      return true
    }
    return await Utils.reqPermissionsFromUser(rejectedPs)
  }

  private static async saveCookiesBeforeExit(): Promise<void> {
    let timerID: number = -1;
    try {
      // 等待 Cookie 落盘，超时后继续退出，避免保存异常阻塞应用关闭。
      await Promise.race([
        webview.WebCookieManager.saveCookieAsync(),
        new Promise<void>((_, reject) => {
          timerID = setTimeout(() => {
            reject(new Error("Save cookies timed out"));
          }, 2000);
        })
      ]);
    } catch (err) {
      hilog.error(0x0000, "siyuan", "save cookies before exit failed: " + err);
    } finally {
      if (timerID !== -1) {
        clearTimeout(timerID);
      }
    }
  }

  static async exit(): Promise<void> {
    if (Utils.terminating) {
      return;
    }
    Utils.terminating = true;
    if (MarkdownLifetime.hasDocuments() && !await MarkdownLifetime.prepareQuit()) {
      Utils.terminating = false;
      return;
    }
    hilog.info(0x0000, "siyuan", "exit siyuan app")
    await Utils.saveCookiesBeforeExit();
    LANSyncMDNS.shared.stop();
    try {
      const context = Utils.getContext()
      context.terminateSelf();
      backgroundTaskManager.stopBackgroundRunning(context);
    } catch (err) {
      let code = (err as BusinessError).code;
      let message = (err as BusinessError).message;
      hilog.error(0x0000, "siyuan", `terminateSelf failed, code is ${code}, message is ${message}`);
    }

    try {
      napi.exit();
    } catch (err) {
      hilog.error(0x0000, "siyuan", "exit kernel failed: " + err);
    }
  }

  static workspaceOpened(): void {
    MarkdownLifetime.workspaceOpened();
    Utils.terminating = false;
  }

  static async exitFromAbilityDestroy(): Promise<void> {
    const workspace = MarkdownLifetime.workspaceToken();
    if (Utils.terminating) {
      return;
    }
    if (MarkdownLifetime.deferWorkspaceExit(() => Utils.exitFromAbilityDestroy())) {
      return;
    }
    Utils.terminating = true;
    hilog.info(0x0000, "siyuan", "exit siyuan app from ability destroy")
    await Utils.saveCookiesBeforeExit();
    if (!MarkdownLifetime.isCurrentWorkspace(workspace)) return;
    LANSyncMDNS.shared.stop();

    try {
      if (napi.isHttpServing()) {
        const exitCode = await Utils.requestKernelExit(false);
        if (!MarkdownLifetime.isCurrentWorkspace(workspace)) return;
        if (typeof exitCode === "number" && exitCode !== 0 && napi.isHttpServing()) {
          hilog.warn(0x0000, "siyuan", "graceful kernel exit failed [code=" + exitCode + "]");
          await Utils.requestKernelExit(true);
        }
      }
    } catch (err) {
      hilog.error(0x0000, "siyuan", "graceful kernel exit failed: " + err);
    }

    if (!MarkdownLifetime.isCurrentWorkspace(workspace)) return;
    try {
      backgroundTaskManager.stopBackgroundRunning(Utils.getContext());
    } catch (err) {
      hilog.error(0x0000, "siyuan", "stop background running failed: " + err);
    }

    try {
      napi.exit();
    } catch (err) {
      hilog.error(0x0000, "siyuan", "exit kernel failed: " + err);
    }
  }

  private static async requestKernelExit(force: boolean): Promise<number | undefined> {
    const request = http.createHttp();
    try {
      const response = await request.request("http://127.0.0.1:6806/api/system/exit", {
        method: http.RequestMethod.POST,
        header: {
          "Content-Type": "application/json"
        },
        extraData: JSON.stringify({
          force: force,
          setCurrentWorkspace: true,
          execInstallPkg: 1
        }),
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        connectTimeout: 1000,
        readTimeout: 600000
      });
      if (response.responseCode !== 200 || typeof response.result !== "string") {
        throw new Error("unexpected kernel exit response [status=" + response.responseCode + "]");
      }
      return (JSON.parse(response.result) as SystemExitResponse).code;
    } catch (err) {
      hilog.error(0x0000, "siyuan", "request kernel exit failed [force=" + force + "]: " + err);
      return undefined;
    } finally {
      try {
        request.destroy();
      } catch (err) {
        hilog.debug(0x0000, "siyuan", "destroy kernel exit request failed: " + err);
      }
    }
  }

  static async print(filename: string, html: string) {
    const param = new PrintParam();
    param.filename = filename;
    param.html = html;
    Utils.getUIContext().getRouter().pushUrl({
      url: "pages/Print",
      params: param,
    });
  }

  static isFirstRun(ability: UIAbility): boolean {
    const workspaceBaseDir = ability.context.filesDir + "/workspaces"
    return !fs.accessSync(workspaceBaseDir);
  }

  static openByDefaultBrowser(url: string) {
    if (!url) {
      return;
    }

    if (url.startsWith("#")) {
      return;
    }

    if (url.startsWith("/")) {
      url = "http://127.0.0.1:6806" + url;
    }

    const context = Utils.getContext();

    if (url.startsWith("file://")) {
      const filePath = url.substring("file://".length);
      const uri = fileUri.getUriFromPath(filePath);
      let link: string = 'filemanager://openDirectory';
      let openLinkOptions: OpenLinkOptions = {
        parameters: {
          'fileUri': uri
        }
      };
      try {
        context.openLink(link, openLinkOptions).catch((err: BusinessError) => {
          hilog.error(0x0000, "siyuan", "open link failed: " + err);
        });
      } catch (err) {
        hilog.error(0x0000, "siyuan", "open link failed: " + err);
      }
      return
    }

    const wantInfo: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: url
    }
    context.startAbility(wantInfo);
  }

  static async initAppearance(ability: UIAbility) {
    let needUnzip = true;
    try {
      needUnzip = Utils.needUnzipAssets(ability);
    } catch (e) {
      hilog.error(0x0000, "siyuan", "check appearance version failed: " + e);
    }
    if (!needUnzip) {
      hilog.info(0x0000, "siyuan", "do not need unzip appearance [" + Utils.appVerCode + "]");
      return;
    }

    const appDir = ability.context.filesDir + "/app/";
    try {
      fs.rmdirSync(appDir);
    } catch (e) {
      hilog.error(0x0000, "siyuan", "remove app dir [" + appDir + "] failed: " + e)
    }
    await Utils.unzipAsset(ability);
    const f = fs.openSync(appDir + "/VERSION", fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    fs.writeSync(f.fd, Utils.appVerCode);
    fs.closeSync(f);
  }

  static async unzipAsset(ability: UIAbility): Promise<void> {
    hilog.info(0x0000, "siyuan", "unzipping appearance [" + Utils.appVerCode + "]");
    const raw = ability.context.resourceManager.getRawFileContentSync("app.zip");
    hilog.info(0x0000, "siyuan", "read app.zip raw size [" + raw.byteLength + "]");
    const appZipData = raw.buffer;
    const appZip = ability.context.tempDir + "/app.zip";
    const appZipFile = fs.openSync(appZip, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(appZipFile.fd, appZipData);
    fs.closeSync(appZipFile);
    hilog.info(0x0000, "siyuan", "wrote app.zip to [" + appZip + "]");
    const appDir = ability.context.filesDir + "/app/";
    try {
      fs.mkdirSync(appDir);
    } catch (e) {
      // ignore File exists
    }
    napi.unzip(appZip, appDir);
    hilog.info(0x0000, "siyuan", "unzipped appearance [" + Utils.appVerCode + "]");
  }

  static needUnzipAssets(ability: UIAbility): boolean {
    const verFilePath = ability.context.filesDir + "/app/VERSION";
    if (!fs.accessSync(verFilePath)) {
      return true
    }
    return fs.readTextSync(verFilePath) != Utils.appVerCode;
  }

  static isPhone(): boolean {
    return "phone" === deviceInfo.deviceType
  }

  static isTablet(): boolean {
    return "tablet" === deviceInfo.deviceType
  }

  static isPC(): boolean {
    return "2in1" === deviceInfo.deviceType
  }

  static getIPAddressList(): string {
    try {
      let net = connection.getDefaultNetSync();
      if (!net) {
        hilog.warn(0x0000, "siyuan", "get network failed");
        return "127.0.0.1";
      }

      let props = connection.getConnectionPropertiesSync(net);
      if (!props) {
        hilog.warn(0x0000, "siyuan", "get network properties failed");
        return "127.0.0.1";
      }

      let ips: string[] = [];
      for (let i = 0; i < props.linkAddresses.length; i++) {
        const linkAddress = props.linkAddresses[i];
        if (linkAddress.address && 1 === linkAddress.address.family && "127.0.0.1" != linkAddress.address.address) {
          ips.push(linkAddress.address.address);
        }
      }

      ips.push("127.0.0.1");
      return ips.join(",");
    } catch (e) {
      hilog.warn(0x0000, "siyuan", "get IP address list failed: " + e)
      return "127.0.0.1";
    }
  }

  static getContext(): common.UIAbilityContext {
    const context = AppStorage.get<common.UIAbilityContext>('abilityContext');
    if (!context) {
      throw new Error("Failed to get the abilityContext")
    }
    return context;
  }

  private static uiContext: UIContext;

  static setUIContext(uiContext: UIContext) {
    Utils.uiContext = uiContext;
  }

  static getUIContext(): UIContext {
    return Utils.uiContext;
  }

  build() {
  }
}
