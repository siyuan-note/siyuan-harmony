import { webview } from "@kit.ArkWeb";
import { cryptoFramework } from "@kit.CryptoArchitectureKit";
import { JSHarmony } from "./JSHarmony";

export const EDITOR_ORIGIN: string = "http://127.0.0.1:6806";
const WORKSPACE_PATHS: string[] = [
  "/stage/build/mobile/",
  "/stage/build/mobile/index.html",
  "/stage/build/desktop/",
  "/stage/build/desktop/index.html"
];
const EDITOR_PATHS: string[] = ["/check-auth", ...WORKSPACE_PATHS];
const BRIDGE_NAME: string = "SiYuanHarmonyEditorNative";
const BRIDGE_METHODS: string[] = [
  "exportByDefault", "openMarkdownEditor", "saveExportFile", "saveExportFileV2", "shareAsset",
  "openExternal", "openAuthURL", "getOIDCCallback", "print", "getScreenWidthPx", "getSystemFonts",
  "supportsReviewFullscreen", "setReviewFullscreen", "changeStatusBarColor", "readClipboard", "readHTMLClipboard", "readSiYuanHTMLClipboard",
  "writeClipboard", "writeHTMLClipboard", "writeSiYuanHTMLClipboard", "returnDesktop", "exit",
  "showKeyboard", "hideKeyboard", "setWebViewFocusable", "setNativeTextSelectionMenuDisabled",
  "sendNotification", "cancelNotification"
];
const BRIDGE_PERMISSION: string = "{\"javascriptProxyPermission\":{\"urlPermissionList\":[" +
  "{\"scheme\":\"http\",\"host\":\"127.0.0.1\",\"port\":\"6806\",\"path\":\"\"}]}}";

export function isEditorOrigin(url: string): boolean {
  return url === EDITOR_ORIGIN || url.startsWith(EDITOR_ORIGIN + "/");
}

export function isEditorPage(url: string): boolean {
  const page = url.split("#")[0].split("?")[0];
  return isEditorOrigin(page) && EDITOR_PATHS.includes(page.slice(EDITOR_ORIGIN.length));
}

// 智慧悬浮窗的原生密度有上限。剩余比例交给视口处理，让菜单和指针事件共用布局坐标。
export function tabletViewportScript(scale: number): string {
  return `(() => {
    if (window !== window.top || location.origin !== ${JSON.stringify(EDITOR_ORIGIN)} ||
        !${JSON.stringify(WORKSPACE_PATHS)}.includes(location.pathname)) return;
    const meta = document.querySelector('meta[name="viewport"]');
    if (!meta) return;
    const key = "data-harmony-viewport";
    const original = meta.getAttribute(key);
    const scale = ${scale};
    if (scale <= 1) {
      if (original !== null) {
        meta.content = original;
        meta.removeAttribute(key);
      }
      return;
    }
    if (original === null) meta.setAttribute(key, meta.content);
    const options = (original ?? meta.content).split(",").filter(value =>
      !["width", "height", "initial-scale", "maximum-scale", "minimum-scale"].includes(value.trim().split("=")[0]));
    options.push("initial-scale=" + scale, "minimum-scale=" + scale, "maximum-scale=" + scale);
    meta.content = options.join(",");
  })()`;
}

export function createEditorBridgeCapability(): string {
  const bytes = cryptoFramework.createRandom().generateRandomSync(32).data;
  let capability = "";
  for (let i = 0; i < bytes.length; i++) {
    capability += bytes[i].toString(16).padStart(2, "0");
  }
  return capability;
}

export function editorBridgeBootstrap(capability: string): string {
  // 原生代理由 ArkWeb 注册到各帧，只有可信顶层页面的闭包持有调用凭据。
  return `(() => {
    if (window !== window.top || location.origin !== ${JSON.stringify(EDITOR_ORIGIN)} ||
      !${JSON.stringify(EDITOR_PATHS)}.includes(location.pathname)) return;
    const capability = ${JSON.stringify(capability)};
    const name = ${JSON.stringify(BRIDGE_NAME)};
    let native = window[name];
    const bridge = Object.create(null);
    for (const method of ${JSON.stringify(BRIDGE_METHODS)}) {
      bridge[method] = (...args) => {
        native = native || window[name];
        return native[method](capability, ...args);
      };
    }
    Object.defineProperty(window, "JSHarmony", { value: Object.freeze(bridge) });
  })();`;
}

export class EditorBridge {
  private readonly bridge: JSHarmony;
  private readonly web: webview.WebviewController;
  private readonly capability: string;

  constructor(bridge: JSHarmony, web: webview.WebviewController, capability: string) {
    this.bridge = bridge;
    this.web = web;
    this.capability = capability;
  }

