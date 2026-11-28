const http = require("http");
const fs = require("fs");
const fsp = fs.promises;
const path = require("path");
const zlib = require("zlib");
const util = require("util");
const { URL } = require("url");

const gzipAsync = util.promisify(zlib.gzip);

const PORT = 34872;
const PEER_TIMEOUT_MS = 6500;
const TEST_TIMEOUT_MS = 4500;
const REJOIN_SILENCE_MS = 15000;
const MAX_BACKUPS = 20;
const BACKUP_NAME_RE = /^backup_[A-Za-z0-9_-]+\.json$/;

const STATE_FILE = path.join(__dirname, "scene_state.json");
const META_FILE = path.join(__dirname, "meta.json");
const BACKUP_DIR = path.join(__dirname, "backups");

let epoch = Date.now();
let lastSeq = 0;
let chatSeq = 0;
let todosSeq = 0;
let historySeq = 0;

let events = [];
let chatMessages = [];
let todos = [];
let history = [];

let dirty = false;
let dirtySinceBackup = false;
let isSaving = false;
let pendingBackupTag = null;
let teamTestActive = false;

let cachedSnapshotRaw = null;
let cachedSnapshotGzip = null;
let snapshotBuildPromise = null;
let snapshotCacheVersion = 0;

const state = new Map();
const childrenByParent = new Map();
const peers = new Map();
const testPlayers = new Map();
const locks = new Map();
const pendingUploads = new Map();
const recentPeerLeave = new Map();
const backupMetaCache = new Map();

function invalidateSnapshotCache() {
  snapshotCacheVersion += 1;
  cachedSnapshotRaw = null;
  cachedSnapshotGzip = null;
  snapshotBuildPromise = null;
}

function prewarmSnapshotCache(itemsJson) {
  snapshotCacheVersion += 1;
  const ver = snapshotCacheVersion;
  const raw = `{"ok":true,"epoch":${epoch},"lastSeq":${lastSeq},"items":${itemsJson}}`;
  cachedSnapshotRaw = raw;
  cachedSnapshotGzip = null;
  snapshotBuildPromise = null;

  if (raw.length > 2048) {
    snapshotBuildPromise = gzipAsync(raw)
      .then((gz) => {
        if (ver === snapshotCacheVersion) cachedSnapshotGzip = gz;
        snapshotBuildPromise = null;
        return { raw, gz };
      })
      .catch(() => {
        snapshotBuildPromise = null;
        return { raw, gz: null };
      });
  }
}

async function getSnapshotBuffers() {
  if (cachedSnapshotRaw !== null) {
    if (cachedSnapshotRaw.length <= 2048 || cachedSnapshotGzip !== null) {
      return { raw: cachedSnapshotRaw, gz: cachedSnapshotGzip };
    }
    if (snapshotBuildPromise) return snapshotBuildPromise;
  }
  if (snapshotBuildPromise) return snapshotBuildPromise;

  const ver = snapshotCacheVersion;
  snapshotBuildPromise = (async () => {
    const raw =
      cachedSnapshotRaw !== null
        ? cachedSnapshotRaw
        : JSON.stringify({
            ok: true,
            epoch,
            lastSeq,
            items: Array.from(state.values()),
          });
    const gz = raw.length > 2048 ? await gzipAsync(raw) : null;
    if (ver === snapshotCacheVersion) {
      cachedSnapshotRaw = raw;
      cachedSnapshotGzip = gz;
    }
    snapshotBuildPromise = null;
    return { raw, gz };
  })();

  return snapshotBuildPromise;
}

// ===================== ИНДЕКС ДЕРЕВА (O(1) УДАЛЕНИЕ) =====================
function indexAdd(id, parentId) {
  if (!parentId) return;
  let set = childrenByParent.get(parentId);
  if (!set) {
    set = new Set();
    childrenByParent.set(parentId, set);
  }
  set.add(id);
}

function indexRemove(id, parentId) {
  if (!parentId) return;
  const set = childrenByParent.get(parentId);
  if (!set) return;
  set.delete(id);
  if (set.size === 0) childrenByParent.delete(parentId);
}

function setStateItem(item, skipInvalidate = false) {
  if (!item || !item.id) return;
  const prev = state.get(item.id);
  if (prev && prev.parentId !== item.parentId) {
    indexRemove(item.id, prev.parentId);
  }
  state.set(item.id, item);
  indexAdd(item.id, item.parentId);
  if (!skipInvalidate) invalidateSnapshotCache();
}

