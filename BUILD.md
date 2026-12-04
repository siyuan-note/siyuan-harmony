# 鸿蒙版构建说明

本仓库是思源笔记（SiYuan）鸿蒙客户端壳工程的构建记录，基于 `siyuan-harmony` 3.8.12 基线，适配 DevEco Studio 26 / HarmonyOS SDK 26，并在真机（HarmonyOS 7.0）上完成安装运行验证。

## 一、环境要求

| 项 | 版本 |
|---|---|
| DevEco Studio | 26.0.1.450 |
| HarmonyOS SDK | 26.0.1 (API 26) |
| 真机系统 | HarmonyOS 7.0 及以上 |
| JDK | DevEco 自带 JBR |
| Node | DevEco 自带 |

`local.properties` 已被 `.gitignore` 排除，需按本机路径自行创建：

```properties
hwsdk.dir=D:\\DevEco Studio\\sdk
nodejs.dir=D:\\DevEco Studio\\tools\\node
```

`build-profile.json5` 中的 `signingConfigs` 同样被清空，需在 DevEco 中
`File → Project Structure → Signing Configs → 勾选 Automatically generate signature` 生成。
DevEco 26 会把配置写到工程内的 `.sign/sign-config.json5` 与用户目录 `~/.ohos/config/`，
该目录已被 `.gitignore` 排除（含加密口令与证书路径，禁止入库）。

## 二、仓库缺失的二进制文件

为控制仓库体积（GitHub 单文件上限 100MB），以下构建所需的二进制未纳入版本管理，
需从 Release 附件或自行构建获取，放置到指定路径后才能完整构建：

| 文件 | 目标路径 | 说明 |
|---|---|---|
| `libkernel.so` | `entry/libs/arm64-v8a/` | 思源内核，由 `kernel/harmony/build.sh` 交叉编译产出，约 148MB |
| `libentry.so` | 构建时自动生成 | 由 `entry/src/main/cpp` 编译 |
| `libc++_shared.so` | `entry/libs/arm64-v8a/` | OHOS NDK 运行时 |
| `libonnxruntime.so` | `entry/libs/arm64-v8a/` | OCR 推理运行时（或使用占位桩） |
| `liblog.so` | `entry/libs/arm64-v8a/` | 日志适配库，实现 `__android_log_vprint`，约 12KB |
| `app.zip` | `entry/src/main/resources/rawfile/` | 前端资源包，来自桌面版 `resources/` 的 `appearance`、`guide`、`stage`、`changelogs`，约 65MB |

`liblog.so` 是本工程的关键依赖：内核由 Go + Android 兼容层编译，链接了 `-llog`，
而 HarmonyOS 设备不提供 `liblog.so`，缺失时 `dlopen(libkernel.so)` 会静默失败，
表现为 ArkTS 侧 `import napi from 'libentry.so'` 得到 `undefined`，所有 `napi.xxx` 调用报
`Cannot read property xxx of undefined`。

## 三、构建

```powershell
$dev  = 'D:\DevEco Studio'
$proj = 'D:\DevEcoStudioProjects\siyuan-harmony'
Set-Location $proj
$env:DEVECO_SDK_HOME   = "$dev\sdk"
$env:JAVA_HOME         = "$dev\jbr"
$env:DEVECO_STUDIO_HOME = $dev
$env:PATH = "$dev\jbr\bin;$dev\tools\node;$dev\tools\ohpm\bin;$env:PATH"

# 安装依赖（首次）
& "$dev\tools\ohpm\bin\ohpm.bat" install --all

# 构建 debug 包（产物：entry/build/default/outputs/default/entry-default-signed.hap）
& "$dev\tools\hvigor\bin\hvigorw.bat" --mode module -p product=default -p buildMode=debug assembleHap --no-daemon
```

构建末尾可能因系统安全策略拦截 `wmic.exe` 而返回非零退出码，属**假失败**，产物正常生成。

## 四、真机运行

```powershell
# 完整流程：构建 + 安装 + 启动
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1

# 跳过构建，仅重装
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1 -SkipBuild

# 附带 hilog 输出
powershell -ExecutionPolicy Bypass -File .\run-on-device.ps1 -SkipBuild -Log
```

无线调试连接：

```powershell
hdc tconn 192.168.x.x:端口
```

## 五、相对上游的改动

### 原生层（可用性修复）

1. **`CMakeLists.txt` onnxruntime 补 `IMPORTED_NO_SONAME`**

   未设置时链接器会把绝对路径写入 `NEEDED`：

   ```
   NEEDED: D:/DevEcoStudioProjects/.../libs/arm64-v8a/libonnxruntime.so
   ```

   设备上不存在该路径，`dlopen(libentry.so)` 直接失败。补上 `IMPORTED_NO_SONAME TRUE`
   与 `IMPORTED_SONAME "libonnxruntime.so"` 后依赖变为正确形式。

2. **随包提供 `liblog.so`**（见第二节说明）。

3. **`entry/src/main/cpp/types/libentry/Index.d.ts` 恢复原版声明**

   不要添加 `export default`。一旦声明 default 导出，编译器会把 `.so` 按普通 ES 模块处理，
   不再触发原生模块加载；正确写法是 `import napi from 'libentry.so'`（默认导入）+ 原版
   `export const ...` 声明。

### 启动鲁棒性

- `EntryAbility.onWindowStageCreate`：`initAppearance()` 与 `loadContent()` 全链路 try-catch，
  失败时不再阻塞在系统启动图，改为回落到主界面并在界面与 hilog 中显示错误原因。
- `Utils.initAppearance / unzipAsset`：解压失败仅记录日志，不阻断启动。
- `Main.ets`：新增 `startupError` 状态，异常时直接展示在界面上。

### 内核

- 由 3.8.12 源码交叉编译（Go 1.26 + OHOS NDK，`-tags fts5`，`-D__MUSL__`）。
- 补齐 `SetAIModelPolicy` 等壳工程所需的 C 导出，替换掉此前 3.6 内核 + 空实现桩的方案。
- 解锁补丁（`default-config`、`disable-update`、`mock-vip-user`、`anonymous-telemetry`）
  已针对 3.8.12 重新套用。

## 六、CI 说明

构建依赖 148MB 的内核与 65MB 的前端资源，且签名需华为账号自动签名，
因此未提供 CI 流水线，建议本地打包。
