# DeepSeek Harness Desktop — Gate 1 Baseline Report (`linux-x64`)

## Pinned Versions

| Field | Value |
|---|---|
| Target | `linux-x64` |
| Upstream Repo | `https://github.com/deepseek-ai/deepseek-harness.git` |
| Upstream Commit SHA | `5cbf6b8d614020bb10f4c1343b0f26c61a40767f` |
| Package | `@deepseek-ai/dsh-desktop@0.3.0-rc.2` |
| Main Entry | `lib/main.js` |
| Electron | `44.11.5` (range: `^44.11.5`) |
| Node.js (Electron-matched) | `24.22.3` |
| V8 (Electron-matched) | `15.2.124.45` |
| Chrome (Electron-matched) | `152.0.7977.169` |
| `pnpm-lock.yaml` SHA-256 | `6b4957cad7f79eb81e18c46489795d718a91900b1300be880c4feb4d44d7917c` |

## Static Import & Native Addon Inventory (`apps/desktop/src`)

- **Source files scanned**: 95
- **Preload scripts**: `preload-app.ts`, `preload-browser.ts`, `preload-mandatory-overlay.ts`, `preload-mandatory.ts`, `preload-menu.ts`, `preload-platform-account.ts`, `preload-platform.ts`, `preload-theme.ts`, `preload-update-dialog.ts`, `preload-welcome.ts`, `preload-windows.ts`
- **Native addons (`apps/desktop/native/`)**: `shared-texture`
- **Production npm dependencies**: `@deepseek-ai/cordis`, `@deepseek-ai/dsh-api-gateway`, `@deepseek-ai/dsh-error`, `electron-updater`, `semver`, `ws`

### Imported `electron` APIs

- `BrowserWindow`
- `BrowserWindowConstructorOptions`
- `ClientRequest`
- `IncomingMessage`
- `Input`
- `IpcMainEvent`
- `IpcMainInvokeEvent`
- `Menu`
- `MenuItemConstructorOptions`
- `MessageBoxOptions`
- `MessageBoxReturnValue`
- `NativeImage`
- `Notification`
- `Session`
- `Tray`
- `View`
- `WebContents`
- `WebContentsView`
- `WebFrameMain`
- `app`
- `clipboard`
- `contextBridge`
- `dialog`
- `ipcMain`
- `ipcRenderer`
- `nativeImage`
- `nativeTheme`
- `powerMonitor`
- `protocol`
- `session`
- `sharedTexture`
- `shell`
- `systemPreferences`
- `webUtils`

### Imported `node:*` Builtins

- `node:child_process`
- `node:crypto`
- `node:events`
- `node:fs`
- `node:fs/promises`
- `node:http`
- `node:module`
- `node:os`
- `node:path`
- `node:stream`
- `node:timers/promises`
- `node:url`
- `node:util`
- `node:worker_threads`

### External / Workspace Packages Imported by `apps/desktop/src`

- `@deepseek-ai/dsh-api-gateway`
- `@deepseek-ai/dsh-app-boot`
- `@deepseek-ai/dsh-atomic-write`
- `@deepseek-ai/dsh-client-product-analytics`
- `@deepseek-ai/dsh-client-shortcuts`
- `@deepseek-ai/dsh-client-ui-file-actions`
- `@deepseek-ai/dsh-client-ui-primitives`
- `@deepseek-ai/dsh-client-ui-settings-general`
- `@deepseek-ai/dsh-client-ui-sidebar-browser`
- `@deepseek-ai/dsh-deepseek-account`
- `@deepseek-ai/dsh-desktop-host`
- `@deepseek-ai/dsh-home-paths`
- `@deepseek-ai/dsh-official-bundles`
- `@deepseek-ai/dsh-plugin-manager`
- `@deepseek-ai/dsh-shared-texture`
- `@deepseek-ai/dsh-util-file-drag`
- `@deepseek-ai/dsh-util-values`
- `electron-updater`
- `react`
- `react-dom`
- `semver`
- `ws`
- `zod`
