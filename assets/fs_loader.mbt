///|
/// Return a sorted list of all normalized file paths in the bundle.
pub fn Bundle::list_paths(self : Bundle) -> Array[String] {
  let paths : Array[String] = []
  self.files.each(fn(k, _v) { paths.push(k) })
  paths.sort_by(fn(a, b) { a.lexical_compare(b) })
  paths
}

///|
fn is_text_asset_path(path : String) -> Bool {
  path.has_suffix(".html") ||
  path.has_suffix(".htm") ||
  path.has_suffix(".css") ||
  path.has_suffix(".js") ||
  path.has_suffix(".mjs") ||
  path.has_suffix(".cjs") ||
  path.has_suffix(".json") ||
  path.has_suffix(".svg") ||
  path.has_suffix(".txt")
}

///|
fn is_ignored_dir(name : String) -> Bool {
  name == ".git" ||
  name == "node_modules" ||
  name == "_build" ||
  name == ".mooncakes"
}

///|
fn join_fs_path(base : String, name : String) -> String {
  if base == "" {
    name
  } else if base.has_suffix("/") {
    base + name
  } else {
    base + "/" + name
  }
}

///|
fn load_dir_recursive(
  bundle : Bundle,
  abs_dir : String,
  rel_prefix : String,
) -> Result[Unit, String] {
  let entries = try {
    @fs.read_dir(abs_dir)
  } catch {
    @fs.IOError(m) => return Err("failed to read dir '" + abs_dir + "': " + m)
  }
  for name in entries {
    if name == "." || name == ".." {
      continue
    }
    let full = join_fs_path(abs_dir, name)
    let rel = join_fs_path(rel_prefix, name)
    let dir_flag = try {
      @fs.is_dir(full)
    } catch {
      _ => false
    }
    if dir_flag {
      if is_ignored_dir(name) {
        continue
      }
      match load_dir_recursive(bundle, full, rel) {
        Ok(_) => ()
        Err(msg) => return Err(msg)
      }
    } else if is_text_asset_path(name) {
      let is_reg = try {
        @fs.is_file(full)
      } catch {
        _ => false
      }
      if is_reg {
        let content = try {
          @fs.read_file_to_string(full)
        } catch {
          _ => continue
        }
        let _ = bundle.add(rel, content)
      }
    }
  }
  Ok(())
}

///|
/// Load an Electron app directory (HTML, CSS, JS, MJS, JSON, SVG) from disk
/// into a `Bundle` keyed by relative paths (e.g. `miniBreak.html`, `css/break.css`).
pub fn Bundle::from_dir(root_dir : String) -> Result[Bundle, String] {
  if !@fs.path_exists(root_dir) {
    return Err("directory does not exist: " + root_dir)
  }
  let dir_flag = try {
    @fs.is_dir(root_dir)
  } catch {
    @fs.IOError(m) => return Err("failed to stat '" + root_dir + "': " + m)
  }
  if !dir_flag {
    return Err("path is not a directory: " + root_dir)
  }
  let bundle = Bundle::new()
  match load_dir_recursive(bundle, root_dir, "") {
    Ok(_) => Ok(bundle)
    Err(msg) => Err(msg)
  }
}