  register(): void {
    this.web.registerJavaScriptProxy(this, BRIDGE_NAME, BRIDGE_METHODS, [], BRIDGE_PERMISSION);
  }

  dispose(): void {
    this.web.deleteJavaScriptRegister(BRIDGE_NAME);
  }

  private trustedBridge(capability: string): JSHarmony {
    if (capability !== this.capability) {
      throw new Error("Untrusted editor bridge caller");
    }
    // 使用 ArkWeb 提供的调用帧 URL；主 WebView 的当前页面必须是可信工作空间入口。
    const caller = this.web.getLastJavascriptProxyCallingFrameUrl();
    const current = this.web.getUrl();
    if (!caller || !current || !isEditorPage(caller) || caller.split("#")[0] !== current.split("#")[0]) {
      throw new Error("Untrusted editor bridge caller");
    }
    return this.bridge;
  }

  exportByDefault(capability: string, url: string): void {
    this.trustedBridge(capability).exportByDefault(url);
  }

  openMarkdownEditor(capability: string): void {
    this.trustedBridge(capability).openMarkdownEditor();
  }

  saveExportFile(capability: string, url: string): Promise<void> {
    return this.trustedBridge(capability).saveExportFile(url);
  }

  saveExportFileV2(capability: string, url: string, requestID: string): Promise<void> {
    return this.trustedBridge(capability).saveExportFileV2(url, requestID);
  }

  shareAsset(capability: string, url: string): Promise<void> {
    return this.trustedBridge(capability).shareAsset(url);
  }

  openExternal(capability: string, url: string): void {
    this.trustedBridge(capability).openExternal(url);
  }

  openAuthURL(capability: string, url: string): void {
    this.trustedBridge(capability).openAuthURL(url);
  }

  getOIDCCallback(capability: string): string {
    return this.trustedBridge(capability).getOIDCCallback();
  }

  print(capability: string, title: string, html: string): Promise<void> {
    return this.trustedBridge(capability).print(title, html);
  }

  getScreenWidthPx(capability: string): Promise<number> {
    return this.trustedBridge(capability).getScreenWidthPx();
  }

  getSystemFonts(capability: string): Promise<string> {
    return this.trustedBridge(capability).getSystemFonts();
  }

  supportsReviewFullscreen(capability: string): boolean {
    return this.trustedBridge(capability).supportsReviewFullscreen();
  }

  setReviewFullscreen(capability: string, enabled: boolean): void {
    this.trustedBridge(capability).setReviewFullscreen(enabled);
  }

  changeStatusBarColor(capability: string, color: string, appearanceMode: number): void {
    this.trustedBridge(capability).changeStatusBarColor(color, appearanceMode);
  }

  readClipboard(capability: string): string {
    return this.trustedBridge(capability).readClipboard();
  }

  readHTMLClipboard(capability: string): string {
    return this.trustedBridge(capability).readHTMLClipboard();
  }

  readSiYuanHTMLClipboard(capability: string): string {
    return this.trustedBridge(capability).readSiYuanHTMLClipboard();
  }

  writeClipboard(capability: string, text: string): boolean {
    return this.trustedBridge(capability).writeClipboard(text);
  }

  writeHTMLClipboard(capability: string, text: string, html: string): boolean {
    return this.trustedBridge(capability).writeHTMLClipboard(text, html);
  }

  writeSiYuanHTMLClipboard(capability: string, text: string, html: string, siyuanHTML: string): boolean {
    return this.trustedBridge(capability).writeSiYuanHTMLClipboard(text, html, siyuanHTML);
  }

  returnDesktop(capability: string): void {
    this.trustedBridge(capability).returnDesktop();
  }

  exit(capability: string): void {
    this.trustedBridge(capability).exit();
  }

  showKeyboard(capability: string): void {
    this.trustedBridge(capability).showKeyboard();
  }

  hideKeyboard(capability: string): void {
    this.trustedBridge(capability).hideKeyboard();
  }

  setWebViewFocusable(capability: string, focusable: boolean): void {
    this.trustedBridge(capability).setWebViewFocusable(focusable);
  }

  setNativeTextSelectionMenuDisabled(capability: string, disabled: boolean): void {
    this.trustedBridge(capability).setNativeTextSelectionMenuDisabled(disabled);
  }

  sendNotification(capability: string, channel: string, title: string, body: string, delayInSeconds: number): Promise<number> {
    return this.trustedBridge(capability).sendNotification(channel, title, body, delayInSeconds);
  }

  cancelNotification(capability: string, id: number): Promise<void> {
    return this.trustedBridge(capability).cancelNotification(id);
  }
}
