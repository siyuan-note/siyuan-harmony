const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { test } = require("node:test");
const { runInNewContext } = require("node:vm");
const ts = require(require.resolve("typescript", {
    paths: [process.env.SIYUAN_APP_DIR || resolve(__dirname, "../../siyuan/app")],
}));

const source = readFileSync(resolve(__dirname, "../entry/src/main/ets/pages/EditorBridge.ets"), "utf8");
const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
});
const moduleExports = {};
runInNewContext(outputText, { exports: moduleExports, require: () => ({}) });
const { EDITOR_ORIGIN, EditorBridge, editorBridgeBootstrap, isEditorOrigin } = moduleExports;
const capability = "editor-session-credential";
const mobile = EDITOR_ORIGIN + "/stage/build/mobile/";

test("tablet viewport restores the original keyboard and viewport options after repeated resizing", () => {
    const original = "width=device-width,height=device-height,interactive-widget=resizes-visual," +
        "initial-scale=1,maximum-scale=1,viewport-fit=cover,user-scalable=no";
    const attributes = new Map();
    const meta = {
        content: original,
        getAttribute: key => attributes.get(key) ?? null,
        setAttribute: (key, value) => attributes.set(key, value),
        removeAttribute: key => attributes.delete(key),
    };
    const window = {};
    window.top = window;
    const document = { querySelector: selector => selector === 'meta[name="viewport"]' ? meta : null };
    const apply = (scale, path, origin = EDITOR_ORIGIN) =>
        runInNewContext(moduleExports.tabletViewportScript(scale), { window, document, location: { origin, pathname: path } });
    for (const path of ["/stage/build/mobile/", "/stage/build/desktop/index.html"]) {
        apply(1.125, path);
        apply(1.5, path);
        assert.equal(meta.content, "interactive-widget=resizes-visual,viewport-fit=cover,user-scalable=no," +
            "initial-scale=1.5,minimum-scale=1.5,maximum-scale=1.5");
        apply(1, path);
        assert.equal(meta.content, original);
        assert.equal(attributes.size, 0);
    }
    apply(1.5, "/check-auth");
    apply(1.5, "/stage/build/desktop/", "https://example.org");
    apply(1.5, "/stage/build/markdown/");
    window.top = {};
    apply(1.5, "/stage/build/mobile/");
    assert.equal(meta.content, original);
    assert.equal(attributes.size, 0);
});

test("ArkWeb uses an exact kernel origin and unregisters the editor proxy", () => {
    const calls = [];
    const editor = new EditorBridge({}, {
        registerJavaScriptProxy: (object, name, methods, asyncMethods, permission) =>
            calls.push({ object, name, methods: Array.from(methods), asyncMethods: Array.from(asyncMethods),
                permission: JSON.parse(permission) }),
        deleteJavaScriptRegister: name => calls.push(name),
    }, capability);
    editor.register();
    const [{ object, name, methods, asyncMethods, permission }] = calls;
    assert.equal(object, editor);
    assert.notEqual(name, "JSHarmony");
    assert.deepEqual(asyncMethods, []);
    assert.deepEqual(permission.javascriptProxyPermission.urlPermissionList,
        [{ scheme: "http", host: "127.0.0.1", port: "6806", path: "" }]);
    for (const method of methods) {
        assert.throws(() => editor[method]("unrecognized"), /Untrusted editor bridge caller/);
    }
    editor.dispose();
    assert.equal(calls[1], name);
    assert.equal(isEditorOrigin(mobile), true);
    assert.equal(isEditorOrigin("http://127.0.0.1:6807/"), false);
    assert.equal(isEditorOrigin("https://example.test/"), false);
});

