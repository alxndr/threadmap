// Puts a panel (panels.ts) on screen as a modal popup: a bottom sheet on phones,
// a centred card on larger screens. Every string from comments is set with
// textContent, never as HTML, and links are made only from http(s) addresses,
// so a comment's own markup can only ever show as text.

import type { EdgePanel, FoldedPanel, IdeaPanel, Panel } from "./panels";

interface Handlers {
  onOpenIdea: (ideaId: number) => void;
}

let current: { root: HTMLElement; onKey: (event: KeyboardEvent) => void } | null = null;
// Class that stops the page scrolling behind an open popup (see showPopup).
const SCROLL_LOCK = "overflow-hidden";
// Connections listed before "Show all"; the busiest come first (panels.ts).
const SHOWN_CONNECTIONS = 5;
let titleCounter = 0;

export function closePopup() {
  if (!current) return;
  document.removeEventListener("keydown", current.onKey);
  document.documentElement.classList.remove(SCROLL_LOCK);
  current.root.remove();
  current = null;
}

export function showPopup(host: HTMLElement, panel: Panel, handlers: Handlers) {
  closePopup();

  const titleId = `popup-title-${++titleCounter}`;
  // Sized to the visible viewport (dvh), not 100vh: on phones vh is the height
  // with the browser's toolbars hidden, so a vh-sized sheet runs under the
  // address bar while the toolbars show, taking the close button with it.
  // (A vh fallback class would win: Tailwind emits vh rules after dvh ones.)
  const root = el("div", "fixed inset-x-0 top-0 z-50 flex h-dvh items-end justify-center sm:items-center sm:p-6");
  const backdrop = el("div", "absolute inset-0 bg-black/50");
  backdrop.dataset.backdrop = "";
  backdrop.setAttribute("aria-hidden", "true");
  backdrop.addEventListener("click", closePopup);

  const dialog = el(
    "div",
    "relative flex w-full max-h-[85dvh] flex-col rounded-t-box bg-base-100 shadow-xl sm:max-w-xl sm:rounded-box",
  );
  dialog.setAttribute("role", "dialog");
  dialog.setAttribute("aria-modal", "true");
  dialog.setAttribute("aria-labelledby", titleId);

  // The bar sits outside the scrolling body, so it stays at the top of the
  // sheet and closing is always one tap away on a phone; the handle marks it
  // as a sheet.
  const bar = el("div", "relative flex h-11 shrink-0 items-center justify-center px-3");
  bar.append(el("span", "h-1 w-10 rounded-full bg-base-content/20 sm:invisible"));
  const close = el("button", "btn btn-sm btn-circle btn-ghost absolute right-2 top-1.5", "✕");
  close.setAttribute("type", "button");
  close.setAttribute("aria-label", "Close");
  close.addEventListener("click", closePopup);
  bar.append(close);

  const body = el("div", "min-h-0 flex-1 space-y-4 overflow-y-auto overscroll-contain px-5 pb-5 pt-1 text-sm");
  if (panel.kind === "idea") renderIdea(body, panel, titleId, handlers);
  else if (panel.kind === "edge") renderEdge(body, panel, titleId);
  else renderFolded(body, panel, titleId, handlers);

  dialog.append(bar, body);
  root.append(backdrop, dialog);
  host.appendChild(root);
  // Dragging on the sheet must scroll the sheet, never the page under it:
  // a page scroll moves the browser's toolbars and the sheet with them.
  document.documentElement.classList.add(SCROLL_LOCK);

  const onKey = (event: KeyboardEvent) => {
    if (event.key === "Escape") closePopup();
  };
  document.addEventListener("keydown", onKey);
  current = { root, onKey };
  close.focus();
}

