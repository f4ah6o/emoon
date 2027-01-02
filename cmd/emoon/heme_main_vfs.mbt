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
  #|  const EMOON_RESOLVE_CACHE_DISABLED = envObj.EMOON_DISABLE_RESOLVE_CACHE === '1';
  #|  const STAT_KIND_CACHE_MAX = 16384;
  #|  const statKindCache = new Map();
  #|  let statCacheRoot = null;
  #|  let activeResolveCacheClear = null;
  #|  function setStatCacheRoot(root) {
  #|    const next = root ? String(root) : null;
  #|    if (next !== statCacheRoot) {
  #|      statCacheRoot = next;
  #|      statKindCache.clear();
  #|    }
  #|  }
  #|  function isUnderStatCacheRoot(p) {
  #|    return statCacheRoot !== null && (p === statCacheRoot || p.startsWith(statCacheRoot + '/'));
  #|  }
  #|  function rawFsStatKindUncached(p) {
  #|    if (typeof rawFsStatKind === 'function') {
  #|      const k = rawFsStatKind(p);
  #|      return k === 'd' || k === 'f' ? k : '0';
  #|    }
  #|    if (rawFsExists(p) !== 'true') return '0';
  #|    return rawFsIsDir(p) === 'true' ? 'd' : 'f';
  #|  }
  #|  function fsStatKind(p) {
  #|    const path = String(p);
  #|    if (!EMOON_RESOLVE_CACHE_DISABLED && isUnderStatCacheRoot(path)) {
  #|      const cached = statKindCache.get(path);
  #|      if (cached !== undefined) return cached;
  #|      const kind = rawFsStatKindUncached(path);
  #|      if (statKindCache.size >= STAT_KIND_CACHE_MAX) statKindCache.clear();
  #|      statKindCache.set(path, kind);
  #|      return kind;
  #|    }
  #|    return rawFsStatKindUncached(path);
  #|  }
  #|  function clearAllFsCaches() {
  #|    statKindCache.clear();
  #|    if (typeof activeResolveCacheClear === 'function') activeResolveCacheClear();
  #|  }
  #|  globalThis.__emoonMainNoteFsMutation = (...paths) => {
  #|    if (EMOON_RESOLVE_CACHE_DISABLED) return;
  #|    for (const p of paths) {
  #|      if (isUnderStatCacheRoot(String(p))) {
  #|        clearAllFsCaches();
  #|        return;
  #|      }
  #|    }
  #|  };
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
  #|      if (fsStatKind(pkgPath) === 'f') {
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
  #|  const ESM_NAMESPACE_TAG = Symbol('emoon.esmNamespace');
  #|  function wrapEsmNamespace(m) {
  #|    if (m && typeof m === 'object' && m[ESM_NAMESPACE_TAG]) return m;
  #|    const ns = Object.create(null);
  #|    if (m && (typeof m === 'object' || typeof m === 'function')) {
  #|      for (const k of Object.keys(m)) {
  #|        if (k === 'default') continue;
  #|        const desc = Object.getOwnPropertyDescriptor(m, k);
  #|        if (desc && (typeof desc.get === 'function' || typeof desc.set === 'function')) {
  #|          Object.defineProperty(ns, k, {
  #|            enumerable: true,
  #|            configurable: true,
  #|            get: desc.get ? () => m[k] : undefined,
  #|            set: desc.set ? (v) => { m[k] = v; } : undefined,
  #|          });
  #|        } else {
  #|          ns[k] = m[k];
  #|        }
  #|      }
  #|    }
  #|    ns.default = m;
  #|    return ns;
  #|  }
}