test("only the trusted top-level editor and sign-in pages receive the JavaScript facade", async () => {
    const native = {
        readClipboard: value => value === capability ? "clipboard" : "",
        getSystemFonts: value => Promise.resolve(value === capability ? "[]" : ""),
    };
    const script = editorBridgeBootstrap(capability);
    for (const [origin, pathname, mainFrame] of [
        [EDITOR_ORIGIN, "/stage/build/mobile/", false],
        [EDITOR_ORIGIN, "/assets/document.html", true],
        ["https://example.test", "/stage/build/mobile/", true],
    ]) {
        const window = { SiYuanHarmonyEditorNative: native };
        window.top = mainFrame ? window : {};
        runInNewContext(script, { window, location: { origin, pathname } });
        assert.equal(window.JSHarmony, undefined);
    }
    for (const pathname of ["/stage/build/mobile/", "/stage/build/desktop/index.html", "/check-auth"]) {
        const window = {};
        window.top = window;
        runInNewContext(script, { window, location: { origin: EDITOR_ORIGIN, pathname } });
        window.SiYuanHarmonyEditorNative = native;
        assert.equal(window.JSHarmony.readClipboard(), "clipboard");
        assert.equal(await window.JSHarmony.getSystemFonts(), "[]");
    }
});

test("review hides only the phone status bar and keeps it hidden across delayed appearance updates", async () => {
    const code = readFileSync(resolve(__dirname, "../entry/src/main/ets/pages/JSHarmony.ets"), "utf8");
    const methods = code.slice(code.indexOf("private reviewFullscreen:"), code.indexOf("private parseColor("));
    const calls = [];
    const wnd = {
        setWindowSystemBarProperties: async () => {},
        setWindowBackgroundColor: () => {},
        setWindowLayoutFullScreen: () => {},
        setSpecificSystemBarEnabled: async (key, enabled) => calls.push([key, enabled]),
    };
    let phone = true;
    let delayed;
    const impl = runInNewContext(ts.transpileModule(`class Bridge { parseColor() { return 0; } ${methods} } new Bridge();`, {
        compilerOptions: { target: ts.ScriptTarget.ES2022 },
    }).outputText, {
        Utils: { isPhone: () => phone, isTablet: () => !phone, isPC: () => false, getContext: () => ({}) },
        AppStorage: { get: () => wnd }, hilog: { info: () => {} }, window: { getLastWindow: async () => wnd },
        setTimeout: callback => { delayed = callback; },
    });
    const editor = new EditorBridge(impl, { getLastJavascriptProxyCallingFrameUrl: () => mobile, getUrl: () => mobile }, capability);
    assert.equal(editor.supportsReviewFullscreen(capability), true);
    impl.changeStatusBarColor("#ffffffff", 0);
    await Promise.resolve();
    editor.setReviewFullscreen(capability, true);
    editor.setReviewFullscreen(capability, true);
    delayed();
    editor.setReviewFullscreen(capability, false);
    phone = false;
    assert.equal(editor.supportsReviewFullscreen(capability), false);
    editor.setReviewFullscreen(capability, true);
    assert.deepEqual(calls, [["status", false], ["status", false], ["navigationIndicator", true], ["status", true]]);
});

test("native dispatch also verifies the actual calling URL and current editor page", () => {
    let caller = mobile;
    let current = mobile;
    let writes = 0;
    const editor = new EditorBridge({ writeClipboard: () => { writes++; return true; } }, {
        getLastJavascriptProxyCallingFrameUrl: () => caller,
        getUrl: () => current,
    }, capability);
    assert.equal(editor.writeClipboard(capability, "text"), true);
    for (const blocked of ["", "https://example.test/", EDITOR_ORIGIN + "/assets/document.html",
        EDITOR_ORIGIN + "/stage/build/desktop/"]) {
        caller = blocked;
        assert.throws(() => editor.writeClipboard(capability, "text"), /Untrusted editor bridge caller/);
    }
    caller = mobile;
    current = "https://example.test/";
    assert.throws(() => editor.writeClipboard(capability, "text"), /Untrusted editor bridge caller/);
    assert.equal(writes, 1);
});
