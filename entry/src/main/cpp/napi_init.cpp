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

#include "future"
#include "kernel_startup.h"
#include "lan_sync_bridge.h"
#include "markdown_appearance.h"
extern "C" char *NormalizeSysFonts(char *raw) __attribute__((weak));
extern "C" char *GetAssetSharePath(char *asset);
extern "C" void SetAIModelPolicy(char *policy);
#include "napi/native_api.h"
#include "string.h"
#include "thread"
#include <cstdlib>
#include <memory>
#include <string>

struct OrtApiBase;
extern "C" const OrtApiBase *OrtGetApiBase(void);

static char *value2String(napi_env env, napi_value value) {
    size_t len = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &len);
    char *buf = new char[len + 1];
    napi_get_value_string_utf8(env, value, buf, len + 1, &len);

    return buf;
}

static napi_value WorkspaceChoices0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value base = nullptr;
    napi_get_cb_info(env, info, &argc, &base, nullptr, nullptr);
    std::unique_ptr<char[]> directory(value2String(env, base));
    char *names = WorkspaceChoices(directory.get());
    napi_value result = nullptr;
    napi_create_string_utf8(env, names, NAPI_AUTO_LENGTH, &result);
    std::free(names);
    return result;
}

static napi_value ChooseWorkspace0(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::unique_ptr<char[]> directory(value2String(env, args[0]));
    std::unique_ptr<char[]> name(value2String(env, args[1]));
    napi_value result = nullptr;
    napi_get_boolean(env, ChooseWorkspace(directory.get(), name.get()), &result);
    return result;
}

static napi_value ChooseDefaultWorkspace0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value base = nullptr;
    napi_get_cb_info(env, info, &argc, &base, nullptr, nullptr);
    std::unique_ptr<char[]> directory(value2String(env, base));
    napi_value result = nullptr;
    napi_get_boolean(env, ChooseDefaultWorkspace(directory.get()), &result);
    return result;
}

static napi_value IsKernelPortAvailable0(napi_env env, napi_callback_info info) {
    const int error = GetKernelPortError(6806);
    if (error != 0 && error != EADDRINUSE) {
        const std::string message = std::string("check kernel startup port failed: ") + strerror(error);
        napi_throw_error(env, nullptr, message.c_str());
        return nullptr;
    }
    napi_value result = nullptr;
    napi_get_boolean(env, error == 0, &result);
    return result;
}

static napi_value StartKernel0(napi_env env, napi_callback_info info) {
    napi_value result = nullptr;

    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *appDir = (value2String(env, args[0]));
    char *workspaceBaseDir = value2String(env, args[1]);
    char *localIPs = value2String(env, args[2]);
    char *osVer = value2String(env, args[3]);
    std::thread t([appDir, workspaceBaseDir, localIPs, osVer]() {
        char aiModelPolicy[] = "unavailable";
        SetAIModelPolicy(aiModelPolicy);
        StartKernel((char *)"harmony", appDir, workspaceBaseDir, (char *)"Asia/Shanghai", localIPs, (char *)"zh-CN",
                    osVer);
    });
    t.join();

    return result;
}

static napi_value IsHttpServing0(napi_env env, napi_callback_info info) {
    napi_value result;

    std::promise<GoUint8> promise;
    std::future<GoUint8> future = promise.get_future();
    std::thread t([&promise]() {
        GoUint8 ok = IsHttpServing();
        promise.set_value(ok);
    });
    t.join();

    GoUint8 ret = future.get();
    napi_create_uint32(env, ret, &result);

    return result;
}

static napi_value DisableFeature0(napi_env env, napi_callback_info info) {
    napi_value result = nullptr;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *feature = value2String(env, args[0]);

    std::thread t([feature]() { DisableFeature(feature); });
    t.join();

    return result;
}

static napi_value Unzip0(napi_env env, napi_callback_info info) {
    napi_value result = nullptr;

    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *zipPath = value2String(env, args[0]);
    char *dest = value2String(env, args[1]);

    std::thread t([zipPath, dest]() { Unzip(zipPath, dest); });
    t.join();

    return result;
}

static napi_value GetAssetAbsPath0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *relativePath = value2String(env, args[0]);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, relativePath]() {
        char *absPath = GetAssetAbsPath(relativePath);
        promise.set_value(absPath);
    });
    t.join();

    char *absPath = future.get();
    napi_create_string_utf8(env, absPath, strlen(absPath), &result);

    return result;
}

