const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { test } = require("node:test");
const { runInNewContext } = require("node:vm");
const ts = require(require.resolve("typescript", {
    paths: [process.env.SIYUAN_APP_DIR || resolve(__dirname, "../../siyuan/app")],
}));

const source = ts.transpileModule(readFileSync(resolve(__dirname, "../entry/src/main/ets/pages/TabletWindow.ets"), "utf8"), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;
const status = { FULL_SCREEN: 1, MAXIMIZE: 2, MINIMIZE: 3, FLOATING: 4, SPLIT_SCREEN: 5 };

function setup(sdkApiVersion = 22) {
    const events = new Map();
    const state = { status: status.FLOATING, free: false, height: 64, top: 0 };
    const wnd = {
        getWindowStatus: () => state.status,
        isInFreeWindowMode: () => state.free,
        getTitleButtonRect: () => {
            if (state.free) return { width: 128, height: 32 };
            throw new Error("unsupported");
        },
        getWindowAvoidArea: type => {
            assert.equal(type, 0);
            return { topRect: { top: state.top, height: state.height } };
        },
        on: (name, callback) => events.set(name, callback),
        off: (name, callback) => { assert.equal(events.get(name), callback); events.delete(name); },
    };
    const module = { exports: {} };
    runInNewContext(source, {
        module, exports: module.exports,
        require: name => name === "@kit.ArkUI" ? {
            window: { WindowStatusType: status, AvoidAreaType: { TYPE_SYSTEM: 0 } },
        } : { deviceInfo: { sdkApiVersion }, hilog: { warn() {} } },
    });
    const tablet = new module.exports.TabletWindow(wnd, { px2vp: n => n / 2 }, top => { state.padding = top; });
    tablet.start();
    return { events, state, tablet, wnd };
}

test("smart floating and split windows avoid only the uncovered top area", () => {
    const { events, state, tablet } = setup();
    assert.equal(state.padding, 32);
    tablet.setContentTop(32);
    assert.equal(state.padding, 0);
    state.status = status.SPLIT_SCREEN;
    state.top = 4;
    state.height = 80;
    events.get("windowStatusChange")();
    assert.equal(state.padding, 10);
    state.height = 0;
    events.get("avoidAreaChange")();
    assert.equal(state.padding, 0);
    tablet.dispose();
    assert.equal(events.size, 0);
});

test("freeform and fullscreen restore the whole window on new and older SDKs", () => {
    for (const version of [18, 22]) {
        const { state, events, tablet } = setup(version);
        assert.equal(state.padding, 32);
        state.free = true;
        events.get(version === 22 ? "freeWindowModeChange" : "windowSizeChange")();
        assert.equal(state.padding, 0);
        state.free = false;
        events.get("windowSizeChange")();
        assert.equal(state.padding, 32);
        state.status = status.FULL_SCREEN;
        events.get("windowStatusChange")();
        assert.equal(state.padding, 0);
        tablet.dispose();
        assert.equal(events.size, 0);
    }
});
