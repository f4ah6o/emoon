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
/// Load real Stretchly app assets from `app_dir` (e.g. `stretchly/app`) and
/// attach a minimal emoon host `main.js` + `preload.js` + `stretchly-emoon-runner.js`
/// that drives `miniBreak.html` and its 4 real stylesheets (`normalize.css`,
/// `color-scheme.css`, `commons.css`, `break.css`) with a live `setInterval`
/// countdown and synchronous `contextBridge` APIs.
pub fn stretchly_from_dir(app_dir : String) -> Result[Bundle, String] {
  let bundle = match Bundle::from_dir(app_dir) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  if !bundle.has("miniBreak.html") {
    return Err("miniBreak.html not found in: " + app_dir)
  }
  let main_js =
    #|const { app, BrowserWindow, ipcMain } = require('electron');
    #|let postponed = 0;
    #|const durationMs = 20000;
    #|const startedAt = Date.now();
    #|ipcMain.handle('get-break-data', () => ({
    #|  idea: 'Look away from the screen and focus on something 20 feet away.',
    #|  started: startedAt,
    #|  duration: durationMs,
    #|  postponed,
    #|}));
    #|ipcMain.handle('postpone-break', () => {
    #|  postponed += 1;
    #|  return { postponed, message: 'Postponed #' + postponed };
    #|});
    #|ipcMain.handle('finish-break', () => {
    #|  app.quit();
    #|  return true;
    #|});
    #|const win = new BrowserWindow({
    #|  width: 640,
    #|  height: 400,
    #|  title: 'Stretchly Mini Break (Real Assets)',
    #|  webPreferences: {
    #|    preload: 'emoon-stretchly-preload.js',
    #|    contextIsolation: true,
    #|  },
    #|});
    #|win.loadFile('miniBreak.html');
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|contextBridge.exposeInMainWorld('breaks', {
    #|  getBreakData: () => ipcRenderer.invoke('get-break-data'),
    #|  postponeBreak: () => ipcRenderer.invoke('postpone-break'),
    #|  finishBreak: () => ipcRenderer.invoke('finish-break'),
    #|});
  let shim_renderer_js =
    #|window.onload = async () => {
    #|  const data = await window.breaks.getBreakData();
    #|  const ideaEl = document.querySelector('.mini-break-idea');
    #|  const progressEl = document.querySelector('#progress');
    #|  const timeEl = document.querySelector('#progress-time');
    #|  const postponeEl = document.querySelector('#postpone');
    #|  const closeEl = document.querySelector('#close');
    #|  if (ideaEl) ideaEl.textContent = data.idea;
    #|  if (postponeEl) {
    #|    postponeEl.classList.remove('hidden');
    #|    postponeEl.onclick = async () => {
    #|      const res = await window.breaks.postponeBreak();
    #|      if (timeEl) timeEl.textContent = res.message;
    #|    };
    #|  }
    #|  if (closeEl) {
    #|    closeEl.classList.remove('hidden');
    #|    closeEl.onclick = () => window.breaks.finishBreak();
    #|  }
    #|  const updateCountdown = () => {
    #|    const passed = Date.now() - data.started;
    #|    const remaining = Math.max(0, data.duration - passed);
    #|    const secs = Math.ceil(remaining / 1000);
    #|    if (progressEl) {
    #|      const pct = Math.max(0, Math.min(100, (1 - passed / data.duration) * 100));
    #|      progressEl.value = Math.round(pct * 100);
    #|    }
    #|    if (timeEl) {
    #|      timeEl.textContent = secs + 's remaining';
    #|    }
    #|  };
    #|  updateCountdown();
    #|  setInterval(updateCountdown, 1000);
    #|};
  let _ = bundle
    .add("emoon-stretchly-main.js", main_js)
    .add("emoon-stretchly-preload.js", preload_js)
    .add("miniBreak-renderer.js", shim_renderer_js)
  Ok(bundle)
}
