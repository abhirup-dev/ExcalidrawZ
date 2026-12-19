import { createPanel, type Thread } from "./comment-panel";
import { bounds, box, targets, readReview, type Review, type Shape, type Point } from "./model";
type View = {
  scrollX: number;
  scrollY: number;
  zoom: { value: number };
  offsetLeft: number;
  offsetTop: number;
  width: number;
  height: number;
  theme: string;
  selectedElementIds: Record<string, boolean>;
};
type Editor = {
  getAppState(): View;
  getSceneElements(): Shape[];
  onChange(fn: () => void): () => void;
  updateScene(change: { appState: Partial<View>; captureUpdate: "NEVER" }): void;
};
declare global {
  interface Window {
    excalidrawZHelper: { _api: Editor };
    agentComments?: { file: string; toggle(): void; stop(): void };
    toggleAgentComments: (file: string) => void;
  }
}
const uid = () => crypto.randomUUID();
function mount(file: string, api: Editor) {
  const key = "agentboards:review:v1:" + file;
  const host = document.createElement("div");
  host.style.cssText = "position:fixed;inset:0;pointer-events:none;z-index:9999;overflow:hidden";
  document.body.append(host);
  const root = host.attachShadow({ mode: "open" });
  const style = document.createElement("style");
  style.textContent = `
 .ab-stage,.ab-marks{position:absolute;inset:0;overflow:hidden;touch-action:none}
 .ab-marks{pointer-events:none}
 .ab-outline{position:absolute;box-sizing:border-box;border:1.5px solid #8076ed;border-radius:6px;background:#8076ed18}
 .ab-pin{position:absolute;transform:translate(-35%,-70%);border:2px solid white;border-radius:50% 50% 50% 3px;background:#6055ce;color:white;box-shadow:0 1px 6px #15112e33;height:27px;min-width:27px;cursor:pointer;pointer-events:auto;font:600 13px system-ui}
 .ab-pin:hover,.ab-pin[aria-pressed=true]{background:#4231ae;box-shadow:0 0 0 4px #978cff66}
 .ab-note{position:absolute;left:32%;bottom:38px;transform:translateX(-50%);font:13px system-ui;color:white;background:#343149;border-radius:9px;padding:8px 14px;max-width:46%}
 .ab-note:empty{display:none}`;
  const stage = document.createElement("div"),
    marks = document.createElement("div"),
    note = document.createElement("div");
  stage.className = "ab-stage";
  marks.className = "ab-marks";
  note.className = "ab-note";
  note.role = "status";
  root.append(style, stage, marks, note);
  let visible = false,
    layer = true,
    composing = false,
    picking = false,
    active: string | null = null,
    changing = false;
  let selected: string[] = [],
    highlight: string[] = [],
    start: Point | null = null,
    end: Point | null = null;
  let raw: string | null = null,
    review: Review = { threads: [], labels: {} },
    error = "",
    frame = 0,
    timer = 0;
  let byId = new Map<string, Shape>(),
    names = new Map<string, string>();
  function index() {
    const scene = api.getSceneElements();
    byId = new Map(scene.map((e) => [e.id, e]));
    names = new Map(scene.filter((e) => e.containerId && e.text).map((e) => [e.containerId!, e.text!]));
  }
  function label(id: string): string {
    const e = byId.get(id);
    if (!e) return "Missing · " + (Object.hasOwn(review.labels, id) ? review.labels[id] : id);
    return (names.get(id) || e.text || e.name || (e.polygon ? "Area" : e.type) + " · " + id.slice(-6))
      .replace(/\s+/g, " ")
      .slice(0, 72);
  }
  function load() {
    try {
      const next = localStorage.getItem(key);
      review = readReview(next);
      raw = next;
      error = "";
    } catch {
      error = "Cannot read comments. Saving is disabled.";
    }
  }
  function notice(text: string) {
    clearTimeout(timer);
    note.textContent = text;
    timer = window.setTimeout(() => {
      note.textContent = error;
    }, 3200);
  }
  function save(threads: Thread[]) {
    try {
      if (error || localStorage.getItem(key) !== raw) throw Error();
      const labels = Object.create(null);
      for (const t of threads)
        for (const id of [...t.ids, ...t.messages.flatMap((m) => m.links)])
          labels[id] = byId.has(id) ? label(id) : (review.labels[id] ?? id);
      const next = JSON.stringify({ threads, labels });
      localStorage.setItem(key, next);
      raw = next;
      review = { threads, labels };
      return true;
    } catch {
      notice(error || "Could not save. Check storage or reopen comments.");
      return false;
    }
  }
  function paint() {
    const v = api.getAppState(),
      z = v.zoom.value;
    host.classList.toggle("dark", v.theme === "dark" || !!document.querySelector(".excalidraw.theme--dark"));
    stage.style.pointerEvents = visible && layer ? "auto" : "none";
    stage.style.cursor = picking ? "copy" : "crosshair";
    marks.replaceChildren();
    if (!layer) return;
    const x = (n: number) => v.offsetLeft + (n + v.scrollX) * z;
    const y = (n: number) => v.offsetTop + (n + v.scrollY) * z;
    function outline(b: ReturnType<typeof box>) {
      const node = document.createElement("div");
      node.className = "ab-outline";
      node.style.cssText =
        "left:" +
        (x(b.left) - 3) +
        "px;top:" +
        (y(b.top) - 3) +
        "px;width:" +
        ((b.right - b.left) * z + 6) +
        "px;height:" +
        ((b.bottom - b.top) * z + 6) +
        "px";
      marks.append(node);
    }
    if (start && end) outline(box(start, end));
    const ids = highlight.length
      ? highlight
      : composing
        ? selected
        : (review.threads.find((t) => t.id === active)?.ids ?? []);
    if (visible)
      for (const id of ids) {
        const e = byId.get(id);
        if (e) outline(bounds(e));
      }
    const occupied = new Map<string, number>();
    review.threads.forEach((t, i) => {
      if (t.resolved || picking || changing) return;
      const e = t.ids.map((id) => byId.get(id)).find(Boolean);
      if (!e) return;
      const b = bounds(e),
        pin = document.createElement("button");
      const offset = occupied.get(e.id) ?? 0;
      occupied.set(e.id, offset + 1);
      pin.className = "ab-pin";
      pin.style.left = x(b.right) + offset * 29 + "px";
      pin.style.top = y(b.top) + "px";
      pin.textContent = String(i + 1);
      pin.title = t.messages[0].text;
      pin.setAttribute("aria-pressed", String(active === t.id));
      pin.onclick = () => select(t.id);
      marks.append(pin);
    });
  }
  function render() {
    paint();
    panel.render({
      threads: review.threads,
      active,
      visible,
      layer,
      composing,
      picking,
      targets: selected.map((id) => ({ id, label: label(id) })),
    });
  }
  // Keep the visible drawing in view when the sidebar opens. A deliberate
  // jump or pan takes precedence over restoring the old camera on close.
  let restore: (() => void) | undefined;
  function openPanel() {
    if (visible) return;
    visible = true;
    const { width, height, zoom, scrollX, scrollY } = api.getAppState();
    if (width < 550 || !height) return;
    const value = Math.max(0.1, (zoom.value * (width - 422)) / width);
    const y = scrollY + height / 2 / value - height / 2 / zoom.value;
    api.updateScene({ appState: { zoom: { value }, scrollY: y }, captureUpdate: "NEVER" });
    restore = () => {
      const v = api.getAppState();
      if (
        Math.abs(v.zoom.value - value) < 0.001 &&
        Math.abs(v.scrollY - y) < 0.01 &&
        Math.abs(v.scrollX - scrollX) < 0.01
      )
        api.updateScene({ appState: { zoom, scrollX, scrollY }, captureUpdate: "NEVER" });
    };
  }
  function select(id: string | null) {
    openPanel();
    active = id;
    selected = [];
    highlight = [];
    composing = picking = changing = false;
    render();
  }
  function close() {
    visible = false;
    restore?.();
    restore = undefined;
    start = end = null;
    highlight = [];
    changing = picking = false;
    render();
  }
  function focus(ids: string[]) {
    const shapes = ids.map((id) => byId.get(id)).filter((e): e is Shape => !!e);
    if (!shapes.length) return notice("This component is no longer on the canvas.");
    layer = true;
    highlight = ids;
    const boxes = shapes.map(bounds),
      v = api.getAppState();
    const l = Math.min(...boxes.map((b) => b.left)),
      r = Math.max(...boxes.map((b) => b.right)),
      t = Math.min(...boxes.map((b) => b.top)),
      b = Math.max(...boxes.map((b) => b.bottom));
    const w = Math.max(100, v.width - 422);
    const z = Math.max(0.1, Math.min(2, (w - 64) / Math.max(1, r - l), (v.height - 120) / Math.max(1, b - t)));
    api.updateScene({
      appState: { zoom: { value: z }, scrollX: w / 2 / z - (l + r) / 2, scrollY: v.height / 2 / z - (t + b) / 2 },
      captureUpdate: "NEVER",
    });
    render();
  }
  function update(id: string, change: (t: Thread) => Thread) {
    if (!save(review.threads.map((t) => (t.id === id ? change(t) : t)).filter((t) => t.messages.length)))
      return false;
    if (!review.threads.some((t) => t.id === active)) active = null;
    render();
    return true;
  }
  const panel = createPanel(root, {
    close,
    select,
    label,
    focus,
    toggleLayer() {
      layer = !layer;
      changing = picking = false;
      start = end = null;
      render();
    },
    newThread() {
      select(null);
      layer = true;
      composing = true;
      selected = [
        ...new Set(
          Object.keys(api.getAppState().selectedElementIds)
            .filter((id) => byId.has(id))
            .map((id) => byId.get(id)?.containerId || id),
        ),
      ];
      render();
    },
    reattach(id) {
      select(id);
      changing = true;
      layer = true;
      notice("Click or drag to replace targets · Esc to cancel");
      render();
    },
    pick() {
      picking = !picking;
      changing = false;
      layer = true;
      render();
    },
    submit(text, links) {
      const message = { id: uid(), text, links, created: Date.now() };
      if (composing && selected.length) {
        const thread = { id: uid(), ids: selected, resolved: false, created: Date.now(), messages: [message] };
        if (!save([...review.threads, thread])) return false;
        select(thread.id);
        return true;
      }
      return !!active && update(active, (t) => ({ ...t, messages: [...t.messages, message] }));
    },
    edit(id, text, links) {
      return (
        !!active &&
        update(active, (t) => ({
          ...t,
          messages: t.messages.map((m) => (m.id === id ? { ...m, text, links, edited: Date.now() } : m)),
        }))
      );
    },
    remove(id) {
      if (active) update(active, (t) => ({ ...t, messages: t.messages.filter((m) => m.id !== id) }));
    },
    resolve(id) {
      if (update(id, (t) => ({ ...t, resolved: !t.resolved })) && active === id) select(null);
    },
    async copy() {
      const text = JSON.stringify(
        { ...review, labels: Object.fromEntries(Object.keys(review.labels).map((id) => [id, label(id)])) },
        null,
        2,
      );
      try {
        await navigator.clipboard.writeText(text);
        notice("Discussion copied");
      } catch {
        const input = document.createElement("textarea");
        input.value = text;
        root.append(input);
        input.select();
        notice(document.execCommand("copy") ? "Discussion copied" : "Clipboard unavailable");
        input.remove();
      }
    },
  });
  function point(e: MouseEvent): Point {
    const v = api.getAppState();
    return [
      (e.clientX - v.offsetLeft) / v.zoom.value - v.scrollX,
      (e.clientY - v.offsetTop) / v.zoom.value - v.scrollY,
    ];
  }
  stage.onpointerdown = (e) => {
    if (e.button !== 0) return;
    e.preventDefault();
    stage.setPointerCapture(e.pointerId);
    start = end = point(e);
    highlight = [];
    paint();
  };
  stage.onpointermove = (e) => {
    if (start) {
      end = point(e);
      paint();
    }
  };
  stage.onpointercancel = () => {
    start = end = null;
    paint();
  };
  stage.onpointerup = (e) => {
    if (!start) return;
    const ids = targets(api.getSceneElements(), start, point(e), api.getAppState().zoom.value);
    start = end = null;
    if (!ids.length) {
      paint();
      return notice("Click a component or drag across several.");
    }
    if (picking) {
      picking = false;
      panel.addLink(ids[0]);
      render();
      return;
    }
    if (changing && active) {
      changing = false;
      update(active, (t) => ({ ...t, ids }));
      return;
    }
    selected = e.shiftKey && composing ? [...new Set([...selected, ...ids])] : ids;
    composing = true;
    active = null;
    render();
  };
  stage.onwheel = (e) => {
    e.preventDefault();
    e.stopPropagation();
    const v = api.getAppState(),
      z = v.zoom.value,
      [a, b] = point(e);
    const scale = e.ctrlKey || e.metaKey ? Math.max(0.1, Math.min(8, z * Math.exp(-e.deltaY * 0.01))) : z;
    api.updateScene({
      appState:
        scale === z
          ? { scrollX: v.scrollX - e.deltaX / z, scrollY: v.scrollY - e.deltaY / z }
          : {
              zoom: { value: scale },
              scrollX: (e.clientX - v.offsetLeft) / scale - a,
              scrollY: (e.clientY - v.offsetTop) / scale - b,
            },
      captureUpdate: "NEVER",
    });
  };
  const events = new AbortController();
  window.addEventListener(
    "keydown",
    (e) => {
      if (!visible || e.composedPath().includes(root)) return;
      if (e.key === "Escape") {
        e.preventDefault();
        e.stopImmediatePropagation();
        start = end = null;
        if (picking || changing) {
          picking = changing = false;
          render();
        } else if (composing || active) select(null);
        else close();
      } else if (layer && !e.metaKey && !e.ctrlKey) e.stopImmediatePropagation();
    },
    { capture: true, signal: events.signal },
  );
  window.addEventListener(
    "storage",
    (e) => {
      if (e.key === key || e.key === null) {
        load();
        render();
        note.textContent = error;
      }
    },
    { signal: events.signal },
  );
  const off = api.onChange(() => {
    if (!frame)
      frame = requestAnimationFrame(() => {
        frame = 0;
        const before = Object.keys(review.labels).map(label);
        index();
        if (Object.keys(review.labels).some((id, i) => label(id) !== before[i])) render();
        else paint();
      });
  });
  index();
  load();
  note.textContent = error;
  return {
    file,
    toggle() {
      if (visible) close();
      else {
        openPanel();
        render();
      }
    },
    stop() {
      off();
      events.abort();
      cancelAnimationFrame(frame);
      clearTimeout(timer);
      host.remove();
      delete window.agentComments;
    },
  };
}
window.toggleAgentComments = (file) => {
  if (window.agentComments?.file !== file) {
    window.agentComments?.stop();
    window.agentComments = mount(file, window.excalidrawZHelper._api);
  }
  window.agentComments.toggle();
};
