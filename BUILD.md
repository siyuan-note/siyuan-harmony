# 鸿蒙版构建与排查指南

本工程把**两个独立来源**合并成一个可安装的 HAP。理解这两者的边界，是排查问题的前提——
很多"应用起不来"的现象，本质是两个源之间没接上。

本文档覆盖：产物构成、从零复现构建、真机运行、故障排查，以及合并回 `main` 的注意事项。

> 上游的原始构建流程（内核编译、OCR 运行时、前端资源打包）见
> [README.md](README.md#construction-guide)；本文档补充本分支的差异与实操细节。

---

## 这个 HAP 由什么组成

### 两个来源

| | 源 A：鸿蒙壳 | 源 B：思源本体 |
|---|---|---|
| **仓库** | [`siyuan-note/siyuan-harmony`](https://github.com/siyuan-note/siyuan-harmony) | [`siyuan-note/siyuan`](https://github.com/siyuan-note/siyuan) |
| **语言** | ArkTS + C++ | Go + TypeScript |
| **提供什么** | 应用骨架：Ability、页面路由、权限、NAPI 桥、应用清单与图标 | 真正的功能：Go 内核（HTTP 服务 / SQLite / 块模型）+ Web 前端（编辑器 UI） |
| **产物形态** | `ets/modules.abc`、`libs/arm64-v8a/libentry.so`、`resources.index`、`module.json` | `libs/arm64-v8a/libkernel.so`、`resources/rawfile/app.zip` |
| **本工程版本** | 3.8.12 基线 | 内核源码 `v3.8.12` 标签 |
| **改动方式** | 本分支直接修改（见第七节） | 不改源码，只编译并在编译参数上适配 OHOS |

一句话区分：**壳决定"应用怎么被系统和用户碰到"，思源本体决定"打开后能做什么"。**

### 合成流程

```
源 A：siyuan-harmony（鸿蒙壳）
  │  entry/src/main/ets/      ArkTS 页面、Ability、路由
  │  entry/src/main/cpp/      NAPI 桥 → 编译出 libentry.so
  │  resources/ + module.json5 清单、图标、权限
  │
  ├──────────────┐
  │              │
  │        hvigor assembleHap
  │              │
  │              ▼
  │        ┌─────────────┐
  │        │     HAP     │  约 114 MB
  │        └─────────────┘
  │              ▲
  │              │
  └──────────────┘
                 │
源 B：siyuan（思源本体）
  │  kernel/  ──交叉编译──►  entry/libs/arm64-v8a/libkernel.so   （约 148 MB）
  │  app/     ──前端构建──►  entry/src/main/resources/rawfile/app.zip（约 65 MB）
  │
  └──► 拷入壳工程对应目录，hvigor 一并打包
```

关键点：**源 B 不参与源 A 的编译**。它只是把两个成品文件"放进"壳工程的指定目录，
hvigor 再按普通资源打包。所以内核或前端出问题，不会在编译期暴露，只会在运行时暴露。

### 运行时怎么协作

```
HAP 启动
  └─ EntryAbility（壳）
       ├─ 解压 app.zip → filesDir/app/          ← 源 B 的前端
       ├─ 加载 libentry.so（NAPI 桥）           ← 源 A 的原生层
       │    └─ 内部依赖 libkernel.so            ← 源 B 的内核
       ├─ libkernel.so 启动本地 HTTP 服务（随机端口）
       └─ WebView 加载 filesDir/app/index.html
            └─ 前端通过 http://127.0.0.1:<port> 与内核通信
```

这条链路断在任一环，表现都是"停在启动图"或"白屏"，所以第八节按现象给了排查表。

### 版本对应关系

| 组件 | 版本 | 备注 |
|---|---|---|
| 壳工程 | 3.8.12 基线 | `siyuan-harmony` 仓库 |
| 内核 | `v3.8.12` | 从 `siyuan` 仓库 tag 交叉编译 |
| 前端资源 | **3.8.11** | 取自本机桌面版 `C:\Program Files\SiYuan\resources` |

> **版本差一个点需要留意**：前端 3.8.11 + 内核 3.8.12，实测可正常运行（前端向后兼容）。
> 若要严格对齐，用 3.8.12 桌面版资源重新打 `app.zip`，或用源码构建前端，
> 然后重跑第四节构建。两者不匹配时的典型表现是页面能出来但部分功能报错。

---

## 一、验证环境

| 项 | 版本 / 取值 |
|---|---|
| DevEco Studio | 26.0.1.450 |
| HarmonyOS SDK | 26.0.1 (API 26) |
| SDK 路径 | `D:\DevEco Studio\sdk` |
| 构建工具 | hvigor、ohpm（均 DevEco 自带） |
| JDK / Node | DevEco 自带 JBR、自带 node |
| 真机系统 | HarmonyOS 7.0（arm64） |
| 应用包名 | `org.b3log.siyuan.ho` |
| `compatibleSdkVersion` | `6.1.1(24)` |
| `targetSdkVersion` | `6.1.1(24)` |
| 产物 | `entry/build/default/outputs/default/entry-default-signed.hap`（约 114 MB） |

本工程**不需要**历史方案里的"影子 SDK + NODE_OPTS 钩子"。DevEco 26 的 SDK 是标准布局
（`sdk/default/{hms,openharmony}`），直接使用即可。

---

## 二、仓库缺失的二进制文件

为控制仓库体积，以下文件**未纳入 Git**。全新克隆后必须补齐，否则构建失败或产物无法运行。

| 文件 | 目标路径 | 体积 | 来源 |
|---|---|---|---|
| `libkernel.so` | `entry/libs/arm64-v8a/` | ~148 MB | 源 B，内核源码交叉编译（2.1） |
| `libc++_shared.so` | `entry/libs/arm64-v8a/` | ~1 MB | OHOS NDK `native/llvm/lib/aarch64-linux-ohos/` |
| `libonnxruntime.so` | `entry/libs/arm64-v8a/` | 12 KB ~ 数十 MB | 源 B，OCR 运行时或占位桩（2.2） |
| `liblog.so` | `entry/libs/arm64-v8a/` | ~12 KB | 自建日志适配库（2.3）**必需** |
| `app.zip` | `entry/src/main/resources/rawfile/` | ~65 MB | 源 B，前端资源打包（2.4） |

`libentry.so` 由 `entry/src/main/cpp` 自动编译，无需预置。

### 2.1 libkernel.so

交叉编译入口在源 B 的 `kernel/harmony/build.sh`。关键参数与理由：

```bash
GOOS=android GOARCH=arm64 CGO_ENABLED=1 \
CC="$OHOS_NDK/llvm/bin/aarch64-linux-ohos-clang" \
CGO_CFLAGS="-D__MUSL__ -I$SYSROOT/usr/include" \
CGO_LDFLAGS="-D__MUSL__ --sysroot=$SYSROOT -llog" \
go build -tags fts5 -buildmode=c-shared -o libkernel.so .
```

| 参数 | 为什么需要 |
|---|---|
| `-tags fts5` | 全文检索依赖 FTS5，缺失会导致搜索不可用 |
| `-D__MUSL__` | OHOS 用 musl，cgo 交叉编译必须显式声明 |
| `-llog` | Go 的 Android 兼容层需要 `android/log.h`。**这是 `liblog.so` 依赖的由来** |

常见问题：

- Go 模块缓存损坏（`x/image`、`golang.org/x/text` 解压失败）：清掉
  `$GOPATH/pkg/mod/cache/download` 下对应目录，用 `GOPROXY=https://goproxy.cn,direct` 重取。
- 内核必须导出壳工程 `entry/src/main/cpp/include/libkernel.h` 声明的全部 C 函数。
  换内核版本时用 `llvm-nm -D --defined-only libkernel.so` 比对头文件声明，确认无缺失。

### 2.2 libonnxruntime.so

仅 OCR 需要。壳的 `napi_init.cpp` 只调用 `OrtGetApiBase()` 做可用性探测，所以可先用占位桩
跑通启动链路：

```c
/* ort_stub.c */
const void *OrtGetApiBase(void) { return 0; }
```

```bash
aarch64-linux-ohos-clang -shared -fPIC -o libonnxruntime.so ort_stub.c
```

正式 OCR 按 README 的 `scripts/build-ocr-harmony.py` 构建真实运行时。

### 2.3 liblog.so（关键）

内核链接了 `-llog`，产出的 `libkernel.so` 的 `NEEDED` 含 `liblog.so`。
**HarmonyOS 设备不提供这个库**——它是 NDK 层的 Android 兼容库，不在 OHOS 系统镜像里。

缺失时的日志：

```
W MUSL-LDSO : Error loading shared library liblog.so
              (needed by /data/storage/el1/bundle/libs/arm64/libkernel.so)
E ArkCompiler: export objects of native so is undefined
```

传导链：内核库加载失败 → `libentry.so` 依赖它 → 整个 NAPI 模块判为加载失败 →
ArkTS 侧 `import napi from 'libentry.so'` 得到 `undefined` → 所有 `napi.xxx` 报
`TypeError: Cannot read property xxx of undefined`。**错误信息里完全看不出是缺库**。

解决：自建最小 `liblog.so`，把内核用到的符号转发到 OHOS 的 `libhilog`：

```c
/* log_adaptor.c —— 精简示意 */
#include <stdarg.h>
#include "hilog/log.h"

int __android_log_vprint(int prio, const char *tag, const char *fmt, va_list ap) {
    /* prio 映射到 LogLevel 后转发 OH_LOG */
    return 0;
}
```

产物约 12 KB，`NEEDED` 仅系统自带的 `libhilog_ndk.z.so`，放入 `entry/libs/arm64-v8a/` 即可。

> 也可以重编内核去掉 `-llog` 改调 `OH_LOG_Print`，但会牵扯 Go 运行时兼容层，不推荐。

### 2.4 app.zip

源 B 的前端资源，来自桌面版安装目录 `resources/` 下四个子目录：

```
appearance/   guide/   stage/   changelogs/
```

**必须排除 `stage/ocr/runtime/`**（Android 与桌面运行库，对移动端无用且体积很大）。

```bash
cd "C:/Program Files/SiYuan/resources"
zip -r -q app.zip appearance guide stage changelogs -x "stage/ocr/runtime/*"
```

放到 `entry/src/main/resources/rawfile/app.zip`。首启解压到 `filesDir/app/`，
版本号写入同目录 `VERSION` 文件，用于判断是否需要重新解压。

---

## 三、本地配置

### 3.1 local.properties

已被 `.gitignore` 排除，需自行创建：

```properties
hwsdk.dir=D:\\DevEco Studio\\sdk
nodejs.dir=D:\\DevEco Studio\\tools\\node
```

### 3.2 签名配置

`build-profile.json5` 的 `app.signingConfigs` 保存本机签名材料，含 `certpath` / `storeFile` /
`profile` 绝对路径，以及 DevEco 加密后的 `keyPassword` / `storePassword`。

**方式 A：DevEco 自动签名（推荐）**

1. `File → Project Structure → Project → Signing Configs`
2. 勾选 `Automatically generate signature`，登录华为账号
3. DevEco 26 写两处：`~/.ohos/config/default_<工程名>_<hash>.{p12,p7b,cer}` 和工程内
   `.sign/sign-config.json5`
4. **坑**：DevEco 26 **不会**自动写回 `build-profile.json5`。命令行构建前需手工把
   `.sign/sign-config.json5` 的 `material` 段合并进 `build-profile.json5` 的
   `signingConfigs[0]`，并给 product 加 `"signingConfig": "default"`

   不合并的报错：

   ```
   Install Failed: error: failed to install bundle.
   code:9568320
   error: no signature file.
   ```

**方式 B：命令行签名**

用 `hap-sign-tool.jar` 与自有 p12/p7b 签名，与构建解耦：

```bash
java -jar "$DEV/sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar" sign-app \
  -mode localSign -keyAlias "debugKey" -signAlg "SHA256withECDSA" \
  -appCertFile "my.cer" -profileFile "my.p7b" \
  -inFile "entry-default-unsigned.hap" -outFile "entry-default-signed.hap" \
  -keystoreFile "my.p12" -keystorePwd "******" -keyPwd "******"
```

`.sign/` 已在 `.gitignore` 中排除（含加密口令与证书路径）。

---

## 四、构建

```powershell
$dev  = 'D:\DevEco Studio'
$proj = 'D:\DevEcoStudioProjects\siyuan-harmony'
Set-Location $proj

$env:DEVECO_SDK_HOME    = "$dev\sdk"
$env:JAVA_HOME          = "$dev\jbr"
$env:DEVECO_STUDIO_HOME = $dev
$env:PATH = "$dev\jbr\bin;$dev\tools\node;$dev\tools\ohpm\bin;$env:PATH"

# 首次需要安装依赖
& "$dev\tools\ohpm\bin\ohpm.bat" install --all

# 构建 debug 签名包
& "$dev\tools\hvigor\bin\hvigorw.bat" --mode module -p product=default -p buildMode=debug assembleHap --no-daemon
```

产物：

```
entry/build/default/outputs/default/entry-default-signed.hap      # 已签名
entry/build/default/outputs/default/entry-default-unsigned.hap    # 未签名
```

**关于"假失败"**：日志末尾可能报 `wmic.exe` 相关错误，这是 hvigor 收尾统计系统信息时被
Windows 安全策略拦截。**退出码非零但产物完整**，可忽略。

**关于增量构建**：改动原生层（`cpp/`、`CMakeLists.txt`、`entry/libs/`）后，hvigor 有时走增量
不重编，表现为"改了没生效"。强制重编：

```powershell
Remove-Item -Recurse -Force entry\.cxx, entry\build -ErrorAction SilentlyContinue
```

---

## 五、真机运行

`run-on-device.ps1` 封装"构建 → 安装 → 启动 → 抓日志"：

```powershell
# 完整流程
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1

# 跳过构建，仅重装
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1 -SkipBuild

# 重装并跟踪日志
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1 -SkipBuild -Log

# 指定设备（无线调试）
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1 -Device 192.168.3.13:41209
```

无线调试：手机开「开发者选项 → 无线调试」，然后

```powershell
hdc tconn 192.168.x.x:端口
hdc list targets
```

> 脚本请存为 **UTF-8 with BOM** 或纯 ASCII。Windows PowerShell 5.1 默认按 GBK 读取无 BOM 的
> UTF-8 文件，中文注释会引发语法错误。

---

## 六、相对上游的改动

共 **14 个文件**，分三类。

### 6.1 原生层：三个必现的启动阻断问题

| # | 文件 | 问题 | 修复 |
|---|---|---|---|
| 1 | `entry/src/main/cpp/CMakeLists.txt` | `onnxruntime` 作为 `IMPORTED` 库未设 `IMPORTED_NO_SONAME`，链接器把构建机绝对路径写进 `NEEDED`，设备上不存在该路径 | 加 `IMPORTED_NO_SONAME TRUE` + `IMPORTED_SONAME "libonnxruntime.so"` |
| 2 | `entry/libs/arm64-v8a/liblog.so` | 内核 NEEDED `liblog.so`，设备不提供，导致整个原生模块加载失败 | 随包提供自建日志适配库（12 KB） |
| 3 | `types/libentry/Index.d.ts` | 若声明 `export default`，编译器把 `.so` 当普通 ES 模块处理，**不再触发原生加载**；也不能用 `import * as napi`（得到 `undefined`） | 保持原版 `export const` 声明，调用侧用默认导入 `import napi from 'libentry.so'` |

第 1 条的验证方法：

```powershell
$re = "$dev\sdk\default\openharmony\native\llvm\bin\llvm-readelf.exe"
& $re -d entry\build\default\intermediates\cmake\default\obj\arm64-v8a\libentry.so | Select-String NEEDED
```

正确输出（无绝对路径）：

```
NEEDED   libace_napi.z.so
NEEDED   libkernel.so
NEEDED   libonnxruntime.so
NEEDED   liblog.so
NEEDED   libc++_shared.so
```

### 6.2 启动鲁棒性：让失败可见

| 文件 | 改动 |
|---|---|
| `entryability/EntryAbility.ets` | `initAppearance()` 与 `loadContent()` 全链路 try-catch；`Agreement` 加载失败自动回落 `Main`；异常写 hilog 并透传到界面 |
| `pages/Utils.ets` | `initAppearance` / `unzipAsset` 解压失败仅记录日志，不阻断启动 |
| `pages/Main.ets` | 新增 `@State startupError`，异常原因以文字显示在界面上 |

改造前的表现是**永远停在系统启动图**（红黑 Logo）——`onWindowStageCreate` 里的 `await`
抛异常后没有任何页面被加载。改造后任何失败都会在屏幕上显示原因。

### 6.3 工程配置

| 文件 | 改动 |
|---|---|
| `build-profile.json5` | `compatibleSdkVersion` / `targetSdkVersion` 统一为 `6.1.1(24)`，适配 SDK 26 标准布局 |
| `.gitignore` | 追加排除 `/.sign`、`*.p12/p7b/cer/csr`、`**/build_bak_*`、`*.jpeg/jpg` |
| `BUILD.md` / `run-on-device.ps1` | 新增 |

---

## 七、故障排查

按现象查表。建议先 `hdc shell hilog -r` 清空日志，再复现，再抓取。

### 7.1 停在系统启动图

系统启动图是 `resources/base/media/startIcon.png`。停在这里意味着 **ArkUI 一帧都没渲染**，
问题在 `onWindowStageCreate`。

```powershell
hdc shell hilog | Select-String "siyuan"
```

本分支已加兜底，正常情况下应看到 `init appearance failed:` 或 `loadContent failed:`。

### 7.2 报 `Cannot read property xxx of undefined`

`napi` 为 `undefined`，原生模块没加载成功，**九成是缺库**。

```powershell
hdc shell "hilog -b D"; hdc shell "hilog -r"
hdc shell "aa start -a EntryAbility -b org.b3log.siyuan.ho"
hdc shell hilog | Select-String "MUSL-LDSO|ArkCompiler|dlopen"

# 确认库是否真被加载进进程
hdc shell "p=`$(pidof org.b3log.siyuan.ho); cat /proc/`$p/maps | grep -oE 'lib[a-z_]+\.so' | sort -u"
```

maps 里没有 `libentry.so` / `libkernel.so`，说明 dlopen 阶段就失败，按序检查：

1. `libentry.so` 的 `NEEDED` 有无绝对路径（6.1 第 1 条）
2. `libkernel.so` 的 `NEEDED` 是否含 `liblog.so` 而包里没带（2.3）
3. `liblog.so` 自身 `NEEDED` 是否只有系统自带的 `libhilog_ndk.z.so`

### 7.3 编译报 `arkts-no-any-unknown`

`import x from 'xxx.so'` 被推断为 `any`。正确做法是在 `types/libentry/Index.d.ts` 给出
**完整类型声明**（每个导出函数写明参数与返回类型），调用侧用默认导入。
改成 `import * as x` 虽然能过检查，但**运行时得到 `undefined`**——最容易踩的坑。

### 7.4 `spawn java ENOENT`

DevEco 自带 JBR 缺 `lib/modules`，java 无法启动。三种解法：换完整 JDK 17、
确认 `jbr/lib/modules` 存在、或用 `jbr/bin/java.exe` 绝对路径。

### 7.5 `9568320 / no signature file`

产物是 unsigned 包。见 3.2 节，检查 `signingConfigs` 是否为空、product 是否带 `signingConfig`。

### 7.6 `ohpm` 依赖失败 / `Cannot find module @ohos.*`

旧版 SDK 的 `ets` 组件不全。DevEco 26 标准 SDK 不会出现；用旧 SDK 时需合并
`openharmony/ets` 与 `hms/ets`，并保证 `ets-loader`（webpack）存在。

### 7.7 首启白屏很久

首启需解压 65 MB 的 `app.zip`，真机约 10–30 秒，属正常。之后启动会跳过，
判定依据是 `filesDir/app/VERSION` 与内置版本号比较。

---

## 八、验收清单

装好后按下表确认，覆盖全部关键链路：

| # | 检查项 | 期望 |
|---|---|---|
| 1 | 冷启动进入协议页 | 不停留系统启动图 |
| 2 | 点「同意」 | 进入主界面，不闪退 |
| 3 | 进程存活 | `hdc shell pidof org.b3log.siyuan.ho` 有输出 |
| 4 | 原生库已加载 | maps 中可见 `libentry.so`、`libkernel.so` |
| 5 | hilog 无致命错误 | 无 `MUSL-LDSO`、`export objects ... undefined` |
| 6 | 界面正常渲染 | Web 内容非空白 |
| 7 | 新建文档并输入 | 可编辑、可保存 |
| 8 | 重启应用 | 数据保留，不重复解压 |

---

## 九、合并回 main 的注意事项

本分支基于 `main` 的 `670cbd9` 建立，改动集中在 14 个文件，可直接 PR 合并。

1. **`build-profile.json5` 的 `signingConfigs` 属本机环境**，每台机器不同。上游 `main`
   里是原作者的证书路径，本分支是本机的。合并时**保留各自版本、不要互相覆盖**，
   否则构建会因证书路径不存在而失败。
2. `.sign/`、`local.properties`、`entry/libs/`、`rawfile/app.zip` 均为本地文件，确认未被误跟踪：

   ```powershell
   git ls-files | Select-String "\.so$|\.zip$|\.sign|local\.properties"
   # 应无输出
   ```

3. 6.1 的三个原生层修复是**功能性必需**，不应在合并时丢弃。若上游已自行修复同类问题，
   以能否通过 6.1 节的 `NEEDED` 验证为准。
4. `BUILD.md`、`run-on-device.ps1` 为纯新增，无冲突风险。
5. 合并后重跑第八节验收清单。

---

## 十、已知限制

- **未接入 CI**：依赖 148 MB 内核与 65 MB 前端资源，签名需华为账号，建议本地打包。
- **HAP 体积**：debug 包约 114 MB（内核未 strip）。`llvm-strip` 后可降到约 40 MB，
  但会丢失内核崩溃时的符号信息。
- **前端版本**：当前 `app.zip` 取自桌面版 3.8.11，内核为 3.8.12，差一个点。
- **OCR**：用占位桩时 OCR 不可用，需真实 `libonnxruntime.so` 与 `stage/ocr/models`。
- **x86_64 模拟器**：需另建 `--arch x86_64` 的 OCR 运行时与内核。