function deleteRecursiveFromState(targetId) {
  const queue = [targetId];
  const visited = new Set();
  let head = 0;

  while (head < queue.length) {
    const id = queue[head++];
    if (visited.has(id)) continue;
    visited.add(id);

    const existing = state.get(id);
    if (existing) {
      indexRemove(id, existing.parentId);
      state.delete(id);
    }
    locks.delete(id);

    const children = childrenByParent.get(id);
    if (children) {
      for (const cid of children) {
        if (!visited.has(cid)) queue.push(cid);
      }
      childrenByParent.delete(id);
    }
  }
  invalidateSnapshotCache();
}

function findCoalescedEventsAfter(since, excludeClientId) {
  if (events.length === 0 || since >= lastSeq) return [];
  let lo = 0;
  let hi = events.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (events[mid].seq <= since) lo = mid + 1;
    else hi = mid;
  }

  const out = [];
  const posById = new Map();
  for (let i = lo; i < events.length; i++) {
    const ev = events[i];
    if (ev.clientId === excludeClientId) continue;
    const prevIdx = posById.get(ev.id);
    if (prevIdx !== undefined) {
      const prev = out[prevIdx];
      if (prev && prev.type === "upsert" && ev.type === "upsert") {
        out[prevIdx] = ev;
        continue;
      }
      out[prevIdx] = null;
    }
    posById.set(ev.id, out.length);
    out.push(ev);
  }
  return out.filter(Boolean);
}

// ===================== ХРАНИЛИЩЕ И БЭКАПЫ =====================
function migrateFromV50IfNeeded() {
  const oldState = path.join(__dirname, "projects", "default", "scene_state.json");
  const oldMeta = path.join(__dirname, "projects", "default", "meta.json");
  if (!fs.existsSync(STATE_FILE) && fs.existsSync(oldState)) {
    try { fs.copyFileSync(oldState, STATE_FILE); } catch (_) {}
  }
  if (!fs.existsSync(META_FILE) && fs.existsSync(oldMeta)) {
    try { fs.copyFileSync(oldMeta, META_FILE); } catch (_) {}
  }
}

function loadFromDisk() {
  migrateFromV50IfNeeded();
  if (fs.existsSync(META_FILE)) {
    try {
      const m = JSON.parse(fs.readFileSync(META_FILE, "utf8"));
      if (Array.isArray(m.todos)) {
        todos = m.todos;
        todosSeq = 1;
      }
    } catch (_) {}
  }
  if (fs.existsSync(STATE_FILE)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(STATE_FILE, "utf8"));
      if (Array.isArray(parsed.items)) {
        for (const item of parsed.items) setStateItem(item, true);
        lastSeq = Number(parsed.lastSeq) || 0;
        if (state.size > 0) {
          prewarmSnapshotCache(JSON.stringify(Array.from(state.values())));
        }
        console.log(`[Storage] Восстановлено объектов с диска: ${state.size}`);
      }
    } catch (err) {
      console.error("[Storage] Ошибка чтения scene_state.json:", err.message);
    }
  }
}

async function saveMetaToDisk() {
  try {
    const tmp = META_FILE + ".tmp";
    await fsp.writeFile(tmp, JSON.stringify({ todos }), "utf8");
    await fsp.rename(tmp, META_FILE);
  } catch (_) {}
}

function makeBackupFilename(tag = "auto") {
  const safeTag = String(tag || "auto").replace(/[^a-zA-Z0-9_-]/g, "").slice(0, 14) || "auto";
  const d = new Date();
  const stamp =
    [d.getFullYear(), String(d.getMonth() + 1).padStart(2, "0"), String(d.getDate()).padStart(2, "0")].join("-") +
    "_" +
    [String(d.getHours()).padStart(2, "0"), String(d.getMinutes()).padStart(2, "0"), String(d.getSeconds()).padStart(2, "0")].join("-");
  return `backup_${stamp}_${safeTag}.json`;
}

function buildStateJsonString(itemsJson, itemCount, savedAt, tag = null) {
  const tagPart = tag !== null ? `,"tag":${JSON.stringify(tag)}` : "";
  return `{"version":"1.0","savedAt":${JSON.stringify(savedAt)}${tagPart},"itemCount":${itemCount},"lastSeq":${lastSeq},"items":${itemsJson}}`;
}

