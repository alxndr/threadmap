import { IDBFactory } from "fake-indexeddb";
import { describe, expect, it } from "vitest";
import { cacheKey, clearLegacy, indexedDbStore, loadResult, saveResult, type ResultStore } from "./cache";
import type { GraphPayload } from "./types";

const payload = (overrides: Partial<GraphPayload> = {}): GraphPayload => ({
  thread: { id: "8863", platform: "hacker_news", title: "T", url: "u", fetchedAt: "2026-11-26T12:00:00Z",
            totalComments: 1, omitted: 0, failed: 0 },
  ideas: [], edges: [], folded: [], final: true,
  details: { comments: { c1: { author: "a", createdAt: null, permalink: "https://hn/c1", text: "words" } }, ideas: {}, replyPairs: {} },
  ...overrides,
});

const freshStore = () => indexedDbStore(new IDBFactory())!;

describe("browser cache (IndexedDB)", () => {
  it("stores the final payload, comments included, under threadmap:v2:<platform>:<thread id>", async () => {
    const store = freshStore();
    expect(cacheKey("hacker_news", "8863")).toBe("threadmap:v2:hacker_news:8863");
    expect(await saveResult(payload(), store)).toBe(true);

    const loaded = await loadResult("hacker_news", "8863", store);
    expect(loaded?.fetchedAt).toBe("2026-11-26T12:00:00Z");
    expect(loaded?.payload.details?.comments.c1.text).toBe("words");
  });

  it("never stores a partial payload or one without popup data", async () => {
    const store = freshStore();
    expect(await saveResult(payload({ final: false }), store)).toBe(false);
    expect(await saveResult(payload({ details: undefined }), store)).toBe(false);
    expect(await loadResult("hacker_news", "8863", store)).toBeNull();
  });

  it("holds a large thread that would not fit in localStorage", async () => {
    const store = freshStore();
    const comments: Record<string, { author: string; createdAt: null; permalink: string; text: string }> = {};
    for (let i = 0; i < 10_000; i++) comments[`c${i}`] = { author: "a", createdAt: null, permalink: "https://hn/x", text: "x".repeat(600) };
    expect(await saveResult(payload({ details: { comments, ideas: {}, replyPairs: {} } }), store)).toBe(true);
    expect(Object.keys((await loadResult("hacker_news", "8863", store))!.payload.details!.comments)).toHaveLength(10_000);
  });

  it("survives unavailable or failing storage", async () => {
    expect(indexedDbStore(undefined)).toBeNull();
    expect(await saveResult(payload(), null)).toBe(false);
    expect(await loadResult("hacker_news", "8863", null)).toBeNull();

    const broken: ResultStore = {
      get: () => Promise.reject(new Error("blocked")),
      put: () => Promise.reject(new Error("quota")),
    };
    expect(await saveResult(payload(), broken)).toBe(false);
    expect(await loadResult("hacker_news", "8863", broken)).toBeNull();
  });

  it("clears results cached by the previous version, which held no comments", () => {
    const data = new Map([["threadmap:v1:hacker_news:1", "{}"], ["other", "keep"]]);
    const storage = {
      get length() { return data.size; },
      key: (i: number) => [...data.keys()][i] ?? null,
      removeItem: (k: string) => void data.delete(k),
    } as unknown as Storage;
    clearLegacy(storage);
    expect([...data.keys()]).toEqual(["other"]);
  });
});