function renderIdea(body: HTMLElement, panel: IdeaPanel, titleId: string, handlers: Handlers) {
  const header = el("div");
  header.append(title(panel.title, titleId), el("p", "text-base-content/70", panel.countsLine));
  if (panel.repliesToDeleted) header.append(el("p", "text-base-content/70", panel.repliesToDeleted));
  body.append(header);

  // Key points stand in for a written summary: verbatim sentences Jev judged
  // to make this idea's point, each linked to its comment (ADR 0007).
  const keyPoints = section("Key points, in commenters' own words");
  if (panel.keyPointsNote) keyPoints.append(el("p", "text-base-content/60", panel.keyPointsNote));
  const list = el("ul", "space-y-2");
  for (const point of panel.keyPoints) {
    const item = el("li", "border-l-2 border-base-300 pl-2", `“${point.text}” `);
    item.append(link(point.author, point.permalink, "link text-base-content/70"));
    list.append(item);
  }
  keyPoints.append(list);
  body.append(keyPoints);

  if (panel.connections.length > 0) {
    const connections = section(`Connections (${panel.connections.length})`);
    const list = el("ul", "divide-y divide-base-300");
    panel.connections.forEach((connection, index) => {
      const item = el("li", "py-2");
      item.append(ideaButton(connection.ideaId, connection.idea, "block font-medium", handlers), el("span", "text-base-content/70", connection.summary));
      // Long lists start with the busiest few; the rest are one tap away.
      if (index >= SHOWN_CONNECTIONS) item.hidden = true;
      list.append(item);
    });
    connections.append(list);
    if (panel.connections.length > SHOWN_CONNECTIONS) {
      const more = el("button", "btn btn-sm btn-ghost w-full", `Show all ${panel.connections.length} connections`);
      more.setAttribute("type", "button");
      more.dataset.showAll = "";
      more.addEventListener("click", () => {
        list.querySelectorAll("li").forEach((item) => (item.hidden = false));
        more.remove();
      });
      connections.append(more);
    }
    body.append(connections);
  }

  if (panel.members.length > 0) {
    const details = el("details");
    details.append(el("summary", "cursor-pointer font-semibold", panel.membersTitle));
    const members = el("ul", "mt-2 space-y-2");
    for (const member of panel.members) {
      const item = el("li");
      item.append(link(member.author, member.permalink, "link"));
      if (member.time) item.append(" ", el("span", "text-base-content/60", member.time));
      item.append(el("p", "line-clamp-3 text-base-content/80", member.text));
      members.append(item);
    }
    details.append(members);
    body.append(details);
  }
}

function renderEdge(body: HTMLElement, panel: EdgePanel, titleId: string) {
  body.append(title(panel.title, titleId));
  for (const direction of panel.directions) {
    const block = el("div", "space-y-2");
    block.append(el("h3", "font-semibold leading-snug", direction.heading), el("p", "", direction.breakdown));
    if (direction.pairs.length > 0) {
      const pairs = el("ul", "space-y-1");
      for (const pair of direction.pairs) {
        const item = el("li");
        item.append(link(pair.reply.author, pair.reply.permalink, "link"), " replying to ", link(pair.parent.author, pair.parent.permalink, "link"));
        pairs.append(item);
      }
      block.append(pairs);
    }
    body.append(block);
  }
}

function renderFolded(body: HTMLElement, panel: FoldedPanel, titleId: string, handlers: Handlers) {
  body.append(title(panel.title, titleId), el("p", "text-base-content/70", panel.countsLine));
  const list = el("ul", "space-y-1");
  for (const idea of panel.ideas) {
    const item = el("li");
    item.append(ideaButton(idea.id, idea.label, "", handlers), " ", el("span", "text-base-content/60", idea.counts));
    list.append(item);
  }
  body.append(list);
}

// A label that opens that idea's popup in place of this one.
function ideaButton(ideaId: number, label: string, className: string, handlers: Handlers) {
  const button = el("button", `link link-hover text-left ${className}`.trim(), label);
  button.setAttribute("type", "button");
  button.dataset.ideaId = String(ideaId);
  button.addEventListener("click", () => handlers.onOpenIdea(ideaId));
  return button;
}

function title(text: string, id: string) {
  const heading = el("h2", "text-lg font-semibold leading-snug", text);
  heading.id = id;
  return heading;
}

function section(heading: string) {
  const block = el("div", "space-y-1");
  block.append(el("h3", "font-semibold", heading));
  return block;
}

function link(text: string, href: string, className: string): HTMLElement {
  if (!/^https?:\/\//i.test(href)) return el("span", "", text);
  const anchor = el("a", className, text) as HTMLAnchorElement;
  anchor.href = href;
  anchor.target = "_blank";
  anchor.rel = "noopener";
  return anchor;
}

function el(tag: string, className = "", text?: string): HTMLElement {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}