async function writeBackupFile(tag = "auto", preSerialized = null) {
  await fsp.mkdir(BACKUP_DIR, { recursive: true });
  const savedAt = (preSerialized && preSerialized.savedAt) || new Date().toISOString();
  const itemCount = preSerialized ? preSerialized.itemCount : state.size;
  const itemsJson = preSerialized ? preSerialized.itemsJson : JSON.stringify(Array.from(state.values()));
  const fileName = makeBackupFilename(tag);
  const fullPath = path.join(BACKUP_DIR, fileName);
  const payload = buildStateJsonString(itemsJson, itemCount, savedAt, tag);

  await fsp.writeFile(fullPath, payload, "utf8");
  dirtySinceBackup = false;

  const stat = await fsp.stat(fullPath).catch(() => null);
  const meta = {
    file: fileName,
    savedAt,
    tag,
    itemCount,
    sizeKb: Math.max(1, Math.round((stat ? stat.size : Buffer.byteLength(payload)) / 1024)),
  };
  if (stat) backupMetaCache.set(fileName, { mtimeMs: stat.mtimeMs, meta });

  const files = (await fsp.readdir(BACKUP_DIR)).filter((f) => BACKUP_NAME_RE.test(f)).sort();
  while (files.length > MAX_BACKUPS) {
    const oldFile = files.shift();
    backupMetaCache.delete(oldFile);
    await fsp.unlink(path.join(BACKUP_DIR, oldFile)).catch(() => {});
  }
  console.log(`[Backup] Сохранена копия (${tag}): ${fileName}`);
  return meta;
}

async function saveStateToDisk(forceBackup = false, backupTag = "auto", preSerialized = null) {
  if (isSaving) {
    if (forceBackup) pendingBackupTag = backupTag;
    return null;
  }
  if (!dirty && !forceBackup) return null;

  isSaving = true;
  let meta = null;
  const writeVersion = snapshotCacheVersion;
  try {
    const savedAt = (preSerialized && preSerialized.savedAt) || new Date().toISOString();
    let itemCount;
    let itemsJson;
    if (preSerialized) {
      itemCount = preSerialized.itemCount;
      itemsJson = preSerialized.itemsJson;
    } else {
      const itemsArr = Array.from(state.values());
      itemCount = itemsArr.length;
      itemsJson = JSON.stringify(itemsArr);
    }

    const payload = buildStateJsonString(itemsJson, itemCount, savedAt, null);
    const tmp = STATE_FILE + ".tmp";
    await fsp.writeFile(tmp, payload, "utf8");
    await fsp.rename(tmp, STATE_FILE);
    if (snapshotCacheVersion === writeVersion) dirty = false;

    if (forceBackup && (itemCount > 0 || backupTag === "manual")) {
      meta = await writeBackupFile(backupTag, { itemsJson, itemCount, savedAt });
    }
  } catch (err) {
    console.error("[Storage] Ошибка записи:", err.message);
  } finally {
    isSaving = false;
    if (pendingBackupTag) {
      const next = pendingBackupTag;
      pendingBackupTag = null;
      saveStateToDisk(true, next).catch(() => {});
    }
  }
  return meta;
}

async function listBackups() {
  if (!fs.existsSync(BACKUP_DIR)) return [];
  const files = (await fsp.readdir(BACKUP_DIR)).filter((f) => BACKUP_NAME_RE.test(f)).sort().reverse();
  const validSet = new Set(files);
  for (const key of backupMetaCache.keys()) {
    if (!validSet.has(key)) backupMetaCache.delete(key);
  }

  const list = await Promise.all(
    files.map(async (file) => {
      const full = path.join(BACKUP_DIR, file);
      try {
        const stat = await fsp.stat(full);
        const cached = backupMetaCache.get(file);
        if (cached && cached.mtimeMs === stat.mtimeMs) return cached.meta;

        const raw = await fsp.readFile(full, "utf8");
        const p = JSON.parse(raw);
        const itemCount = typeof p.itemCount === "number" ? p.itemCount : Array.isArray(p.items) ? p.items.length : 0;
        const tag = p.tag || (file.includes("_manual") ? "manual" : file.includes("_pre-restore") ? "pre-restore" : "auto");
        const meta = {
          file,
          savedAt: p.savedAt || stat.mtime.toISOString(),
          tag,
          itemCount,
          sizeKb: Math.max(1, Math.round(stat.size / 1024)),
        };
        backupMetaCache.set(file, { mtimeMs: stat.mtimeMs, meta });
        return meta;
      } catch (_) {
        return null;
      }
    })
  );
  return list.filter(Boolean);
}

