// Finished results are cached in the browser, not on the server (PRD; ADR 0002).
// Storage can be unavailable (private browsing, quota), so every access is guarded.

import type { GraphPayload } from "./types";

export const cacheKey = (platform: string, threadId: string) => `threadmap:v1:${platform}:${threadId}`;

export interface CachedResult {
  payload: GraphPayload;
  fetchedAt: string;
}

export function saveResult(payload: GraphPayload, storage: Storage | undefined = safeStorage()): boolean {
  if (!storage || !payload.final) return false;
  try {
    const entry: CachedResult = { payload, fetchedAt: payload.thread.fetchedAt };
    storage.setItem(cacheKey(payload.thread.platform, payload.thread.id), JSON.stringify(entry));
    return true;
  } catch {
    return false;
  }
}

export function loadResult(key: string, storage: Storage | undefined = safeStorage()): CachedResult | null {
  if (!storage) return null;
  try {
    const raw = storage.getItem(key);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as CachedResult;
    return parsed && parsed.payload && parsed.payload.final ? parsed : null;
  } catch {
    return null;
  }
}

function safeStorage(): Storage | undefined {
  try {
    return typeof window === "undefined" ? undefined : window.localStorage;
  } catch {
    return undefined;
  }
}
