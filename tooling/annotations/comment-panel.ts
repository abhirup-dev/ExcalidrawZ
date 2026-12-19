/// <reference lib="dom" />

export type Message = { id: string; text: string; created: number; edited?: number; links: string[] };
export type Thread = { id: string; ids: string[]; messages: Message[]; resolved: boolean; created: number };
type State = {
  threads: Thread[];
  active: string | null;
  composing: boolean;
  targets: { id: string; label: string }[];
  visible: boolean;
  picking: boolean;
  layer: boolean;
};
type Actions = {
  close(): void;
  newThread(): void;
  toggleLayer(): void;
  reattach(id: string): void;
  copy(): void;
  select(id: string | null): void;
  focus(ids: string[]): void;
  pick(): void;
  submit(text: string, links: string[]): boolean;
  edit(messageId: string, text: string, links: string[]): boolean;
  remove(messageId: string): void;
  resolve(id: string): void;
  label(id: string): string;
};
const paths = {
  copy: "M9 9h12v12H9zM5 15H3V3h12v2",
  plus: "M12 5v14M5 12h14",
  close: "M6 6l12 12M6 18L18 6",
  link: "M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-2 2M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l2-2",
  target:
    "M4 9V5a1 1 0 0 1 1-1h4m6 0h4a1 1 0 0 1 1 1v4m0 6v4a1 1 0 0 1-1 1h-4m-6 0H5a1 1 0 0 1-1-1v-4M9 12a3 3 0 1 0 6 0 3 3 0 0 0-6 0",
  check: "M4 12l5 5L20 6",
  reopen: "M3 4v6h6M3 10a9 9 0 1 1 1 7",
  edit: "M4 16L16 4q2-2 4 0t0 4L8 20l-5 1zM14 6l4 4",
  trash: "M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7",
  search: "M3 10a7 7 0 1 0 14 0 7 7 0 0 0-14 0m12 5 6 6",
  down: "M6 9l6 6 6-6",
  right: "M9 6l6 6-6 6",
  comment: "M7 18l-4 3V6q0-3 3-3h12q3 0 3 3v9q0 3-3 3zM8 9h8m-8 4h5",
  eye: "M2 12Q12-4 22 12Q12 28 2 12ZM9 12a3 3 0 1 0 6 0 3 3 0 0 0-6 0",
  hidden: "M3 3l18 18M9 5q7-2 13 7l-3 4M5 8l-3 4q6 9 14 7",
};
function element<K extends keyof HTMLElementTagNameMap>(tag: K, cls = "", text = "") {
  const node = document.createElement(tag);
  node.className = cls;
  node.textContent = text;
  return node;
}
type Icon = keyof typeof paths;
function icon(name: Icon) {
  const node = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  node.setAttribute("viewBox", "0 0 24 24");
  node.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(node.namespaceURI, "path");
  path.setAttribute("d", paths[name]);
  node.append(path);
  return node;
}
function button(title: string, run: () => void, name?: Icon, caption = "", cls = "") {
  const node = element("button", cls, caption);
  node.type = "button";
  node.title = title;
  node.setAttribute("aria-label", title);
  if (name) node.prepend(icon(name));
  node.onclick = run;
  return node;
}

