// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import type { FoldedPanel, IdeaPanel } from "./panels";
import { closePopup, showPopup } from "./popup";

const idea: IdeaPanel = {
  kind: "idea",
  title: "Remote work hurts mentoring.",
  countsLine: "2 people across 3 comments",
  repliesToDeleted: null,
  keyPoints: [{ text: "<img src=x onerror=alert(1)> Juniors stall.", author: "alice", permalink: "https://hn/c1" }],
  keyPointsNote: null,
  connections: [{ ideaId: 2, idea: "Docs fix it.", summary: "rebutted this idea (4 replies)" }],
  membersTitle: "The comment",
  members: [{ author: "mallory", time: "", permalink: "javascript:alert(1)", text: "<script>alert(1)</script>" }],
};

afterEach(() => {
  closePopup();
  document.body.innerHTML = "";
});

const host = () => {
  const el = document.createElement("div");
  document.body.appendChild(el);
  return el;
};

describe("popup", () => {
  it("is a labelled modal dialog showing the panel's text", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    const dialog = document.querySelector("[role=dialog]")!;
    expect(dialog.getAttribute("aria-modal")).toBe("true");
    expect(document.getElementById(dialog.getAttribute("aria-labelledby")!)!.textContent).toBe("Remote work hurts mentoring.");
    expect(dialog.textContent).toContain("Docs fix it.");
    expect(dialog.textContent).toContain("rebutted this idea (4 replies)");
  });

  it("shows comment text as text, never as markup", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    expect(document.querySelector("img")).toBeNull();
    expect(document.querySelector("script")).toBeNull();
    expect(document.querySelector("[role=dialog]")!.textContent).toContain("<script>alert(1)</script>");
  });

  it("only links to http(s) addresses", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    const hrefs = [...document.querySelectorAll("a")].map((a) => a.getAttribute("href"));
    expect(hrefs).toContain("https://hn/c1");
    expect(hrefs.some((href) => href?.startsWith("javascript:"))).toBe(false);
  });

  it("closes with the close button, Escape, or a click on the backdrop", () => {
    for (const close of [
      () => (document.querySelector("button[aria-label=Close]") as HTMLButtonElement).click(),
      () => document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" })),
      () => (document.querySelector("[data-backdrop]") as HTMLElement).click(),
    ]) {
      showPopup(host(), idea, { onOpenIdea: () => {} });
      expect(document.querySelector("[role=dialog]")).not.toBeNull();
      close();
      expect(document.querySelector("[role=dialog]")).toBeNull();
    }
  });

  it("opening another popup replaces the first", () => {
    const el = host();
    showPopup(el, idea, { onOpenIdea: () => {} });
    showPopup(el, { ...idea, title: "Second" }, { onOpenIdea: () => {} });
    expect(document.querySelectorAll("[role=dialog]")).toHaveLength(1);
    expect(document.querySelector("[role=dialog]")!.textContent).toContain("Second");
  });

  it("long connection lists show the first five, and the rest on request", () => {
    const many = {
      ...idea,
      connections: Array.from({ length: 8 }, (_, i) => ({ ideaId: 10 + i, idea: `Idea ${i}`, summary: "extended this idea (1 reply)" })),
    };
    showPopup(host(), many, { onOpenIdea: () => {} });
    const visible = () => [...document.querySelectorAll("[role=dialog] li")].filter((li) => !(li as HTMLElement).hidden && li.querySelector("[data-idea-id]"));
    expect(visible()).toHaveLength(5);
    (document.querySelector("[data-show-all]") as HTMLButtonElement).click();
    expect(visible()).toHaveLength(8);
    expect(document.querySelector("[data-show-all]")).toBeNull();
  });

  it("short connection lists have no Show all button", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    expect(document.querySelector("[data-show-all]")).toBeNull();
  });

  it("keeps the close button in a bar outside the part that scrolls", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    const close = document.querySelector("button[aria-label=Close]")!;
    const scroller = document.querySelector("[role=dialog] .overflow-y-auto")!;
    expect(scroller.contains(close)).toBe(false);
    expect(scroller.textContent).toContain("Key points");
  });

  it("sizes the sheet to the visible viewport, not the toolbar-less one", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    expect(document.querySelector("[role=dialog]")!.className).toContain("max-h-[85dvh]");
  });

  it("stops the page scrolling while open, and lets it scroll again once closed", () => {
    showPopup(host(), idea, { onOpenIdea: () => {} });
    expect(document.documentElement.classList.contains("overflow-hidden")).toBe(true);
    closePopup();
    expect(document.documentElement.classList.contains("overflow-hidden")).toBe(false);
  });

  it("a connection's idea opens its own popup", () => {
    const onOpenIdea = vi.fn();
    showPopup(host(), idea, { onOpenIdea });
    (document.querySelector("[data-idea-id='2']") as HTMLButtonElement).click();
    expect(onOpenIdea).toHaveBeenCalledWith(2);
  });

  it("a folded group's ideas open their own popup", () => {
    const folded: FoldedPanel = {
      kind: "folded",
      title: "Unconnected ideas",
      countsLine: "1 person across 1 comment",
      ideas: [{ id: 3, label: "Offices cost too much.", counts: "1 / 1" }],
    };
    const onOpenIdea = vi.fn();
    showPopup(host(), folded, { onOpenIdea });
    (document.querySelector("[data-idea-id='3']") as HTMLButtonElement).click();
    expect(onOpenIdea).toHaveBeenCalledWith(3);
  });
});
