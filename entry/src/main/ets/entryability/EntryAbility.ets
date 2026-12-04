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

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { emitter, screenLock } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import BuildProfile from 'BuildProfile';
import { Utils } from '../pages/Utils';

/**
 * 主程序入口点。
 *
 * @author <a href="https://88250.b3log.org">Liang Ding</a>
 * @version 1.0.0.3, Nov 4, 2025
 * @since 3.1.14
 */
export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Utils.workspaceOpened();
    // 在创建 Web 组件前按构建模式设置调试权限，发布版保持关闭。
    webview.WebviewController.setWebDebuggingAccess(BuildProfile.DEBUG);
    hilog.info(0x0000, "siyuan", 'ability onCreate [launchParam=' + JSON.stringify(launchParam) + "]");
    AppStorage.setOrCreate('abilityContext', this.context);
    this.handleOIDCCallback(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Utils.workspaceOpened();
    hilog.info(0x0000, "siyuan", 'ability onNewWant [launchParam=' + JSON.stringify(launchParam) + "]");
    this.handleOIDCCallback(want);
  }

  private handleOIDCCallback(want: Want): void {
    const uri = want.uri ?? "";
    const lowerCaseURI = uri.toLowerCase();
    if (lowerCaseURI !== "siyuan:/oidc-callback" && !lowerCaseURI.startsWith("siyuan:/oidc-callback?")) {
      return;
    }
    AppStorage.setOrCreate("oidcCallback", uri);
    AppStorage.set("oidcCallback", uri);
    emitter.emit("oidcCallback");
  }

  async onDestroy(): Promise<void> {
    hilog.info(0x0000, "siyuan", 'ability onDestroy');
    await Utils.exitFromAbilityDestroy();
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    hilog.info(0x0000, "siyuan", 'ability onWindowStageCreate');

    const wnd = windowStage.getMainWindowSync();
    AppStorage.setOrCreate('workspaceMainWindow', wnd);
    try {
      wnd.setWindowLayoutFullScreen(true);
      wnd.setSpecificSystemBarEnabled('status', false);
      wnd.setSpecificSystemBarEnabled('navigationIndicator', false);
    } catch (e) {
      hilog.error(0x0000, "siyuan", "set main window system bar failed: " + e);
    }

    try {
      await Utils.initAppearance(this);
      hilog.info(0x0000, "siyuan", "init appearance done");
    } catch (e) {
      hilog.error(0x0000, "siyuan", "init appearance failed, continue startup: " + e);
      AppStorage.setOrCreate('startupError', 'initAppearance: ' + e);
    }

    let firstRun = true;
    try {
      firstRun = Utils.isFirstRun(this);
    } catch (e) {
      hilog.error(0x0000, "siyuan", "detect first run failed: " + e);
    }

    if (firstRun) {
      hilog.info(0x0000, "siyuan", "loading agreement");
      try {
        await windowStage.loadContent("pages/Agreement");
      } catch (e) {
        hilog.error(0x0000, "siyuan", "load agreement page failed, fallback to main: " + e);
        AppStorage.setOrCreate('startupError', 'loadContent(Agreement): ' + e);
        await windowStage.loadContent("pages/Main");
      }
    } else {
      hilog.info(0x0000, "siyuan", "loading main");
      try {
        await windowStage.loadContent("pages/Main");
      } catch (e) {
        hilog.error(0x0000, "siyuan", "load main page failed: " + e);
        AppStorage.setOrCreate('startupError', 'loadContent(Main): ' + e);
      }
    }
    hilog.info(0x0000, "siyuan", "content loaded");
  }

  onWindowStageDestroy(): void {
    AppStorage.delete('workspaceMainWindow');
    // Main window is destroyed, release UI related resources
    hilog.info(0x0000, "siyuan", 'ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(0x0000, "siyuan", 'ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(0x0000, "siyuan", 'ability onBackground');
    screenLock.isScreenLocked().then((locked: boolean) => {
      if (locked) {
        emitter.emit("systemLocked");
      }
    });
  }
};
