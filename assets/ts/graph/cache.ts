// Finished results are cached in the browser, not on the server (PRD; ADR 0002,
// ADR 0009). The final payload carries every member comment's text for the
// popups, which can pass localStorage's usual 5 MB cap on big threads, so it
// lives in IndexedDB. Storage can be unavailable (private browsing, quota,
// blocked), so every access fails soft: no cache, not an error.

import type { GraphPayload } from "./types";

export const cacheKey = (platform: string, threadId: string) => `threadmap:v2:${platform}:${threadId}`;

// Comment text is deleted from the browser one week after it was saved
// (product decision, 2026-11-27; PRD: retention).
export const RETENTION_MS = 7 * 24 * 60 * 60 * 1000;

export interface CachedResult {
  payload: GraphPayload;
  fetchedAt: string;
  savedAt?: number; // ms since epoch; missing on results saved before retention existed
}

export interface ResultStore {
  get(key: string): Promise<CachedResult | undefined>;
  put(key: string, value: CachedResult): Promise<void>;
  delete(key: string): Promise<void>;
  entries(): Promise<[string, CachedResult][]>;
}

const expired = (cached: CachedResult, now: number) => cached.savedAt === undefined || now - cached.savedAt > RETENTION_MS;

const DB_NAME = "threadmap";
const STORE = "results";

/** An IndexedDB-backed store, or null when IndexedDB is unavailable. */
export function indexedDbStore(factory: IDBFactory | undefined = globalThis.indexedDB): ResultStore | null {
  if (!factory) return null;

  const open = () =>
    new Promise<IDBDatabase>((resolve, reject) => {
      const request = factory.open(DB_NAME, 1);
      request.onupgradeneeded = () => request.result.createObjectStore(STORE);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });

  const run = <T>(mode: IDBTransactionMode, action: (store: IDBObjectStore) => IDBRequest<T>) =>
    open().then(
      (db) =>
        new Promise<T>((resolve, reject) => {
          const transaction = db.transaction(STORE, mode);
          const request = action(transaction.objectStore(STORE));
          transaction.oncomplete = () => {
            db.close();
            resolve(request.result);
          };
          transaction.onerror = transaction.onabort = () => {
            db.close();
            reject(transaction.error ?? request.error);
          };
        }),
    );

  return {
    get: (key) => run("readonly", (store) => store.get(key) as IDBRequest<CachedResult | undefined>),
    put: (key, value) => run("readwrite", (store) => store.put(value, key)).then(() => undefined),
    delete: (key) => run("readwrite", (store) => store.delete(key)).then(() => undefined),
    entries: async () => {
      const keys = (await run("readonly", (store) => store.getAllKeys())) as string[];
      const values = (await run("readonly", (store) => store.getAll())) as CachedResult[];
      return keys.map((key, i) => [key, values[i]] as [string, CachedResult]);
    },
  };
}

let defaultStore: ResultStore | null | undefined;
const browserStore = () => (defaultStore === undefined ? (defaultStore = safe(() => indexedDbStore())) : defaultStore);

/** Saves a finished result; only final payloads with popup data are kept. */
export async function saveResult(
  payload: GraphPayload,
  store: ResultStore | null = browserStore(),
  now: number = Date.now(),
): Promise<boolean> {
  if (!store || !payload.final || !payload.details) return false;
  try {
    await store.put(cacheKey(payload.thread.platform, payload.thread.id), {
      payload,
      fetchedAt: payload.thread.fetchedAt,
      savedAt: now,
    });
    return true;
  } catch {
    return false;
  }
}

/** A saved result less than a week old; an older one is deleted, not returned. */
export async function loadResult(
  platform: string,
  threadId: string,
  store: ResultStore | null = browserStore(),
  now: number = Date.now(),
): Promise<CachedResult | null> {
  if (!store) return null;
  const key = cacheKey(platform, threadId);
  try {
    const cached = await store.get(key);
    if (!cached) return null;
    if (expired(cached, now)) {
      await store.delete(key);
      return null;
    }
    return cached.payload?.final && cached.payload.details ? cached : null;
  } catch {
    return null;
  }
}

/** Deletes every saved result older than a week; returns how many. */
export async function purgeExpired(store: ResultStore | null = browserStore(), now: number = Date.now()): Promise<number> {
  if (!store) return 0;
  try {
    const stale = (await store.entries()).filter(([, cached]) => expired(cached, now)).map(([key]) => key);
    for (const key of stale) await store.delete(key);
    return stale.length;
  } catch {
    return 0;
  }
}

/** Removes results cached by the previous version (localStorage, no comments). */
export function clearLegacy(storage: Storage | null = safe(() => window.localStorage)) {
  if (!storage) return;
  try {
    const stale: string[] = [];
    for (let i = 0; i < storage.length; i++) {
      const key = storage.key(i);
      if (key?.startsWith("threadmap:v1:")) stale.push(key);
    }
    stale.forEach((key) => storage.removeItem(key));
  } catch {
    // storage blocked: nothing to clean
  }
}

function safe<T>(read: () => T): T | null {
  try {
    return read() ?? null;
  } catch {
    return null;
  }
}
