///|
/// Built-in VFS path helpers and JS CJS/ESM module resolution for the
/// `f4ah6o/heme` Main & CLI realms.

///|
fn vfs_rel_path(path : String) -> String? {
  if path == "/@emoon-vfs" {
    Some("")
  } else if path.has_prefix("/@emoon-vfs/") {
    Some(path[12:].to_owned())
  } else {
    None
  }
}

///|
fn vfs_is_dir(vfs : @assets.Vfs, rel : String) -> Bool {
  if rel == "" {
    return true
  }
  if vfs.stat(rel) is Some(_) {
    return false
  }
  let prefix = rel + "/"
  for key, _ in vfs.entries {
    if key.has_prefix(prefix) {
      return true
    }
  }
  false
}

///|
fn vfs_exists(vfs : @assets.Vfs, rel : String) -> Bool {
  rel == "" || vfs.stat(rel) is Some(_) || vfs_is_dir(vfs, rel)
}

///|
fn vfs_readdir(vfs : @assets.Vfs, rel : String) -> Array[String]? {
  if !vfs_is_dir(vfs, rel) {
    return None
  }
  let prefix = if rel == "" { "" } else { rel + "/" }
  let seen : Map[String, Bool] = {}
  let items : Array[String] = []
  for key, _ in vfs.entries {
    if key.has_prefix(prefix) {
      let rest = key[prefix.length():].to_owned()
      let child = match rest.find("/") {
        Some(idx) => rest[:idx].to_owned()
        None => rest
      }
      if child != "" && !seen.contains(child) {
        seen.set(child, true)
        items.push(child)
      }
    }
  }
  Some(items)
}

///|
fn heme_main_esm_helpers_js() -> String {
  #|  const pkgTypeCache = new Map();
  #|  function isEsmFile(absPath) {
  #|    if (absPath.endsWith('.mjs')) return true;
  #|    if (absPath.endsWith('.cjs') || absPath.endsWith('.json')) return false;
  #|    let cur = pathMod.dirname(absPath);
  #|    const visited = [];
  #|    while (true) {
  #|      if (pkgTypeCache.has(cur)) {
  #|        const v = pkgTypeCache.get(cur);
  #|        for (const d of visited) pkgTypeCache.set(d, v);
  #|        return v;
  #|      }
  #|      visited.push(cur);
  #|      const pkgPath = pathMod.join(cur, 'package.json');
  #|      if (fsMod.existsSync(pkgPath) && rawFsIsDir(pkgPath) !== 'true') {
  #|        let isMod = false;
  #|        try { isMod = JSON.parse(fsMod.readFileSync(pkgPath, 'utf8')).type === 'module'; } catch {}
  #|        for (const d of visited) pkgTypeCache.set(d, isMod);
  #|        return isMod;
  #|      }
  #|      const parent = pathMod.dirname(cur);
  #|      if (parent === cur) {
  #|        for (const d of visited) pkgTypeCache.set(d, false);
  #|        return false;
  #|      }
  #|      cur = parent;
  #|    }
  #|  }
  #|  function wrapEsmNamespace(m) {
  #|    if (m && typeof m === 'object' && m.__esModule) return m;
  #|    const ns = Object.create(null);
  #|    if (m && (typeof m === 'object' || typeof m === 'function')) {
  #|      for (const k of Object.keys(m)) ns[k] = m[k];
  #|    }
  #|    if (!('default' in ns)) ns.default = m;
  #|    return ns;
  #|  }
}