export function createPanel(root: ShadowRoot, actions: Actions) {
  const style = element("style", "", css);
  const panel = element("aside", "comments");
  panel.hidden = true;
  panel.setAttribute("aria-label", "Comments");
  const header = element("div", "row head");
  const toolbar = element("div", "row filters");
  const search = element("input");
  search.placeholder = "Search comments";
  search.type = "search";
  search.setAttribute("aria-label", search.placeholder);
  const field = element("label", "row search");
  field.append(icon("search"), search);
  const filter = element("select");
  filter.setAttribute("aria-label", "Filter comments");
  for (const value of ["Open", "Resolved", "All"]) filter.append(element("option", "", value));
  toolbar.append(field, filter);
  const list = element("div", "list");
  panel.append(header, toolbar, list);
  root.append(style, panel);
  let state: State;
  let editing: Message | null = null;
  let deleting: string | null = null;
  let pickedDraft: string | null = null;
  const drafts = new Map<string, { text: string; links: string[] }>();
  function draftKey() {
    if (editing) return `edit:${editing.id}`;
    return state.composing ? "new" : `reply:${state.active}`;
  }
  function jump(id: string, label = actions.label(id)) {
    return button(`Show ${label}`, () => actions.focus([id]), "target", label, "chip");
  }
  function cancel() {
    if (editing) {
      drafts.delete(draftKey());
      editing = null;
      refresh();
    } else actions.select(null);
  }
  function composer() {
    const key = draftKey();
    const draft = drafts.get(key) ?? { text: editing?.text ?? "", links: [...(editing?.links ?? [])] };
    drafts.set(key, draft);
    const form = element("div", "composer");
    const input = element("textarea");
    input.dataset.key = key;
    input.rows = 2;
    input.placeholder = state.composing ? "Add a comment…" : "Reply…";
    input.setAttribute("aria-label", editing ? "Edit comment" : input.placeholder);
    input.value = draft.text;
    const controls = element("div", "row controls");
    const picking = state.picking && pickedDraft === key;
    const attach = button(
      picking ? "Cancel picking" : "Link a canvas element",
      () => {
        pickedDraft = key;
        actions.pick();
      },
      "link",
      picking ? "Picking…" : "Link",
      picking ? "on" : "",
    );
    controls.append(attach);
    if (editing || state.composing) controls.append(button("Cancel", cancel, undefined, "Cancel"));
    const caption = editing ? "Save" : state.composing ? "Comment" : "Reply";
    function send() {
      const text = input.value.trim();
      if (!text || state.picking || (state.composing && !state.targets.length)) return;
      const message = editing;
      drafts.delete(key);
      editing = null;
      const saved = message ? actions.edit(message.id, text, draft.links) : actions.submit(text, draft.links);
      if (!saved) {
        drafts.set(key, draft);
        editing = message;
        refresh(true);
      }
    }
    const submit = button(`${caption} (⌘ Enter)`, send, undefined, caption, "primary");
    controls.append(submit);
    function sync() {
      draft.text = input.value;
      submit.disabled = !draft.text.trim() || state.picking || (state.composing && !state.targets.length);
      input.style.height = "auto";
      input.style.height = `${Math.max(input.scrollHeight, 50)}px`;
    }
    input.oninput = sync;
    input.onkeydown = (e) => {
      if (e.key === "Enter" && (e.metaKey || e.ctrlKey) && !e.isComposing) {
        e.preventDefault();
        send();
      }
    };
    form.append(input);
    const links = element("div", "row links");
    for (const id of draft.links) {
      const pair = element("div", "row pair");
      pair.append(
        jump(id),
        button(
          `Unlink ${actions.label(id)}`,
          () => {
            draft.links = draft.links.filter((item) => item !== id);
            refresh(true);
          },
          "close",
        ),
      );
      links.append(pair);
    }
    if (links.childElementCount) form.append(links);
    if (picking) form.append(element("div", "hint", "Click an element on the canvas. Esc to cancel."));
    form.append(controls);
    sync();
    return form;
  }
  function messageView(m: Message) {
    if (m.id === editing?.id) return composer();
    const box = element("div", "message");
    const meta = element("div", "row meta");
    const when = new Date(m.created);
    const time = element(
      "span",
      "time",
      when.toLocaleString(undefined, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) +
        (m.edited ? " · edited" : ""),
    );
    time.title = when.toLocaleString();
    meta.append(
      element("strong", "", "You"),
      time,
      button(
        "Edit comment",
        () => {
          editing = m;
          deleting = null;
          refresh(true);
        },
        "edit",
      ),
      button(
        "Delete comment",
        () => {
          deleting = m.id;
          refresh();
        },
        "trash",
      ),
    );
    box.append(meta, element("div", "body", m.text));
    if (m.links.length) {
      const links = element("div", "row links");
      for (const id of m.links) links.append(jump(id));
      box.append(links);
    }
    if (deleting === m.id) {
      const confirm = element("div", "row confirm", "Delete comment?");
      confirm.append(
        button(
          "Cancel",
          () => {
            deleting = null;
            refresh();
          },
          undefined,
          "Cancel",
        ),
        button(
          "Confirm deletion",
          () => {
            deleting = null;
            actions.remove(m.id);
          },
          undefined,
          "Delete",
          "danger",
        ),
      );
      box.append(confirm);
    }
    return box;
  }
  function threadView(t: Thread) {
    const open = t.id === state.active && !state.composing;
    const card = element("article", open ? "expanded" : "");
    const row = element("div", "row subject");
    const label = t.ids.map((id) => actions.label(id)).join(", ") || "Canvas";
    const toggle = () => actions.select(open ? null : t.id);
    const expand = button(label, toggle, open ? "down" : "right", "", "title");
    expand.append(element("span", "", label));
    expand.setAttribute("aria-expanded", String(open));
    row.append(expand);
    if (t.ids.length) row.append(button("Show on canvas", () => actions.focus(t.ids), "target"));
    const status = t.resolved ? "Reopen" : "Resolve";
    row.append(button(status, () => actions.resolve(t.id), t.resolved ? "reopen" : "check", open ? status : ""));
    card.append(row);
    if (open) {
      {
        const links = element("div", "row links");
        for (const id of t.ids) links.append(jump(id));
        links.append(button("Change targets", () => actions.reattach(t.id), "edit", "Change targets"));
        card.append(links);
      }
      for (const m of t.messages) card.append(messageView(m));
      if (!editing && !t.resolved) card.append(composer());
    } else {
      const preview = button("Open thread", toggle, undefined, "", "preview");
      const replies = t.messages.length - 1;
      const info = [
        t.resolved ? "Resolved" : "",
        replies > 0 ? `${replies} ${replies === 1 ? "reply" : "replies"}` : "",
        new Date(t.created).toLocaleDateString(),
      ].filter(Boolean);
      preview.append(element("span", "body", t.messages[0]?.text), element("span", "time", info.join(" · ")));
      card.append(preview);
    }
    return card;
  }
  function matches(t: Thread) {
    if (filter.value !== "All" && t.resolved !== (filter.value === "Resolved")) return false;
    const query = search.value.trim().toLowerCase();
    return (
      !query ||
      [
        ...t.ids.map((id) => actions.label(id)),
        ...t.messages.flatMap((m) => [m.text, ...m.links.map((id) => actions.label(id))]),
      ].some((s) => s.toLowerCase().includes(query))
    );
  }
  function refresh(focus = false, reveal = false) {
    const prev = root.activeElement;
    const old = prev?.tagName === "TEXTAREA" ? (prev as HTMLTextAreaElement) : null;
    const top = list.scrollTop;
    const layer = button(
      state.layer ? "Hide comment pins" : "Show comment pins",
      actions.toggleLayer,
      state.layer ? "eye" : "hidden",
    );
    layer.setAttribute("aria-pressed", String(state.layer));
    header.replaceChildren(
      element("h2", "", "Comments"),
      button("Copy discussion for agent", actions.copy, "copy"),
      layer,
      button("New comment", actions.newThread, "plus", "New", "primary"),
      button("Close comments", actions.close, "close"),
    );
    list.replaceChildren();
    if (state.composing) {
      const card = element("article", "expanded");
      card.append(element("strong", "", "New comment"));
      const targets = element("div", "row links");
      for (const t of state.targets) targets.append(jump(t.id, t.label));
      if (!targets.childElementCount)
        targets.append(element("span", "hint", "Click a shape or drag across several to comment."));
      card.append(targets, composer());
      list.append(card);
    }
    const threads = state.threads.filter(matches).sort((a, b) => b.created - a.created);
    for (const t of threads) list.append(threadView(t));
    if (!list.childElementCount) {
      const blank = element("div", "empty");
      const none = !state.threads.length;
      blank.append(icon("comment"), element("strong", "", none ? "No comments yet" : "No matching comments"));
      if (none) blank.append(element("span", "", "Click a shape or drag across several to comment."));
      else
        blank.append(
          button(
            "Show all comments",
            () => {
              filter.value = "All";
              search.value = "";
              refresh();
            },
            undefined,
            "Show all comments",
            "on",
          ),
        );
      list.append(blank);
    }
    const input = list.querySelector("textarea");
    if (input) {
      input.style.height = "auto";
      input.style.height = `${Math.max(input.scrollHeight, 50)}px`;
      if (focus || old?.dataset.key === input.dataset.key) {
        input.focus({ preventScroll: true });
        if (old && old.dataset.key === input.dataset.key)
          input.setSelectionRange(old.selectionStart, old.selectionEnd);
        else input.setSelectionRange(input.value.length, input.value.length);
      }
    }
    list.scrollTop = top;
    const destination = focus ? input : list.querySelector(".expanded");
    if (focus || reveal) destination?.scrollIntoView?.({ block: "nearest" });
  }
  search.oninput = () => refresh();
  filter.onchange = () => refresh();
  panel.onkeydown = (e) => {
    e.stopPropagation();
    if (e.key !== "Escape" || e.isComposing) return;
    e.preventDefault();
    if (state.picking) actions.pick();
    else if (deleting) {
      deleting = null;
      refresh();
    } else if (editing || state.composing) cancel();
    else if (search.value) {
      search.value = "";
      refresh();
    } else if (state.active) actions.select(null);
    else actions.close();
  };
  for (const type of ["keyup", "keypress", "copy", "cut", "paste", "pointerdown", "mousedown", "wheel", "click"])
    panel.addEventListener(type, (e) => e.stopPropagation());
  function render(next: State) {
    const changed = !state?.visible || state.active !== next.active || state.composing !== next.composing;
    const sent = state?.composing && !next.composing && !drafts.has("new");
    const previous = state?.threads.find((t) => t.id === next.active);
    const targeted =
      next.composing &&
      !!next.targets.length &&
      (changed || !state.targets.length || next.targets.some((t, i) => state.targets[i]?.id !== t.id));
    state = next;
    panel.hidden = !state.visible;
    if (!state.visible) return;
    const active = state.threads.find((t) => t.id === state.active);
    if (changed || (editing && !active?.messages.some((m) => m.id === editing?.id))) {
      editing = null;
      deleting = null;
    }
    if (active && (changed || sent) && !matches(active)) {
      filter.value = active.resolved ? "Resolved" : "Open";
      search.value = "";
    }
    const replied = active && previous && active.messages.length > previous.messages.length;
    refresh(targeted || !!replied, changed);
  }
  return {
    render,
    addLink(id: string) {
      const draft = drafts.get(pickedDraft ?? draftKey());
      if (draft && !draft.links.includes(id)) draft.links.push(id);
      pickedDraft = null;
      refresh(true);
    },
    destroy() {
      panel.remove();
      style.remove();
      drafts.clear();
    },
  };
}
const css = `
.comments{--paper:#fff;--ink:#292936;--muted:#686878;--border:#e5e5ed;--wash:#f5f5fa;--violet:#5b52cf;--tint:#efedff;--ring:#c5bfff;--danger:#c52b36;
position:absolute;right:58px;top:62px;bottom:32px;width:min(352px,calc(100% - 70px));pointer-events:auto;
display:flex;flex-direction:column;color:var(--ink);background:var(--paper);border:1px solid var(--border);border-radius:14px;
box-shadow:0 3px 8px #14132b0c,0 12px 36px #14132b16;font:14px/1.45 system-ui,sans-serif;overflow:hidden;user-select:text}
.comments[hidden]{display:none}
:host(.dark) .comments{color-scheme:dark;--paper:#24242c;--ink:#eeeef5;--muted:#b1b1c2;--border:#3c3c49;--wash:#30303c;--violet:#c1baff;--tint:#3d395b;--ring:#676098;--danger:#ff929b}
.comments,.comments *{box-sizing:border-box;min-width:0}
.comments svg{width:16px;height:16px;stroke:currentColor;stroke-linecap:round;stroke-linejoin:round;stroke-width:1.8;fill:none;flex:none}
.comments .row,.comments button{display:flex;align-items:center;gap:5px}
.comments button,.comments select,.comments input,.comments textarea{font:inherit;color:inherit;background:none;border:none;margin:0;padding:0}
.comments button,.comments select{font-size:13px;border-radius:7px;padding:6px;cursor:pointer;justify-content:center;font-weight:500}
.comments button:hover{background:var(--wash);color:var(--violet)}
.comments button:disabled{opacity:.48;cursor:default}
.comments button:focus-visible,.comments select:focus-visible,.comments .search:focus-within,.comments .composer:focus-within{outline:2px solid var(--ring)}
.comments .primary,.comments .primary:hover{background:#655bdb;color:white;padding:6px 11px}
.comments .primary:hover:not(:disabled){background:#5147be}
.comments .on,.comments .on:hover,.comments .chip,.comments .pair{color:var(--violet);background:var(--tint)}
.comments .danger,.comments .danger:hover{color:var(--danger)}
.comments .head{padding:14px 12px 12px 16px}
.comments h2{font-size:17px;letter-spacing:-.3px;margin:0 auto 0 0}
.comments .filters{padding:0 14px 12px;border-bottom:1px solid var(--border);gap:8px}
.comments .search,.comments select{background:var(--wash);border-radius:8px;padding:7px 9px;height:34px}
.comments .search{flex:1;gap:8px;color:var(--muted)}
.comments input,.comments textarea{outline:none;width:100%;color:var(--ink);font-size:14px}
.comments .list{padding:10px;overflow:auto;overscroll-behavior:contain;scroll-padding:10px}
.comments article{padding:10px;border:1px solid var(--border);border-radius:11px;margin-bottom:8px}
.comments article.expanded{border-color:var(--ring);padding:12px}
.comments .title{flex:1;justify-content:start;font-weight:600;padding-left:0}
.comments .title span,.comments .chip{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.comments .preview{display:grid;width:100%;text-align:left;justify-content:stretch;font-size:14px;font-weight:400}
.comments .preview .body{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}
.comments .time,.comments .hint{font-size:12px;color:var(--muted);margin-right:auto}
.comments .message{padding:10px 0 4px;border-top:1px solid var(--border);margin-top:9px}
.comments .meta{font-size:13px;gap:3px;margin-bottom:4px}
.comments .meta strong{margin-right:4px}
.comments .body{white-space:pre-wrap;overflow-wrap:anywhere}
.comments .links{flex-wrap:wrap;margin:8px 0}
.comments .chip{display:block;max-width:100%;font-size:12px;padding:4px 8px}
.comments .chip svg{vertical-align:middle;margin-right:5px;width:14px}
.comments .pair{border-radius:7px;max-width:100%;gap:0}
.comments .pair button:last-child{flex:none}
.comments .composer{border:1px solid var(--border);border-radius:10px;padding:10px;margin-top:12px}
.comments textarea{resize:none;display:block;max-height:150px}
.comments .controls,.comments .confirm{margin-top:8px;font-size:12px;justify-content:flex-end;flex-wrap:wrap}
.comments .controls button:first-child{margin-right:auto}
.comments .empty{display:grid;justify-items:center;gap:10px;text-align:center;padding:54px 30px;color:var(--muted)}
.comments .empty strong{color:var(--ink);font-size:15px}
.comments .empty svg{width:48px;height:48px;padding:12px;background:var(--tint);color:var(--violet);border-radius:16px}
`;
