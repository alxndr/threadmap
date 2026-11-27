// Finished results are cached in the browser, not on the server (PRD; ADR 0002,
// ADR 0009). The final payload carries every member comment's text for the
// popups, which can pass localStorage's usual 5 MB cap on big threads, so it
// lives in IndexedDB. Storage can be unavailable (private browsing, quota,
// blocked), so every access fails soft: no cache, not an error.

import type { GraphPayload } from "./types";

export const cacheKey = (platform: string, threadId: string) => `threadmap:v2:${platform}:${threadId}`;

export interface CachedResult {
  payload: GraphPayload;
  fetchedAt: string;
}

export interface ResultStore {
  get(key: string): Promise<CachedResult | undefined>;
  put(key: string, value: CachedResult): Promise<void>;
}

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
  };
}

let defaultStore: ResultStore | null | undefined;
const browserStore = () => (defaultStore === undefined ? (defaultStore = safe(() => indexedDbStore())) : defaultStore);

/** Saves a finished result; only final payloads with popup data are kept. */
export async function saveResult(payload: GraphPayload, store: ResultStore | null = browserStore()): Promise<boolean> {
  if (!store || !payload.final || !payload.details) return false;
  try {
    await store.put(cacheKey(payload.thread.platform, payload.thread.id), { payload, fetchedAt: payload.thread.fetchedAt });
    return true;
  } catch {
    return false;
  }
}

export async function loadResult(
  platform: string,
  threadId: string,
  store: ResultStore | null = browserStore(),
): Promise<CachedResult | null> {
  if (!store) return null;
  try {
    const cached = await store.get(cacheKey(platform, threadId));
    return cached?.payload?.final && cached.payload.details ? cached : null;
  } catch {
    return null;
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
