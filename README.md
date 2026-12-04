[中文](README.zh-CN.md)

> [!WARNING]
> **This is an unofficial "unlock" build of SiYuan — not affiliated with, or authorised by, b3log / siyuan-note.**
>
> * Patch set comes from [`appdev/siyuan-unlock`](https://github.com/appdev/siyuan-unlock), a community unlock patch set
> * This repository only provides the HarmonyOS shell and its build output; **no official cloud service** is included
> * For personal study and self-use only. Do not redistribute commercially. Please
>   [buy an official subscription](https://b3log.org/siyuan/pricing.html) if you use it daily

> [!NOTE]
> **This is the `harmony-3.8.12` branch of a fork — build- and device-verified.**
>
> Built with DevEco Studio 26.0.1.450 / HarmonyOS SDK 26.0.1 (API 26), verified on a
> HarmonyOS 7.0 device. It carries a small set of fixes that are required for the app to
> start at all: an `onnxruntime` link-path fix, a bundled `liblog.so`, a native-module
> import fix, and startup error fallbacks. All changes are listed in
> [BUILD.md](BUILD.md) and kept minimal so the branch can be merged back into `main`.
>
> * What this HAP is made of: **[What the HAP is made of](#what-the-hap-is-made-of)**
> * Prebuilt unsigned HAP: **[Releases](https://github.com/Donleo-feng/siyuan-harmony/releases/tag/harmony-v3.8.12)**
> * `entry/libs/*.so` and `rawfile/app.zip` are **not** tracked in Git (size); see
>   [BUILD.md § 2](BUILD.md#二仓库缺失的二进制文件) before building from a fresh clone.

## Unlock build

This project is an **unlocked (unofficial) fork of SiYuan**: upstream 3.8.12 source, the community
patch set [`appdev/siyuan-unlock`](https://github.com/appdev/siyuan-unlock) applied on top, then
packaged into a HAP by this HarmonyOS shell.

**Relationship to upstream**: not official, not authorised by b3log / siyuan-note, unrelated to the
official release. This repository ships the HarmonyOS shell and build output only, and provides
**no official cloud service**.

### Patches applied

| Patch | Effect | Status |
| --- | --- | --- |
| `mock-vip-user` | Kernel keeps a local account-free identity in place of the official membership check | Applied |
| `anonymous-telemetry` | Telemetry anonymised, aggregates only | Applied |
| `disable-update` | Auto update check and installer download disabled | Applied |
| `default-config` | Defaults to Chinese UI, close button minimises instead of quitting | Applied |
| `hide-account-entry` | Hides the account login entry | Not applied (needs frontend rebuild) |
| `qingyu-storage` | Replaces official cloud storage with self-hosted S3 | Not applied (needs frontend rebuild) |

### What this means

* **Account & sync** — the login page is still shown (account entry is not hidden); local features
  work without signing in
* **Cloud services** — official sync and cloud AI depend on the official account and servers; this
  build does not provide them
* **Updates** — disabled; upgrading means downloading a new package
* **Shell integration** — on HarmonyOS, `org.b3log.siyuan.ho` is a third-party bundle id, so the
  official app and this one can coexist

### Notice

The unlock build bypasses the official membership check. Use it for personal study and testing
only; do not use it commercially or redistribute it. If you rely on SiYuan daily, please
[buy an official subscription](https://b3log.org/siyuan/pricing.html) to support its development.

## What the HAP is made of

The installer in [Releases](https://github.com/Donleo-feng/siyuan-harmony/releases/tag/harmony-v3.8.12)
is not produced by this repository alone. It is assembled from three parts:

| Part | Role |
| --- | --- |
| [`siyuan-note/siyuan`](https://github.com/siyuan-note/siyuan) v3.8.12 | Upstream source: the web frontend and the Go kernel |
| [`appdev/siyuan-unlock`](https://github.com/appdev/siyuan-unlock) | Patch set applied on top of the upstream source (unlocked build) |
| This repository, `siyuan-harmony` | HarmonyOS shell: ArkTS container, native module bridge, HAP packaging |

In one line: **upstream source + unlock patches = unlocked kernel, then packaged into a HAP
by this shell project.**

Build order:

1. Fetch the siyuan v3.8.12 source tree
2. Apply the unlock patches to it
3. Cross-compile the Go kernel into `libkernel.so`
4. Pack the frontend resources into `entry/src/main/resources/rawfile/app.zip`
5. Build this shell project with hvigor, then sign

Steps, parameters and pitfalls: [BUILD.md](BUILD.md).

## Overview

* Please go to [SiYuan issues](https://github.com/siyuan-note/siyuan/issues) to report issues/consult discussions
* Code contributions are welcome

## Construction guide

1. Refer to [SiYuan Development Guide](https://github.com/siyuan-note/siyuan/blob/master/.github/CONTRIBUTING.md) to compile the kernel
2. Build the native OCR runtime from the official ONNX Runtime v1.24.3 checkout with `python3 ../siyuan/scripts/build-ocr-harmony.py --source <onnxruntime-checkout> --ndk <sdk-native-directory> --protoc <host-protoc-3.21.12> --output entry/libs --arch arm64-v8a --work-dir <build-directory>`. The script adapts a separate source copy for Harmony Clang 15, retaining FP32/INT8 NEON inference and disabling BF16/FP16 vector paths and I8MM optimizations. The working directory retains sources, dependencies and compiled objects so the same command can resume after a failure; use a new working directory when changing the architecture, SDK or source adaptations. Use `--arch x86_64` for the emulator. CMake refuses to package a missing runtime
3. Prepare the bundled models with `python3 ../siyuan/scripts/prepare-ocr.py`; package `stage/ocr/models` and the license files in the resources alongside the frontend. Android and desktop runtime directories under `stage/ocr/runtime` are excluded from the mobile resource bundle
4. Copy the resource files and package it in entry/src/main/resources/rawfile/app.zip
   * appearance
   * guide
   * stage
   * changelogs

For unreliable networks, use `--deps-mirror <mirror-directory>` to provide the local dependency mirror supported by upstream CMake. Store archives under their original URL host and path, for example `<mirror-directory>/github.com/onnx/onnx/archive/refs/tags/v1.20.1.zip`. The pinned source's `cmake/deps.txt` defines the versions and checksums, which CMake still verifies. Dependencies absent from the mirror are downloaded from upstream.

Directory structure reference:

![project-tree](project-tree.png)

![app.zip](app-zip.png)

## Standalone Markdown host

The shared frontend resource bundle must include `stage/build/markdown/` and `appearance/langs/`. `MarkdownAbility` opens the editor without starting the workspace or Go kernel. It uses a restricted native message channel, native file grants, and private recovery records excluded from system backup. Save As chooses a directory and then a new filename so the host can reserve the target before creating it. Writable providers use checked in-place writes; the receipt means the provider accepted the content, not that cloud synchronization has finished. Persistent permission is attempted when supported; otherwise the editor reports temporary permission.

The file panel lists real folders and `.md`/`.markdown` documents lazily. A single-file grant does not authorize its parent directory: choose a folder when prompted; cancelling leaves the current document editable. Folder grants are separate from image grants. Switching reads and reserves the next document before saving or retaining the current draft, then changes the document inside the same editor container. The panel keeps its root for documents inside it, remembers width and expansion in a separate versioned private record, and refreshes through directory watchers with foreground polling for providers that do not support watching. Directory metadata calls convert authorized URIs to native paths for API 18–20 compatibility; they do not rely on URI support introduced in API 22.

`MarkdownAbility` shares the application process. Normal workspace closure defers process exit while Markdown documents remain open, but a Go panic or process termination can still stop the editor. Recovery then depends on the private records already persisted. Original-file writes are limited to 64 KiB of UTF-8, including a BOM; private drafts have an independent 16 MiB content budget. Static assets and raster images have separate 16 MiB and 32 MiB limits.

Run `node --test scripts/markdown.test.cjs scripts/exit.test.cjs` for provider fault injection and lifecycle tests. `node scripts/markdown-typecheck.cjs --arkts --ui` uses the installed Harmony SDK for checks without building the application; set `DEVECO_STUDIO_HOME` when needed and use `--warnings` to inspect SDK diagnostics. Tests use injected provider operations and do not replace device verification of ArkWeb initialization, document providers, persistent grants, lifecycle callbacks, or system backup exclusion.