///|
fn heme_main_module_loader_js() -> String {
  #|  function createModuleLoader(builtins, defaultBaseDir) {
  #|    if (typeof fsMod.realpath === 'function' && !fsMod.realpath.native) fsMod.realpath.native = fsMod.realpath;
  #|    if (typeof fsMod.realpathSync === 'function' && !fsMod.realpathSync.native) fsMod.realpathSync.native = fsMod.realpathSync;
  #|    const moduleCache = Object.create(null);
  #|    const pkgJsonCache = new Map();
  #|    const RESOLVE_CACHE_MAX = 8192;
  #|    const resolveCacheEnabled = envObj.EMOON_DISABLE_RESOLVE_CACHE !== '1';
  #|    const resolveCache = new Map();
  #|    function clearResolveCache() { resolveCache.clear(); }
  #|    activeResolveCacheClear = clearResolveCache;
  #|    function storeResolveCache(key, value) {
  #|      if (resolveCache.has(key)) resolveCache.delete(key);
  #|      if (resolveCache.size >= RESOLVE_CACHE_MAX) {
  #|        const oldest = resolveCache.keys().next().value;
  #|        resolveCache.delete(oldest);
  #|      }
  #|      resolveCache.set(key, value);
  #|    }
  #|    function readPkgJson(pkgDir) {
  #|      if (pkgJsonCache.has(pkgDir)) return pkgJsonCache.get(pkgDir);
  #|      const pkgPath = pathMod.join(pkgDir, 'package.json');
  #|      let parsed = null;
  #|      if (fsStatKind(pkgPath) === 'f') {
  #|        try { parsed = JSON.parse(fsMod.readFileSync(pkgPath, 'utf8')); } catch {}
  #|      }
  #|      pkgJsonCache.set(pkgDir, parsed);
  #|      return parsed;
  #|    }
  #|    function splitBareSpec(spec) {
  #|      if (spec.startsWith('@')) {
  #|        const i1 = spec.indexOf('/');
  #|        if (i1 < 0) return null;
  #|        const i2 = spec.indexOf('/', i1 + 1);
  #|        if (i2 < 0) return [spec, '.'];
  #|        return [spec.slice(0, i2), '.' + spec.slice(i2)];
  #|      }
  #|      const i1 = spec.indexOf('/');
  #|      if (i1 < 0) return [spec, '.'];
  #|      return [spec.slice(0, i1), '.' + spec.slice(i1)];
  #|    }
  #|    function resolveCondTarget(target, conds) {
  #|      if (typeof target === 'string') return target;
  #|      if (Array.isArray(target)) {
  #|        for (const item of target) {
  #|          const r = resolveCondTarget(item, conds);
  #|          if (r) return r;
  #|        }
  #|        return null;
  #|      }
  #|      if (target && typeof target === 'object') {
  #|        for (const k of Object.keys(target)) {
  #|          if (conds.includes(k)) {
  #|            const r = resolveCondTarget(target[k], conds);
  #|            if (r) return r;
  #|          }
  #|        }
  #|      }
  #|      return null;
  #|    }
  #|    function matchPatternMap(mapObj, keyStr, conds) {
  #|      if (Object.prototype.hasOwnProperty.call(mapObj, keyStr)) {
  #|        return resolveCondTarget(mapObj[keyStr], conds);
  #|      }
  #|      let bestKey = null;
  #|      let bestPrefixLen = -1;
  #|      let bestMatch = '';
  #|      for (const k of Object.keys(mapObj)) {
  #|        const star = k.indexOf('*');
  #|        if (star < 0) continue;
  #|        const prefix = k.slice(0, star);
  #|        const suffix = k.slice(star + 1);
  #|        if (keyStr.startsWith(prefix) && keyStr.endsWith(suffix) && keyStr.length >= prefix.length + suffix.length) {
  #|          if (prefix.length > bestPrefixLen) {
  #|            bestPrefixLen = prefix.length;
  #|            bestKey = k;
  #|            bestMatch = keyStr.slice(prefix.length, keyStr.length - suffix.length);
  #|          }
  #|        }
  #|      }
  #|      if (bestKey !== null) {
  #|        const t = resolveCondTarget(mapObj[bestKey], conds);
  #|        if (t) return t.split('*').join(bestMatch);
  #|      }
  #|      return null;
  #|    }
  #|    function matchExportsMap(exp, subpath, isImport) {
  #|      if (!exp) return null;
  #|      const primary = isImport ? ['node', 'import', 'default'] : ['node', 'require', 'default'];
  #|      const fallback = isImport ? ['node', 'require', 'default'] : ['node', 'import', 'default'];
  #|      function tryWith(conds) {
  #|        if (typeof exp === 'string' || Array.isArray(exp)) {
  #|          return subpath === '.' ? resolveCondTarget(exp, conds) : null;
  #|        }
  #|        if (typeof exp !== 'object') return null;
  #|        const keys = Object.keys(exp);
  #|        if (keys.length === 0) return null;
  #|        const hasDotKeys = keys.some(k => k.startsWith('.'));
  #|        if (!hasDotKeys) {
  #|          return subpath === '.' ? resolveCondTarget(exp, conds) : null;
  #|        }
  #|        return matchPatternMap(exp, subpath, conds);
  #|      }
  #|      return tryWith(primary) || tryWith(fallback);
  #|    }
  #|    function resolvePackageExportTarget(pkgDir, pkg, subpath, isImport) {
  #|      if (!pkg || !pkg.exports) return null;
  #|      const relTarget = matchExportsMap(pkg.exports, subpath, isImport);
  #|      if (!relTarget || typeof relTarget !== 'string') return null;
  #|      const full = pathMod.resolve(pkgDir, relTarget);
  #|      if (full !== pkgDir && !full.startsWith(pkgDir + '/')) return null;
  #|      return resolveAsFileOrDir(full, isImport);
  #|    }
  #|    function resolveAsFileOrDir(candBase, isImport) {
  #|      const fileTries = [candBase, candBase + '.js', candBase + '.cjs', candBase + '.mjs', candBase + '.json'];
  #|      for (const p of fileTries) {
  #|        if (fsStatKind(p) === 'f') return p;
  #|      }
  #|      if (fsStatKind(candBase) === 'd') {
  #|        const pkg = readPkgJson(candBase);
  #|        if (pkg) {
  #|          const expFound = resolvePackageExportTarget(candBase, pkg, '.', isImport);
  #|          if (expFound) return expFound;
  #|          // Node ignores the bundler-only "module" field and uses "main" for both import and require.
  #|          const entryField = typeof pkg.main === 'string' && pkg.main ? pkg.main : null;
  #|          if (entryField) {
  #|            const mainBase = pathMod.resolve(candBase, entryField);
  #|            const mainTries = [mainBase, mainBase + '.js', mainBase + '.cjs', mainBase + '.mjs', mainBase + '.json', pathMod.join(mainBase, 'index.js'), pathMod.join(mainBase, 'index.cjs'), pathMod.join(mainBase, 'index.mjs'), pathMod.join(mainBase, 'index.json')];
  #|            for (const mp of mainTries) {
  #|              if (fsStatKind(mp) === 'f') return mp;
  #|            }
  #|          }
  #|        }
  #|        const dirTries = [pathMod.join(candBase, 'index.js'), pathMod.join(candBase, 'index.cjs'), pathMod.join(candBase, 'index.mjs'), pathMod.join(candBase, 'index.json')];
  #|        for (const dp of dirTries) {
  #|          if (fsStatKind(dp) === 'f') return dp;
  #|        }
  #|      }
  #|      return null;
  #|    }
  #|    function resolveFile(baseDir, spec, isImport) {
  #|      const useCache = resolveCacheEnabled && isUnderStatCacheRoot(baseDir);
  #|      if (!useCache) return resolveFileUncached(baseDir, spec, isImport);
  #|      const key = (isImport ? 'i' : 'c') + '\0' + baseDir + '\0' + spec;
  #|      if (resolveCache.has(key)) {
  #|        const hit = resolveCache.get(key);
  #|        if (hit !== null) return hit;
  #|        const err = new Error(`Cannot find module '${spec}' from '${baseDir}'`);
  #|        err.code = 'MODULE_NOT_FOUND';
  #|        throw err;
  #|      }
  #|      try {
  #|        const found = resolveFileUncached(baseDir, spec, isImport);
  #|        storeResolveCache(key, found);
  #|        return found;
  #|      } catch (err) {
  #|        if (err && err.code === 'MODULE_NOT_FOUND') storeResolveCache(key, null);
  #|        throw err;
  #|      }
  #|    }
  #|    function resolveFileUncached(baseDir, spec, isImport) {
  #|      if (spec.startsWith('file://')) {
  #|        const p = fileURLToPath(spec);
  #|        const found = resolveAsFileOrDir(p, isImport);
  #|        if (found) return found;
  #|      } else if (spec.startsWith('/') || spec.startsWith('./') || spec.startsWith('../') || spec === '.' || spec === '..') {
  #|        const candBase = spec.startsWith('/') ? pathMod.normalize(spec) : pathMod.resolve(baseDir, spec);
  #|        const found = resolveAsFileOrDir(candBase, isImport);
  #|        if (found) return found;
  #|      } else if (spec.startsWith('#')) {
  #|        const primary = isImport ? ['node', 'import', 'default'] : ['node', 'require', 'default'];
  #|        const fallback = isImport ? ['node', 'require', 'default'] : ['node', 'import', 'default'];
  #|        let cur = pathMod.resolve(baseDir);
  #|        while (true) {
  #|          const pkg = readPkgJson(cur);
  #|          if (pkg && pkg.imports && typeof pkg.imports === 'object') {
  #|            const target = matchPatternMap(pkg.imports, spec, primary) || matchPatternMap(pkg.imports, spec, fallback);
  #|            if (target) {
  #|              if (target.startsWith('./') || target.startsWith('../') || target.startsWith('/')) {
  #|                const found = resolveAsFileOrDir(pathMod.resolve(cur, target), isImport);
  #|                if (found) return found;
  #|              } else {
  #|                return resolveFile(cur, target, isImport);
  #|              }
  #|            }
  #|            break;
  #|          }
  #|          const parent = pathMod.dirname(cur);
  #|          if (parent === cur) break;
  #|          cur = parent;
  #|        }
  #|      } else {
  #|        const parts = splitBareSpec(spec);
  #|        let cur = pathMod.resolve(baseDir);
  #|        while (true) {
  #|          if (parts) {
  #|            const selfPkg = readPkgJson(cur);
  #|            if (selfPkg && selfPkg.name === parts[0] && selfPkg.exports) {
  #|              const selfFound = resolvePackageExportTarget(cur, selfPkg, parts[1], isImport);
  #|              if (selfFound) return selfFound;
  #|            }
  #|            const pkgDir = pathMod.join(cur, 'node_modules', parts[0]);
  #|            if (fsStatKind(pkgDir) === 'd') {
  #|              const pkg = readPkgJson(pkgDir);
  #|              if (pkg && pkg.exports) {
  #|                const expFound = resolvePackageExportTarget(pkgDir, pkg, parts[1], isImport);
  #|                if (expFound) return expFound;
  #|              }
  #|            }
  #|          }
  #|          const cand = pathMod.join(cur, 'node_modules', spec);
  #|          const found = resolveAsFileOrDir(cand, isImport);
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
  #|    function nodeModulePaths(startDir) {
  #|      const out = [];
  #|      let cur = pathMod.resolve(String(startDir || defaultBaseDir));
  #|      while (true) {
  #|        if (pathMod.basename(cur) !== 'node_modules') out.push(pathMod.join(cur, 'node_modules'));
  #|        const parent = pathMod.dirname(cur);
  #|        if (parent === cur) break;
  #|        cur = parent;
  #|      }
  #|      return out;
  #|    }
  #|    function tryResolveFile(baseDir, spec, isImport) {
  #|      try { return resolveFile(baseDir, spec, isImport); } catch (_e) { return null; }
  #|    }
  #|    function samePaths(a, b) {
  #|      if (a.length !== b.length) return false;
  #|      for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  #|      return true;
  #|    }
  #|    function isBuiltinSpec(spec) {
  #|      const s = String(spec);
  #|      if (Object.prototype.hasOwnProperty.call(builtins, s)) return true;
  #|      if (s.startsWith('node:') && Object.prototype.hasOwnProperty.call(builtins, s.slice(5))) return true;
  #|      return false;
  #|    }
  #|    function resolveFromNodeModulePaths(paths, spec) {
  #|      const parts = splitBareSpec(spec);
  #|      for (const p of paths) {
  #|        if (!p) continue;
  #|        const dir = String(p);
  #|        if (parts) {
  #|          const pkgDir = pathMod.join(dir, parts[0]);
  #|          if (fsStatKind(pkgDir) === 'd') {
  #|            const pkg = readPkgJson(pkgDir);
  #|            if (pkg && pkg.exports) {
  #|              const expFound = resolvePackageExportTarget(pkgDir, pkg, parts[1], false);
  #|              if (expFound) return expFound;
  #|            }
  #|          }
  #|        }
  #|        const found = resolveAsFileOrDir(pathMod.join(dir, spec), false);
  #|        if (found) return found;
  #|      }
  #|      return null;
  #|    }
  #|    function nativeResolveCjs(request, parent, isMain, options) {
  #|      const spec = String(request);
  #|      if (isBuiltinSpec(spec)) return spec;
  #|      const parentFile = parent && parent.filename ? String(parent.filename) : defaultBaseDir;
  #|      const parentDir = fsStatKind(parentFile) === 'd' ? parentFile : pathMod.dirname(parentFile);
  #|      let found = null;
  #|      if (spec.startsWith('/') || spec.startsWith('./') || spec.startsWith('../') || spec === '.' || spec === '..' || spec.startsWith('#')) {
  #|        found = tryResolveFile(parentDir, spec, false);
  #|      } else {
  #|        const explicitPaths = options && Array.isArray(options.paths) ? options.paths : null;
  #|        const parentPaths = !explicitPaths && parent && Array.isArray(parent.paths) && parent.paths.length > 0 ? parent.paths : null;
  #|        if (explicitPaths) {
  #|          found = resolveFromNodeModulePaths(explicitPaths, spec);
  #|          if (!found) found = tryResolveFile(parentDir, spec, false);
  #|        } else if (parentPaths && !samePaths(parentPaths, nodeModulePaths(parentDir))) {
  #|          found = resolveFromNodeModulePaths(parentPaths, spec);
  #|          if (!found) found = tryResolveFile(parentDir, spec, false);
  #|        } else {
  #|          found = tryResolveFile(parentDir, spec, false);
  #|        }
  #|      }
  #|      if (found) return found;
  #|      const err = new Error(`Cannot find module '${spec}' from '${parentFile}'`);
  #|      err.code = 'MODULE_NOT_FOUND';
  #|      throw err;
  #|    }
  #|    function ModuleCtor(id) {
  #|      this.id = id ? String(id) : '.';
  #|      this.path = id ? pathMod.dirname(String(id)) : '';
  #|      this.exports = {};
  #|      this.filename = id ? String(id) : '';
  #|      this.loaded = false;
  #|      this.parent = undefined;
  #|      this.children = [];
  #|      this.paths = [];
  #|    }
  #|    ModuleCtor._nodeModulePaths = nodeModulePaths;
  #|    ModuleCtor._resolveFilename = nativeResolveCjs;
  #|    ModuleCtor._cache = moduleCache;
  #|    ModuleCtor.builtinModules = Object.keys(builtins);
  #|    ModuleCtor.isBuiltin = isBuiltinSpec;
  #|    function esmResolveResult(parentURL, spec, isImport) {
  #|      if (isBuiltinSpec(spec)) return { url: 'node:' + String(spec).replace(/^node:/, ''), format: 'builtin' };
  #|      let baseDir = defaultBaseDir;
  #|      const pu = parentURL ? String(parentURL) : '';
  #|      if (pu.startsWith('file://')) {
  #|        const p = fileURLToPath(pu);
  #|        baseDir = fsStatKind(p) === 'd' ? p : pathMod.dirname(p);
  #|      } else if (pu.startsWith('/')) {
  #|        baseDir = fsStatKind(pu) === 'd' ? pu : pathMod.dirname(pu);
  #|      }
  #|      const found = resolveFile(baseDir, String(spec), isImport);
  #|      const fmt = found.endsWith('.json') ? 'json' : (isEsmFile(found) ? 'module' : 'commonjs');
  #|      return { url: pathToFileURL(found).href, format: fmt };
  #|    }
  #|    function nativeResolveSync(parentURL, request) {
  #|      const reqObj = request && typeof request === 'object' ? request : { specifier: String(request || '') };
  #|      return esmResolveResult(parentURL, String(reqObj.specifier), true);
  #|    }
  #|    function defaultEsmResolve(specifier, context) {
  #|      return esmResolveResult(context && context.parentURL ? context.parentURL : undefined, String(specifier), true);
  #|    }
  #|    function makeRequire(dir, filename, parentMod) {
  #|      const parentFile = filename || pathMod.join(dir, '__emoon_require__.js');
  #|      const basePaths = nodeModulePaths(pathMod.dirname(parentFile));
  #|      const makeParent = () => ({ id: parentFile, filename: parentFile, paths: basePaths, parent: parentMod ? parentMod.parent : undefined });
  #|      const req = (spec) => {
  #|        if (Object.prototype.hasOwnProperty.call(builtins, spec)) return builtins[spec];
  #|        const resolved = ModuleCtor._resolveFilename(spec, makeParent(), false, undefined);
  #|        if (Object.prototype.hasOwnProperty.call(builtins, resolved)) return builtins[resolved];
  #|        return loadModule(resolved);
  #|      };
  #|      req._import = (spec) => {
  #|        if (Object.prototype.hasOwnProperty.call(builtins, spec)) return builtins[spec];
  #|        const res = esmLoader.resolveSync(pathToFileURL(parentFile).href, { specifier: spec, attributes: {} });
  #|        if (res && res.format === 'builtin') return builtins[spec];
  #|        return loadModule(fileURLToPath(res.url));
  #|      };
  #|      req.resolve = (spec) => {
  #|        if (isBuiltinSpec(spec)) return spec;
  #|        return ModuleCtor._resolveFilename(spec, makeParent(), false, undefined);
  #|      };
  #|      req.resolve.paths = (spec) => {
  #|        if (isBuiltinSpec(spec)) return null;
  #|        return basePaths;
  #|      };
  #|      req.cache = moduleCache;
  #|      Object.defineProperty(req, 'main', { enumerable: true, get: () => mainModule });
  #|      return req;
  #|    }
  #|    let loadTraceCount = 0;
  #|    const traceEmit = envObj.EMOON_PROFILE_STDOUT === '1' ? rawStdout : rawStderr;
  #|    const loadAgg = { loads: 0, esm: 0, cacheHits: 0, bytes: 0, esmBytes: 0, readMs: 0, transformMs: 0, fcompileMs: 0, ccompileMs: 0, execMs: 0 };
  #|    const ESM_CACHE_HEADER = '/*emoon-esm-cache-v1*/\n';
  #|    const ESM_CACHE_URL_LITERAL = JSON.stringify('file:///__emoon_esm_cache_url__');
  #|    const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
  #|    let pendingEsmCount = 0;
  #|    globalThis.__emoonMainHasPendingEsm = () => pendingEsmCount > 0;
  #|    let esmCacheBase = null;
  #|    let esmCacheDir = null;
  #|    if (envObj.EMOON_ESM_CACHE !== '0') {
  #|      let cd = pathMod.resolve(defaultBaseDir || '.');
  #|      for (let depth = 0; depth < 16; depth++) {
  #|        const cand = pathMod.join(cd, '.emoon-esm-cache');
  #|        if (fsStatKind(cand) === 'd') { esmCacheBase = cd; esmCacheDir = cand; break; }
  #|        const nd = pathMod.dirname(cd);
  #|        if (nd === cd) break;
  #|        cd = nd;
  #|      }
  #|    }
  #|    setStatCacheRoot(esmCacheBase);
  #|    function loadModule(absPath) {
  #|      if (Object.prototype.hasOwnProperty.call(moduleCache, absPath)) return moduleCache[absPath].exports;
  #|      const trace = envObj.EMOON_STARTUP_PROFILE === '1';
  #|      const traceThis = trace && loadTraceCount < 30;
  #|      if (trace) loadTraceCount++;
  #|      const t0 = trace ? nowMs() : 0;
  #|      const prof = trace ? { transformMs: 0, fcompileMs: 0, ccompileMs: 0, execMs: 0 } : null;
  #|      const dir = pathMod.dirname(absPath);
  #|      const mod = { exports: {}, filename: absPath, id: absPath, loaded: false, children: [], paths: [] };
  #|      const isEntry = !mainModule;
  #|      if (!mainModule) mainModule = mod;
  #|      moduleCache[absPath] = mod;
  #|      try {
  #|        if (traceThis) traceEmit(`EMOON_PROFILE module.begin t=${Math.round(t0)} file=${absPath}\n`);
  #|        if (absPath.endsWith('.node')) {
  #|          const err = new Error(`emoon: native addon (.node) loading is not supported in heme standalone mode: ${absPath}`);
  #|          err.code = 'ERR_DLOPEN_FAILED';
  #|          throw err;
  #|        }
  #|        if (absPath.endsWith('.json')) {
  #|          const src = fsMod.readFileSync(absPath, 'utf8');
  #|          mod.exports = JSON.parse(src);
  #|          mod.loaded = true;
  #|          return mod.exports;
  #|        }
  #|        const esm = isEsmFile(absPath);
  #|        let src = null;
  #|        let code = null;
  #|        let cacheHit = false;
  #|        if (esm) {
  #|          const modUrl = pathToFileURL(absPath).href;
  #|          if (!esmCacheDir && envObj.EMOON_ESM_CACHE !== '0') {
  #|            let sd = dir;
  #|            for (let depth = 0; depth < 24; depth++) {
  #|              const cand = pathMod.join(sd, '.emoon-esm-cache');
  #|              if (fsStatKind(cand) === 'd') { esmCacheBase = sd; esmCacheDir = cand; break; }
  #|              const nd = pathMod.dirname(sd);
  #|              if (nd === sd) break;
  #|              sd = nd;
  #|            }
  #|            setStatCacheRoot(esmCacheBase);
  #|          }
  #|          if (esmCacheBase && absPath.startsWith(esmCacheBase + '/')) {
  #|            const relCache = absPath.slice(esmCacheBase.length + 1);
  #|            const baseCache = pathMod.join(esmCacheDir, relCache);
  #|            const cands = isEntry ? [baseCache + '.e', baseCache + '.n'] : [baseCache + '.n'];
  #|            for (const cp of cands) {
  #|              try {
  #|                if (fsStatKind(cp) !== 'f') continue;
  #|                const rawCache = fsMod.readFileSync(cp, 'utf8');
  #|                if (!rawCache.startsWith(ESM_CACHE_HEADER)) continue;
  #|                code = rawCache.slice(ESM_CACHE_HEADER.length);
  #|                if (code.indexOf(ESM_CACHE_URL_LITERAL) >= 0) code = code.split(ESM_CACHE_URL_LITERAL).join(JSON.stringify(modUrl));
  #|                cacheHit = true;
  #|                break;
  #|              } catch {}
  #|            }
  #|          }
  #|          if (!cacheHit) src = fsMod.readFileSync(absPath, 'utf8');
  #|        } else {
  #|          src = fsMod.readFileSync(absPath, 'utf8');
  #|        }
  #|        const localReq = makeRequire(dir, absPath, mod);
  #|        mod.require = localReq;
  #|        mod.paths = nodeModulePaths(dir);
  #|        const t1 = trace ? nowMs() : 0;
  #|        const srcBytes = src === null ? 0 : src.length;
  #|        if (trace) { loadAgg.loads++; loadAgg.bytes += srcBytes; loadAgg.readMs += (t1 - t0); if (esm) { loadAgg.esm++; loadAgg.esmBytes += srcBytes; } }
  #|        const largeSource = srcBytes > 65536 || (code !== null && code.length > 65536);
  #|        if (trace && (traceThis || largeSource)) traceEmit(`EMOON_PROFILE module.read t=${Math.round(t1)} file=${absPath} bytes=${srcBytes} esm=${esm} cache_hit=${cacheHit ? 1 : 0} ms=${Math.round(t1 - t0)}\n`);
  #|        if (trace && envObj.EMOON_ESM_LIST === '1') traceEmit(`EMOON_PROFILE module.list file=${absPath} esm=${esm} bytes=${srcBytes}\n`);
  #|        if (esm) {
  #|          const modUrl = pathToFileURL(absPath).href;
  #|          if (code === null) code = transformEsm(src, modUrl, isEntry);
  #|          const t_transform = trace ? nowMs() : 0;
  #|          if (trace) { prof.transformMs = t_transform - t1; loadAgg.transformMs += prof.transformMs; if (cacheHit) loadAgg.cacheHits++; }
  #|          if (trace && (traceThis || largeSource)) traceEmit(`EMOON_PROFILE module.esm_transform t=${Math.round(t_transform)} file=${absPath} bytes=${srcBytes} ms=${Math.round(t_transform - t1)}\n`);
  #|          if (envObj.EMOON_ESM_DEBUG === '1') rawStderr(`EMOON_ESM_DEBUG ${absPath}\n${code}\n`);
  #|          Object.defineProperty(mod.exports, '__esModule', { value: true });
  #|          Object.defineProperty(mod.exports, ESM_NAMESPACE_TAG, { value: true });
  #|          const importSync = (_parentUrl, spec) => {
  #|            if (Object.prototype.hasOwnProperty.call(builtins, spec)) return wrapEsmNamespace(builtins[spec]);
  #|            const res = esmLoader.resolveSync(_parentUrl || modUrl, { specifier: spec, attributes: {} });
  #|            if (res && res.format === 'builtin') return wrapEsmNamespace(builtins[spec]);
  #|            return wrapEsmNamespace(loadModule(fileURLToPath(res.url)));
  #|          };
  #|          const importAsync = (_parentUrl, spec) => Promise.resolve().then(() => importSync(_parentUrl, spec));
  #|          let fn;
  #|          let isAsyncEsm = false;
  #|          try {
  #|            fn = new Function('__exports', '__emoonImport', '__emoonDynImport', code);
  #|          } catch (compileErr) {
  #|            if (compileErr && compileErr.name === 'SyntaxError' && /\bawait\b/.test(code)) {
  #|              try {
  #|                fn = new AsyncFunction('__exports', '__emoonImport', '__emoonDynImport', code);
  #|                isAsyncEsm = true;
  #|              } catch (asyncErr) {
  #|                rawStderr(`emoon: heme esm compile error file=${absPath} bytes=${code.length}: ${asyncErr && asyncErr.message ? asyncErr.message : asyncErr}\n`);
  #|                throw asyncErr;
  #|              }
  #|            } else {
  #|              rawStderr(`emoon: heme esm compile error file=${absPath} bytes=${code.length}: ${compileErr && compileErr.message ? compileErr.message : compileErr}\n`);
  #|              throw compileErr;
  #|            }
  #|          }
  #|          const t2 = trace ? nowMs() : 0;
  #|          if (trace) { prof.fcompileMs = t2 - t_transform; loadAgg.fcompileMs += prof.fcompileMs; }
  #|          if (trace && (traceThis || largeSource)) traceEmit(`EMOON_PROFILE module.compile t=${Math.round(t2)} file=${absPath} ms=${Math.round(t2 - t1)}\n`);
  #|          if (trace && (traceThis || largeSource)) traceEmit(`EMOON_PROFILE module.function_compile t=${Math.round(t2)} file=${absPath} bytes=${code.length} ms=${Math.round(t2 - t_transform)}\n`);
  #|          if (isAsyncEsm) {
  #|            pendingEsmCount++;
  #|            Promise.resolve(fn(mod.exports, importSync, importAsync)).then(
  #|              () => { pendingEsmCount--; },
  #|              (err) => {
  #|                pendingEsmCount--;
  #|                rawStderr(`emoon: unhandled top-level await error in ${absPath}: ${err && err.stack ? err.stack : err}\n`);
  #|                if (globalThis.process && !globalThis.process.exitCode) globalThis.process.exitCode = 1;
  #|              },
  #|            );
  #|          } else {
  #|            fn(mod.exports, importSync, importAsync);
  #|          }
  #|          const t3 = trace ? nowMs() : 0;
  #|          if (trace) { prof.execMs = t3 - t2; loadAgg.execMs += prof.execMs; }
  #|          if (trace && (traceThis || largeSource)) traceEmit(`EMOON_PROFILE module.exec t=${Math.round(t3)} file=${absPath} ms=${Math.round(t3 - t2)}\n`);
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
  #|          if (trace) { prof.ccompileMs = t2 - t1; loadAgg.ccompileMs += prof.ccompileMs; }
  #|          if (trace && (traceThis || src.length > 65536)) traceEmit(`EMOON_PROFILE module.compile t=${Math.round(t2)} file=${absPath} ms=${Math.round(t2 - t1)}\n`);
  #|          fn(mod.exports, localReq, mod, absPath, dir);
  #|          const t3 = trace ? nowMs() : 0;
  #|          if (trace) { prof.execMs = t3 - t2; loadAgg.execMs += prof.execMs; }
  #|          if (trace && (traceThis || src.length > 65536)) traceEmit(`EMOON_PROFILE module.exec t=${Math.round(t3)} file=${absPath} ms=${Math.round(t3 - t2)}\n`);
  #|        }
  #|        mod.loaded = true;
  #|        if (trace) {
  #|          const total = nowMs() - t0;
  #|          if (total > 200) traceEmit(`EMOON_PROFILE module.slow t=${Math.round(nowMs())} total=${Math.round(total)} read=${Math.round(t1 - t0)} transform=${Math.round(prof.transformMs)} fcompile=${Math.round(prof.fcompileMs)} ccompile=${Math.round(prof.ccompileMs)} exec=${Math.round(prof.execMs)} bytes=${srcBytes} esm=${esm} file=${absPath}\n`);
  #|          if (loadAgg.loads % 25 === 0) traceEmit(`EMOON_PROFILE module.agg t=${Math.round(nowMs())} loads=${loadAgg.loads} esm=${loadAgg.esm} cache_hits=${loadAgg.cacheHits} bytes=${loadAgg.bytes} esm_bytes=${loadAgg.esmBytes} read_ms=${Math.round(loadAgg.readMs)} transform_ms=${Math.round(loadAgg.transformMs)} fcompile_ms=${Math.round(loadAgg.fcompileMs)} ccompile_ms=${Math.round(loadAgg.ccompileMs)} exec_ms=${Math.round(loadAgg.execMs)}\n`);
  #|          }
  #|        return mod.exports;
  #|      } catch (err) {
  #|        delete moduleCache[absPath];
  #|        throw err;
  #|      }
  #|    }
  #|    const moduleMod = {
  #|      builtinModules: Object.keys(builtins),
  #|      isBuiltin: (spec) => {
  #|        const name = String(spec || '');
  #|        return Object.prototype.hasOwnProperty.call(builtins, name) ||
  #|          (name.startsWith('node:') && Object.prototype.hasOwnProperty.call(builtins, name.slice(5)));
  #|      },
  #|      createRequire: (fromPath) => {
  #|        const base = fromPath && String(fromPath).startsWith('file://') ? fileURLToPath(fromPath) : String(fromPath || defaultBaseDir);
  #|        if (fsStatKind(base) === 'd') return makeRequire(base, pathMod.join(base, '__emoon_require__.js'), undefined);
  #|        return makeRequire(pathMod.dirname(base), base, undefined);
  #|      },
  #|    };
  #|    builtins.module = moduleMod;
  #|    builtins['node:module'] = moduleMod;
  #|    const esmLoader = {
  #|      getOrCreateModuleJob: function () { return undefined; },
  #|      resolveSync: nativeResolveSync,
  #|      resolve: function (request, parent) { return Promise.resolve(nativeResolveSync(parent, request)); },
  #|      import: function (specifier, parentURL, attributes) {
  #|        return Promise.resolve().then(() => {
  #|          const spec = String(specifier);
  #|          if (Object.prototype.hasOwnProperty.call(builtins, spec)) return wrapEsmNamespace(builtins[spec]);
  #|          const res = esmLoader.resolveSync(parentURL, { specifier: spec, attributes: attributes || {} });
  #|          if (res && res.format === 'builtin') return wrapEsmNamespace(builtins[spec]);
  #|          return loadModule(fileURLToPath(res.url));
  #|        });
  #|      },
  #|    };
  #|    function getInternalBuiltin(id) {
  #|      switch (String(id)) {
  #|        case 'internal/modules/esm/loader': return { getOrInitializeCascadedLoader: () => esmLoader };
  #|        case 'internal/modules/cjs/loader': return { Module: ModuleCtor };
  #|        case 'internal/modules/helpers': return { getCjsConditions: () => new Set(['node', 'require', 'default']) };
  #|        case 'internal/modules/esm/utils': return { getDefaultConditions: () => new Set(['node', 'import', 'default']) };
  #|        case 'internal/modules/esm/resolve': return { defaultResolve: defaultEsmResolve };
  #|        default: {
  #|          const err = new Error(`Cannot find builtin module '${id}'`);
  #|          err.code = 'MODULE_NOT_FOUND';
  #|          throw err;
  #|        }
  #|      }
  #|    }
  #|    for (const internalId of ['internal/modules/esm/loader', 'internal/modules/cjs/loader', 'internal/modules/helpers', 'internal/modules/esm/utils', 'internal/modules/esm/resolve']) {
  #|      builtins[internalId] = getInternalBuiltin(internalId);
  #|    }
  #|    builtins['node-addon-require-builtin'] = { requireBuiltin: getInternalBuiltin, isAllowedInternalId: () => false, getBindingInfo: () => ({ backend: 'emoon-heme-shim' }) };
  #|    globalThis.__emoonMetaInfo = function (url, main) {
  #|      const u = String(url || '');
  #|      let filename = u;
  #|      try { filename = u.startsWith('file://') ? fileURLToPath(u) : u; } catch (_e) { filename = u; }
  #|      return {
  #|        url: u,
  #|        main: Boolean(main),
  #|        filename: filename,
  #|        dirname: filename ? pathMod.dirname(filename) : '',
  #|        resolve: function (spec) {
  #|          const res = esmLoader.resolveSync(u, { specifier: String(spec), attributes: {} });
  #|          return res && res.url ? res.url : String(spec);
  #|        },
  #|      };
  #|    };
  #|    return { loadModule, makeRequire, resolveFile };
  #|  }
  #|
}
