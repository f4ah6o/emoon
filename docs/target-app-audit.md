# Target Electron App Source Audit

This audit inspects the real source trees of three well-known open-source Electron desktop apps to determine the exact Electron APIs, preload/`contextBridge` contracts, Node built-ins, and DOM/Web APIs required for `emoon`.

## Audited Revisions

| App | Repository | Version | License | Native Addons | UI Stack |
| --- | --- | --- | --- | --- | --- |
| **todometer** | `cassidoo/todometer` | `v3.0.3` | MIT | `better-sqlite3` (C++ N-API blocker) | React + Radix UI + `@dnd-kit` |
| **Stretchly** | `hovancik/stretchly` | `v1.22.1` | BSD-2-Clause | Optional OS-idle/DnD (`node-desktop-idle-v2`, `windows-focus-assist`) | Vanilla HTML/CSS/JS (no React) |
| **Gitify** | `gitify-app/gitify` | `v8.3.0` | MIT | **None** (zero native addons) | TypeScript + React + Tailwind + Vite |

## 1. `cassidoo/todometer` (`v3.0.3`)

- **Entry**: `dist/main/index.cjs` (`"type": "module"`)
- **Electron APIs**: `app`, `BrowserWindow`, `Menu`, `Notification`, `clipboard`, `contextBridge`, `dialog`, `ipcMain`, `ipcRenderer`, `powerMonitor`, `shell`
- **Preload / `contextBridge`**:
  - Exposes `window.todoAPI` and `window.settingsAPI` via `contextBridge.exposeInMainWorld`
  - Uses `ipcMain.handle` / `ipcMain.on`, `ipcRenderer.invoke` / `ipcRenderer.on` / `ipcRenderer.removeListener` / `ipcRenderer.send`, `webContents.on` / `webContents.send` / `webContents.openDevTools` / `webContents.setZoomLevel`
- **Node Built-ins**: `child_process`, `crypto`, `fs`, `http`, `path`
- **DOM / Web APIs**: `document.getElementById`, `document.body`, `document.activeElement`, `document.addEventListener`, `document.removeEventListener`, `classList`, `localStorage`, `window.location`, `window.matchMedia`, `window.open`, `URL`, `Audio`, `Notification`, `clipboard`, `ResizeObserver`, `IntersectionObserver`
- **Blocker Assessment**: `better-sqlite3` is a C++ native N-API addon; running `todometer` unmodified requires a SQLite shim (or MoonBit SQLite binding) in addition to React/IME text input.

## 2. `hovancik/stretchly` (`v1.22.1`)

- **Entry**: `app/main.js` (`"type": "module"`)
- **Preload Scripts (6)**:
  - `app/miniBreak-preload.mjs`, `app/longBreak-preload.mjs`, `app/welcome-preload.mjs`, `app/preferences-preload.mjs`, `app/advanced-preferences-preload.mjs`, `app/process-preload.mjs`
- **Electron APIs**: `app`, `BrowserWindow`, `Menu`, `Tray`, `contextBridge`, `dialog`, `globalShortcut`, `ipcMain`, `ipcRenderer`, `nativeTheme`, `powerMonitor`, `screen`, `shell`
- **Preload / `contextBridge`**:
  - Exposes `window.electronApi`, `window.breaks`, `window.settings`, `window.stretchly`, `window.utils`, `window.runtime`, `window.i18next`, `window.semver`
  - Uses `ipcMain.handle` / `ipcMain.off` / `ipcMain.on` / `ipcMain.removeHandler`, `ipcRenderer.invoke` / `ipcRenderer.on` / `ipcRenderer.send`, `webContents.getURL` / `loadURL` / `mainFrame` / `once` / `send`
- **Node Built-ins**: `child_process`, `events`, `fs`, `os`, `path`, `url`, `util`
- **DOM / Web APIs**: `document.querySelector`, `document.querySelectorAll`, `document.createElement`, `document.body`, `addEventListener`, `classList`, `dataset`, `innerHTML`, `textContent`, `window.onload`, `window.location`, `window.matchMedia`, `window.screen`, `window.alert`, `URL`, `URLSearchParams`, `fetch`, `Audio`, `Notification`, `clipboard`
- **PoC Fit (Target 1)**: The break overlay windows (`miniBreak` / `longBreak`) are vanilla HTML/CSS/JS with **zero text input**—just layout, countdown text, buttons (`Postpone` / `Skip`), and `contextBridge` + `ipcRenderer`/`ipcMain`. Ideal first milestone.

## 3. `gitify-app/gitify` (`v8.3.0`)

- **Entry**: `build/main.js`
- **Preload**: `src/preload/preload.d.ts` exposing `window.gitify` via `contextBridge.exposeInMainWorld`
- **Electron APIs**: `app`, `Menu`, `MenuItem`, `Notification`, `contextBridge`, `dialog`, `ipcMain`, `ipcRenderer`, `nativeImage`, `nativeTheme`, `powerMonitor`, `safeStorage`, `shell`, `webFrame`
- **IPC**: `ipcMain.handle` / `ipcMain.on`, `ipcRenderer.invoke` / `ipcRenderer.on` / `ipcRenderer.removeListener` / `ipcRenderer.send`, `webContents.on` / `webContents.send`
- **Node Built-ins**: `child_process`, `events`, `fs`, `os`, `path`, `url`, `util`
- **DOM / Web APIs**: `document.getElementById`, `document.querySelector`, `document.querySelectorAll`, `document.createElement`, `document.body`, `document.head`, `document.documentElement`, `document.activeElement`, `document.addEventListener`, `document.removeEventListener`, `document.dispatchEvent`, `classList`, `dataset`, `innerHTML`, `textContent`, `getComputedStyle`, `localStorage`, `window.innerWidth`, `window.innerHeight`, `window.location`, `window.matchMedia`, `setTimeout`, `clearTimeout`, `URL`, `URLSearchParams`, `fetch`, `Audio`, `Notification`, `clipboard`, `ResizeObserver`
- **Roadmap Fit (Target 2)**: Zero native addons and mostly read/click notification triage (text input is limited to login/filter). Good next milestone once React DOM subset + `fetch` + timers are wired.

## Minimal Compatibility Surface for `emoon` v0.1 (Implemented in PoC)

| Layer | Implemented in v0.1 | Next (v0.2+) |
| --- | --- | --- |
| **Main Realm** | `app.whenReady`, `app.quit`, `BrowserWindow` (`width`, `height`, `title`, `webPreferences.preload`, `loadFile`, `setTitle`, `webContents.send`), `ipcMain.handle`, `ipcMain.on` | `Tray`, `Menu`, `shell.openExternal`, `nativeTheme`, `screen`, `fs`/`path`/`os` |
| **Preload Realm** | `contextBridge.exposeInMainWorld` (frozen clone, synchronous function proxy, primordial isolation, caller-realm `Error`, Promise bridging), `ipcRenderer.invoke`, `ipcRenderer.send`, `ipcRenderer.on` | `ipcRenderer.removeListener`, `webFrame` |
| **Page DOM** | `document.body`, `createElement`, `getElementById`, `querySelector('#id')`, `textContent`, `setAttribute`/`getAttribute`, `style`, `appendChild`, `addEventListener('click', ...)` | `querySelectorAll`, `classList`, `dataset`, `innerHTML`, `setTimeout`/`setInterval`, `fetch` |
| **Layout & GPU** | `mizchi/crater-renderer` (`PaintNode` tree) → `f4ah6o/gpui` (`SceneSnapshot` quads, borders, text, hit-test table) | Native OS window runner (`gpui/platform/*`), scrolling, keyboard/IME |