struct AssetShareContext {
    napi_async_work work = nullptr;
    napi_deferred deferred;
    char *asset;
    char *path = nullptr;
};

static napi_value GetAssetSharePath0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value arg = nullptr;
    napi_valuetype type;
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) != napi_ok || argc != 1 ||
        napi_typeof(env, arg, &type) != napi_ok || type != napi_string) {
        return undefined;
    }

    auto *context = new AssetShareContext();
    context->asset = value2String(env, arg);
    napi_value promise;
    if (napi_create_promise(env, &context->deferred, &promise) != napi_ok) {
        delete[] context->asset;
        delete context;
        return undefined;
    }
    napi_value name;
    napi_create_string_utf8(env, "GetAssetSharePath", NAPI_AUTO_LENGTH, &name);
    if (napi_create_async_work(env, nullptr, name, [](napi_env, void *data) {
        auto *context = static_cast<AssetShareContext *>(data);
        context->path = GetAssetSharePath(context->asset);
    }, [](napi_env env, napi_status status, void *data) {
        auto *context = static_cast<AssetShareContext *>(data);
        napi_value result;
        if (status != napi_ok || !context->path ||
            napi_create_string_utf8(env, context->path, NAPI_AUTO_LENGTH, &result) != napi_ok) {
            napi_get_undefined(env, &result);
        }
        napi_resolve_deferred(env, context->deferred, result);
        napi_delete_async_work(env, context->work);
        free(context->path);
        delete[] context->asset;
        delete context;
    }, context, &context->work) != napi_ok || napi_queue_async_work(env, context->work) != napi_ok) {
        if (context->work) {
            napi_delete_async_work(env, context->work);
        }
        napi_resolve_deferred(env, context->deferred, undefined);
        delete[] context->asset;
        delete context;
    }
    return promise;
}

static napi_value GetCurrentWorkspacePath0(napi_env env, napi_callback_info info) {
    napi_value result;

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise]() {
        char *workspace = GetCurrentWorkspacePath();
        promise.set_value(workspace);
    });
    t.join();

    char *workspace = future.get();
    napi_create_string_utf8(env, workspace, strlen(workspace), &result);

    return result;
}

static napi_value Exit0(napi_env env, napi_callback_info info) {
    napi_value result;

    std::thread t([]() { Exit(); });
    t.join();

    return result;
}

static napi_value Html2Markdown0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *html = value2String(env, args[0]);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, html]() {
        char *md = HTML2Markdown(html);
        promise.set_value(md);
    });
    t.join();

    char *md = future.get();
    napi_create_string_utf8(env, md, strlen(md), &result);

    return result;
}

static napi_value FilepathBase0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *path = value2String(env, args[0]);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, path]() {
        char *base = FilepathBase(path);
        promise.set_value(base);
    });
    t.join();

    char *base = future.get();
    napi_create_string_utf8(env, base, strlen(base), &result);

    return result;
}

static napi_value FilterUploadFileName0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *name = value2String(env, args[0]);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, name]() {
        char *filtered = FilterUploadFileName(name);
        promise.set_value(filtered);
    });
    t.join();

    char *filtered = future.get();
    napi_create_string_utf8(env, filtered, strlen(filtered), &result);

    return result;
}

static napi_value AssetName0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *name = value2String(env, args[0]);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, name]() {
        char *asset = AssetName(name);
        promise.set_value(asset);
    });
    t.join();

    char *asset = future.get();
    napi_create_string_utf8(env, asset, strlen(asset), &result);

    return result;
}

static napi_value GetExportFilePath0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *exportPath = value2String(env, args[0]);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, exportPath]() {
        char *absPath = GetExportFilePath(exportPath);
        promise.set_value(absPath);
    });
    t.join();

    char *absPath = future.get();
    if (absPath) {
        napi_create_string_utf8(env, absPath, strlen(absPath), &result);
    } else {
        napi_get_undefined(env, &result);
    }

    return result;
}

static napi_value NormalizeSysFonts0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_valuetype type;
    if (argc != 1 || napi_typeof(env, args[0], &type) != napi_ok || type != napi_string) {
        napi_throw_type_error(env, nullptr, "Expected font descriptors");
        return nullptr;
    }
    // 原生发现层已验证、去重并排序；旧内核库也能继续使用这份结果。
    if (!NormalizeSysFonts) return args[0];
    char *input = value2String(env, args[0]);
    char *output = NormalizeSysFonts(input);
    delete[] input;
    if (!output) {
        napi_throw_error(env, nullptr, "System font service unavailable");
        return nullptr;
    }
    napi_value result;
    napi_create_string_utf8(env, output, NAPI_AUTO_LENGTH, &result);
    free(output);
    return result;
}

