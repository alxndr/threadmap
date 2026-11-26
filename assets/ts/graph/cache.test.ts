import { describe, expect, it } from "vitest";
import { cacheKey, loadResult, saveResult } from "./cache";
import type { GraphPayload } from "./types";

class MemoryStorage {
  data = new Map<string, string>();
  get length() { return this.data.size; }
  clear() { this.data.clear(); }
  getItem(key: string) { return this.data.get(key) ?? null; }
  key(index: number) { return [...this.data.keys()][index] ?? null; }
  removeItem(key: string) { this.data.delete(key); }
  setItem(key: string, value: string) { this.data.set(key, value); }
}

class FullStorage extends MemoryStorage {
  setItem(): void { throw new Error("QuotaExceededError"); }
}

const payload = (final: boolean): GraphPayload => ({
  thread: { id: "8863", platform: "hacker_news", title: "T", url: "u", fetchedAt: "2026-11-26T12:00:00Z",
            totalComments: 1, omitted: 0, failed: 0 },
  ideas: [], edges: [], folded: [], final,
});

describe("browser cache", () => {
  it("stores the final payload under threadmap:v1:<platform>:<thread id>", () => {
    const storage = new MemoryStorage();
    expect(saveResult(payload(true), storage)).toBe(true);
    expect(cacheKey("hacker_news", "8863")).toBe("threadmap:v1:hacker_news:8863");
    expect(loadResult("threadmap:v1:hacker_news:8863", storage)?.fetchedAt).toBe("2026-11-26T12:00:00Z");
  });

  it("never stores a partial payload", () => {
    const storage = new MemoryStorage();
    expect(saveResult(payload(false), storage)).toBe(false);
    expect(storage.length).toBe(0);
  });

  it("survives unavailable or full storage", () => {
    expect(saveResult(payload(true), undefined)).toBe(false);
    expect(saveResult(payload(true), new FullStorage())).toBe(false);
    expect(loadResult("missing", undefined)).toBeNull();
  });

  it("ignores corrupt entries", () => {
    const storage = new MemoryStorage();
    storage.setItem("k", "{not json");
    expect(loadResult("k", storage)).toBeNull();
  });
});