setInterval(() => saveStateToDisk(false).catch(() => {}), 30000);
setInterval(() => {
  if (dirtySinceBackup) saveStateToDisk(true, "auto").catch(() => {});
}, 5 * 60 * 1000);

// ===================== ХЕЛПЕРЫ =====================
function formatTime() {
  const d = new Date();
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

function pushChat({ clientId = "", userId = 0, name = "System", color = [0.4, 0.5, 0.6], text = "", isSystem = false }) {
  const clean = String(text || "").trim().slice(0, 320);
  if (!clean) return null;
  chatSeq += 1;
  const msg = {
    seq: chatSeq,
    time: formatTime(),
    clientId,
    userId: Number(userId) || 0,
    name: String(name || "Dev").slice(0, 24),
    color: Array.isArray(color) ? color : [0.23, 0.51, 0.96],
    text: clean,
    isSystem: Boolean(isSystem),
  };
  chatMessages.push(msg);
  if (chatMessages.length > 120) chatMessages = chatMessages.slice(-120);
  return msg;
}

function addHistory(actor, action, target) {
  historySeq += 1;
  history.unshift({
    seq: historySeq,
    time: formatTime(),
    actor: String(actor || "Dev").slice(0, 20),
    action: String(action || "").slice(0, 28),
    target: String(target || "").slice(0, 40),
  });
  if (history.length > 50) history.length = 50;
}

function isPeerInTest(peer) {
  for (const tp of testPlayers.values()) {
    if ((peer.userId > 0 && tp.userId === peer.userId) || tp.name === peer.name) return true;
  }
  return false;
}

function releaseLocks(clientId, keepScriptId = null) {
  for (const [sid, owner] of locks.entries()) {
    if (owner.clientId === clientId && sid !== keepScriptId) locks.delete(sid);
  }
}

function cleanupStale() {
  const now = Date.now();
  for (const [id, tp] of testPlayers.entries()) {
    if (now - tp.lastSeen > TEST_TIMEOUT_MS) testPlayers.delete(id);
  }
  for (const [id, peer] of peers.entries()) {
    if (isPeerInTest(peer)) {
      peer.lastSeen = now;
      continue;
    }
    if (now - peer.lastSeen > PEER_TIMEOUT_MS) {
      peers.delete(id);
      releaseLocks(id, null);
      const key = peer.userId > 0 ? `uid:${peer.userId}` : `name:${peer.name.toLowerCase()}`;
      recentPeerLeave.set(key, now);
    }
  }
  for (const [uid, up] of pendingUploads.entries()) {
    if (now - up.createdAt > 180000) pendingUploads.delete(uid);
  }
  for (const [key, ts] of recentPeerLeave.entries()) {
    if (now - ts > REJOIN_SILENCE_MS * 2) recentPeerLeave.delete(key);
  }
}

// ===================== HTTP + GZIP =====================
function sendRawJson(req, res, status, bodyStr, preCompressedBuf = null) {
  if (res.socket) res.socket.setNoDelay(true);
  const acceptEnc = String(req.headers["accept-encoding"] || "");
  if (bodyStr.length > 2048 && acceptEnc.includes("gzip")) {
    const gz = preCompressedBuf || zlib.gzipSync(bodyStr);
    res.writeHead(status, {
      "Content-Type": "application/json; charset=utf-8",
      "Content-Encoding": "gzip",
      "Content-Length": gz.length,
    });
    return res.end(gz);
  }
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(bodyStr),
  });
  res.end(bodyStr);
}

function sendJson(req, res, status, data) {
  sendRawJson(req, res, status, JSON.stringify(data));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      try {
        const raw = Buffer.concat(chunks).toString("utf8");
        resolve(raw ? JSON.parse(raw) : {});
      } catch (err) {
        reject(err);
      }
    });
    req.on("error", reject);
  });
}

// ===================== HTTP СЕРВЕР =====================
loadFromDisk();