///|
fn heme_main_module_loader_js() -> String {
  #|  function createModuleLoader(builtins, defaultBaseDir) {
  #|    const moduleCache = Object.create(null);
  #|    function resolveAsFileOrDir(candBase) {
  #|      const fileTries = [candBase, candBase + '.js', candBase + '.cjs', candBase + '.mjs', candBase + '.json'];
  #|      for (const p of fileTries) {
  #|        if (fsMod.existsSync(p) && rawFsIsDir(p) !== 'true') return p;
  #|      }
  #|      if (rawFsIsDir(candBase) === 'true') {
  #|        const pkgPath = pathMod.join(candBase, 'package.json');
  #|        if (fsMod.existsSync(pkgPath) && rawFsIsDir(pkgPath) !== 'true') {
  #|          try {
  #|            const pkg = JSON.parse(fsMod.readFileSync(pkgPath, 'utf8'));
  #|            if (pkg && typeof pkg.main === 'string' && pkg.main) {
  #|              const mainBase = pathMod.resolve(candBase, pkg.main);
  #|              const mainTries = [mainBase, mainBase + '.js', mainBase + '.cjs', mainBase + '.mjs', mainBase + '.json', pathMod.join(mainBase, 'index.js'), pathMod.join(mainBase, 'index.cjs'), pathMod.join(mainBase, 'index.json')];
  #|              for (const mp of mainTries) {
  #|                if (fsMod.existsSync(mp) && rawFsIsDir(mp) !== 'true') return mp;
  #|              }
  #|            }
  #|          } catch {}
  #|        }
  #|        const dirTries = [pathMod.join(candBase, 'index.js'), pathMod.join(candBase, 'index.cjs'), pathMod.join(candBase, 'index.mjs'), pathMod.join(candBase, 'index.json')];
  #|        for (const dp of dirTries) {
  #|          if (fsMod.existsSync(dp) && rawFsIsDir(dp) !== 'true') return dp;
  #|        }
  #|      }
  #|      return null;
  #|    }
  #|    function resolveFile(baseDir, spec) {
  #|      if (spec.startsWith('file://')) {
  #|        const p = fileURLToPath(spec);
  #|        const found = resolveAsFileOrDir(p);
  #|        if (found) return found;
  #|      } else if (spec.startsWith('/') || spec.startsWith('./') || spec.startsWith('../') || spec === '.' || spec === '..') {
  #|        const candBase = spec.startsWith('/') ? pathMod.normalize(spec) : pathMod.resolve(baseDir, spec);
  #|        const found = resolveAsFileOrDir(candBase);
  #|        if (found) return found;
  #|      } else {
  #|        let cur = pathMod.resolve(baseDir);
  #|        while (true) {
  #|          const cand = pathMod.join(cur, 'node_modules', spec);
  #|          const found = resolveAsFileOrDir(cand);
  #|          if (found) return found;
  #|          const parent = pathMod.dirname(cur);
  #|          if (parent === cur) break;
  #|          cur = parent;
  #|        }
  #|      }
  #|      const err = new Error(`Cannot find module '${spec}' from '${baseDir}'`);
  #|      err.code = 'MODULE_NOT_FOUND';
  #|      throw err;
  #|    }
  #|    let mainModule = null;
  #|    function makeRequire(dir) {
  #|      const req = (spec) => {
  #|        if (Object.prototype.hasOwnProperty.call(builtins, spec)) return builtins[spec];
  #|        return loadModule(resolveFile(dir, spec));
  #|      };
  #|      req.resolve = (spec) => {
  #|        if (Object.prototype.hasOwnProperty.call(builtins, spec)) return spec;
  #|        return resolveFile(dir, spec);
  #|      };
  #|      req.cache = moduleCache;
  #|      Object.defineProperty(req, 'main', { enumerable: true, get: () => mainModule });
  #|      return req;
  #|    }
  #|    let loadTraceCount = 0;
  #|    function loadModule(absPath) {
  #|      if (Object.prototype.hasOwnProperty.call(moduleCache, absPath)) return moduleCache[absPath].exports;
  #|      const trace = envObj.EMOON_STARTUP_PROFILE === '1';
  #|      const traceThis = trace && loadTraceCount < 30;
  #|      if (trace) loadTraceCount++;
  #|      const t0 = trace ? nowMs() : 0;
  #|      const dir = pathMod.dirname(absPath);
  #|      const mod = { exports: {}, filename: absPath, id: absPath, loaded: false, children: [], paths: [] };
  #|      if (!mainModule) mainModule = mod;
  #|      moduleCache[absPath] = mod;
  #|      try {
  #|        if (traceThis) rawStderr(`EMOON_PROFILE module.begin file=${absPath}\n`);
  #|        const src = fsMod.readFileSync(absPath, 'utf8');
  #|        if (absPath.endsWith('.json')) {
  #|          mod.exports = JSON.parse(src);
  #|          mod.loaded = true;
  #|          return mod.exports;
  #|        }
  #|        const localReq = makeRequire(dir);
  #|        mod.require = localReq;
  #|        const esm = isEsmFile(absPath);
  #|        const t1 = trace ? nowMs() : 0;
  #|        if (trace && (traceThis || src.length > 65536)) rawStderr(`EMOON_PROFILE module.read file=${absPath} bytes=${src.length} esm=${esm} ms=${Math.round(t1 - t0)}\n`);
  #|        if (esm) {
  #|          const modUrl = pathToFileURL(absPath).href;
  #|          const code = transformEsm(src, modUrl);
  #|          Object.defineProperty(mod.exports, '__esModule', { value: true });
  #|          const importSync = (_parentUrl, spec) => wrapEsmNamespace(localReq(spec));
  #|          const importAsync = (_parentUrl, spec) => Promise.resolve().then(() => importSync(_parentUrl, spec));
  #|          let fn;
  #|          try {
  #|            fn = new Function('__exports', '__emoonImport', '__emoonDynImport', 'exports', 'require', 'module', '__filename', '__dirname', code);
  #|          } catch (compileErr) {
  #|            rawStderr(`emoon: heme esm compile error file=${absPath} bytes=${code.length}: ${compileErr && compileErr.message ? compileErr.message : compileErr}\n`);
  #|            throw compileErr;
  #|          }
  #|          const t2 = trace ? nowMs() : 0;
  #|          if (trace && (traceThis || src.length > 65536)) rawStderr(`EMOON_PROFILE module.compile file=${absPath} ms=${Math.round(t2 - t1)}\n`);
  #|          fn(mod.exports, importSync, importAsync, mod.exports, localReq, mod, absPath, dir);
  #|          const t3 = trace ? nowMs() : 0;
  #|          if (trace && (traceThis || src.length > 65536)) rawStderr(`EMOON_PROFILE module.exec file=${absPath} ms=${Math.round(t3 - t2)}\n`);
  #|        } else {
  #|          const nl = src.startsWith('#!') ? src.indexOf('\n') : -1;
  #|          const cjsSrc = src.startsWith('#!') ? src.slice(nl >= 0 ? nl : src.length) : src;
  #|          let fn;
  #|          try {
  #|            fn = new Function('exports', 'require', 'module', '__filename', '__dirname', cjsSrc);
  #|          } catch (compileErr) {
  #|            rawStderr(`emoon: heme cjs compile error file=${absPath} bytes=${cjsSrc.length}: ${compileErr && compileErr.message ? compileErr.message : compileErr}\n`);
  #|            throw compileErr;
  #|          }
  #|          const t2 = trace ? nowMs() : 0;
  #|          if (trace && (traceThis || src.length > 65536)) rawStderr(`EMOON_PROFILE module.compile file=${absPath} ms=${Math.round(t2 - t1)}\n`);
  #|          fn(mod.exports, localReq, mod, absPath, dir);
  #|          const t3 = trace ? nowMs() : 0;
  #|          if (trace && (traceThis || src.length > 65536)) rawStderr(`EMOON_PROFILE module.exec file=${absPath} ms=${Math.round(t3 - t2)}\n`);
  #|        }
  #|        mod.loaded = true;
  #|        return mod.exports;
  #|      } catch (err) {
  #|        delete moduleCache[absPath];
  #|        throw err;
  #|      }
  #|    }
  #|    const moduleMod = {
  #|      builtinModules: Object.keys(builtins),
  #|      createRequire: (fromPath) => {
  #|        const base = fromPath && String(fromPath).startsWith('file://') ? fileURLToPath(fromPath) : String(fromPath || defaultBaseDir);
  #|        const dir = rawFsIsDir(base) === 'true' ? base : pathMod.dirname(base);
  #|        return makeRequire(dir);
  #|      },
  #|    };
  #|    builtins.module = moduleMod;
  #|    builtins['node:module'] = moduleMod;
  #|    return { loadModule, makeRequire, resolveFile };
  #|  }
  #|
}
