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
    state.system = 2;
    state.density = -1;
    state.densities = [];
    const stage = {
        setCustomDensity(density) {
            if (state.denied) throw new Error("unsupported");
            state.densities.push(density);
            state.density = density;
        },
    };
    state.rect = { width: 2000, height: 3200 };
    const timers = new Map();
    let timer = 0;
    const wnd = {
        getWindowProperties: () => ({ windowRect: state.rect }),
        getGlobalRect: () => state.actual ?? state.rect,
        getWindowDensityInfo: () => ({ systemDensity: state.system }),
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
        clearTimeout: id => timers.delete(id),
        setTimeout: callback => { timers.set(++timer, callback); return timer; },
        require: name => name === "@kit.ArkUI" ? {
            window: { WindowStatusType: status, AvoidAreaType: { TYPE_SYSTEM: 0 } },
        } : { deviceInfo: { sdkApiVersion }, hilog: { warn() {} } },
    });
    const ui = { px2vp: n => n / (state.density > 0 ? state.density : 2) };
    const tablet = new module.exports.TabletWindow(wnd, ui, top => { state.padding = top; }, stage);
    tablet.start();
    const drain = () => {
        for (const [id, callback] of timers) {
            timers.delete(id);
            callback();
        }
    };
    return { events, state, tablet, wnd, drain };
}

test("tablet viewport stays enabled across floating, maximized and fullscreen transitions", () => {
    const main = readFileSync(resolve(__dirname, "../entry/src/main/ets/pages/Main.ets"), "utf8");
    assert.match(main, /\.metaViewport\(this\.useDeviceViewport\)/);
    assert.match(main, /this\.useDeviceViewport = Utils\.isTablet\(\) \|\| ua\.includes\('Mobile'\)/);
    assert.doesNotMatch(main, /DensityProbe|补偿开|补偿关/);
});

test("smart window changes only the remaining viewport scale after reaching the density limit", () => {
    const { state, events, tablet, drain } = setup();
    const scales = [], layouts = [];
    state.rect = { width: 2880, height: 1920 };
    state.actual = { width: 1733, height: 1156 };
    tablet.setPage(layout => layouts.push(layout), scale => scales.push(scale));
    drain();
    assert.deepEqual(state.densities, [3.32]);
    assert.deepEqual(scales, []);
    state.actual.width = 1400;
    events.get("windowRectChange")();
    state.actual.width = 1280;
    events.get("windowRectChange")();
    drain();
    assert.deepEqual(state.densities, [3.32, 4]);
    assert.deepEqual(scales, [1.125]);
    events.get("windowSizeChange")();
    drain();
    assert.deepEqual(layouts, ["desktop"]);
    assert.deepEqual(scales, [1.125]);
    state.actual.width = 960;
    events.get("windowRectChange")();
    drain();
    assert.deepEqual(scales, [1.125, 1.5]);
    state.actual.width = 1733;
    events.get("windowRectChange")();
    drain();
    assert.equal(state.density, 3.32);
    assert.equal(scales.at(-1), 1);
    tablet.dispose();
    assert.equal(state.density, -1);
    assert.equal(events.size, 0);
});

test("restore on exit and cancel stale drag callbacks for freeform, split, maximized and full windows", () => {
    for (const next of [status.FLOATING, status.SPLIT_SCREEN, status.MAXIMIZE, status.FULL_SCREEN]) {
        const { state, events, tablet, drain } = setup();
        const scales = [];
        state.actual = { width: 800, height: 1280 };
        tablet.setPage(() => {}, scale => scales.push(scale));
        drain();
        assert.equal(state.density, 4);
        events.get("windowRectChange")();
        state.status = next;
        state.free = next === status.FLOATING;
        events.get(state.free ? "freeWindowModeChange" : "windowStatusChange")();
        assert.equal(state.density, -1);
        drain();
        assert.deepEqual(scales, [1.25, 1]);
        assert.deepEqual(state.densities, [4, -1]);
        tablet.dispose();
    }
});