const server = http.createServer(async (req, res) => {
  const parsedUrl = new URL(req.url, `http://${req.headers.host || "localhost"}`);
  cleanupStale();

  if (req.method === "GET" && parsedUrl.pathname === "/ping") {
    return sendJson(req, res, 200, {
      ok: true,
      version: "1.0",
      epoch,
      lastSeq,
      lastChatSeq: chatSeq,
      itemCount: state.size,
      peerCount: peers.size,
      teamTestActive,
      testPlayerCount: testPlayers.size,
    });
  }

  if (req.method === "GET" && parsedUrl.pathname === "/snapshot") {
    try {
      const { raw, gz } = await getSnapshotBuffers();
      return sendRawJson(req, res, 200, raw, gz);
    } catch (err) {
      return sendJson(req, res, 500, { ok: false, error: err.message });
    }
  }

  // --- Бэкапы ---
  if (req.method === "GET" && parsedUrl.pathname === "/backups") {
    return sendJson(req, res, 200, { ok: true, backups: await listBackups() });
  }

  if (req.method === "POST" && parsedUrl.pathname === "/backups/create") {
    try {
      const data = await readBody(req);
      const name = String(data.name || "Dev").slice(0, 24);
      const meta = await writeBackupFile("manual");
      pushChat({ text: `${name} создал бэкап (${meta.itemCount} об.)`, isSystem: true });
      addHistory(name, "создал бэкап", `${meta.itemCount} об.`);
      return sendJson(req, res, 200, { ok: true, created: meta, backups: await listBackups() });
    } catch (err) {
      return sendJson(req, res, 500, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/backups/delete") {
    try {
      const data = await readBody(req);
      const file = String(data.file || "");
      if (!BACKUP_NAME_RE.test(file)) return sendJson(req, res, 400, { ok: false, error: "Неверное имя файла" });
      const full = path.join(BACKUP_DIR, file);
      backupMetaCache.delete(file);
      if (fs.existsSync(full)) await fsp.unlink(full);
      return sendJson(req, res, 200, { ok: true, backups: await listBackups() });
    } catch (err) {
      return sendJson(req, res, 500, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/backups/restore") {
    try {
      const data = await readBody(req);
      const file = String(data.file || "");
      const name = String(data.name || "Dev").slice(0, 24);
      if (!BACKUP_NAME_RE.test(file)) return sendJson(req, res, 400, { ok: false, error: "Неверное имя файла" });
      const full = path.join(BACKUP_DIR, file);
      if (!fs.existsSync(full)) return sendJson(req, res, 404, { ok: false, error: "Бэкап не найден" });

      const parsed = JSON.parse(await fsp.readFile(full, "utf8"));
      if (!Array.isArray(parsed.items)) return sendJson(req, res, 400, { ok: false, error: "Битый бэкап" });

      if (state.size > 0) await writeBackupFile("pre-restore").catch(() => {});

      state.clear();
      childrenByParent.clear();
      events = [];
      locks.clear();
      lastSeq = 0;
      epoch += 1;
      for (const item of parsed.items) setStateItem(item, true);

      const itemsArr = Array.from(state.values());
      const itemsJson = JSON.stringify(itemsArr);
      prewarmSnapshotCache(itemsJson);

      dirty = true;
      saveStateToDisk(false, "auto", { itemsJson, itemCount: itemsArr.length, savedAt: new Date().toISOString() }).catch(() => {});

      pushChat({ text: `${name} откатил карту к бэкапу (${state.size} об.)`, isSystem: true });
      addHistory(name, "откатил бэкап", `${state.size} об.`);
      return sendJson(req, res, 200, { ok: true, epoch, lastSeq: 0, count: state.size, backups: await listBackups() });
    } catch (err) {
      return sendJson(req, res, 500, { ok: false, error: err.message });
    }
  }

  // --- Задачи ---
  if (req.method === "POST" && parsedUrl.pathname === "/todos/add") {
    try {
      const data = await readBody(req);
      const text = String(data.text || "").trim().slice(0, 120);
      if (!text) return sendJson(req, res, 400, { ok: false, error: "Пустая задача" });
      todos.unshift({
        id: `t_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`,
        text,
        done: false,
        author: String(data.name || "Dev").slice(0, 20),
      });
      if (todos.length > 60) todos.length = 60;
      todosSeq += 1;
      saveMetaToDisk();
      return sendJson(req, res, 200, { ok: true, todosSeq, todos });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/todos/toggle") {
    try {
      const data = await readBody(req);
      const item = todos.find((t) => t.id === data.id);
      if (item) {
        item.done = !item.done;
        todosSeq += 1;
        saveMetaToDisk();
      }
      return sendJson(req, res, 200, { ok: true, todosSeq, todos });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/todos/delete") {
    try {
      const data = await readBody(req);
      todos = todos.filter((t) => t.id !== data.id);
      todosSeq += 1;
      saveMetaToDisk();
      return sendJson(req, res, 200, { ok: true, todosSeq, todos });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  // --- Атомарная загрузка карты (chunkIndex + прогрев Gzip + фоновая запись) ---
  if (req.method === "POST" && parsedUrl.pathname === "/upload/start") {
    try {
      const data = await readBody(req);
      const uploadId = `up_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
      pendingUploads.set(uploadId, {
        chunks: new Map(),
        fallbackIdx: 0,
        totalItems: 0,
        name: String(data.name || "Dev").slice(0, 24),
        createdAt: Date.now(),
      });
      return sendJson(req, res, 200, { ok: true, uploadId });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/upload/chunk") {
    try {
      const data = await readBody(req);
      const up = pendingUploads.get(data.uploadId);
      if (!up) return sendJson(req, res, 404, { ok: false, error: "Upload expired" });

      const idx =
        Number.isInteger(data.chunkIndex) && data.chunkIndex >= 0
          ? data.chunkIndex
          : 1000000 + up.fallbackIdx++;

      if (Array.isArray(data.items)) {
        const valid = data.items.filter((item) => item && item.id);
        const prev = up.chunks.get(idx);
        if (prev) up.totalItems -= prev.length;
        up.chunks.set(idx, valid);
        up.totalItems += valid.length;
      }
      up.createdAt = Date.now();
      return sendJson(req, res, 200, { ok: true, count: up.totalItems });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/upload/commit") {
    try {
      const data = await readBody(req);
      const up = pendingUploads.get(data.uploadId);
      if (!up) return sendJson(req, res, 404, { ok: false, error: "Upload expired" });
      pendingUploads.delete(data.uploadId);

      const sortedKeys = Array.from(up.chunks.keys()).sort((a, b) => a - b);

      state.clear();
      childrenByParent.clear();
      events = [];
      locks.clear();
      lastSeq = 0;
      epoch += 1;

      for (const k of sortedKeys) {
        const chunkItems = up.chunks.get(k);
        for (const item of chunkItems) setStateItem(item, true);
      }

      const itemsArr = Array.from(state.values());
      const itemsJson = JSON.stringify(itemsArr);
      prewarmSnapshotCache(itemsJson);

      dirty = true;
      dirtySinceBackup = true;

      pushChat({ text: `${up.name} загрузил свою карту (${state.size} об.)`, isSystem: true });
      addHistory(up.name, "загрузил карту", `${state.size} об.`);
      console.log(`[Server] Карта обновлена (${state.size} об., чанков=${sortedKeys.length}, epoch=${epoch})`);

      sendJson(req, res, 200, { ok: true, epoch, lastSeq: 0, count: state.size });
      saveStateToDisk(true, "auto", { itemsJson, itemCount: itemsArr.length, savedAt: new Date().toISOString() }).catch(() => {});
      return;
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  // --- Инкрементальный Push ---
  if (req.method === "POST" && parsedUrl.pathname === "/push") {
    try {
      const data = await readBody(req);
      const clientEpoch = Number(data.epoch) || 0;
      if (clientEpoch !== 0 && clientEpoch !== epoch) {
        return sendJson(req, res, 200, { ok: false, needSnapshot: true, epoch, lastSeq });
      }
      const clientId = data.clientId || "unknown";
      const actor = String(data.name || (peers.get(clientId) && peers.get(clientId).name) || "Dev");
      const incoming = Array.isArray(data.events) ? data.events : [];
      const blocked = [];
      let added = 0, edited = 0, deleted = 0, terrainEdits = 0, sampleName = "";

      for (const ev of incoming) {
        if (!ev || !ev.id) continue;
        if (ev.type === "upsert" && ev.source !== undefined) {
          const lockOwner = locks.get(ev.id);
          if (lockOwner && lockOwner.clientId !== clientId) {
            blocked.push({ id: ev.id, name: ev.name || "Script", owner: lockOwner.name });
            continue;
          }
        }
        lastSeq += 1;
        events.push({ ...ev, seq: lastSeq, clientId });

        const isTerrainEv = ev.className === "TerrainChunk" || String(ev.id).startsWith("TERRAIN:");
        if (ev.type === "upsert") {
          const existed = state.has(ev.id);
          if (isTerrainEv) terrainEdits += 1;
          else {
            if (!sampleName) sampleName = ev.name || ev.className || "";
            if (existed) edited += 1;
            else added += 1;
          }
          setStateItem(ev);
        } else if (ev.type === "delete") {
          const ex = state.get(ev.id);
          if (isTerrainEv) terrainEdits += 1;
          else {
            if (!sampleName && ex) sampleName = ex.name || ex.className || "";
            deleted += 1;
          }
          deleteRecursiveFromState(ev.id);
        }
        dirty = true;
        dirtySinceBackup = true;
      }

      if (terrainEdits > 0 && added === 0 && edited === 0 && deleted === 0) {
        const lastH = history[0];
        if (!lastH || lastH.actor !== actor || lastH.target !== "Terrain") {
          addHistory(actor, "изменил", "Terrain");
        }
      } else if (deleted > 0) {
        addHistory(actor, deleted > 1 ? `удалил (${deleted})` : "удалил", sampleName || "объект");
      } else if (added > 0) {
        addHistory(actor, added > 1 ? `добавил (${added})` : "добавил", sampleName || "объект");
      } else if (edited > 0) {
        const lastH = history[0];
        const target = edited > 1 ? `${sampleName} (+${edited - 1})` : sampleName;
        if (!lastH || lastH.actor !== actor || lastH.target !== target || lastH.action !== "изменил") {
          addHistory(actor, "изменил", target || "объект");
        }
      }

      if (events.length > 4000) events = events.slice(-2500);
      return sendJson(req, res, 200, { ok: true, epoch, lastSeq, blocked });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  // --- Основной Poll ---
  if (req.method === "POST" && parsedUrl.pathname === "/poll") {
    try {
      const data = await readBody(req);
      const clientId = data.clientId || "unknown";
      const clientEpoch = Number(data.epoch) || 0;
      const since = parseInt(data.since || "0", 10);
      const sinceChat = parseInt(data.sinceChat || "0", 10);
      const sinceTodos = parseInt(data.sinceTodos || "0", 10);
      const sinceHistory = parseInt(data.sinceHistory || "0", 10);

      const wasPresent = peers.has(clientId);
      const name = String(data.name || "Dev").slice(0, 24);
      const userId = Number(data.userId) || 0;
      const activeScriptId = typeof data.activeScriptId === "string" && data.activeScriptId.length > 0 ? data.activeScriptId : null;

      releaseLocks(clientId, activeScriptId);
      if (activeScriptId) {
        const curLock = locks.get(activeScriptId);
        if (!curLock || curLock.clientId === clientId) locks.set(activeScriptId, { clientId, name });
      }

      const prevPeer = peers.get(clientId);
      peers.set(clientId, {
        clientId,
        userId,
        name,
        color: Array.isArray(data.color) ? data.color : [0.23, 0.51, 0.96],
        selectedIds: Array.isArray(data.selectedIds) ? data.selectedIds.slice(0, 20) : [],
        cameraCFrame: Array.isArray(data.cameraCFrame) ? data.cameraCFrame : (prevPeer ? prevPeer.cameraCFrame : null),
        activeScriptId,
        activeScriptName: typeof data.activeScriptName === "string" ? data.activeScriptName.slice(0, 32) : "",
        lastSeen: Date.now(),
      });

      if (!wasPresent) {
        const key = userId > 0 ? `uid:${userId}` : `name:${name.toLowerCase()}`;
        const lastLeave = recentPeerLeave.get(key) || 0;
        recentPeerLeave.delete(key);
        console.log(`[Peers] Подключился: ${name}`);
        if (Date.now() - lastLeave > REJOIN_SILENCE_MS) {
          pushChat({ text: `${name} присоединился`, isSystem: true });
        }
      }

      const oldestSeq = events.length > 0 ? events[0].seq : lastSeq;
      const needSnapshot =
        (clientEpoch !== 0 && clientEpoch !== epoch) ||
        since > lastSeq ||
        (since > 0 && events.length > 0 && since < oldestSeq - 1);

      const diff = needSnapshot ? [] : findCoalescedEventsAfter(since, clientId);
      const otherPeers = [];
      for (const [id, peer] of peers.entries()) {
        if (id !== clientId) {
          otherPeers.push({
            clientId: peer.clientId,
            userId: peer.userId,
            name: peer.name,
            color: peer.color,
            selectedIds: peer.selectedIds,
            cameraCFrame: peer.cameraCFrame,
            activeScriptId: peer.activeScriptId,
            activeScriptName: peer.activeScriptName,
            inTest: isPeerInTest(peer),
          });
        }
      }

      const locksObj = {};
      for (const [sid, owner] of locks.entries()) locksObj[sid] = owner;

      return sendJson(req, res, 200, {
        ok: true,
        epoch,
        lastSeq,
        lastChatSeq: chatSeq,
        todosSeq,
        historySeq,
        needSnapshot,
        events: diff,
        peers: otherPeers,
        locks: locksObj,
        chat: chatMessages.filter((m) => m.seq > sinceChat),
        todos: sinceTodos !== todosSeq ? todos : null,
        history: sinceHistory !== historySeq ? history : null,
        teamTestActive,
        testPlayerCount: testPlayers.size,
      });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/disconnect") {
    try {
      const data = await readBody(req);
      if (data.clientId && peers.has(data.clientId)) {
        const peer = peers.get(data.clientId);
        peers.delete(data.clientId);
        releaseLocks(data.clientId, null);
        console.log(`[Peers] Вышел: ${peer.name}`);
        pushChat({ text: `${peer.name} вышел`, isSystem: true });
      }
      return sendJson(req, res, 200, { ok: true });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/chat") {
    try {
      const data = await readBody(req);
      const msg = pushChat({
        clientId: data.clientId || "",
        userId: data.userId || 0,
        name: data.name || "Dev",
        color: data.color,
        text: data.text,
      });
      if (!msg) return sendJson(req, res, 400, { ok: false, error: "Empty" });
      return sendJson(req, res, 200, { ok: true, seq: chatSeq });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  // --- Team Test ---
  if (req.method === "POST" && parsedUrl.pathname === "/test/status") {
    try {
      const data = await readBody(req);
      teamTestActive = Boolean(data.active);
      const name = String(data.name || "Dev").slice(0, 24);
      pushChat({
        text: teamTestActive ? `${name} запустил Team Test — нажмите Play (F5)` : `${name} завершил Team Test`,
        isSystem: true,
      });
      return sendJson(req, res, 200, { ok: true, teamTestActive, testPlayerCount: testPlayers.size });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/test/sync") {
    try {
      const data = await readBody(req);
      const cid = data.clientId || "unknown";
      testPlayers.set(cid, {
        clientId: cid,
        userId: Number(data.userId) || 0,
        name: String(data.name || "Player").slice(0, 24),
        color: Array.isArray(data.color) ? data.color : [0.23, 0.51, 0.96],
        cframe: Array.isArray(data.cframe) ? data.cframe : null,
        moveMag: Number(data.moveMag) || 0,
        state: String(data.state || "Running"),
        lastSeen: Date.now(),
      });
      const others = [];
      for (const [id, tp] of testPlayers.entries()) {
        if (id !== cid) {
          others.push({
            clientId: tp.clientId,
            userId: tp.userId,
            name: tp.name,
            color: tp.color,
            cframe: tp.cframe,
            moveMag: tp.moveMag,
            state: tp.state,
          });
        }
      }
      return sendJson(req, res, 200, { ok: true, players: others });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  if (req.method === "POST" && parsedUrl.pathname === "/test/leave") {
    try {
      const data = await readBody(req);
      if (data.clientId) testPlayers.delete(data.clientId);
      return sendJson(req, res, 200, { ok: true });
    } catch (err) {
      return sendJson(req, res, 400, { ok: false, error: err.message });
    }
  }

  sendJson(req, res, 404, { error: "Not found" });
});

server.keepAliveTimeout = 60000;
server.headersTimeout = 65000;

function gracefulShutdown() {
  console.log("\n[Server] Сохраняю карту перед выходом...");
  try {
    const itemsArr = Array.from(state.values());
    const savedAt = new Date().toISOString();
    const payload = buildStateJsonString(JSON.stringify(itemsArr), itemsArr.length, savedAt, null);
    fs.writeFileSync(STATE_FILE, payload, "utf8");
  } catch (err) {
    console.error("[Storage] Ошибка при выходе:", err.message);
  }
  process.exit(0);
}

process.on("SIGINT", gracefulShutdown);
process.on("SIGTERM", gracefulShutdown);

server.on("error", (err) => {
  if (err.code === "EADDRINUSE") {
    console.error(`[Error] Порт ${PORT} уже занят! Скорее всего, сервер уже запущен в другом окне.`);
    process.exit(1);
  }
  throw err;
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`MiniTeamCreate v1.0 запущен на порту ${PORT}`);
  console.log(`Адрес для хоста: http://127.0.0.1:${PORT}`);
});