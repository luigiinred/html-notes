(() => {
  // Page state lives in the note itself, in the JSON script block with id "hn-state".
  // The app writes each change back into the file; localStorage covers plain browsers.
  const fileState = (() => {
    try { return JSON.parse(document.getElementById("hn-state")?.textContent || "{}") || {}; } catch (e) { return {}; }
  })();
  const localKey = (id) => `hn-widget:${location.pathname}:${id}`;
  window.__hnState = {
    get(id) {
      if (id in fileState) return fileState[id];
      try { return JSON.parse(localStorage.getItem(localKey(id))); } catch (e) { return null; }
    },
    set(id, state) {
      fileState[id] = state;
      try { localStorage.setItem(localKey(id), JSON.stringify(state)); } catch (e) {}
      try { window.webkit?.messageHandlers?.htmlNotes?.postMessage({ type: "widgetState", id, state: JSON.stringify(state) }); } catch (e) {}
    },
  };
})();

(() => {
  const percent = (raw) => {
    raw = String(raw).trim();
    if (raw.includes("/")) { const [a, b] = raw.split("/").map((x) => parseFloat(x.replace(/[^\d.]/g, ""))); return b ? (a / b) * 100 : 0; }
    return parseFloat(raw.replace(/[^\d.]/g, "")) || 0;
  };
  const amount = (raw) => Math.max(0, parseFloat(String(raw).replace(/[^\d.]/g, "")) || 0);

  // Countdown: <b data-countdown="2027-09-18">0</b> or any written date shows the days left.
  document.querySelectorAll("[data-countdown]").forEach((el) => {
    const raw = el.dataset.countdown.trim();
    const date = /^\d{4}-\d{2}-\d{2}$/.test(raw) ? new Date(raw + "T00:00:00") : new Date(raw.replace(/^[A-Za-z]+,\s*/, "").replace(/^([A-Za-z]+)\s+(\d{4})$/, "$1 1, $2"));
    if (isNaN(date)) return;
    const today = new Date(); today.setHours(0, 0, 0, 0);
    el.textContent = Math.max(0, Math.round((date - today) / 864e5)).toLocaleString();
  });

  // Donuts and rings are SVG arcs with rounded ends, like activity rings.
  const svgNS = "http://www.w3.org/2000/svg";
  const arc = (svg, cls, color, r, width, dash, gap, offset) => {
    const c = document.createElementNS(svgNS, "circle");
    c.setAttribute("class", cls);
    c.setAttribute("cx", "50"); c.setAttribute("cy", "50"); c.setAttribute("r", String(r));
    c.style.setProperty("--c", color);
    c.style.strokeWidth = width;
    if (dash != null) { c.style.strokeDasharray = `${dash} ${gap}`; c.style.strokeDashoffset = String(offset); }
    svg.appendChild(c);
    return c;
  };
  const ringSVG = () => {
    const svg = document.createElementNS(svgNS, "svg");
    svg.setAttribute("viewBox", "0 0 100 100");
    svg.setAttribute("aria-hidden", "true");
    return svg;
  };

  // Donuts take their slices from the legend: <li data-value="18000">Venue <span class="pct"></span></li>
  document.querySelectorAll(".hn-donut-wrap").forEach((wrap) => {
    const donut = wrap.querySelector(".hn-donut");
    const items = [...wrap.querySelectorAll(".hn-legend li[data-value]")];
    const values = items.map((li) => amount(li.dataset.value));
    const total = values.reduce((a, b) => a + b, 0);
    if (!donut || !total) return;
    const r = 40, width = 16, circumference = 2 * Math.PI * r, gap = values.filter(Boolean).length > 1 ? 1.6 : 0;
    const svg = ringSVG();
    arc(svg, "track", "var(--hn-c1)", r, width);
    let at = 0;
    values.forEach((v, i) => {
      const color = `var(--hn-c${(i % 6) + 1})`, share = v / total, length = share * circumference;
      items[i].style.setProperty("--c", color);
      const pct = items[i].querySelector(".pct");
      if (pct) pct.textContent = Math.round(share * 100) + "%";
      if (v > 0) arc(svg, "slice", color, r, width, Math.max(0.001, length - gap), circumference, -(at + gap / 2));
      at += length;
    });
    donut.prepend(svg);
  });

  // Rings: <div class="hn-ring" data-value="18/24"><b>75%</b></div>
  document.querySelectorAll(".hn-ring[data-value]").forEach((ring) => {
    const v = Math.min(100, Math.max(0, percent(ring.dataset.value)));
    const r = 41, circumference = 2 * Math.PI * r, color = "var(--hn-ring, var(--hn-accent))";
    const svg = ringSVG();
    arc(svg, "track", color, r, 15);
    const bar = arc(svg, "bar", color, r, 15, (v / 100) * circumference, circumference, 0);
    ring.prepend(svg);
    ring.hnSet = (raw) => {
      const next = Math.min(100, Math.max(0, percent(raw)));
      bar.style.strokeDasharray = `${(next / 100) * circumference} ${circumference}`;
    };
  });

  document.querySelectorAll(".hn-stack > i[data-value]").forEach((el) => el.style.setProperty("--w", amount(el.dataset.value)));

  // Line charts draw an area and a line from data-values, with optional data-labels underneath.
  document.querySelectorAll(".hn-line[data-values]").forEach((fig, n) => {
    const values = fig.dataset.values.split(",").map((v) => v.trim()).filter(Boolean).map(amount);
    if (values.length < 2) return;
    const min = Math.min(...values), max = Math.max(...values), span = max - min || 1;
    const pts = values.map((v, i) => [(i / (values.length - 1)) * 100, 92 - ((v - min) / span) * 84]);
    const line = pts.map(([x, y], i) => `${i ? "L" : "M"}${x.toFixed(2)},${y.toFixed(2)}`).join(" ");
    const id = "hn-line-fill-" + n;
    fig.insertAdjacentHTML("afterbegin", `<svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
      <defs><linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="var(--hn-line-color, var(--hn-accent))" stop-opacity=".32"/><stop offset="1" stop-color="var(--hn-line-color, var(--hn-accent))" stop-opacity="0"/></linearGradient></defs>
      <path d="${line} L100,100 L0,100 Z" fill="url(#${id})"/><path class="stroke" d="${line}"/></svg>`);
    const [lx, ly] = pts[pts.length - 1];
    const dot = document.createElement("i");
    dot.className = "dot";
    dot.style.left = lx + "%";
    dot.style.top = `calc(var(--h, 180px) * ${ly / 100})`;
    fig.appendChild(dot);
    const labels = (fig.dataset.labels || "").split(",").map((l) => l.trim()).filter(Boolean);
    if (labels.length) fig.insertAdjacentHTML("beforeend", `<div class="labels">${labels.map((l) => `<span>${l.replace(/</g, "&lt;")}</span>`).join("")}</div>`);

    // Hover, touch or arrow keys show a guide line and the value at each step.
    const svg = fig.querySelector("svg");
    const hover = document.createElement("div");
    hover.className = "hover";
    hover.innerHTML = '<i class="guide"></i><i class="pin"></i><div class="tip"><small></small><b></b></div>';
    fig.appendChild(hover);
    const [guide, pin, tip] = hover.children;
    const format = (v) => (fig.dataset.prefix || "") + v.toLocaleString("en-US", { maximumFractionDigits: 2 }) + (fig.dataset.suffix || "");
    let current = -1;
    const show = (i) => {
      current = Math.max(0, Math.min(values.length - 1, i));
      const [x, y] = pts[current];
      hover.style.setProperty("--x", x + "%");
      pin.style.top = `calc(var(--h, 180px) * ${y / 100})`;
      tip.style.top = `calc(var(--h, 180px) * ${y / 100})`;
      tip.style.translate = x < 15 ? "0 calc(-100% - 14px)" : x > 85 ? "-100% calc(-100% - 14px)" : "-50% calc(-100% - 14px)";
      tip.querySelector("small").textContent = labels[current] || "";
      tip.querySelector("b").textContent = format(values[current]);
      const previous = values[current - 1];
      tip.dataset.change = previous == null ? "" : values[current] > previous ? "up" : values[current] < previous ? "down" : "";
      fig.classList.add("hovering");
    };
    const hide = () => { fig.classList.remove("hovering"); current = -1; };
    const indexAt = (event) => {
      const box = svg.getBoundingClientRect();
      return Math.round(((event.clientX - box.left) / box.width) * (values.length - 1));
    };
    fig.addEventListener("pointermove", (event) => show(indexAt(event)));
    fig.addEventListener("pointerdown", (event) => show(indexAt(event)));
    fig.addEventListener("pointerleave", (event) => { if (event.pointerType === "mouse") hide(); });
    fig.tabIndex = 0;
    fig.setAttribute("role", "img");
    fig.setAttribute("aria-label", values.map((v, i) => `${labels[i] || i + 1}: ${format(v)}`).join(", "));
    fig.addEventListener("keydown", (event) => {
      if (event.key === "ArrowRight" || event.key === "ArrowLeft") {
        event.preventDefault();
        show(current < 0 ? values.length - 1 : current + (event.key === "ArrowRight" ? 1 : -1));
      } else if (event.key === "Escape") hide();
    });
    fig.addEventListener("blur", hide);
  });

  // Calendars: <ol class="hn-cal" data-month="2026-12"><li data-date="2026-12-24">Christmas Eve</li></ol> becomes a month grid.
  const pad = (n) => String(n).padStart(2, "0");
  document.querySelectorAll("ol.hn-cal").forEach((source) => {
    const events = [...source.querySelectorAll("li[data-date]")].map((li) => ({ date: li.dataset.date.trim(), html: li.innerHTML, alt: li.classList.contains("alt") }));
    let [year, month] = (source.dataset.month || "").split("-").map(Number);
    if (!year || !month) {
      const first = events.map((e) => e.date).sort()[0];
      const base = first ? new Date(first + "T12:00:00") : new Date();
      year = base.getFullYear(); month = base.getMonth() + 1;
    }
    const start = new Date(year, month - 1, 1);
    const days = new Date(year, month, 0).getDate();
    const lead = start.getDay();
    const today = new Date();
    const cal = document.createElement("div");
    cal.className = "hn-calendar";
    const title = start.toLocaleDateString(undefined, { month: "long", year: "numeric" });
    cal.innerHTML = `<header><strong>${title}</strong><span class="hn-muted">${events.length} ${events.length === 1 ? "event" : "events"}</span></header>`;
    const grid = document.createElement("div");
    grid.className = "hn-days";
    for (let i = 0; i < 7; i++) {
      const dow = document.createElement("div");
      dow.className = "dow";
      dow.textContent = new Date(2023, 0, 1 + i).toLocaleDateString(undefined, { weekday: "short" });
      grid.appendChild(dow);
    }
    for (let i = 0; i < lead; i++) grid.appendChild(Object.assign(document.createElement("div"), { className: "off" }));
    for (let d = 1; d <= days; d++) {
      const key = `${year}-${pad(month)}-${pad(d)}`;
      const cell = document.createElement("div");
      if (today.getFullYear() === year && today.getMonth() === month - 1 && today.getDate() === d) cell.className = "today";
      cell.innerHTML = `<span class="n">${d}</span>` + events.filter((e) => e.date === key).map((e) => `<span class="hn-event${e.alt ? " alt" : ""}">${e.html}</span>`).join("");
      grid.appendChild(cell);
    }
    const trail = (7 - ((lead + days) % 7)) % 7;
    for (let i = 0; i < trail; i++) grid.appendChild(Object.assign(document.createElement("div"), { className: "off" }));
    cal.appendChild(grid);
    source.replaceWith(cal);
  });

  // Checklists: tick, add and remove items. Saved into the note as hn-state.
  document.querySelectorAll("ul.hn-checklist").forEach((list, n) => {
    if (list.dataset.live) return;
    list.dataset.live = "1";
    const id = list.id || "checklist-" + (n + 1);
    const state = Object.assign({ done: {}, added: [], removed: [] }, window.__hnState.get(id) || {});
    const keyOf = (li) => li.dataset.key || (li.dataset.key = li.textContent.replace(/\s+/g, " ").trim());
    const save = () => { window.__hnState.set(id, state); count(); };
    const remove = (li, key) => {
      const added = state.added.findIndex((item) => item.t === key);
      if (added >= 0) state.added.splice(added, 1); else state.removed.push(key);
      delete state.done[key];
      li.remove();
      save();
    };
    const wire = (li) => {
      const box = li.querySelector("input[type=checkbox]");
      if (!box) return;
      const key = keyOf(li);
      if (key in state.done) box.checked = state.done[key];
      li.classList.toggle("done", box.checked);
      box.addEventListener("change", () => { state.done[key] = box.checked; li.classList.toggle("done", box.checked); save(); });
      if (!list.hasAttribute("data-fixed")) {
        const x = document.createElement("button");
        x.type = "button"; x.className = "hn-check-remove"; x.setAttribute("aria-label", "Remove"); x.textContent = "×";
        x.addEventListener("click", () => remove(li, key));
        li.appendChild(x);
      }
    };
    const make = (text) => {
      const li = document.createElement("li");
      const label = document.createElement("label");
      const box = document.createElement("input");
      box.type = "checkbox";
      label.append(box, " " + text);
      li.dataset.key = text;
      li.appendChild(label);
      return li;
    };
    [...list.children].forEach((li) => { if (state.removed.includes(keyOf(li))) li.remove(); else wire(li); });
    state.added.forEach((item) => { const li = make(item.t); list.appendChild(li); wire(li); });
    let counter = null;
    const count = () => {
      if (!counter) return;
      const boxes = [...list.querySelectorAll("input[type=checkbox]")];
      counter.textContent = `${boxes.filter((b) => b.checked).length} of ${boxes.length} done`;
    };
    if (!list.hasAttribute("data-fixed")) {
      const add = document.createElement("form");
      add.className = "hn-check-add";
      add.innerHTML = '<input type="text" placeholder="Add an item" aria-label="Add an item"><span class="count"></span>';
      counter = add.querySelector(".count");
      add.addEventListener("submit", (event) => {
        event.preventDefault();
        const field = add.querySelector("input");
        const text = field.value.trim();
        if (!text || state.added.some((item) => item.t === text)) return;
        state.added.push({ t: text });
        const li = make(text);
        list.appendChild(li);
        wire(li);
        field.value = "";
        save();
      });
      list.after(add);
      count();
    }
  });

  // Toggle grids: <table class="hn-toggles" id="…" data-ring="#ring-id"> with <button class="hn-day" data-on> cells.
  document.querySelectorAll("table.hn-toggles").forEach((table, n) => {
    if (table.dataset.live) return;
    table.dataset.live = "1";
    const id = table.id || "toggles-" + (n + 1);
    const state = Object.assign({ rows: {}, added: [], removed: [] }, window.__hnState.get(id) || {});
    const body = table.tBodies[0] || table;
    const template = body.querySelector("tr");
    const keyOf = (tr) => tr.dataset.key || (tr.dataset.key = (tr.cells[0]?.querySelector("div")?.textContent || tr.cells[0]?.textContent || "").trim());
    const ring = table.dataset.ring && document.querySelector(table.dataset.ring);
    const refresh = () => {
      const days = [...table.querySelectorAll(".hn-day")];
      const on = days.filter((d) => d.hasAttribute("data-on")).length;
      if (ring) {
        ring.hnSet?.(`${on}/${days.length || 1}`);
        const b = ring.querySelector("b"), small = ring.querySelector("small");
        if (b) b.textContent = on;
        if (small) small.textContent = `of ${days.length}`;
      }
    };
    const save = () => { window.__hnState.set(id, state); refresh(); };
    const wire = (tr) => {
      const key = keyOf(tr);
      const days = [...tr.querySelectorAll(".hn-day")];
      const saved = state.rows[key];
      days.forEach((day, i) => {
        if (saved) day.toggleAttribute("data-on", !!saved[i]);
        day.setAttribute("aria-pressed", day.hasAttribute("data-on"));
        day.addEventListener("click", () => {
          day.toggleAttribute("data-on");
          day.setAttribute("aria-pressed", day.hasAttribute("data-on"));
          state.rows[key] = days.map((d) => d.hasAttribute("data-on"));
          save();
        });
      });
      if (!table.hasAttribute("data-fixed")) {
        const x = document.createElement("button");
        x.type = "button"; x.className = "hn-check-remove"; x.setAttribute("aria-label", "Remove " + key); x.textContent = "×";
        x.addEventListener("click", () => {
          const added = state.added.indexOf(key);
          if (added >= 0) state.added.splice(added, 1); else state.removed.push(key);
          delete state.rows[key];
          tr.remove();
          save();
        });
        tr.cells[0].style.position = "relative";
        tr.cells[0].appendChild(x);
      }
    };
    const make = (name) => {
      const tr = template.cloneNode(true);
      delete tr.dataset.key;
      tr.cells[0].innerHTML = "";
      const label = document.createElement("div");
      label.style.fontWeight = "650";
      label.textContent = name;
      tr.cells[0].appendChild(label);
      tr.querySelectorAll(".hn-day").forEach((d) => d.removeAttribute("data-on"));
      tr.dataset.key = name;
      return tr;
    };
    [...body.querySelectorAll("tr")].forEach((tr) => {
      if (!tr.querySelector(".hn-day")) return;
      if (state.removed.includes(keyOf(tr))) tr.remove(); else wire(tr);
    });
    if (template) state.added.forEach((name) => { const tr = make(name); body.appendChild(tr); wire(tr); });
    if (template && !table.hasAttribute("data-fixed")) {
      const add = document.createElement("form");
      add.className = "hn-check-add";
      add.innerHTML = '<input type="text" placeholder="Add a habit" aria-label="Add a habit">';
      add.addEventListener("submit", (event) => {
        event.preventDefault();
        const field = add.querySelector("input");
        const name = field.value.trim();
        if (!name || state.added.includes(name) || [...body.querySelectorAll("tr")].some((tr) => tr.dataset.key === name)) return;
        state.added.push(name);
        const tr = make(name);
        body.appendChild(tr);
        wire(tr);
        field.value = "";
        save();
      });
      table.after(add);
    }
    refresh();
  });

  // Fields: typed text, choices and editable areas keep their values in the note.
  {
    const state = Object.assign({}, window.__hnState.get("fields") || {});
    const skip = ".hn-checklist, .hn-check-add, .hn-toggles, [data-live], [data-hn-ignore], [data-hn-edit]";
    const fields = [...document.querySelectorAll("input, textarea, select, [contenteditable]:not([contenteditable=false]), .hn-notes")]
      .filter((el) => !el.closest(skip) && !["button", "submit", "reset", "file", "hidden", "password"].includes(el.type));
    const timers = new Map();
    const save = () => window.__hnState.set("fields", state);
    fields.forEach((el, n) => {
      const key = el.id || el.getAttribute("name") || `${el.tagName.toLowerCase()}-${n + 1}`;
      const rich = !["INPUT", "TEXTAREA", "SELECT"].includes(el.tagName);
      if (el.classList.contains("hn-notes") && !el.isContentEditable) {
        el.contentEditable = "plaintext-only";
        if (el.contentEditable !== "plaintext-only") el.contentEditable = "true";
      }
      const toggle = el.type === "checkbox" || el.type === "radio";
      const read = () => (toggle ? el.checked : rich ? el.innerText : el.value);
      if (key in state) {
        const v = state[key];
        if (toggle) el.checked = !!v;
        else if (rich) el.innerText = v;
        else el.value = v;
      }
      const commit = () => { clearTimeout(timers.get(el)); timers.delete(el); state[key] = read(); save(); };
      el.addEventListener("input", () => { clearTimeout(timers.get(el)); timers.set(el, setTimeout(commit, 600)); });
      el.addEventListener("change", commit);
      el.addEventListener("blur", () => { if (timers.has(el)) commit(); });
    });
  }

  // Breadcrumbs and subpage lists with data-auto are filled from window.__hnNav, which the app provides.
  {
    const esc = (t) => String(t ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
    const ago = (ms) => {
      const days = Math.round((Date.now() - ms) / 864e5);
      return days <= 0 ? "Today" : days === 1 ? "Yesterday" : days < 30 ? `${days} days ago` : new Date(ms).toLocaleDateString(undefined, { month: "short", day: "numeric" });
    };
    const render = (nav) => {
      if (!nav) return;
      document.querySelectorAll(".hn-breadcrumb[data-auto]").forEach((el) => {
        el.hidden = !nav.trail?.length;
        const target = nav.target ? ` target="${esc(nav.target)}"` : "";
        el.innerHTML = (nav.trail || []).map((p) => `<a href="${esc(p.href)}"${target}>${esc(p.title)}</a>`).join("") + `<span aria-current="page">${esc(nav.title)}</span>`;
      });
      document.querySelectorAll(".hn-subpages[data-auto]").forEach((el) => {
        const cards = (nav.subpages || []).map((p) => `<a class="hn-subpage" href="${esc(p.href)}"${nav.target ? ` target="${esc(nav.target)}"` : ""}><b>${esc(p.title)}</b>${p.excerpt ? `<span>${esc(p.excerpt)}</span>` : ""}<small>${ago(p.modified)}${p.subpages ? ` · ${p.subpages} subpage${p.subpages === 1 ? "" : "s"}` : ""}</small></a>`);
        if (nav.canAdd) cards.push('<button type="button" class="hn-subpage add"><b>+ New subpage</b><small>A page inside this one</small></button>');
        el.innerHTML = cards.join("") || '<p class="hn-muted">No subpages yet.</p>';
        el.querySelector(".add")?.addEventListener("click", () => {
          try { window.webkit.messageHandlers.htmlNotes.postMessage({ type: "newSubpage" }); } catch (e) {}
        });
      });
    };
    window.__hnSetNav = render;
    render(window.__hnNav);
    // The server's web view sends the same data to notes it shows in a frame.
    window.addEventListener("message", (event) => { if (event.data?.type === "hn-nav") render(event.data.nav); });
  }

  // Progress bars: <div class="fill" data-value="62"> or data-value="3/8".
  document.querySelectorAll(".hn-bar .fill[data-value], .hn-chart i[data-value]").forEach((el) => {
    const raw = el.dataset.value.trim();
    let pct = percent(raw);
    if (!Number.isFinite(pct)) pct = 0;
    if (pct > 100) el.closest(".hn-bar")?.classList.add("over");
    if (el.tagName === "I") {
      const max = Math.max(...[...el.closest(".hn-chart").querySelectorAll("i[data-value]")].map((i) => amount(i.dataset.value)), 1);
      el.style.height = Math.max(2, (amount(raw) / max) * 100) + "%";
    } else {
      el.style.width = Math.min(100, Math.max(0, pct)) + "%";
    }
  });

  // Ratings: <span class="hn-rating" data-value="4"></span>
  document.querySelectorAll(".hn-rating[data-value]").forEach((el) => {
    const n = Math.round(Math.min(5, Math.max(0, parseFloat(el.dataset.value) || 0)));
    el.textContent = "★".repeat(n) + "☆".repeat(5 - n);
    el.setAttribute("aria-label", `${n} out of 5`);
  });

  // Sticky directory: a bar with the title and links to every section[data-nav], shown once the masthead is gone.
  const sections = [...document.querySelectorAll("section[data-nav]")];
  if (sections.length >= 2) {
    sections.forEach((section, i) => { if (!section.id) section.id = "s-" + (section.dataset.nav || i).toLowerCase().replace(/[^a-z0-9]+/g, "-"); });
    const bar = document.createElement("div");
    bar.className = "hn-topbar";
    const name = document.createElement("div");
    name.className = "name";
    name.textContent = (document.querySelector(".hn-title") || {}).textContent || document.title;
    const nav = document.createElement("nav");
    const links = sections.map((section) => {
      const link = document.createElement("a");
      link.href = "#" + section.id;
      link.textContent = section.dataset.nav;
      nav.appendChild(link);
      return link;
    });
    bar.append(name, nav);
    document.body.appendChild(bar);
    document.querySelectorAll(".hn-toc[data-auto]").forEach((toc) => {
      sections.forEach((section) => toc.insertAdjacentHTML("beforeend", `<a href="#${section.id}">${section.dataset.nav}</a>`));
    });
    const hero = document.querySelector(".hn-masthead, .hn-hero");
    const update = () => {
      const limit = hero ? hero.getBoundingClientRect().bottom : 0;
      bar.classList.toggle("shown", limit < 40);
      let current = 0;
      sections.forEach((section, i) => { if (section.getBoundingClientRect().top < 120) current = i; });
      links.forEach((link, i) => link.classList.toggle("on", i === current && limit < 40));
      const active = links[current];
      if (active && bar.classList.contains("shown")) {
        const left = active.offsetLeft - nav.clientWidth / 2 + active.clientWidth / 2;
        if (Math.abs(nav.scrollLeft - left) > 40) nav.scrollTo({ left, behavior: "smooth" });
      }
    };
    addEventListener("scroll", update, { passive: true });
    addEventListener("resize", update);
    update();
  }

  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Modals: any [data-open="id"] opens <dialog id="id">; clicking the backdrop or a .close closes it.
  document.querySelectorAll("dialog.hn-modal").forEach((dialog) => {
    if (!dialog.querySelector(".close")) {
      const header = dialog.querySelector("header") || dialog.insertAdjacentElement("afterbegin", document.createElement("header"));
      header.insertAdjacentHTML("beforeend", '<button class="close" aria-label="Close">×</button>');
    }
    dialog.addEventListener("click", (event) => {
      if (event.target === dialog || event.target.closest(".close")) dialog.close();
    });
  });
  document.addEventListener("click", (event) => {
    const opener = event.target.closest("[data-open]");
    if (!opener) return;
    const dialog = document.getElementById(opener.dataset.open);
    if (dialog && dialog.showModal) { event.preventDefault(); dialog.showModal(); }
  });

  // Tabs
  document.querySelectorAll(".hn-tabs").forEach((tabs) => {
    const buttons = [...tabs.querySelectorAll(".hn-tablist button")];
    const panels = [...tabs.querySelectorAll(":scope > .hn-tabpanel")];
    const select = (i) => {
      buttons.forEach((b, j) => b.setAttribute("aria-selected", String(i === j)));
      panels.forEach((p, j) => (p.hidden = i !== j));
    };
    buttons.forEach((b, i) => b.addEventListener("click", () => select(i)));
    select(Math.max(0, buttons.findIndex((b) => b.getAttribute("aria-selected") === "true")));
  });

  // Reveal sections and cards as they scroll in; grow bars and count up stats once seen.
  if (!calm && "IntersectionObserver" in window) {
    const targets = document.querySelectorAll(".hn-page > .hn-section, .hn-page > section, .hn-grid > *, .hn-bento > *, .hn-kanban > *, .hn-week > *, .hn-rings > *, .hn-line, .hn-reveal");
    targets.forEach((el) => {
      el.classList.add("hn-reveal");
      const siblings = el.parentElement ? [...el.parentElement.children] : [];
      el.style.setProperty("--hn-delay", Math.min(siblings.indexOf(el), 6) * 0.06 + "s");
    });
    const bars = [...document.querySelectorAll(".hn-bar .fill, .hn-chart i")];
    const targetsize = new Map(bars.map((el) => [el, el.tagName === "I" ? el.style.height : el.style.width]));
    bars.forEach((el) => (el.tagName === "I" ? (el.style.height = "2%") : (el.style.width = "0%")));
    const counters = [...document.querySelectorAll(".hn-stat .value")].filter((el) => /^\D{0,2}[\d,]+(\.\d+)?\D{0,3}$/.test(el.textContent.trim()));
    const observer = new IntersectionObserver((entries) => {
      entries.forEach((entry) => {
        if (!entry.isIntersecting) return;
        const el = entry.target;
        observer.unobserve(el);
        el.classList.add("in");
        el.querySelectorAll(".hn-bar .fill, .hn-chart i").forEach((bar) => {
          const size = targetsize.get(bar);
          requestAnimationFrame(() => (bar.tagName === "I" ? (bar.style.height = size) : (bar.style.width = size)));
        });
        el.querySelectorAll(".hn-stat .value").forEach((value) => {
          if (!counters.includes(value) || value.dataset.counted) return;
          value.dataset.counted = "1";
          const text = value.textContent.trim();
          const match = text.match(/[\d,]+(\.\d+)?/);
          const target = parseFloat(match[0].replace(/,/g, ""));
          const decimals = (match[1] || "").length - (match[1] ? 1 : 0);
          const start = performance.now();
          const step = (now) => {
            const t = Math.min(1, (now - start) / 900), eased = 1 - Math.pow(1 - t, 3);
            const n = (target * eased).toLocaleString(undefined, { minimumFractionDigits: decimals, maximumFractionDigits: decimals });
            value.textContent = text.replace(match[0], n);
            if (t < 1) requestAnimationFrame(step); else value.textContent = text;
          };
          requestAnimationFrame(step);
        });
      });
    }, { threshold: 0.12 });
    targets.forEach((el) => observer.observe(el));
    bars.forEach((bar) => { if (!bar.closest(".hn-reveal")) { bar.closest(".hn-bar, .hn-chart")?.classList.add("hn-reveal"); observer.observe(bar.closest(".hn-bar, .hn-chart")); } });
  }
})();