test("density never feeds back into the layout breakpoint, including during navigation", () => {
    const { state, events, tablet, drain } = setup();
    state.rect = { width: 1600, height: 1000 };
    state.actual = { width: 640, height: 400 };
    const layouts = [], scales = [];
    const load = () => tablet.setPage(l => layouts.push(l), s => scales.push(s));
    load();
    drain();
    events.get("avoidAreaChange")();
    drain();
    assert.deepEqual(layouts, ["desktop"]);
    tablet.setPage(undefined);
    load();
    drain();
    assert.deepEqual(layouts, ["desktop", "desktop"]);
    assert.deepEqual(scales, [1.25, 1.25]);
    state.system = 1.5;
    events.get("systemDensityChange")();
    drain();
    assert.equal(state.density, 3.75);
    assert.equal(scales.at(-1), 1);
    events.get("windowRectChange")();
    tablet.dispose();
    drain();
    assert.equal(state.density, -1);
});

test("use the viewport when custom density is unavailable and clear it on invalid measurements", () => {
    const { state, events, tablet, drain, wnd } = setup(18);
    const scales = [];
    state.denied = true;
    state.actual = { width: 1000, height: 1600 };
    tablet.setPage(() => {}, s => scales.push(s));
    drain();
    assert.deepEqual(scales, [2]);
    state.actual.width = 0;
    events.get("windowRectChange")();
    drain();
    assert.deepEqual(scales, [2, 1]);
    state.denied = false;
    state.actual.width = 1200;
    events.get("windowSizeChange")();
    drain();
    assert.equal(state.density, 3.33);
    wnd.getGlobalRect = () => { throw new Error("window unavailable"); };
    events.get("windowRectChange")();
    drain();
    assert.equal(state.density, -1);
    tablet.dispose();
});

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

test("portrait smart windows use the mobile layout even when scaled from a wide viewport", () => {
    const { tablet, events, state, drain } = setup();
    const layouts = [];
    tablet.setPage(layout => layouts.push(layout));
    drain();
    assert.deepEqual(layouts, ["mobile"]);
    state.rect = { width: 2400, height: 1600 };
    events.get("windowSizeChange")();
    assert.equal(layouts.at(-1), "");
    drain();
    assert.equal(layouts.at(-1), "desktop");
    state.status = status.SPLIT_SCREEN;
    state.rect = { width: 1198, height: 2000 };
    events.get("windowStatusChange")();
    drain();
    assert.equal(layouts.at(-1), "mobile");
    state.rect.width = 1200;
    events.get("windowSizeChange")();
    drain();
    assert.equal(layouts.at(-1), "desktop");
    state.status = status.FLOATING;
    state.free = true;
    state.rect.width = 900;
    events.get("freeWindowModeChange")();
    drain();
    assert.equal(layouts.at(-1), "desktop");
    tablet.dispose();
});

test("resize bursts, page transitions and disposal cancel stale layout requests", () => {
    const { tablet, state, events, drain } = setup();
    const layouts = [];
    const send = layout => layouts.push(layout);
    tablet.setPage(send);
    state.status = status.FULL_SCREEN;
    events.get("windowStatusChange")();
    drain();
    assert.deepEqual(layouts, ["desktop"]);
    state.status = status.FLOATING;
    events.get("windowStatusChange")();
    tablet.setPage(undefined);
    drain();
    assert.deepEqual(layouts, ["desktop", ""]);
    tablet.setPage(send);
    drain();
    assert.equal(layouts.at(-1), "mobile");
    state.status = status.FULL_SCREEN;
    events.get("windowStatusChange")();
    tablet.dispose();
    drain();
    assert.deepEqual(layouts, ["desktop", "", "mobile", ""]);
});

test("temporarily unavailable size does not suppress the system inset", () => {
    const { tablet, wnd, state, events, drain } = setup();
    wnd.isInFreeWindowMode = () => { throw new Error("switching"); };
    wnd.getWindowProperties = () => { throw new Error("no size"); };
    const layouts = [];
    tablet.setPage(layout => layouts.push(layout));
    state.height = 88;
    events.get("windowSizeChange")();
    drain();
    assert.equal(state.padding, 44);
    assert.deepEqual(layouts, []);
    tablet.dispose();
});