static napi_value LANSyncDiscoveryInfo0(napi_env env, napi_callback_info info) {
    if (!LANSyncDiscoveryInfo) {
        napi_value result;
        napi_get_undefined(env, &result);
        return result;
    }
    char *rawInfo = LANSyncDiscoveryInfo();
    napi_value result;
    if (rawInfo) {
        napi_create_string_utf8(env, rawInfo, strlen(rawInfo), &result);
        free(rawInfo);
    } else {
        napi_get_undefined(env, &result);
    }
    return result;
}

static napi_value AddLANSyncPeer0(napi_env env, napi_callback_info info) {
    if (!AddLANSyncPeer) {
        napi_value result;
        napi_get_boolean(env, false, &result);
        return result;
    }
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *instance = value2String(env, args[0]);
    char *address = value2String(env, args[1]);
    int32_t port;
    napi_get_value_int32(env, args[2], &port);
    char *txtJSON = value2String(env, args[3]);
    GoUint8 added = AddLANSyncPeer(instance, address, (GoInt)port, txtJSON);
    delete[] instance;
    delete[] address;
    delete[] txtJSON;

    napi_value result;
    napi_get_boolean(env, added, &result);
    return result;
}

static napi_value RemoveLANSyncPeer0(napi_env env, napi_callback_info info) {
    if (!RemoveLANSyncPeer) {
        napi_value result;
        napi_get_boolean(env, false, &result);
        return result;
    }
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *instance = value2String(env, args[0]);
    GoUint8 removed = RemoveLANSyncPeer(instance);
    delete[] instance;

    napi_value result;
    napi_get_boolean(env, removed, &result);
    return result;
}

static napi_value LANSyncActive0(napi_env env, napi_callback_info info) {
    napi_value result;
    napi_get_boolean(env, LANSyncActive && LANSyncActive(), &result);
    return result;
}

static napi_value UpdateLocalIPs0(napi_env env, napi_callback_info info) {
    napi_value result;
    napi_get_undefined(env, &result);
    if (!UpdateLocalIPs) {
        return result;
    }
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *localIPs = value2String(env, args[0]);
    std::string addresses(localIPs);
    delete[] localIPs;
    std::thread([addresses]() {
        UpdateLocalIPs(const_cast<char *>(addresses.c_str()));
    }).detach();
    return result;
}

struct AcquireExportContext {
    napi_async_work work;
    napi_deferred deferred;
    char *exportPath;
    char *lease;
};

static void AcquireExportExecute(napi_env env, void *data) {
    auto *context = static_cast<AcquireExportContext *>(data);
    context->lease = AcquireExportFile(context->exportPath);
}

static void ReleaseExportLeaseJSON(const char *leaseJSON) {
    if (!leaseJSON) {
        return;
    }
    std::string json(leaseJSON);
    const std::string key = "\"leaseID\"";
    size_t position = json.find(key);
    if (position == std::string::npos) {
        return;
    }
    position = json.find(':', position + key.length());
    if (position == std::string::npos) {
        return;
    }
    position = json.find('"', position + 1);
    if (position == std::string::npos) {
        return;
    }
    const size_t end = json.find('"', position + 1);
    if (end == std::string::npos || end == position + 1) {
        return;
    }
    std::string leaseID = json.substr(position + 1, end - position - 1);
    ReleaseExportFile(const_cast<char *>(leaseID.c_str()));
}

static void AcquireExportComplete(napi_env env, napi_status status, void *data) {
    auto *context = static_cast<AcquireExportContext *>(data);
    napi_value result;
    bool leaseTransferred = false;
    if (status == napi_ok && context->lease) {
        if (napi_create_string_utf8(env, context->lease, strlen(context->lease), &result) != napi_ok) {
            ReleaseExportLeaseJSON(context->lease);
            napi_get_undefined(env, &result);
        } else {
            leaseTransferred = true;
        }
    } else {
        ReleaseExportLeaseJSON(context->lease);
        napi_get_undefined(env, &result);
    }
    if (napi_resolve_deferred(env, context->deferred, result) != napi_ok && leaseTransferred) {
        ReleaseExportLeaseJSON(context->lease);
    }
    free(context->lease);
    napi_delete_async_work(env, context->work);
    delete[] context->exportPath;
    delete context;
}

