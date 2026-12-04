# 鸿蒙版构建与排查指南

本仓库为思源笔记（SiYuan）鸿蒙客户端壳工程。本文档覆盖**从零复现构建**、**真机运行**、
**故障排查**，以及**把本分支合并回 `main` 时需要保留什么**。

> 上游原始构建流程（内核编译、OCR 运行时、前端资源打包）仍以
> [README.md](README.md#construction-guide) 为准，本文档只补充本分支的差异与实操细节。

---

## 一、验证环境

本分支的构建与运行验证基于以下组合：

| 项 | 版本 / 取值 |
|---|---|
| DevEco Studio | 26.0.1.450 |
| HarmonyOS SDK | 26.0.1 (API 26) |
| SDK 路径 | `D:\DevEco Studio\sdk` |
| 构建工具 | hvigor（DevEco 自带）、ohpm |
| JDK / Node | DevEco 自带 JBR、DevEco 自带 node |
| 真机系统 | HarmonyOS 7.0（`OpenHarmony` 内核，arm64） |
| 应用包名 | `org.b3log.siyuan.ho` |
| `compatibleSdkVersion` | `6.1.1(24)` |
| `targetSdkVersion` | `6.1.1(24)` |
| 产物 | `entry/build/default/outputs/default/entry-default-signed.hap`（约 114 MB） |

注意：本工程**不需要**历史版本那套"影子 SDK + NODE_OPTS 钩子"方案。DevEco 26 的 SDK 布局
是标准结构（`sdk/default/{hms,openharmony}`），直接使用即可。

---

## 二、仓库缺失的二进制文件

为控制仓库体积，以下文件**未纳入 Git**。全新克隆后必须补齐，否则构建失败或产物无法运行。

| 文件 | 目标路径 | 体积 | 来源 |
|---|---|---|---|
| `libkernel.so` | `entry/libs/arm64-v8a/` | ~148 MB | 由思源内核源码交叉编译（见 2.1） |
| `libc++_shared.so` | `entry/libs/arm64-v8a/` | ~1 MB | OHOS NDK：`sdk/default/openharmony/native/llvm/lib/aarch64-linux-ohos/` |
| `libonnxruntime.so` | `entry/libs/arm64-v8a/` | ~12 KB ~ 数十 MB | 官方 OCR 运行时，或最小占位桩（见 2.2） |
| `liblog.so` | `entry/libs/arm64-v8a/` | ~12 KB | 自建日志适配库（见 2.3）**必需** |
| `app.zip` | `entry/src/main/resources/rawfile/` | ~65 MB | 前端资源包（见 2.4） |
| `native_export.json` | 由 hvigor 生成 | - | 无需手工提供 |

`libentry.so` 由 `entry/src/main/cpp` 自动编译，不需要预置。

### 2.1 libkernel.so

思源内核的鸿蒙交叉编译入口在思源主仓库的 `kernel/harmony/build.sh`。本分支使用的产物由
**3.8.12 源码**编译，关键参数：

```bash
GOOS=android GOARCH=arm64 \
CGO_ENABLED=1 \
CC="$OHOS_NDK/llvm/bin/aarch64-linux-ohos-clang" \
CXX="$OHOS_NDK/llvm/bin/aarch64-linux-ohos-clang++" \
CGO_CFLAGS="-D__MUSL__ -I$SYSROOT/usr/include" \
CGO_LDFLAGS="-D__MUSL__ --sysroot=$SYSROOT -llog" \
go build -tags fts5 -buildmode=c-shared -o libkernel.so .
```

要点：

- `-tags fts5`：全文检索必需，缺失会导致搜索功能异常。
- `-D__MUSL__`：OHOS 使用 musl，cgo 交叉编译需要显式声明。
- `-llog`：Go 的 Android 兼容层需要 `android/log.h`。**这是 `liblog.so` 依赖的由来**，
  详见 2.3。
- 编译前若 Go 模块缓存损坏（`x/image`、`golang.org/x/text` 等解压失败），清理
  `$GOPATH/pkg/mod/cache/download` 对应目录后用 `GOPROXY=https://goproxy.cn,direct` 重取。
- 内核需导出壳工程 `entry/src/main/cpp/include/libkernel.h` 声明的全部 C 函数。
  3.8.12 源码已包含 `SetAIModelPolicy` 等导出；若更换内核版本，用
  `llvm-nm -D --defined-only libkernel.so` 与头文件声明比对，确认无缺失。

### 2.2 libonnxruntime.so

仅 OCR 功能需要。`entry/src/main/cpp/napi_init.cpp` 只调用 `OrtGetApiBase()` 做可用性探测，
因此可以先用最小占位桩跑通启动链路：

```c
/* ort_stub.c */
const void *OrtGetApiBase(void) { return 0; }
```

```bash
aarch64-linux-ohos-clang -shared -fPIC -o libonnxruntime.so ort_stub.c
```

正式 OCR 请按 README 的 `scripts/build-ocr-harmony.py` 构建真实运行时。

### 2.3 liblog.so（关键）

内核编译时链接了 `-llog`，产出的 `libkernel.so` 的 `NEEDED` 含 `liblog.so`。
**HarmonyOS 设备不提供这个库**，而 `liblog.so` 是 NDK 层的 Android 兼容库，不在 OHOS 系统镜像里。

缺失时的表现极具迷惑性：

```
W MUSL-LDSO : Error loading shared library liblog.so
              (needed by /data/storage/el1/bundle/libs/arm64/libkernel.so)
E ArkCompiler: export objects of native so is undefined
```

内核库加载失败 → `libentry.so` 依赖它 → 整个 NAPI 模块被判为加载失败 →
ArkTS 侧 `import napi from 'libentry.so'` 得到 `undefined` → 所有 `napi.xxx` 调用报
`TypeError: Cannot read property xxx of undefined`。**错误信息里完全看不到"缺库"**。

解决方式：自建一个最小 `liblog.so`，实现内核实际用到的符号，转发到 OHOS 的 `libhilog`：

```c
/* log_adaptor.c —— 精简示意 */
#include <stdarg.h>
#include "hilog/log.h"

int __android_log_vprint(int prio, const char *tag, const char *fmt, va_list ap) {
    /* 将 prio 映射到 LogLevel 后转发到 OHOS_LOG */
    return 0;
}
```

编译产物约 12 KB，`NEEDED` 只有系统自带的 `libhilog_ndk.z.so`，随包放入
`entry/libs/arm64-v8a/liblog.so` 即可被正确解析。

> 另一种做法是重编内核时去掉 `-llog`，改为直接调用 `OH_LOG_Print`。改动面更大，
> 且会牵扯 Go 运行时的 Android 兼容层，不推荐。

### 2.4 app.zip

前端资源包，来自桌面版安装目录 `resources/` 下的四个子目录：

```
appearance/   guide/   stage/   changelogs/
```

打包时**必须排除 `stage/ocr/runtime/`**（含 Android 与桌面运行库，对移动端无用，
会额外增加上百 MB）。

```bash
cd "C:/Program Files/SiYuan/resources"
zip -r -q app.zip appearance guide stage changelogs -x "stage/ocr/runtime/*"
```

放到 `entry/src/main/resources/rawfile/app.zip`。应用首次启动会解压到
`filesDir/app/`，版本号记录在同目录 `VERSION` 文件中。

---

## 三、本地配置

### 3.1 local.properties

已被 `.gitignore` 排除，需自行创建（路径按本机实际情况）：

```properties
hwsdk.dir=D:\\DevEco Studio\\sdk
nodejs.dir=D:\\DevEco Studio\\tools\\node
```

### 3.2 签名配置

`build-profile.json5` 的 `app.signingConfigs` 是本机签名材料，含 `certpath` / `storeFile` /
`profile` 的绝对路径，以及 DevEco 加密后的 `keyPassword` / `storePassword`。

**两种方式：**

**方式 A：DevEco 自动签名（推荐）**

1. DevEco 打开工程 → `File → Project Structure → Project → Signing Configs`
2. 勾选 `Automatically generate signature`，按提示登录华为账号
3. DevEco 26 会把材料写到两个位置：
   - `~/.ohos/config/default_<工程名>_<hash>.{p12,p7b,cer}`
   - 工程内 `.sign/sign-config.json5`
4. **注意**：DevEco 26 **不会**自动把配置写回 `build-profile.json5`。命令行构建前需要手工把
   `.sign/sign-config.json5` 里的 `material` 段合并进 `build-profile.json5` 的
   `signingConfigs[0]`，并给 product 加上 `"signingConfig": "default"`。

   不合并的典型报错：

   ```
   Install Failed: error: failed to install bundle.
   code:9568320
   error: no signature file.
   ```

**方式 B：命令行签名**

用 `hap-sign-tool.jar` 对自己的 p12 / p7b 签名，与构建流程解耦：

```powershell
java -jar "$dev\sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar" sign-app `
  -mode localSign -keyAlias "debugKey" -signAlg "SHA256withECDSA" `
  -appCertFile "my.cer" -profileFile "my.p7b" `
  -inFile "entry-default-unsigned.hap" -outFile "entry-default-signed.hap" `
  -keystoreFile "my.p12" -keystorePwd "******" -keyPwd "******"
```

`.sign/` 目录已在 `.gitignore` 中排除（含加密口令与证书路径）。

---

## 四、构建

### 4.1 命令行构建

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
entry/build/default/outputs/default/entry-default-signed.hap     # 已签名
entry/build/default/outputs/default/entry-default-unsigned.hap   # 未签名
```

### 4.2 关于"假失败"

构建日志末尾可能出现：

```
ERROR: 执行命令失败，请检查系统环境变量...
       wmic.exe ...
```

这是 hvigor 收尾阶段统计系统信息时调用 `wmic.exe`，被 Windows 安全策略 / Defender 拦截。
**退出码非零但产物完整**，可忽略。若必须消除，把 `wmic.exe` 加入允许列表，或升级到
提供 `Get-CimInstance` 兜底的 hvigor 版本。

### 4.3 增量构建的坑

改动原生层（`cpp/`、`CMakeLists.txt`、`entry/libs/`）后，hvigor 有时会走增量而不重编，
表现为"改了没生效"。强制重编：

```powershell
Remove-Item -Recurse -Force entry\.cxx, entry\build -ErrorAction SilentlyContinue
```

---

## 五、真机运行

工程根目录提供 `run-on-device.ps1`，封装"构建 → 安装 → 启动 → 抓日志"：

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

无线调试连接：手机开启「开发者选项 → 无线调试」，然后

```powershell
hdc tconn 192.168.x.x:端口
hdc list targets
```

> PowerShell 脚本请保存为 **UTF-8 with BOM** 或纯 ASCII。Windows PowerShell 5.1 默认按
> GBK 读取无 BOM 的 UTF-8 文件，中文注释会导致语法错误。

---

## 六、相对上游的改动

全部改动共 **14 个文件**，分三类。

### 6.1 原生层：三个必现的启动阻断问题

| # | 文件 | 问题 | 修复 |
|---|---|---|---|
| 1 | `entry/src/main/cpp/CMakeLists.txt` | `onnxruntime` 作为 `IMPORTED` 库未设 `IMPORTED_NO_SONAME`，链接器把构建机绝对路径写进 `NEEDED`，设备上不存在该路径 | 加 `IMPORTED_NO_SONAME TRUE` + `IMPORTED_SONAME "libonnxruntime.so"` |
| 2 | `entry/libs/arm64-v8a/liblog.so` | 内核 NEEDED `liblog.so`，设备不提供，导致整个原生模块加载失败 | 随包提供自建日志适配库（12 KB） |
| 3 | `types/libentry/Index.d.ts` | 若声明 `export default`，编译器把 `.so` 当普通 ES 模块处理，**不再触发原生模块加载**；同时不能用 `import * as napi`（得到 `undefined`） | 保持原版 `export const` 声明，调用侧用默认导入 `import napi from 'libentry.so'` |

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
| `entryability/EntryAbility.ets` | `initAppearance()` 与 `loadContent()` 全链路 try-catch；`Agreement` 加载失败自动回落 `Main`；任何异常写 hilog 并透传到界面 |
| `pages/Utils.ets` | `initAppearance` / `unzipAsset` 解压失败仅记录日志，不阻断启动 |
| `pages/Main.ets` | 新增 `@State startupError`，异常原因以文字形式直接显示在界面上 |

改造前的表现是**永远停在系统启动图**（红黑 Logo），因为 `onWindowStageCreate` 里的 `await`
抛异常后没有任何页面被加载。改造后任何失败都会在屏幕上显示原因。

### 6.3 工程配置

| 文件 | 改动 |
|---|---|
| `build-profile.json5` | `compatibleSdkVersion` / `targetSdkVersion` 统一为 `6.1.1(24)`，适配 SDK 26 标准布局 |
| `.gitignore` | 追加排除 `/.sign`、`*.p12/p7b/cer/csr`、`**/build_bak_*`、`*.jpeg/jpg` |
| `BUILD.md` / `run-on-device.ps1` | 新增 |

---

## 七、故障排查

按现象查表。所有排查都建议先 `hdc shell hilog -r` 清空日志，再复现，再抓取。

### 7.1 停在系统启动图，界面不动

系统启动图是 `resources/base/media/startIcon.png`。停在这里 = **ArkUI 页面一帧都没渲染**，
问题在 `onWindowStageCreate`。

```powershell
hdc shell hilog | Select-String "siyuan"
```

本分支已加兜底，正常情况下应能看到 `init appearance failed:` 或 `loadContent failed:` 字样。

### 7.2 报 `Cannot read property xxx of undefined`

`napi` 对象是 `undefined`，即原生模块没加载成功。**九成是缺库**。

```powershell
# 1) 看模块加载失败原因（关键：MUSL-LDSO 行）
hdc shell "hilog -b D"; hdc shell "hilog -r"
hdc shell "aa start -a EntryAbility -b org.b3log.siyuan.ho"
hdc shell hilog | Select-String "MUSL-LDSO|ArkCompiler|dlopen"

# 2) 确认库是否真被加载进进程
hdc shell "p=`$(pidof org.b3log.siyuan.ho); cat /proc/`$p/maps | grep -oE 'lib[a-z_]+\.so' | sort -u"
```

若 maps 里没有 `libentry.so`、`libkernel.so`，说明 dlopen 阶段就失败了，按顺序检查：

1. `libentry.so` 的 `NEEDED` 里有没有绝对路径（见 6.1 第 1 条）
2. `libkernel.so` 的 `NEEDED` 是否含 `liblog.so`，而包里没带（见 2.3）
3. `liblog.so` 自身的 `NEEDED` 是否只有 `libhilog_ndk.z.so`（系统自带）

### 7.3 编译报 `arkts-no-any-unknown`

`import x from 'xxx.so'` 被推断为 `any`。正确做法是在
`entry/src/main/cpp/types/libentry/Index.d.ts` 中给出**完整类型声明**（每个导出函数写明
参数与返回类型），调用侧用默认导入。若改成 `import * as x`，虽然能过检查，但**运行时会得到
`undefined`**——这是最容易踩的坑。

### 7.4 `spawn java ENOENT`

DevEco 自带 JBR 缺少 `lib/modules`，java 无法启动。三种解法：

- 用完整 JDK：把 `JAVA_HOME` 指向 Temurin JDK 17
- 或修复 JBR：确认 `jbr/lib/modules` 存在
- 或改用 DevEco 内 `jbr/bin/java.exe` 的绝对路径

### 7.5 `9568320 / no signature file`

产物是 unsigned 包。见 3.2 节，检查 `build-profile.json5` 的 `signingConfigs` 是否为空、
product 是否带 `signingConfig`。

### 7.6 `ohpm` 装不上依赖 / `Cannot find module @ohos.*`

DSDK 组件的 `api` / `kits` 目录不全。DevEco 26 标准 SDK 不会出现该问题；若使用旧版
SDK 需要把 `openharmony/ets` 与 `hms/ets` 合并，并保证 `ets-loader`（webpack）存在。

### 7.7 首次启动白屏很久

首启需要解压 65 MB 的 `app.zip`，属正常现象（真机上约 10–30 秒）。之后启动会跳过，
判定依据是 `filesDir/app/VERSION` 与内置版本号比较。

---

## 八、验收清单

装好之后按下表确认，能覆盖全部关键链路：

| # | 检查项 | 期望 |
|---|---|---|
| 1 | 冷启动进入协议页 | 不再停留系统启动图 |
| 2 | 点「同意」 | 进入主界面，不闪退 |
| 3 | 进程存活 | `hdc shell pidof org.b3log.siyuan.ho` 有输出 |
| 4 | 原生库已加载 | maps 中可见 `libentry.so`、`libkernel.so` |
| 5 | hilog 无致命错误 | 无 `MUSL-LDSO`、`export objects ... undefined` |
| 6 | 内核端口就绪 | 界面能正常渲染 Web 内容（非空白） |
| 7 | 新建文档并输入 | 内容可编辑、可保存 |
| 8 | 重启应用 | 数据保留，不重复解压 |

---

## 九、合并回 main 的注意事项

本分支基于 `main` 的 `670cbd9` 建立，改动集中在 14 个文件，可直接 PR 合并。合并时注意：

1. **`build-profile.json5` 的 `signingConfigs` 属于本机环境**，每台机器不同。
   上游 `main` 里带的是原作者的证书路径与加密口令，本分支带的是本机的。
   合并时**保留各自版本、不要互相覆盖**，否则构建会因证书路径不存在而失败。
2. `.sign/`、`local.properties`、`entry/libs/`、`rawfile/app.zip` 均为本地文件，
   确认在 `.gitignore` 中且未被误跟踪：

   ```powershell
   git ls-files | Select-String "\.so$|\.zip$|\.sign|local\.properties"
   # 应无输出
   ```
3. 三个原生层修复（6.1）是**功能性必需**，不应在合并时丢弃；
   若上游后续自行修复了同类问题，以能通过第 6.1 条 `NEEDED` 验证为准。
4. `BUILD.md`、`run-on-device.ps1` 为纯新增文件，无冲突风险。
5. 合并后建议重跑一次第八节的验收清单。

---

## 十、已知限制

- **未接入 CI**：构建依赖 148 MB 内核与 65 MB 前端资源，签名需华为账号，建议本地打包。
- **HAP 体积**：debug 包约 114 MB（内核未 strip）。`llvm-strip` 后可降至约 40 MB，
  但会丢失内核崩溃时的符号信息。
- **OCR**：默认使用占位桩时 OCR 不可用；需要真实 `libonnxruntime.so` 与
  `stage/ocr/models`。
- **x86_64 模拟器**：需另行构建 `--arch x86_64` 的 OCR 运行时与内核。