///|
/// Attach minimal emoon main/preload bridge scripts to an existing Stretchly
/// asset `Bundle` so unmodified Stretchly break screens (`miniBreak.html` or
/// `microbreak.html`), CSS stylesheets, their renderer JS, and all imported
/// ES modules execute verbatim. `break_html` selects the screen to load.
pub fn attach_stretchly_host_bridge(
  bundle : Bundle,
  break_html? : String = "miniBreak.html",
) -> Bundle {
  let main_js =
    #|const { app, BrowserWindow, ipcMain } = require('electron');
    #|let postponed = 0;
    #|let loaded = false;
    #|const durationMs = 20000;
    #|const startedAt = Date.now();
    #|const settingsMap = {
    #|  miniBreakColor: '#478484',
    #|  mainColor: '#478484',
    #|  endBreakShortcut: 'CmdOrCtrl+X',
    #|  language: 'en',
    #|  currentTimeInBreaks: false,
    #|  currentTimeInBreaksFormat: 'HH:mm',
    #|  currentTimeInBreaksFontSize: 14,
    #|};
    #|const translations = {
    #|  'break.title': 'Time to take a break!',
    #|  'break.postpone': 'Postpone this break',
    #|  'break.skip': 'Skip to the next',
    #|  'break.finish': 'Finish',
    #|};
    #|ipcMain.handle('send-mini-break-data', () => [
    #|  'Look away from the screen and focus on something 20 feet away.',
    #|  startedAt,
    #|  durationMs,
    #|  false,
    #|  true,
    #|  30,
    #|  '#478484',
    #|  0,
    #|  false,
    #|  null,
    #|]);
    #|ipcMain.handle('get-setting', (_ev, key) => settingsMap[key]);
    #|ipcMain.handle('i18next-translate', (_ev, key) => translations[key] || key);
    #|ipcMain.handle('i18next-dir', () => 'ltr');
    #|ipcMain.handle('mini-break-loaded', () => { loaded = true; return true; });
    #|ipcMain.handle('postpone-mini-break', () => { postponed += 1; return postponed; });
    #|ipcMain.handle('finish-mini-break', () => { app.quit(); return true; });
    #|ipcMain.handle('get-postponed-count', () => postponed);
    #|ipcMain.handle('is-loaded', () => loaded);
    #|const win = new BrowserWindow({
    #|  width: 640,
    #|  height: 400,
    #|  title: 'Stretchly Mini Break (Unmodified Renderer)',
    #|  webPreferences: {
    #|    preload: 'emoon-stretchly-preload.js',
    #|    contextIsolation: true,
    #|  },
    #|});
    let main_js = main_js + "win.loadFile('" + break_html + "');\n"
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|contextBridge.exposeInMainWorld('breaks', {
    #|  getBreakData: () => ipcRenderer.invoke('send-mini-break-data'),
    #|  sendBreakData: () => ipcRenderer.invoke('send-mini-break-data'),
    #|  signalLoaded: () => ipcRenderer.invoke('mini-break-loaded'),
    #|  postponeBreak: (src) => ipcRenderer.invoke('postpone-mini-break', src || 'ui'),
    #|  finishBreak: (manual, src) => ipcRenderer.invoke('finish-mini-break', Boolean(manual), src || 'ui'),
    #|  sanitizeIdea: (v) => String(v),
    #|  onEnterManualAwait: (cb) => ipcRenderer.on('enter-manual-await', (_e, which) => cb(which)),
    #|  onPostponeRequest: (cb) => ipcRenderer.on('request-postpone-break', () => cb()),
    #|  onSkipRequest: (cb) => ipcRenderer.on('request-skip-break', () => cb()),
    #|  onFinishRequest: (cb) => ipcRenderer.on('request-finish-break', () => cb()),
    #|});
    #|contextBridge.exposeInMainWorld('settings', {
    #|  get: (key) => ipcRenderer.invoke('get-setting', key),
    #|});
    #|contextBridge.exposeInMainWorld('i18next', {
    #|  t: (key) => ipcRenderer.invoke('i18next-translate', key),
    #|  dir: () => ipcRenderer.invoke('i18next-dir'),
    #|});
    #|contextBridge.exposeInMainWorld('runtime', {
    #|  platform: () => 'linux',
    #|  windowsStore: () => false,
    #|  windowsPortable: () => false,
    #|});
    #|contextBridge.exposeInMainWorld('utils', {
    #|  formatKeyboardShortcut: (s) => String(s || ''),
    #|  formatCurrentTime: () => '12:00',
    #|  canPostpone: (postpone, passedPct, postponePct) => Boolean(postpone) && passedPct <= postponePct,
    #|  canSkip: (strictMode, _postpone, passedPct) => !strictMode && passedPct >= 0,
    #|  formatTimeRemaining: (ms) => Promise.resolve(Math.ceil(Math.max(0, ms) / 1000) + ' seconds left'),
    #|  formatElapsedDuration: (ms) => Promise.resolve(Math.floor(Math.max(0, ms) / 1000) + ' seconds'),
    #|});
    #|contextBridge.exposeInMainWorld('electronApi', {
    #|  openExternal: () => {},
    #|  resolveLocalImage: () => Promise.resolve(null),
    #|});
  let _ = attach_stretchly_default_svg_icons(bundle)
  bundle
    .add("emoon-stretchly-main.js", main_js)
    .add("emoon-stretchly-preload.js", preload_js)
}

///|
/// Load real Stretchly app assets from `app_dir` (e.g. `stretchly/app`) without
/// modifying any Stretchly HTML, CSS, or renderer ES module files.
pub fn stretchly_from_dir(app_dir : String) -> Result[Bundle, String] {
  let bundle = match Bundle::from_dir(app_dir) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  let break_html = if bundle.has("microbreak.html") {
    "microbreak.html"
  } else if bundle.has("miniBreak.html") {
    "miniBreak.html"
  } else {
    return Err("microbreak.html or miniBreak.html not found in: " + app_dir)
  }
  Ok(attach_stretchly_host_bridge(bundle, break_html~))
}