static napi_value AcquireExportFile0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    auto *context = new AcquireExportContext();
    context->exportPath = value2String(env, args[0]);
    context->lease = nullptr;

    napi_value promise;
    napi_create_promise(env, &context->deferred, &promise);
    napi_value resourceName;
    napi_create_string_utf8(env, "AcquireExportFile", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_async_work(env, nullptr, resourceName, AcquireExportExecute, AcquireExportComplete, context,
                           &context->work);
    napi_queue_async_work(env, context->work);
    return promise;
}

static napi_value ReleaseExportFile0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *leaseID = value2String(env, args[0]);
    ReleaseExportFile(leaseID);
    delete[] leaseID;

    napi_value result;
    napi_get_undefined(env, &result);
    return result;
}

static napi_value GetExportFileName0(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *exportPath = value2String(env, args[0]);
    char *name = GetExportFileName(exportPath);
    delete[] exportPath;

    napi_value result;
    if (name) {
        napi_create_string_utf8(env, name, strlen(name), &result);
        free(name);
    } else {
        napi_get_undefined(env, &result);
    }
    return result;
}

static napi_value Language0(napi_env env, napi_callback_info info) {
    napi_value result;

    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t num;
    napi_get_value_int32(env, args[0], &num);

    std::promise<char *> promise;
    std::future<char *> future = promise.get_future();
    std::thread t([&promise, num]() {
        char *msg = Language((GoInt)num);
        promise.set_value(msg);
    });
    t.join();

    char *msg = future.get();
    napi_create_string_utf8(env, msg, strlen(msg), &result);

    return result;
}

static napi_value ShowMsg0(napi_env env, napi_callback_info info) {
    napi_value result = nullptr;

    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char *msg = value2String(env, args[0]);
    int32_t timeout;
    napi_get_value_int32(env, args[1], &timeout);

    std::thread t([msg, timeout]() { ShowMsg(msg, (GoInt)timeout); });
    t.join();

    return result;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    // 引用原生运行库，确保识别不依赖 WebView 的生命周期。
    (void)OrtGetApiBase();
    napi_property_descriptor desc[] = {
        {"newMarkdownAppearance", nullptr, NewMarkdownAppearance0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resolveMarkdownAppearance", nullptr, ResolveMarkdownAppearance0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"readMarkdownAppearanceFont", nullptr, ReadMarkdownAppearanceFont0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closeMarkdownAppearance", nullptr, CloseMarkdownAppearance0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"normalizeSysFonts", nullptr, NormalizeSysFonts0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isKernelPortAvailable", nullptr, IsKernelPortAvailable0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"workspaceChoices", nullptr, WorkspaceChoices0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"chooseWorkspace", nullptr, ChooseWorkspace0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"chooseDefaultWorkspace", nullptr, ChooseDefaultWorkspace0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startKernel", nullptr, StartKernel0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isHttpServing", nullptr, IsHttpServing0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"disableFeature", nullptr, DisableFeature0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"lanSyncDiscoveryInfo", nullptr, LANSyncDiscoveryInfo0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"addLANSyncPeer", nullptr, AddLANSyncPeer0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"removeLANSyncPeer", nullptr, RemoveLANSyncPeer0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"lanSyncActive", nullptr, LANSyncActive0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"updateLocalIPs", nullptr, UpdateLocalIPs0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"unzip", nullptr, Unzip0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getAssetAbsPath", nullptr, GetAssetAbsPath0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getAssetSharePath", nullptr, GetAssetSharePath0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getCurrentWorkspacePath", nullptr, GetCurrentWorkspacePath0, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"exit", nullptr, Exit0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"html2Markdown", nullptr, Html2Markdown0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"filepathBase", nullptr, FilepathBase0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"filterUploadFileName", nullptr, FilterUploadFileName0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"assetName", nullptr, AssetName0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getExportFilePath", nullptr, GetExportFilePath0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getExportFileName", nullptr, GetExportFileName0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"acquireExportFile", nullptr, AcquireExportFile0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"releaseExportFile", nullptr, ReleaseExportFile0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"language", nullptr, Language0, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"showMsg", nullptr, ShowMsg0, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module kernelModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "entry",
    .nm_priv = ((void *)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterEntryModule(void) { napi_module_register(&kernelModule); }
