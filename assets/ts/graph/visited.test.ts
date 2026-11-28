// @vitest-environment jsdom
import { beforeEach, describe, expect, it } from "vitest";
import { RETENTION_MS } from "./cache";
import { loadVisited, purgeVisited, saveVisited, visitedKey } from "./visited";

const thread = { platform: "hacker_news", id: "1", fetchedAt: "2026-11-28T12:00:00Z" };
const now = Date.parse("2026-11-28T13:00:00Z");

describe("visited marks", () => {
  beforeEach(() => localStorage.clear());

  it("round-trips the opened circles for a thread", () => {
    saveVisited(thread, new Set(["idea:2", "folded:unconnected"]), localStorage, now);
    expect(loadVisited(thread, localStorage, now)).toEqual(new Set(["idea:2", "folded:unconnected"]));
  });

  it("starts empty for a refreshed run, whose idea IDs mean different ideas", () => {
    saveVisited(thread, new Set(["idea:2"]), localStorage, now);
    expect(loadVisited({ ...thread, fetchedAt: "2026-11-28T14:00:00Z" }, localStorage, now).size).toBe(0);
  });

  it("forgets marks after the cache's retention week", () => {
    saveVisited(thread, new Set(["idea:2"]), localStorage, now);
    expect(loadVisited(thread, localStorage, now + RETENTION_MS + 1).size).toBe(0);
    expect(purgeVisited(localStorage, now + RETENTION_MS + 1)).toBe(1);
    expect(localStorage.getItem(visitedKey("hacker_news", "1"))).toBeNull();
  });

  it("ignores unreadable data and missing storage", () => {
    localStorage.setItem(visitedKey("hacker_news", "1"), "{not json");
    expect(loadVisited(thread, localStorage, now).size).toBe(0);
    expect(loadVisited(thread, null, now).size).toBe(0);
    expect(() => saveVisited(thread, new Set(["idea:1"]), null, now)).not.toThrow();
  });

  it("purging leaves other keys alone", () => {
    localStorage.setItem("phx:theme", "dark");
    saveVisited(thread, new Set(["idea:2"]), localStorage, now);
    expect(purgeVisited(localStorage, now)).toBe(0);
    expect(localStorage.getItem("phx:theme")).toBe("dark");
  });
});
