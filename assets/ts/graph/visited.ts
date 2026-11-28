// Which circles a reader has opened, so the graph can mark them like visited
// links. Kept per thread in localStorage, for the same week as cached results
// (cache.ts). Idea IDs belong to one analysis run, so a saved set applies only
// while the thread's fetchedAt matches; a refreshed run starts unvisited.
// Storage can be unavailable, so every access fails soft.

import { RETENTION_MS } from "./cache";

export const visitedKey = (platform: string, threadId: string) => `threadmap:visited:${platform}:${threadId}`;

interface Saved {
  fetchedAt: string;
  savedAt: number;
  nodeIds: string[];
}

interface ThreadRef {
  platform: string;
  id: string;
  fetchedAt: string;
}

/** Node IDs opened in this run of the thread; empty when none or unreadable. */
export function loadVisited(
  thread: ThreadRef,
  storage: Storage | null = browserStorage(),
  now: number = Date.now(),
): Set<string> {
  const saved = read(storage, visitedKey(thread.platform, thread.id));
  if (!saved || saved.fetchedAt !== thread.fetchedAt || now - saved.savedAt > RETENTION_MS) return new Set();
  return new Set(saved.nodeIds);
}

export function saveVisited(
  thread: ThreadRef,
  nodeIds: Set<string>,
  storage: Storage | null = browserStorage(),
  now: number = Date.now(),
) {
  const saved: Saved = { fetchedAt: thread.fetchedAt, savedAt: now, nodeIds: [...nodeIds].sort() };
  try {
    storage?.setItem(visitedKey(thread.platform, thread.id), JSON.stringify(saved));
  } catch {
    // storage full or blocked: the marks last until the page is closed
  }
}

/** Deletes visited marks saved more than a week ago; returns how many. */
export function purgeVisited(storage: Storage | null = browserStorage(), now: number = Date.now()): number {
  if (!storage) return 0;
  try {
    const stale: string[] = [];
    for (let i = 0; i < storage.length; i++) {
      const key = storage.key(i);
      if (!key?.startsWith("threadmap:visited:")) continue;
      const saved = read(storage, key);
      if (!saved || now - saved.savedAt > RETENTION_MS) stale.push(key);
    }
    stale.forEach((key) => storage.removeItem(key));
    return stale.length;
  } catch {
    return 0;
  }
}

function read(storage: Storage | null, key: string): Saved | null {
  try {
    const raw = storage?.getItem(key);
    if (!raw) return null;
    const saved = JSON.parse(raw);
    const valid =
      typeof saved?.fetchedAt === "string" &&
      typeof saved.savedAt === "number" &&
      Array.isArray(saved.nodeIds) &&
      saved.nodeIds.every((id: unknown) => typeof id === "string");
    return valid ? saved : null;
  } catch {
    return null;
  }
}

function browserStorage(): Storage | null {
  try {
    return window.localStorage ?? null;
  } catch {
    return null;
  }
}
