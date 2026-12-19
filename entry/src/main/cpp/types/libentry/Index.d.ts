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

export const workspaceChoices: (base: string) => string;
export const chooseDefaultWorkspace: (base: string) => boolean;
export const chooseWorkspace: (base: string, name: string) => boolean;
export const startKernel: (appDir: string, workspaceBaseDir: string, localIPs: string, osVer: string) => void;

export const isKernelPortAvailable: () => boolean;
export const newMarkdownAppearance: (configDir: string, allowedRoot: string) => string;
export const resolveMarkdownAppearance: (handle: string, preferences: string, patch: string) => Promise<string>;
export const readMarkdownAppearanceFont: (handle: string, token: string) => Promise<ArrayBuffer>;
export const closeMarkdownAppearance: (handle: string) => void;

export const isHttpServing: () => boolean;

export const disableFeature: (feature: string) => void;

export const lanSyncDiscoveryInfo: () => string | undefined;

export const addLANSyncPeer: (instance: string, address: string, port: number, txtJSON: string) => boolean;

export const removeLANSyncPeer: (instance: string) => boolean;

export const lanSyncActive: () => boolean;

export const updateLocalIPs: (localIPs: string) => void;

export const unzip: (zipPath: string, dest: string) => void;

export const getAssetAbsPath: (relativePath: string) => string;

export const getCurrentWorkspacePath: () => string;

export const exit: () => void;

export const html2Markdown: (html: string) => string;

export const filepathBase: (path: string) => string;

export const filterUploadFileName: (name: string) => string;

export const assetName: (name: string) => string;

export const getExportFilePath: (exportPath: string) => string;
export const getExportFileName: (exportPath: string) => string | undefined;
export const acquireExportFile: (exportPath: string) => Promise<string | undefined>;
export const getAssetSharePath: (assetPath: string) => Promise<string | undefined>;
export const releaseExportFile: (leaseID: string) => void;

export const language: (num: number) => string;

export const showMsg: (msg: string, timeout: number) => void;

export const normalizeSysFonts: (raw: string) => string;
