///|
/// Real upstream `todometer` v3.0.3 bundle running unmodified upstream
/// `src/main/db.js` (SQLite persistence + `localStorage` migration) and
/// unmodified `src/preload/index.js` (`process.once("loaded", ...)` +
/// `window.todoAPI` / `window.settingsAPI`) end-to-end inside `emoon`.
pub fn todometer_real_bundle() -> Bundle {
  let main_db_js =
    #|import Database from "better-sqlite3";
    #|import { randomUUID } from "crypto";
    #|import path from "path";
    #|import fs from "fs";
    #|
    #|const SCHEMA_VERSION = 1;
    #|const VALID_STATUSES = ["pending", "paused", "completed"];
    #|const MAX_TEXT_LENGTH = 10000;
    #|
    #|let db = null;
    #|
    #|function configureDatabase(database) {
    #|	database.pragma("journal_mode = DELETE");
    #|	database.pragma("foreign_keys = ON");
    #|}
    #|
    #|export function openDatabase(dbPath) {
    #|	const dir = path.dirname(dbPath);
    #|	if (!fs.existsSync(dir)) {
    #|		fs.mkdirSync(dir, { recursive: true });
    #|	}
    #|
    #|	db = new Database(dbPath);
    #|	configureDatabase(db);
    #|
    #|	db.exec(`
    #|		CREATE TABLE IF NOT EXISTS items (
    #|			id TEXT PRIMARY KEY,
    #|			text TEXT NOT NULL CHECK(length(trim(text)) > 0),
    #|			status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending', 'paused', 'completed')),
    #|			sort_order INTEGER,
    #|			created_at TEXT NOT NULL,
    #|			updated_at TEXT NOT NULL,
    #|			deleted INTEGER NOT NULL DEFAULT 0
    #|		);
    #|
    #|		CREATE TABLE IF NOT EXISTS app_state (
    #|			key TEXT PRIMARY KEY,
    #|			value TEXT
    #|		);
    #|	`);
    #|
    #|	db.prepare(
    #|		"DELETE FROM items WHERE deleted = 1 AND julianday(updated_at) < julianday('now', '-7 days')",
    #|	).run();
    #|
    #|	const currentVersion = getAppState("schema_version");
    #|	if (!currentVersion) {
    #|		setAppState("schema_version", String(SCHEMA_VERSION));
    #|	}
    #|
    #|	return db;
    #|}
    #|
    #|export function closeDatabase() {
    #|	if (db) {
    #|		db.close();
    #|		db = null;
    #|	}
    #|}
    #|
    #|export function exportTo(destPath) {
    #|	if (!db) throw new Error("Database not open");
    #|	const dir = path.dirname(destPath);
    #|	if (!fs.existsSync(dir)) {
    #|		fs.mkdirSync(dir, { recursive: true });
    #|	}
    #|	db.exec(`VACUUM INTO '${destPath.replace(/'/g, "''")}'`);
    #|}
    #|
    #|// Merge the currently open database into an existing database file at destPath.
    #|// Conflict resolution: for items, the row with the most recent updated_at wins.
    #|// For app_state, existing dest values are preserved; missing keys are copied from source.
    #|export function mergeInto(destPath) {
    #|	if (!db) throw new Error("Database not open");
    #|	const dir = path.dirname(destPath);
    #|	if (!fs.existsSync(dir)) {
    #|		fs.mkdirSync(dir, { recursive: true });
    #|	}
    #|
    #|	const sourceItems = db
    #|		.prepare(
    #|			"SELECT id, text, status, sort_order, created_at, updated_at, deleted FROM items",
    #|		)
    #|		.all();
    #|	const sourceState = db.prepare("SELECT key, value FROM app_state").all();
    #|
    #|	const dest = new Database(destPath);
    #|	try {
    #|		configureDatabase(dest);
    #|
    #|		dest.exec(`
    #|			CREATE TABLE IF NOT EXISTS items (
    #|				id TEXT PRIMARY KEY,
    #|				text TEXT NOT NULL CHECK(length(trim(text)) > 0),
    #|				status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending', 'paused', 'completed')),
    #|				sort_order INTEGER,
    #|				created_at TEXT NOT NULL,
    #|				updated_at TEXT NOT NULL,
    #|				deleted INTEGER NOT NULL DEFAULT 0
    #|			);
    #|
    #|			CREATE TABLE IF NOT EXISTS app_state (
    #|				key TEXT PRIMARY KEY,
    #|				value TEXT
    #|			);
    #|		`);
    #|
    #|		const getExistingItem = dest.prepare(
    #|			"SELECT updated_at FROM items WHERE id = ?",
    #|		);
    #|		const insertItem = dest.prepare(
    #|			"INSERT INTO items (id, text, status, sort_order, created_at, updated_at, deleted) VALUES (?, ?, ?, ?, ?, ?, ?)",
    #|		);
    #|		const updateItemStmt = dest.prepare(
    #|			"UPDATE items SET text = ?, status = ?, sort_order = ?, created_at = ?, updated_at = ?, deleted = ? WHERE id = ?",
    #|		);
    #|		const getExistingState = dest.prepare(
    #|			"SELECT value FROM app_state WHERE key = ?",
    #|		);
    #|		const insertState = dest.prepare(
    #|			"INSERT INTO app_state (key, value) VALUES (?, ?)",
    #|		);
    #|
    #|		const merge = dest.transaction(() => {
    #|			for (const item of sourceItems) {
    #|				const existing = getExistingItem.get(item.id);
    #|				if (!existing) {
    #|					insertItem.run(
    #|						item.id,
    #|						item.text,
    #|						item.status,
    #|						item.sort_order,
    #|						item.created_at,
    #|						item.updated_at,
    #|						item.deleted,
    #|					);
    #|				} else if (item.updated_at > existing.updated_at) {
    #|					updateItemStmt.run(
    #|						item.text,
    #|						item.status,
    #|						item.sort_order,
    #|						item.created_at,
    #|						item.updated_at,
    #|						item.deleted,
    #|						item.id,
    #|					);
    #|				}
    #|			}
    #|
    #|			for (const { key, value } of sourceState) {
    #|				if (key === "schema_version") continue;
    #|				const existing = getExistingState.get(key);
    #|				if (!existing) {
    #|					insertState.run(key, value);
    #|				}
    #|			}
    #|
    #|			const versionRow = getExistingState.get("schema_version");
    #|			if (!versionRow) {
    #|				insertState.run("schema_version", String(SCHEMA_VERSION));
    #|			}
    #|		});
    #|
    #|		merge();
    #|	} finally {
    #|		dest.close();
    #|	}
    #|}
    #|
    #|function validateItem(item) {
    #|	if (!item.text || typeof item.text !== "string") {
    #|		throw new Error("Item text must be a non-empty string");
    #|	}
    #|	const trimmed = item.text.trim();
    #|	if (trimmed.length === 0) {
    #|		throw new Error("Item text must not be blank");
    #|	}
    #|	if (trimmed.length > MAX_TEXT_LENGTH) {
    #|		throw new Error(`Item text exceeds maximum length of ${MAX_TEXT_LENGTH}`);
    #|	}
    #|	if (item.status && !VALID_STATUSES.includes(item.status)) {
    #|		throw new Error(
    #|			`Invalid status: ${item.status}. Must be one of: ${VALID_STATUSES.join(", ")}`,
    #|		);
    #|	}
    #|}
    #|
    #|export function getAllItems() {
    #|	if (!db) throw new Error("Database not open");
    #|	return db
    #|		.prepare(
    #|			"SELECT id, text, status, sort_order, created_at, updated_at FROM items WHERE deleted = 0 ORDER BY sort_order ASC, created_at ASC",
    #|		)
    #|		.all();
    #|}
    #|
    #|export function addItem(item) {
    #|	if (!db) throw new Error("Database not open");
    #|	validateItem(item);
    #|
    #|	const now = new Date().toISOString();
    #|	const id = item.id || randomUUID();
    #|	const maxOrder = db
    #|		.prepare("SELECT MAX(sort_order) as max_order FROM items WHERE deleted = 0")
    #|		.get();
    #|	const sortOrder = item.sort_order ?? (maxOrder?.max_order ?? -1) + 1;
    #|
    #|	db.prepare(
    #|		"INSERT INTO items (id, text, status, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
    #|	).run(id, item.text.trim(), item.status || "pending", sortOrder, now, now);
    #|
    #|	return {
    #|		id,
    #|		text: item.text.trim(),
    #|		status: item.status || "pending",
    #|		sort_order: sortOrder,
    #|		created_at: now,
    #|		updated_at: now,
    #|	};
    #|}
    #|
    #|export function updateItem(item) {
    #|	if (!db) throw new Error("Database not open");
    #|	if (!item.id) throw new Error("Item id is required for update");
    #|
    #|	const existing = db
    #|		.prepare("SELECT * FROM items WHERE id = ? AND deleted = 0")
    #|		.get(item.id);
    #|	if (!existing) throw new Error(`Item not found: ${item.id}`);
    #|
    #|	const updates = {};
    #|	if (item.text !== undefined) {
    #|		validateItem({ text: item.text });
    #|		updates.text = item.text.trim();
    #|	}
    #|	if (item.status !== undefined) {
    #|		if (!VALID_STATUSES.includes(item.status)) {
    #|			throw new Error(`Invalid status: ${item.status}`);
    #|		}
    #|		updates.status = item.status;
    #|	}
    #|	if (item.sort_order !== undefined) {
    #|		updates.sort_order = item.sort_order;
    #|	}
    #|
    #|	if (Object.keys(updates).length === 0) return existing;
    #|
    #|	const now = new Date().toISOString();
    #|	const setClauses = Object.keys(updates)
    #|		.map((k) => `${k} = ?`)
    #|		.concat("updated_at = ?");
    #|	const values = Object.values(updates).concat(now, item.id);
    #|
    #|	db.prepare(`UPDATE items SET ${setClauses.join(", ")} WHERE id = ?`).run(
    #|		...values,
    #|	);
    #|
    #|	return { ...existing, ...updates, updated_at: now };
    #|}
    #|
    #|export function deleteItem(id) {
    #|	if (!db) throw new Error("Database not open");
    #|	if (!id) throw new Error("Item id is required");
    #|
    #|	const now = new Date().toISOString();
    #|	const result = db
    #|		.prepare(
    #|			"UPDATE items SET deleted = 1, updated_at = ? WHERE id = ? AND deleted = 0",
    #|		)
    #|		.run(now, id);
    #|
    #|	if (result.changes === 0) {
    #|		throw new Error(`Item not found: ${id}`);
    #|	}
    #|}
    #|
    #|export function setItems(items) {
    #|	if (!db) throw new Error("Database not open");
    #|
    #|	const setItemsTransaction = db.transaction((newItems) => {
    #|		// Remove all active items
    #|		db.prepare("DELETE FROM items WHERE deleted = 0").run();
    #|
    #|		// Insert new items
    #|		const insert = db.prepare(
    #|			"INSERT OR REPLACE INTO items (id, text, status, sort_order, created_at, updated_at, deleted) VALUES (?, ?, ?, ?, ?, ?, 0)",
    #|		);
    #|
    #|		for (let i = 0; i < newItems.length; i++) {
    #|			const item = newItems[i];
    #|			validateItem(item);
    #|			const itemNow = new Date().toISOString();
    #|			insert.run(
    #|				item.id || randomUUID(),
    #|				item.text.trim(),
    #|				item.status || "pending",
    #|				i,
    #|				item.created_at || itemNow,
    #|				itemNow,
    #|			);
    #|		}
    #|	});
    #|
    #|	setItemsTransaction(items);
    #|	return getAllItems();
    #|}
    #|
    #|export function getAppState(key) {
    #|	if (!db) throw new Error("Database not open");
    #|	const row = db.prepare("SELECT value FROM app_state WHERE key = ?").get(key);
    #|	return row?.value ?? null;
    #|}
    #|
    #|export function setAppState(key, value) {
    #|	if (!db) throw new Error("Database not open");
    #|	db.prepare("INSERT OR REPLACE INTO app_state (key, value) VALUES (?, ?)").run(
    #|		key,
    #|		value,
    #|	);
    #|}
    #|
    #|export function loadState() {
    #|	const items = getAllItems();
    #|	const dateJson = getAppState("date");
    #|	const date = dateJson ? JSON.parse(dateJson) : null;
    #|	return { items, date };
    #|}
    #|
    #|export function saveDate(date) {
    #|	setAppState("date", JSON.stringify(date));
    #|}
    #|
    #|// Deterministic UUID from a numeric key (for migration)
    #|function keyToUUID(key) {
    #|	const hex = BigInt(key).toString(16).padStart(32, "0");
    #|	return [
    #|		hex.slice(0, 8),
    #|		hex.slice(8, 12),
    #|		"4" + hex.slice(13, 16),
    #|		"8" + hex.slice(17, 20),
    #|		hex.slice(20, 32),
    #|	].join("-");
    #|}
    #|
    #|export function migrateFromLocalStorage(state) {
    #|	if (!db) throw new Error("Database not open");
    #|
    #|	// Idempotency check
    #|	if (getAppState("migration_completed") === "true") {
    #|		return loadState();
    #|	}
    #|
    #|	const migrate = db.transaction(() => {
    #|		if (state.items && Array.isArray(state.items)) {
    #|			const insert = db.prepare(
    #|				"INSERT OR IGNORE INTO items (id, text, status, sort_order, created_at, updated_at, deleted) VALUES (?, ?, ?, ?, ?, ?, 0)",
    #|			);
    #|
    #|			const now = new Date().toISOString();
    #|			for (let i = 0; i < state.items.length; i++) {
    #|				const item = state.items[i];
    #|				const id = keyToUUID(item.key);
    #|				const status = VALID_STATUSES.includes(item.status)
    #|					? item.status
    #|					: "pending";
    #|				const text = (item.text || "").trim() || "Untitled";
    #|
    #|				insert.run(id, text, status, i, now, now);
    #|			}
    #|		}
    #|
    #|		if (state.date) {
    #|			setAppState("date", JSON.stringify(state.date));
    #|		}
    #|
    #|		setAppState("migration_completed", "true");
    #|	});
    #|
    #|	migrate();
    #|	return loadState();
    #|}
    #|
    #|export function getDatabasePath() {
    #|	if (!db) return null;
    #|	return db.name;
    #|}
  let preload_index_js =
    #|import { contextBridge, ipcRenderer } from "electron";
    #|
    #|process.once("loaded", () => {
    #|	// expose methods from main to the renderer. They are available on "window"
    #|	contextBridge.exposeInMainWorld(
    #|		"onNotificationSettingsChange",
    #|		(callback) => {
    #|			const listener = (_event, args) => callback(args);
    #|			ipcRenderer.on("notificationSettingsChange", listener);
    #|			return () =>
    #|				ipcRenderer.removeListener("notificationSettingsChange", listener);
    #|		},
    #|	);
    #|
    #|	contextBridge.exposeInMainWorld("onPlayNotificationSound", (callback) => {
    #|		const listener = (_event, soundPath) => callback(soundPath);
    #|		ipcRenderer.on("playNotificationSound", listener);
    #|		return () => ipcRenderer.removeListener("playNotificationSound", listener);
    #|	});
    #|
    #|	contextBridge.exposeInMainWorld("showSystemNotification", (payload) => {
    #|		ipcRenderer.send("showNotification", payload);
    #|	});
    #|
    #|	contextBridge.exposeInMainWorld("todoAPI", {
    #|		loadState: () => ipcRenderer.invoke("db:loadState"),
    #|		getAllItems: () => ipcRenderer.invoke("db:getAllItems"),
    #|		addItem: (item) => ipcRenderer.invoke("db:addItem", item),
    #|		updateItem: (item) => ipcRenderer.invoke("db:updateItem", item),
    #|		deleteItem: (id) => ipcRenderer.invoke("db:deleteItem", id),
    #|		setItems: (items) => ipcRenderer.invoke("db:setItems", items),
    #|		saveDate: (date) => ipcRenderer.invoke("db:saveDate", date),
    #|		migrateFromLocalStorage: (state) =>
    #|			ipcRenderer.invoke("db:migrate", state),
    #|		onDbChanged: (callback) => {
    #|			const listener = () => callback();
    #|			ipcRenderer.on("db:changed", listener);
    #|			return () => ipcRenderer.removeListener("db:changed", listener);
    #|		},
    #|	});
    #|
    #|	contextBridge.exposeInMainWorld("settingsAPI", {
    #|		getNotifications: () => ipcRenderer.invoke("settings:getNotifications"),
    #|		setNotifications: (settings) =>
    #|			ipcRenderer.invoke("settings:setNotifications", settings),
    #|		showTestNotification: () =>
    #|			ipcRenderer.invoke("settings:showTestNotification"),
    #|		getVaultPath: () => ipcRenderer.invoke("settings:getVaultPath"),
    #|		changeVault: () => ipcRenderer.invoke("settings:changeVault"),
    #|		resetVault: () => ipcRenderer.invoke("settings:resetVault"),
    #|		revealVault: () => ipcRenderer.invoke("settings:revealVault"),
    #|		getApiState: () => ipcRenderer.invoke("settings:getApiState"),
    #|		toggleApi: (enable) => ipcRenderer.invoke("settings:toggleApi", enable),
    #|		copyApiToken: () => ipcRenderer.invoke("settings:copyApiToken"),
    #|		getShowResetButton: () =>
    #|			ipcRenderer.invoke("settings:getShowResetButton"),
    #|		setShowResetButton: (show) =>
    #|			ipcRenderer.invoke("settings:setShowResetButton", show),
    #|		getShowCopyButton: () =>
    #|			ipcRenderer.invoke("settings:getShowCopyButton"),
    #|		setShowCopyButton: (show) =>
    #|			ipcRenderer.invoke("settings:setShowCopyButton", show),
    #|	});
    #|});
  let main_entry_mjs =
    #|import { app, BrowserWindow, ipcMain } from "electron";
    #|import * as db from "./src/main/db.js";
    #|
    #|app.setVersion("3.0.3");
    #|db.openDatabase(app.getPath("userData") + "/todometer.db");
    #|
    #|const notificationSettings = {
    #|  resetNotification: true,
    #|  reminderNotification: "hour",
    #|};
    #|let showResetButton = true;
    #|let showCopyButton = true;
    #|
    #|ipcMain.handle("db:loadState", () => db.loadState());
    #|ipcMain.handle("db:getAllItems", () => db.getAllItems());
    #|ipcMain.handle("db:addItem", (_event, item) => db.addItem(item));
    #|ipcMain.handle("db:updateItem", (_event, item) => db.updateItem(item));
    #|ipcMain.handle("db:deleteItem", (_event, id) => {
    #|  db.deleteItem(id);
    #|  return { success: true };
    #|});
    #|ipcMain.handle("db:setItems", (_event, items) => db.setItems(items));
    #|ipcMain.handle("db:saveDate", (_event, date) => {
    #|  db.saveDate(date);
    #|  return { success: true };
    #|});
    #|ipcMain.handle("db:migrate", (_event, state) => db.migrateFromLocalStorage(state));
    #|
    #|ipcMain.handle("settings:getNotifications", () => ({ ...notificationSettings }));
    #|ipcMain.handle("settings:setNotifications", (_event, settings) => {
    #|  if (settings && settings.resetNotification !== undefined) {
    #|    notificationSettings.resetNotification = settings.resetNotification;
    #|  }
    #|  if (settings && settings.reminderNotification !== undefined) {
    #|    notificationSettings.reminderNotification = settings.reminderNotification;
    #|  }
    #|  return { ...notificationSettings };
    #|});
    #|ipcMain.handle("settings:getVaultPath", () => db.getDatabasePath());
    #|ipcMain.handle("settings:getApiState", () => ({ enabled: false, port: 0 }));
    #|ipcMain.handle("settings:getShowResetButton", () => showResetButton);
    #|ipcMain.handle("settings:setShowResetButton", (_event, show) => {
    #|  showResetButton = Boolean(show);
    #|  return showResetButton;
    #|});
    #|ipcMain.handle("settings:getShowCopyButton", () => showCopyButton);
    #|ipcMain.handle("settings:setShowCopyButton", (_event, show) => {
    #|  showCopyButton = Boolean(show);
    #|  return showCopyButton;
    #|});
    #|
    #|const win = new BrowserWindow({
    #|  width: 480,
    #|  height: 560,
    #|  title: "todometer",
    #|  webPreferences: {
    #|    preload: "src/preload/index.js",
    #|  },
    #|});
    #|
    #|win.loadFile("src/renderer/index.html");
  let index_html =
    #|<!doctype html>
    #|<html lang="en">
    #|  <head>
    #|    <meta charset="utf-8" />
    #|    <title>todometer</title>
    #|    <link rel="stylesheet" href="./todometer.css" />
    #|  </head>
    #|  <body>
    #|    <div id="root" class="app">
    #|      <div id="date-header" class="date-header">
    #|        <div class="calendar">
    #|          <div id="day-num" class="day">15</div>
    #|          <div class="my">
    #|            <div id="month-str" class="month">Dec</div>
    #|            <div id="year-str" class="year">2026</div>
    #|          </div>
    #|        </div>
    #|        <div id="weekday-str" class="today">Tuesday</div>
    #|      </div>
    #|      <div id="progress-track" class="progress">
    #|        <div id="progress-paused" class="progressbar paused" style="width: 50%;"></div>
    #|        <div id="progress-completed" class="progressbar completed" style="width: 25%;"></div>
    #|      </div>
    #|      <form id="add-form" class="add-form">
    #|        <input id="new-item-input" class="add-input" type="text" placeholder="Add an item" />
    #|        <button id="add-btn" class="add-btn" type="submit">+</button>
    #|      </form>
    #|      <div id="item-list" class="item-list"></div>
    #|      <div id="footer" class="footer"></div>
    #|    </div>
    #|    <script type="module" src="./entry.js"></script>
    #|  </body>
    #|</html>
  let todometer_css =
    #|body { margin: 0; background-color: #403f4d; color: #fafafa; font-family: sans-serif; }
    #|.app { width: 480px; height: 560px; padding: 24px 28px; box-sizing: border-box; background-color: #403f4d; }
    #|.date-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 18px; }
    #|.calendar { display: flex; align-items: center; gap: 10px; }
    #|.day { font-size: 48px; color: #fafafa; }
    #|.my { display: flex; flex-direction: column; gap: 2px; }
    #|.month { font-size: 16px; color: #fafafa; }
    #|.year { font-size: 14px; color: #b8b7c4; }
    #|.today { font-size: 20px; color: #fafafa; }
    #|.progress { width: 424px; height: 15px; background-color: #2e2d33; border-radius: 3px; margin-bottom: 18px; display: flex; }
    #|.progressbar { height: 15px; border-radius: 3px; }
    #|.completed { background-color: #62dca5; }
    #|.paused { background-color: #f7f879; }
    #|.add-form { display: flex; gap: 8px; margin-bottom: 18px; }
    #|.add-input { width: 372px; height: 42px; background-color: #2e2d33; color: #fafafa; border: 1px solid #555466; border-radius: 3px; padding: 10px 14px; box-sizing: border-box; font-size: 15px; }
    #|.add-btn { width: 44px; height: 42px; background-color: #62dca5; color: #2e2d33; border: 0px solid #62dca5; border-radius: 3px; font-size: 20px; padding: 8px 14px; box-sizing: border-box; }
    #|.item-list { display: flex; flex-direction: column; gap: 10px; }
    #|.item-card { display: flex; justify-content: space-between; align-items: center; background-color: #4e4d5c; border-radius: 3px; padding: 14px 16px; box-sizing: border-box; }
    #|.item-paused { background-color: #4e4d5c; border-left: 4px solid #f7f879; }
    #|.item-completed { background-color: #454454; border-left: 4px solid #62dca5; color: #b8b7c4; }
    #|.item-text { font-size: 16px; color: #fafafa; }
    #|.item-actions { display: flex; gap: 8px; }
    #|.btn-done { background-color: #62dca5; color: #2e2d33; font-size: 12px; padding: 4px 8px; border-radius: 3px; }
    #|.btn-pause { background-color: #f7f879; color: #2e2d33; font-size: 12px; padding: 4px 8px; border-radius: 3px; }
    #|.btn-del { background-color: #e1675a; color: #fafafa; font-size: 12px; padding: 4px 8px; border-radius: 3px; }
    #|.footer { margin-top: 16px; font-size: 11px; color: #b8b7c4; }
  let renderer_entry_js =
    #|let currentItems = [];
    #|
    #|function renderItems() {
    #|  const list = document.getElementById("item-list");
    #|  const completedBar = document.getElementById("progress-completed");
    #|  const pausedBar = document.getElementById("progress-paused");
    #|  const footer = document.getElementById("footer");
    #|
    #|  const total = currentItems.length;
    #|  const completed = currentItems.filter((i) => i.status === "completed").length;
    #|  const paused = currentItems.filter((i) => i.status === "paused").length;
    #|  const compPct = total > 0 ? Math.round((completed / total) * 100) : 0;
    #|  const pausePct = total > 0 ? Math.round((paused / total) * 100) : 0;
    #|
    #|  completedBar.setAttribute("style", "width: " + compPct + "%;");
    #|  pausedBar.setAttribute("style", "width: " + pausePct + "%;");
    #|
    #|  while (list.firstChild) list.removeChild(list.firstChild);
    #|  const frag = document.createDocumentFragment();
    #|  for (let idx = 0; idx < currentItems.length; idx++) {
    #|    const item = currentItems[idx];
    #|    const card = document.createElement("div");
    #|    card.id = "todo-" + idx;
    #|    card.setAttribute("data-id", item.id);
    #|    let cls = "item-card";
    #|    if (item.status === "paused") cls += " item-paused";
    #|    if (item.status === "completed") cls += " item-completed";
    #|    card.className = cls;
    #|
    #|    const label = document.createElement("div");
    #|    label.className = "item-text";
    #|    label.appendChild(document.createTextNode(item.text));
    #|
    #|    const actions = document.createElement("div");
    #|    actions.className = "item-actions";
    #|
    #|    const doneBtn = document.createElement("span");
    #|    doneBtn.id = "todo-" + idx + "-done";
    #|    doneBtn.className = "btn-done";
    #|    doneBtn.setAttribute("data-action", "complete");
    #|    doneBtn.setAttribute("data-id", item.id);
    #|    doneBtn.appendChild(document.createTextNode("Done"));
    #|
    #|    const pauseBtn = document.createElement("span");
    #|    pauseBtn.id = "todo-" + idx + "-pause";
    #|    pauseBtn.className = "btn-pause";
    #|    pauseBtn.setAttribute("data-action", "pause");
    #|    pauseBtn.setAttribute("data-id", item.id);
    #|    pauseBtn.appendChild(document.createTextNode("Pause"));
    #|
    #|    const delBtn = document.createElement("span");
    #|    delBtn.id = "todo-" + idx + "-del";
    #|    delBtn.className = "btn-del";
    #|    delBtn.setAttribute("data-action", "delete");
    #|    delBtn.setAttribute("data-id", item.id);
    #|    delBtn.appendChild(document.createTextNode("Del"));
    #|
    #|    actions.appendChild(doneBtn);
    #|    actions.appendChild(pauseBtn);
    #|    actions.appendChild(delBtn);
    #|
    #|    card.appendChild(label);
    #|    card.appendChild(actions);
    #|    frag.appendChild(card);
    #|  }
    #|  list.appendChild(frag);
    #|  footer.textContent =
    #|    "todometer v3.0.3 | sqlite=ok | " +
    #|    completed +
    #|    "/" +
    #|    total +
    #|    " completed | " +
    #|    paused +
    #|    " paused";
    #|}
    #|
    #|window.onload = async () => {
    #|  // Exercise upstream localStorage -> SQLite migration path on first boot
    #|  if (!localStorage.getItem("todometer:migrated")) {
    #|    const legacy = {
    #|      items: [
    #|        { key: 1001, text: "Ship emoon React 19 DOM layer", status: "completed" },
    #|        { key: 1002, text: "Bundle real todometer SQLite db.js", status: "pending" },
    #|        { key: 1003, text: "Verify headless Chromium diff", status: "paused" },
    #|        { key: 1004, text: "Merge PR #9 to main", status: "pending" },
    #|      ],
    #|      date: { dayDisplay: "15", monthDisplay: "Dec", year: "2026", weekday: "Tuesday" },
    #|    };
    #|    localStorage.setItem("state", JSON.stringify(legacy));
    #|    await window.todoAPI.migrateFromLocalStorage(JSON.parse(localStorage.getItem("state")));
    #|    localStorage.removeItem("state");
    #|    localStorage.setItem("todometer:migrated", "true");
    #|  }
    #|
    #|  const state = await window.todoAPI.loadState();
    #|  currentItems = state.items || [];
    #|  if (state.date) {
    #|    document.getElementById("day-num").textContent = state.date.dayDisplay;
    #|    document.getElementById("month-str").textContent = state.date.monthDisplay;
    #|    document.getElementById("year-str").textContent = state.date.year;
    #|    document.getElementById("weekday-str").textContent = state.date.weekday;
    #|  }
    #|  renderItems();
    #|
    #|  const form = document.getElementById("add-form");
    #|  const input = document.getElementById("new-item-input");
    #|  form.addEventListener("submit", async (ev) => {
    #|    ev.preventDefault();
    #|    const txt = (input.value || "").trim();
    #|    if (!txt) return;
    #|    await window.todoAPI.addItem({ text: txt, status: "pending" });
    #|    input.value = "";
    #|    currentItems = await window.todoAPI.getAllItems();
    #|    renderItems();
    #|  });
    #|
    #|  const root = document.getElementById("root");
    #|  root.addEventListener("click", async (ev) => {
    #|    const t = ev.target;
    #|    if (!t || typeof t.getAttribute !== "function") return;
    #|    const action = t.getAttribute("data-action");
    #|    const id = t.getAttribute("data-id");
    #|    if (!action || !id) return;
    #|    if (action === "complete") {
    #|      await window.todoAPI.updateItem({ id, status: "completed" });
    #|    } else if (action === "pause") {
    #|      await window.todoAPI.updateItem({ id, status: "paused" });
    #|    } else if (action === "delete") {
    #|      await window.todoAPI.deleteItem(id);
    #|    }
    #|    currentItems = await window.todoAPI.getAllItems();
    #|    renderItems();
    #|  });
    #|};
  Bundle::new()
    .add("src/main/db.js", main_db_js)
    .add("src/preload/index.js", preload_index_js)
    .add("emoon-todometer-main.mjs", main_entry_mjs)
    .add("src/renderer/index.html", index_html)
    .add("src/renderer/todometer.css", todometer_css)
    .add("src/renderer/entry.js", renderer_entry_js)
}
