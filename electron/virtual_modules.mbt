///|
/// Built-in virtual ES modules exposed to main / preload / renderer realms
/// when resolving bare specifiers (`electron`, `electron-log`, `better-sqlite3`,
/// `crypto`, `path`, `fs`).
fn virtual_module_source(specifier : String) -> String? {
  match specifier {
    "electron" =>
      {
        let src =
          #|const _e = globalThis.require('electron');
        #|export const app = _e.app;
        #|export const BrowserWindow = _e.BrowserWindow;
        #|export const ipcMain = _e.ipcMain;
        #|export const safeStorage = _e.safeStorage;
        #|export const nativeTheme = _e.nativeTheme;
        #|export const shell = _e.shell;
        #|export const powerMonitor = _e.powerMonitor;
        #|export const contextBridge = _e.contextBridge;
        #|export const ipcRenderer = _e.ipcRenderer;
        #|export const webFrame = _e.webFrame;
        #|export default _e;
        Some(src)
      }
    "electron-log" =>
      {
        let src =
          #|const _log = { info() {}, warn() {}, error() {}, debug() {} };
        #|export default _log;
        Some(src)
      }
    "crypto" | "node:crypto" =>
      {
        let src =
          #|let _uuidCounter = 1;
        #|export function randomUUID() {
        #|  const n = (_uuidCounter++).toString(16).padStart(12, '0');
        #|  return '00000000-0000-4000-8000-' + n;
        #|}
        #|export function randomBytes(size) {
        #|  let hex = '';
        #|  for (let i = 0; i < size; i++) {
        #|    hex += ((i * 37 + _uuidCounter * 13) & 255).toString(16).padStart(2, '0');
        #|  }
        #|  _uuidCounter++;
        #|  return { toString(enc) { return enc === 'hex' ? hex : hex; } };
        #|}
        #|export default { randomUUID, randomBytes };
        Some(src)
      }
    "path" | "node:path" =>
      {
        let src =
          #|export function dirname(p) {
        #|  const s = String(p || '');
        #|  const idx = s.lastIndexOf('/');
        #|  if (idx <= 0) return idx === 0 ? '/' : '.';
        #|  return s.slice(0, idx);
        #|}
        #|export function basename(p) {
        #|  const s = String(p || '');
        #|  const idx = s.lastIndexOf('/');
        #|  return idx === -1 ? s : s.slice(idx + 1);
        #|}
        #|export function extname(p) {
        #|  const b = basename(p);
        #|  const idx = b.lastIndexOf('.');
        #|  return idx <= 0 ? '' : b.slice(idx);
        #|}
        #|export function join(...parts) {
        #|  return parts.filter(Boolean).join('/').replace(/\/+/g, '/');
        #|}
        #|export function resolve(...parts) {
        #|  return join(...parts);
        #|}
        #|export default { dirname, basename, extname, join, resolve };
        Some(src)
      }
    "fs" | "node:fs" =>
      {
        let src =
          #|const _dirs = (globalThis.__emoon_vfs_dirs ||= new Set(['/', '.']));
        #|const _files = (globalThis.__emoon_vfs_files ||= Object.create(null));
        #|function _useHostFs(p) {
        #|  const root = globalThis.__emoon_data_dir || '';
        #|  return root.length > 0 && String(p).startsWith(root);
        #|}
        #|export function existsSync(p) {
        #|  const s = String(p);
        #|  if (_useHostFs(s) && typeof globalThis.__emoon_host_fs_exists === 'function') {
        #|    return Boolean(globalThis.__emoon_host_fs_exists(s));
        #|  }
        #|  return _dirs.has(s) || (s in _files);
        #|}
        #|export function mkdirSync(p) {
        #|  const s = String(p);
        #|  if (_useHostFs(s) && typeof globalThis.__emoon_host_fs_mkdir === 'function') {
        #|    globalThis.__emoon_host_fs_mkdir(s);
        #|  }
        #|  _dirs.add(s);
        #|}
        #|export function readFileSync(p) {
        #|  const s = String(p);
        #|  if (_useHostFs(s) && typeof globalThis.__emoon_host_fs_read === 'function') {
        #|    const raw = globalThis.__emoon_host_fs_read(s);
        #|    if (raw != null) return raw;
        #|    throw new Error('ENOENT: ' + s);
        #|  }
        #|  if (!(s in _files)) throw new Error('ENOENT: ' + s);
        #|  return _files[s];
        #|}
        #|export function writeFileSync(p, data) {
        #|  const s = String(p);
        #|  const text = String(data);
        #|  if (_useHostFs(s) && typeof globalThis.__emoon_host_fs_write === 'function') {
        #|    globalThis.__emoon_host_fs_write(s, text);
        #|  }
        #|  _files[s] = text;
        #|}
        #|export function unlinkSync(p) {
        #|  const s = String(p);
        #|  if (_useHostFs(s) && typeof globalThis.__emoon_host_fs_unlink === 'function') {
        #|    globalThis.__emoon_host_fs_unlink(s);
        #|  }
        #|  delete _files[s];
        #|}
        #|export default { existsSync, mkdirSync, readFileSync, writeFileSync, unlinkSync };
        Some(src)
      }
    "better-sqlite3" =>
      {
        let src =
          #|const _dbs = (globalThis.__emoon_sqlite_dbs ||= Object.create(null));
        #|function _norm(sql) {
        #|  return String(sql).replace(/\s+/g, ' ').trim();
        #|}
        #|function _cloneRow(r) {
        #|  return r ? Object.assign({}, r) : undefined;
        #|}
        #|function _canPersist(dbPath) {
        #|  const root = globalThis.__emoon_data_dir || '';
        #|  return dbPath && dbPath !== ':memory:' && root.length > 0 && String(dbPath).startsWith(root);
        #|}
        #|function _loadStoreFromDisk(dbPath) {
        #|  if (!_canPersist(dbPath) || typeof globalThis.__emoon_host_fs_read !== 'function') return null;
        #|  const raw = globalThis.__emoon_host_fs_read(dbPath);
        #|  if (!raw) return null;
        #|  try {
        #|    const parsed = JSON.parse(raw);
        #|    return {
        #|      items: Array.isArray(parsed.items) ? parsed.items : [],
        #|      app_state: Object.assign(Object.create(null), parsed.app_state || {}),
        #|    };
        #|  } catch (_e) {
        #|    return null;
        #|  }
        #|}
        #|function _saveStoreToDisk(dbPath, store) {
        #|  if (!_canPersist(dbPath) || typeof globalThis.__emoon_host_fs_write !== 'function') return;
        #|  const plainState = {};
        #|  for (const k of Object.keys(store.app_state)) {
        #|    plainState[k] = store.app_state[k];
        #|  }
        #|  globalThis.__emoon_host_fs_write(dbPath, JSON.stringify({
        #|    items: store.items,
        #|    app_state: plainState,
        #|  }));
        #|}
        #|export default class Database {
        #|  constructor(dbPath) {
        #|    this.name = String(dbPath || ':memory:');
        #|    if (!_dbs[this.name]) {
        #|      _dbs[this.name] = _loadStoreFromDisk(this.name) || { items: [], app_state: Object.create(null) };
        #|    }
        #|    this._store = _dbs[this.name];
        #|    this.open = true;
        #|  }
        #|  _persist() {
        #|    _saveStoreToDisk(this.name, this._store);
        #|  }
        #|  pragma() { return []; }
        #|  exec(sql) {
        #|    const s = _norm(sql);
        #|    const vac = s.match(/^VACUUM INTO '([^']+)'/i);
        #|    if (vac) {
        #|      const dest = vac[1].replace(/''/g, "'");
        #|      const copy = {
        #|        items: this._store.items.map(_cloneRow),
        #|        app_state: Object.assign(Object.create(null), this._store.app_state),
        #|      };
        #|      _dbs[dest] = copy;
        #|      _saveStoreToDisk(dest, copy);
        #|    }
        #|    return this;
        #|  }
        #|  close() {
        #|    this._persist();
        #|    this.open = false;
        #|  }
        #|  transaction(fn) {
        #|    return (...args) => {
        #|      const res = fn(...args);
        #|      this._persist();
        #|      return res;
        #|    };
        #|  }
        #|  prepare(rawSql) {
        #|    const sql = _norm(rawSql);
        #|    const store = this._store;
        #|    const db = this;
        #|    return {
        #|      all(...args) {
        #|        if (/^SELECT .* FROM items WHERE deleted = 0 ORDER BY sort_order ASC/i.test(sql)) {
        #|          return store.items
        #|            .filter(r => r.deleted === 0)
        #|            .slice()
        #|            .sort((a, b) => {
        #|              const sa = a.sort_order == null ? 0 : a.sort_order;
        #|              const sb = b.sort_order == null ? 0 : b.sort_order;
        #|              if (sa !== sb) return sa - sb;
        #|              return String(a.created_at).localeCompare(String(b.created_at));
        #|            })
        #|            .map(r => ({
        #|              id: r.id,
        #|              text: r.text,
        #|              status: r.status,
        #|              sort_order: r.sort_order,
        #|              created_at: r.created_at,
        #|              updated_at: r.updated_at,
        #|            }));
        #|        }
        #|        if (/^SELECT .* FROM items$/i.test(sql)) {
        #|          return store.items.map(_cloneRow);
        #|        }
        #|        if (/^SELECT key, value FROM app_state$/i.test(sql)) {
        #|          return Object.keys(store.app_state).map(k => ({ key: k, value: store.app_state[k] }));
        #|        }
        #|        return [];
        #|      },
        #|      get(...args) {
        #|        if (/^SELECT MAX\(sort_order\) as max_order FROM items WHERE deleted = 0$/i.test(sql)) {
        #|          const active = store.items.filter(r => r.deleted === 0 && r.sort_order != null);
        #|          if (active.length === 0) return { max_order: null };
        #|          let mx = active[0].sort_order;
        #|          for (const r of active) if (r.sort_order > mx) mx = r.sort_order;
        #|          return { max_order: mx };
        #|        }
        #|        if (/^SELECT \* FROM items WHERE id = \? AND deleted = 0$/i.test(sql)) {
        #|          return _cloneRow(store.items.find(r => r.id === args[0] && r.deleted === 0));
        #|        }
        #|        if (/^SELECT updated_at FROM items WHERE id = \?$/i.test(sql)) {
        #|          const hit = store.items.find(r => r.id === args[0]);
        #|          return hit ? { updated_at: hit.updated_at } : undefined;
        #|        }
        #|        if (/^SELECT value FROM app_state WHERE key = \?$/i.test(sql)) {
        #|          const k = String(args[0]);
        #|          return k in store.app_state ? { value: store.app_state[k] } : undefined;
        #|        }
        #|        return undefined;
        #|      },
        #|      run(...args) {
        #|        if (/^DELETE FROM items WHERE deleted = 0$/i.test(sql)) {
        #|          const before = store.items.length;
        #|          store.items = store.items.filter(r => r.deleted !== 0);
        #|          db._persist();
        #|          return { changes: before - store.items.length };
        #|        }
        #|        if (/^DELETE FROM items WHERE deleted = 1/i.test(sql)) {
        #|          return { changes: 0 };
        #|        }
        #|        const insItems = sql.match(/^INSERT(?: OR (REPLACE|IGNORE))? INTO items \(([^)]+)\) VALUES \(([^)]+)\)$/i);
        #|        if (insItems) {
        #|          const mode = (insItems[1] || '').toUpperCase();
        #|          const cols = insItems[2].split(',').map(c => c.trim());
        #|          const vals = insItems[3].split(',').map(v => v.trim());
        #|          const row = { id: '', text: '', status: 'pending', sort_order: 0, created_at: '', updated_at: '', deleted: 0 };
        #|          let ai = 0;
        #|          for (let i = 0; i < cols.length; i++) {
        #|            const vtok = vals[i];
        #|            if (vtok === '?') {
        #|              row[cols[i]] = args[ai++];
        #|            } else if (/^\d+$/.test(vtok)) {
        #|              row[cols[i]] = Number(vtok);
        #|            }
        #|          }
        #|          const idx = store.items.findIndex(r => r.id === row.id);
        #|          if (idx >= 0) {
        #|            if (mode === 'IGNORE') return { changes: 0 };
        #|            if (mode === 'REPLACE') { store.items[idx] = row; db._persist(); return { changes: 1 }; }
        #|            throw new Error('UNIQUE constraint failed: items.id');
        #|          }
        #|          store.items.push(row);
        #|          db._persist();
        #|          return { changes: 1 };
        #|        }
        #|        const upSql = sql.toUpperCase();
        #|        if (upSql.startsWith('UPDATE ITEMS SET ')) {
        #|          const wIdx = upSql.indexOf(' WHERE ');
        #|          const setPart = wIdx > 0 ? sql.slice(17, wIdx) : '';
        #|          const requireActive = upSql.endsWith('AND DELETED = 0');
        #|          const assignments = setPart.split(',').map(s => s.trim()).filter(Boolean);
        #|          const idVal = args[args.length - 1];
        #|          const row = store.items.find(r => r.id === idVal && (!requireActive || r.deleted === 0));
        #|          if (!row) return { changes: 0 };
        #|          let ai = 0;
        #|          for (const a of assignments) {
        #|            const eq = a.indexOf('=');
        #|            const col = a.slice(0, eq).trim();
        #|            const rhs = a.slice(eq + 1).trim();
        #|            row[col] = rhs === '?' ? args[ai++] : (/^\d+$/.test(rhs) ? Number(rhs) : rhs);
        #|          }
        #|          db._persist();
        #|          return { changes: 1 };
        #|        }
        #|        if (/^INSERT(?: OR REPLACE)? INTO app_state \(key, value\) VALUES \(\?, \?\)$/i.test(sql)) {
        #|          store.app_state[String(args[0])] = args[1] == null ? null : String(args[1]);
        #|          db._persist();
        #|          return { changes: 1 };
        #|        }
        #|        return { changes: 0 };
        #|      },
        #|    };
        #|  }
        #|}
        Some(src)
      }
    "url" | "node:url" =>
      {
        let src =
          #|export function pathToFileURL(p) {
        #|  const s = String(p || '');
        #|  return { href: 'file://' + (s.startsWith('/') ? '' : '/') + s, toString() { return this.href; } };
        #|}
        #|export function fileURLToPath(u) {
        #|  return String(u || '').replace(/^file:\/\//, '');
        #|}
        #|export default { pathToFileURL, fileURLToPath };
        Some(src)
      }
    "os" | "node:os" =>
      {
        let src =
          #|export function platform() { return 'linux'; }
        #|export function homedir() { return globalThis.__emoon_data_dir || '/emoon-home'; }
        #|export function tmpdir() { return '/tmp'; }
        #|export default { platform, homedir, tmpdir };
        Some(src)
      }
    _ => None
  }
}
