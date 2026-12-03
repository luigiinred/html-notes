(() => {
  // Shared helpers. Every widget reads its starting content from plain HTML, so a note without JS still reads well.
  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const pad = (n) => String(n).padStart(2, "0");
  const dayKey = (d = new Date()) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
  const parseDay = (s) => { const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(s || ""); return m ? new Date(+m[1], +m[2] - 1, +m[3]) : null; };
  const daysFrom = (a, b) => Math.round((new Date(b.getFullYear(), b.getMonth(), b.getDate()) - new Date(a.getFullYear(), a.getMonth(), a.getDate())) / 864e5);
  const short = (d, opts = {}) => d.toLocaleDateString(undefined, { month: "short", day: "numeric", ...opts });

  const h = (tag, props = {}, ...kids) => {
    const el = document.createElement(tag);
    for (const [k, v] of Object.entries(props)) {
      if (v == null || v === false) continue;
      if (k === "class") el.className = v;
      else if (k === "text") el.textContent = v;
      else if (k === "html") el.innerHTML = v;
      else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
      else if (k === "style") el.style.cssText = v;
      else el.setAttribute(k, v === true ? "" : v);
    }
    kids.flat().forEach((kid) => kid != null && el.append(kid));
    return el;
  };

  const icon = {
    grip: '<svg viewBox="0 0 10 16" width="10" height="16" aria-hidden="true"><g fill="currentColor"><circle cx="2.5" cy="3" r="1.4"/><circle cx="7.5" cy="3" r="1.4"/><circle cx="2.5" cy="8" r="1.4"/><circle cx="7.5" cy="8" r="1.4"/><circle cx="2.5" cy="13" r="1.4"/><circle cx="7.5" cy="13" r="1.4"/></g></svg>',
    x: '<svg viewBox="0 0 12 12" width="11" height="11" aria-hidden="true"><path d="M2.5 2.5l7 7m0-7l-7 7" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/></svg>',
    plus: '<svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M6 1.5v9M1.5 6h9" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
    minus: '<svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M1.5 6h9" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
    check: '<svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M2.5 6.2l2.4 2.4 4.6-5" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  };

  // Per-widget state goes through kit.js's __hnState, which the app saves into the note.
  const counters = {}, seen = new Set();
  const store = (el, kind) => {
    counters[kind] = (counters[kind] || 0) + 1;
    let id = el.id || el.dataset.id || `${kind}-${counters[kind]}`;
    if (seen.has(id)) id += "-" + counters[kind];
    seen.add(id);
    return {
      id, state: window.__hnState ? window.__hnState.get(id) : null,
      save(next) { window.__hnState?.set(id, next); },
    };
  };

  const upgrade = (selector, kind, build) => {
    document.querySelectorAll(selector).forEach((el) => {
      if (el.dataset.live) return;
      el.dataset.live = "1";
      try { build(el, store(el, kind)); } catch (e) { console.error(kind, e); }
    });
  };

  const editable = (el, onCommit, multiline = false) => {
    el.contentEditable = "plaintext-only";
    if (el.contentEditable !== "plaintext-only") el.contentEditable = "true";
    el.spellcheck = true;
    el.addEventListener("keydown", (e) => {
      if (e.key === "Enter" && !multiline) { e.preventDefault(); el.blur(); }
      if (e.key === "Escape") el.blur();
    });
    el.addEventListener("blur", () => onCommit(el.innerText.replace(/ /g, " ").trim()));
    if (multiline) {
      let timer = null;
      el.addEventListener("input", () => { clearTimeout(timer); timer = setTimeout(() => onCommit(el.innerText.replace(/ /g, " ").trim()), 700); });
    }
  };

  const flip = (els, mutate) => {
    const before = new Map(els.map((e) => [e, e.getBoundingClientRect().top]));
    mutate();
    if (calm) return;
    els.forEach((e) => {
      const dy = before.get(e) - e.getBoundingClientRect().top;
      if (dy) e.animate([{ transform: `translateY(${dy}px)` }, { transform: "none" }], { duration: 200, easing: "cubic-bezier(.2,.8,.2,1)" });
    });
  };

  // Drag to reorder by a .grip handle, with pointer events so touch works too. Alt+arrow keys move a focused handle.
  const sortable = (list, onDrop) => {
    list.addEventListener("pointerdown", (e) => {
      const grip = e.target.closest(".grip");
      if (!grip || !list.contains(grip) || e.button > 0) return;
      const item = grip.closest("li");
      e.preventDefault();
      try { grip.setPointerCapture(e.pointerId); } catch (err) {}
      item.classList.add("dragging");
      list.classList.add("sorting");
      const move = (ev) => {
        const others = [...list.children].filter((li) => li !== item && li.offsetParent !== null && !li.classList.contains("fixed"));
        const next = others.find((li) => { const r = li.getBoundingClientRect(); return ev.clientY < r.top + r.height / 2; });
        if (next ? item.nextElementSibling !== next : list.lastElementChild !== item) {
          flip(others, () => (next ? list.insertBefore(item, next) : list.appendChild(item)));
        }
      };
      const up = () => {
        item.classList.remove("dragging");
        list.classList.remove("sorting");
        removeEventListener("pointermove", move);
        removeEventListener("pointerup", up);
        removeEventListener("pointercancel", up);
        onDrop();
      };
      addEventListener("pointermove", move);
      addEventListener("pointerup", up);
      addEventListener("pointercancel", up);
    });
    list.addEventListener("keydown", (e) => {
      const grip = e.target.closest(".grip");
      if (!grip || !e.altKey || !["ArrowUp", "ArrowDown"].includes(e.key)) return;
      e.preventDefault();
      const item = grip.closest("li");
      const target = e.key === "ArrowUp" ? item.previousElementSibling : item.nextElementSibling?.nextElementSibling;
      if (e.key === "ArrowUp" && !target) return;
      list.insertBefore(item, target || null);
      grip.focus();
      onDrop();
    });
  };

  const whenLabel = (date) => {
    const d = daysFrom(new Date(), date);
    if (d === 0) return "Today";
    if (d === 1) return "Tomorrow";
    if (d === -1) return "Yesterday";
    if (d > 1 && d < 7) return date.toLocaleDateString(undefined, { weekday: "short" });
    return short(date, date.getFullYear() === new Date().getFullYear() ? {} : { year: "numeric" });
  };

  // "@today", "@tomorrow", "@fri", "@2027-01-08" or "@1/8" in typed text become a due date.
  const parseDue = (token) => {
    const t = token.toLowerCase(), now = new Date();
    if (t === "today") return dayKey(now);
    if (t === "tomorrow" || t === "tmr") return dayKey(new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1));
    const names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
    const w = names.indexOf(t.slice(0, 3));
    if (w >= 0) { const add = ((w - now.getDay() + 7) % 7) || 7; return dayKey(new Date(now.getFullYear(), now.getMonth(), now.getDate() + add)); }
    if (parseDay(t)) return t.slice(0, 10);
    const md = /^(\d{1,2})\/(\d{1,2})$/.exec(t);
    if (md) { let d = new Date(now.getFullYear(), +md[1] - 1, +md[2]); if (daysFrom(now, d) < -30) d.setFullYear(d.getFullYear() + 1); return dayKey(d); }
    return null;
  };

  // ── Task list ───────────────────────────────────────────────
  upgrade(".hn-tasks", "tasks", (el, st) => {
    const fromHTML = () => [...el.querySelectorAll("li")].map((li) => {
      const item = { t: li.textContent.trim() };
      if (li.hasAttribute("data-done")) item.d = 1;
      if (li.dataset.due) item.due = li.dataset.due;
      if (li.dataset.tag) item.tag = li.dataset.tag;
      return item;
    });
    const state = st.state && Array.isArray(st.state.items) ? st.state : { items: fromHTML() };
    const save = () => st.save(state);

    const count = h("span", { class: "count" });
    const meter = h("i");
    const toggle = h("button", { class: "toggle", type: "button", "aria-pressed": String(!!state.hide) });
    const list = h("ul", { class: "items" });
    const empty = h("p", { class: "empty" });
    const input = h("input", { type: "text", placeholder: "Add a task", "aria-label": "Add a task", enterkeyhint: "done" });
    const hint = h("span", { class: "hint", text: "#tag  @date" });
    const form = h("form", { class: "add" }, h("span", { class: "plus", html: icon.plus }), input, hint);

    const refresh = () => {
      const done = state.items.filter((i) => i.d).length, total = state.items.length;
      count.innerHTML = `<b>${done}</b> of ${total} done`;
      meter.style.width = total ? (done / total) * 100 + "%" : "0%";
      toggle.textContent = state.hide ? `Show done${done ? ` (${done})` : ""}` : "Hide done";
      toggle.setAttribute("aria-pressed", String(!!state.hide));
      el.classList.toggle("hide-done", !!state.hide);
      const visible = state.items.filter((i) => !(state.hide && i.d)).length;
      empty.textContent = total === 0 ? "Nothing here yet. Add the first task below." : visible === 0 ? "All done. Nice work." : "";
      empty.hidden = visible > 0;
    };

    const row = (item) => {
      const li = h("li", { class: item.d ? "done" : "" });
      li.item = item;
      const box = h("button", { class: "box", type: "button", role: "checkbox", "aria-checked": String(!!item.d), "aria-label": "Done", html: icon.check });
      const text = h("span", { class: "text", text: item.t });
      const chips = h("span", { class: "chips" });
      if (item.due) {
        const d = parseDay(item.due);
        if (d) chips.append(h("span", { class: "chip due" + (!item.d && daysFrom(new Date(), d) < 0 ? " late" : daysFrom(new Date(), d) === 0 ? " soon" : ""), text: whenLabel(d), title: d.toLocaleDateString() }));
      }
      if (item.tag) chips.append(h("span", { class: "chip tag", text: "#" + item.tag }));
      const del = h("button", { class: "del", type: "button", "aria-label": "Delete", html: icon.x });
      const grip = h("button", { class: "grip", type: "button", "aria-label": "Drag to reorder, or Alt+arrow keys", html: icon.grip });
      box.addEventListener("click", () => {
        item.d ? delete item.d : (item.d = 1);
        li.classList.toggle("done", !!item.d);
        box.setAttribute("aria-checked", String(!!item.d));
        chips.querySelector(".late")?.classList.toggle("late", !item.d);
        if (item.d && !calm) li.classList.add("pop"), setTimeout(() => li.classList.remove("pop"), 400);
        save(); refresh();
      });
      editable(text, (value) => {
        if (!value) { remove(); return; }
        if (value !== item.t) { item.t = value; save(); }
      });
      const remove = () => {
        state.items.splice(state.items.indexOf(item), 1);
        const finish = () => { li.remove(); save(); refresh(); };
        if (calm) finish(); else { li.classList.add("leaving"); setTimeout(finish, 180); }
      };
      del.addEventListener("click", remove);
      li.append(grip, box, text, chips, del);
      return li;
    };

    form.addEventListener("submit", (e) => {
      e.preventDefault();
      let text = input.value.trim();
      if (!text) return;
      const item = {};
      text = text.replace(/(^|\s)#([\p{L}\p{N}_-]+)/gu, (_, s, tag) => { item.tag = tag; return s; });
      text = text.replace(/(^|\s)@(\S+)/g, (all, s, tok) => { const due = parseDue(tok); if (due) { item.due = due; return s; } return all; });
      item.t = text.replace(/\s+/g, " ").trim() || input.value.trim();
      state.items.push(Object.assign({ t: item.t }, item.due && { due: item.due }, item.tag && { tag: item.tag }));
      const li = row(state.items[state.items.length - 1]);
      li.classList.add("entering");
      list.append(li);
      input.value = "";
      save(); refresh();
    });
    toggle.addEventListener("click", () => { state.hide ? delete state.hide : (state.hide = 1); save(); refresh(); });
    sortable(list, () => { state.items = [...list.children].map((li) => li.item); save(); });

    el.replaceChildren(
      h("div", { class: "bar" }, count, h("span", { class: "meter" }, meter), toggle),
      list, empty, form,
    );
    state.items.forEach((item) => list.append(row(item)));
    refresh();
  });

  // ── Editable timeline ───────────────────────────────────────
  upgrade(".hn-events", "events", (el, st) => {
    const fromHTML = () => [...el.querySelectorAll("li")].map((li) => {
      const time = li.querySelector("time");
      const item = { d: (time?.getAttribute("datetime") || li.dataset.date || "").slice(0, 10), t: (li.querySelector("b, strong")?.textContent || "").trim() };
      const note = li.querySelector("span, p");
      if (note) item.n = note.textContent.trim();
      if (!item.t) item.t = [...li.childNodes].filter((n) => n !== time).map((n) => n.textContent).join(" ").trim();
      return item;
    }).filter((i) => parseDay(i.d));
    const state = st.state && Array.isArray(st.state.items) ? st.state : { items: fromHTML() };
    const save = () => st.save(state);
    const list = h("ol", { class: "track" });
    const date = h("input", { type: "date", "aria-label": "Date", required: true, value: dayKey() });
    const title = h("input", { type: "text", placeholder: "Add an event", "aria-label": "Event", required: true });
    const form = h("form", { class: "add" }, date, title, h("button", { type: "submit", class: "hn-button primary", text: "Add" }));

    const render = (fresh) => {
      state.items.sort((a, b) => a.d.localeCompare(b.d));
      const today = new Date(), key = dayKey(today);
      const rows = [];
      let marked = false;
      const marker = () => h("li", { class: "now fixed" }, h("span", { class: "label", text: "Today" }), h("span", { class: "date", text: today.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" }) }));
      state.items.forEach((item) => {
        if (!marked && item.d > key) { rows.push(marker()); marked = true; }
        const d = parseDay(item.d), gap = daysFrom(today, d);
        const rel = gap === 0 ? "Today" : gap > 0 ? `in ${gap} ${gap === 1 ? "day" : "days"}` : `${-gap} ${gap === -1 ? "day" : "days"} ago`;
        const li = h("li", { class: gap < 0 ? "past" : gap === 0 ? "present" : "future" });
        const name = h("div", { class: "what", text: item.t });
        editable(name, (v) => { if (!v) { state.items.splice(state.items.indexOf(item), 1); save(); render(); return; } if (v !== item.t) { item.t = v; save(); } });
        const del = h("button", { class: "del", type: "button", "aria-label": "Delete", html: icon.x, onclick: () => { state.items.splice(state.items.indexOf(item), 1); save(); render(); } });
        li.append(...[
          h("div", { class: "when" }, h("time", { datetime: item.d, text: d.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric", year: d.getFullYear() === today.getFullYear() ? undefined : "numeric" }) }), h("span", { class: "rel", text: rel })),
          name,
          item.n ? h("div", { class: "detail", text: item.n }) : null,
          del,
        ].filter(Boolean));
        if (fresh && item === fresh) li.classList.add("entering");
        rows.push(li);
      });
      if (!marked) rows.push(marker());
      list.replaceChildren(...rows);
    };
    form.addEventListener("submit", (e) => {
      e.preventDefault();
      if (!parseDay(date.value) || !title.value.trim()) return;
      const item = { d: date.value, t: title.value.trim() };
      state.items.push(item);
      title.value = "";
      save(); render(item);
    });
    el.replaceChildren(list, form);
    render();
  });

  // ── Weather (Open-Meteo, no key) ────────────────────────────
  const sky = (code) => {
    if (code === 0) return ["sun", "Clear"];
    if (code <= 2) return ["partly", code === 1 ? "Mostly clear" : "Partly cloudy"];
    if (code === 3) return ["cloud", "Cloudy"];
    if (code <= 48) return ["fog", "Fog"];
    if (code <= 57) return ["rain", "Drizzle"];
    if (code <= 67) return ["rain", code >= 65 ? "Heavy rain" : "Rain"];
    if (code <= 77) return ["snow", "Snow"];
    if (code <= 82) return ["rain", "Showers"];
    if (code <= 86) return ["snow", "Snow showers"];
    return ["storm", "Thunderstorms"];
  };
  const cloudPath = '<path class="cloud" d="M7.5 19h9.2a4.3 4.3 0 0 0 .5-8.6 5.6 5.6 0 0 0-10.8 1.4A3.6 3.6 0 0 0 7.5 19z"/>';
  const skyIcon = (kind) => {
    const sun = '<g class="sun"><circle cx="12" cy="12" r="4.2"/><path d="M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6 7 7M17 17l1.4 1.4M5.6 18.4 7 17M17 7l1.4-1.4"/></g>';
    const body = {
      sun,
      partly: '<g class="sun" transform="translate(-3 -3) scale(.8)"><circle cx="12" cy="12" r="4.2"/><path d="M12 3v2M3 12h2M5.6 5.6 7 7M17 7l1.4-1.4M12 19v1"/></g>' + cloudPath,
      cloud: cloudPath,
      fog: '<path class="line" d="M4 9h16M6 13h12M4 17h16"/>',
      rain: '<g transform="translate(0 -3)">' + cloudPath + '</g><path class="drop" d="M9 19l-1 2.5M13 19l-1 2.5M17 19l-1 2.5"/>',
      snow: '<g transform="translate(0 -3)">' + cloudPath + '</g><g class="flake"><circle cx="8.5" cy="20" r="1"/><circle cx="12.5" cy="21.5" r="1"/><circle cx="16.5" cy="20" r="1"/></g>',
      storm: '<g transform="translate(0 -3)">' + cloudPath + '</g><path class="bolt" d="M12.5 15.5 10 20h3l-1.5 3.5"/>',
    }[kind];
    return `<svg class="sky ${kind}" viewBox="0 0 24 24" aria-hidden="true">${body}</svg>`;
  };
  document.querySelectorAll(".hn-weather").forEach((el) => {
    if (el.dataset.live) return;
    el.dataset.live = "1";
    const { lat, lon } = el.dataset;
    const place = el.dataset.place || el.querySelector(".place")?.textContent.trim() || "Weather";
    const fahrenheit = (el.dataset.unit || (/^en-(US|LR|MM)/.test(navigator.language) ? "f" : "c")).toLowerCase().startsWith("f");
    const cacheKey = `hn-weather:${lat},${lon},${fahrenheit ? "f" : "c"}`;
    const deg = (n) => Math.round(n) + "°";
    const draw = (data, stale) => {
      const cur = data.current, daily = data.daily;
      const [kind, words] = sky(cur.weather_code);
      const lows = daily.temperature_2m_min, highs = daily.temperature_2m_max;
      const lo = Math.min(...lows), hi = Math.max(...highs), span = Math.max(1, hi - lo);
      const days = daily.time.map((t, i) => {
        const d = parseDay(t), [k, w] = sky(daily.weather_code[i]);
        const rain = daily.precipitation_probability_max?.[i];
        return h("li", {},
          h("span", { class: "day", text: i === 0 ? "Today" : d.toLocaleDateString(undefined, { weekday: "short" }) }),
          h("span", { class: "ico", title: w, html: skyIcon(k) }),
          h("span", { class: "rain", text: rain >= 20 ? rain + "%" : "" }),
          h("span", { class: "lo", text: deg(lows[i]) }),
          h("span", { class: "range" }, h("i", { style: `left:${((lows[i] - lo) / span) * 100}%;right:${100 - ((highs[i] - lo) / span) * 100}%` })),
          h("span", { class: "hi", text: deg(highs[i]) }),
        );
      });
      const updated = new Date(data.fetched);
      el.classList.add("is-live");
      el.replaceChildren(
        h("div", { class: "is-wide" }, h("div", { class: "now" },
          h("div", {},
            h("div", { class: "place", text: place }),
            h("div", { class: "temp", text: deg(cur.temperature_2m) }),
            h("div", { class: "words", text: words }),
            h("div", { class: "hilo", text: `H ${deg(highs[0])}  L ${deg(lows[0])}  ·  Feels ${deg(cur.apparent_temperature)}` }),
          ),
          h("span", { class: "big", html: skyIcon(kind) }),
        ),
        h("ul", { class: "days" }, days)),
        h("p", { class: "src", text: (stale ? "Offline · last updated " : "Updated ") + updated.toLocaleString(undefined, { weekday: "short", hour: "numeric", minute: "2-digit" }) + " · Open-Meteo" }),
      );
    };
    const offline = () => {
      el.classList.add("is-live", "offline");
      el.replaceChildren(h("div", { class: "place", text: place }), h("p", { class: "words", text: "Forecast unavailable offline" }));
    };
    let cached = null;
    try { cached = JSON.parse(localStorage.getItem(cacheKey)); } catch (e) {}
    if (cached) draw(cached, true);
    if (!lat || !lon || !window.fetch) { if (!cached) offline(); return; }
    const url = `https://api.open-meteo.com/v1/forecast?latitude=${encodeURIComponent(lat)}&longitude=${encodeURIComponent(lon)}`
      + "&current=temperature_2m,apparent_temperature,weather_code&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
      + `&timezone=auto&forecast_days=${Math.min(7, Math.max(3, parseInt(el.dataset.days) || 7))}` + (fahrenheit ? "&temperature_unit=fahrenheit" : "");
    const controller = new AbortController();
    setTimeout(() => controller.abort(), 8000);
    fetch(url, { signal: controller.signal })
      .then((r) => (r.ok ? r.json() : Promise.reject(r.status)))
      .then((data) => {
        if (!data.current || !data.daily) throw new Error("shape");
        data = { current: data.current, daily: data.daily, fetched: Date.now() };
        try { localStorage.setItem(cacheKey, JSON.stringify(data)); } catch (e) {}
        draw(data, false);
      })
      .catch(() => { if (!cached) offline(); });
  });

  // ── Live countdown ──────────────────────────────────────────
  document.querySelectorAll(".hn-countdown[data-to]").forEach((el) => {
    if (el.dataset.live) return;
    const raw = el.dataset.to.trim();
    const target = /^\d{4}-\d{2}-\d{2}$/.test(raw) ? new Date(raw + "T00:00:00") : new Date(raw);
    if (isNaN(target)) return;
    el.dataset.live = "1";
    const units = [["days", 864e5], ["hours", 36e5], ["minutes", 6e4], ["seconds", 1e3]];
    const cells = units.map(([name]) => {
      const n = h("b", { text: "0" });
      return { n, el: h("div", { class: "unit" }, n, h("small", { text: name })) };
    });
    const clock = h("div", { class: "clock", role: "timer" }, cells.map((c) => c.el));
    const done = h("p", { class: "arrived", hidden: true, text: el.dataset.done || "It's here." });
    (el.querySelector(".when") || el.lastElementChild)?.before(clock, done);
    el.classList.add("is-live");
    const tick = () => {
      let left = target - Date.now();
      if (left <= 0) { clock.hidden = true; done.hidden = false; el.classList.add("arrived"); return false; }
      units.forEach(([, size], i) => {
        const v = Math.floor(left / size);
        left -= v * size;
        const text = i === 0 ? String(v) : pad(v);
        if (cells[i].n.textContent !== text) {
          cells[i].n.textContent = text;
          if (i === 3 && !calm) cells[i].n.animate([{ transform: "translateY(-30%)", opacity: 0.2 }, { transform: "none", opacity: 1 }], { duration: 260, easing: "ease-out" });
        }
      });
      return true;
    };
    if (tick()) { const timer = setInterval(() => tick() || clearInterval(timer), 1000); }
  });

  // ── Habit grid ──────────────────────────────────────────────
  upgrade(".hn-habits", "habits", (el, st) => {
    const fromHTML = () => [...el.querySelectorAll("li")].map((li) => ({ t: li.textContent.trim(), d: (li.dataset.done || "").split(",").map((s) => s.trim()).filter(parseDay) }));
    const state = st.state && Array.isArray(st.state.h) ? st.state : { h: fromHTML() };
    const keep = 120;
    const save = () => {
      const cutoff = dayKey(new Date(Date.now() - keep * 864e5));
      state.h.forEach((habit) => (habit.d = habit.d.filter((d) => d >= cutoff).sort()));
      st.save(state);
    };
    const grid = h("div", { class: "grid", role: "grid" });
    const input = h("input", { type: "text", placeholder: "Add a habit", "aria-label": "Add a habit" });
    const form = h("form", { class: "add" }, h("span", { class: "plus", html: icon.plus }), input);
    let span = 14;
    const streak = (habit) => {
      const set = new Set(habit.d);
      const day = new Date();
      if (!set.has(dayKey(day))) day.setDate(day.getDate() - 1);
      let n = 0;
      while (set.has(dayKey(day))) { n++; day.setDate(day.getDate() - 1); }
      return n;
    };
    const render = () => {
      const today = new Date();
      const days = Array.from({ length: span }, (_, i) => new Date(today.getFullYear(), today.getMonth(), today.getDate() - (span - 1 - i)));
      grid.style.setProperty("--days", span);
      const head = [h("span", { class: "corner" }), ...days.map((d, i) => h("span", { class: "dow" + (i === span - 1 ? " today" : ""), title: d.toLocaleDateString() }, h("small", { text: d.toLocaleDateString(undefined, { weekday: "narrow" }) }), h("b", { text: d.getDate() }))), h("span", { class: "corner" })];
      const rows = state.h.flatMap((habit) => {
        const set = new Set(habit.d);
        const s = streak(habit);
        const name = h("span", { class: "name", text: habit.t });
        editable(name, (v) => { if (!v) { state.h.splice(state.h.indexOf(habit), 1); save(); render(); return; } habit.t = v; save(); });
        return [
          name,
          ...days.map((d, i) => {
            const key = dayKey(d);
            const cell = h("button", { class: "cell" + (set.has(key) ? " on" : "") + (i === span - 1 ? " today" : ""), type: "button", "aria-pressed": String(set.has(key)), "aria-label": `${habit.t}, ${d.toLocaleDateString()}` });
            cell.addEventListener("click", () => {
              set.has(key) ? set.delete(key) : set.add(key);
              habit.d = [...set];
              save(); render();
              if (!calm && set.has(key)) grid.querySelector(`[aria-label="${CSS.escape(cell.getAttribute("aria-label"))}"]`)?.classList.add("pop");
            });
            return cell;
          }),
          h("span", { class: "streak" + (s >= 3 ? " hot" : ""), title: "Current streak", text: s ? `${s}d` : "–" }),
        ];
      });
      grid.replaceChildren(...head, ...rows);
    };
    form.addEventListener("submit", (e) => { e.preventDefault(); const t = input.value.trim(); if (!t) return; state.h.push({ t, d: [] }); input.value = ""; save(); render(); });
    el.replaceChildren(grid, form);
    const fit = () => {
      const width = el.clientWidth;
      const next = Math.max(7, Math.min(parseInt(el.dataset.days) || 21, Math.floor((width - (width <= 520 ? 80 : 190)) / 34)));
      if (next !== span) { span = next; render(); }
    };
    render();
    fit();
    if ("ResizeObserver" in window) new ResizeObserver(fit).observe(el);
  });

  // ── Poll ────────────────────────────────────────────────────
  upgrade(".hn-poll", "poll", (el, st) => {
    const question = el.querySelector(".q");
    const fromHTML = () => [...el.querySelectorAll("li")].map((li) => ({ t: li.textContent.trim(), v: parseInt(li.dataset.votes) || 0 }));
    const state = st.state && Array.isArray(st.state.o) ? st.state : { o: fromHTML() };
    const save = () => st.save(state);
    const list = h("ul", { class: "options" });
    const total = h("span", { class: "total" });
    const reset = h("button", { class: "link", type: "button", text: "Reset" });
    const input = h("input", { type: "text", placeholder: "Add an option", "aria-label": "Add an option" });
    const form = h("form", { class: "add" }, h("span", { class: "plus", html: icon.plus }), input);
    const render = (bumped) => {
      const sum = state.o.reduce((a, o) => a + o.v, 0), top = Math.max(0, ...state.o.map((o) => o.v));
      total.textContent = `${sum} ${sum === 1 ? "vote" : "votes"} · tap to vote`;
      list.replaceChildren(...state.o.map((o) => {
        const pct = sum ? Math.round((o.v / sum) * 100) : 0;
        const btn = h("button", { type: "button", class: "option" + (o.v && o.v === top ? " lead" : ""), "aria-label": `${o.t}: ${o.v} votes. Vote` },
          h("span", { class: "fill", style: `width:${pct}%` }),
          h("span", { class: "label", text: o.t }),
          h("span", { class: "pct", text: sum ? pct + "%" : "" }),
          h("span", { class: "votes", text: String(o.v) }),
        );
        btn.addEventListener("click", () => { o.v++; save(); render(o); });
        btn.addEventListener("contextmenu", (e) => { e.preventDefault(); if (o.v > 0) { o.v--; save(); render(); } });
        const li = h("li", {}, btn);
        if (bumped === o && !calm) btn.animate([{ transform: "scale(.985)" }, { transform: "none" }], { duration: 220, easing: "ease-out" });
        return li;
      }));
    };
    reset.addEventListener("click", () => { state.o.forEach((o) => (o.v = 0)); save(); render(); });
    form.addEventListener("submit", (e) => { e.preventDefault(); const t = input.value.trim(); if (!t) return; state.o.push({ t, v: 0 }); input.value = ""; save(); render(); });
    el.replaceChildren(...[question, list, h("div", { class: "foot" }, total, reset), form].filter(Boolean));
    render();
  });

  // ── Sticky board ────────────────────────────────────────────
  const stickyColors = ["accent", "accent-2", "good", "bad", "plain"];
  upgrade(".hn-board", "board", (el, st) => {
    const fromHTML = () => [...el.querySelectorAll(":scope > p, :scope > div")].map((n) => ({ t: n.innerText.trim(), c: n.dataset.color || "accent-2" }));
    const state = st.state && Array.isArray(st.state.n) ? st.state : { n: fromHTML() };
    const save = () => st.save(state);
    const grid = h("div", { class: "notes" });
    const add = h("button", { class: "new", type: "button" }, h("span", { html: icon.plus }), h("span", { text: "Add note" }));
    const card = (note, focus) => {
      const text = h("div", { class: "text", text: note.t, "data-placeholder": "Write something…" });
      editable(text, (v) => { if (v !== note.t) { note.t = v; save(); } }, true);
      const swatches = h("div", { class: "swatches" }, stickyColors.map((c) => h("button", { type: "button", class: "sw", "data-color": c, "aria-label": `Color ${c}`, onclick: () => { note.c = c; wrap.dataset.color = c; save(); } })));
      const del = h("button", { class: "del", type: "button", "aria-label": "Delete note", html: icon.x, onclick: () => { state.n.splice(state.n.indexOf(note), 1); save(); wrap.classList.add("leaving"); setTimeout(() => wrap.remove(), calm ? 0 : 180); } });
      const wrap = h("div", { class: "sticky", "data-color": note.c || "accent-2" }, text, h("div", { class: "tools" }, swatches, del));
      if (focus) setTimeout(() => text.focus(), 30);
      return wrap;
    };
    add.addEventListener("click", () => {
      const note = { t: "", c: stickyColors[state.n.length % 4] };
      state.n.push(note);
      const c = card(note, true);
      c.classList.add("entering");
      grid.insertBefore(c, add);
      save();
    });
    grid.append(...state.n.map((n) => card(n)), add);
    el.replaceChildren(grid);
  });

  // ── Counter ─────────────────────────────────────────────────
  upgrade(".hn-counter", "counter", (el, st) => {
    const label = el.querySelector(".label")?.textContent.trim() || "Count";
    const unit = el.dataset.unit || "";
    const goal = parseInt(el.dataset.goal) || 0;
    const daily = el.dataset.reset === "daily";
    const start = parseInt(el.querySelector("b")?.textContent) || 0;
    const state = st.state && typeof st.state.n === "number" ? st.state : { n: start };
    if (daily && state.day && state.day !== dayKey()) state.n = 0;
    const save = () => { if (daily) state.day = dayKey(); st.save(state); };
    const value = h("b", { class: "value" });
    const of = h("span", { class: "of" });
    const pips = h("div", { class: "pips", "aria-hidden": "true" });
    const minus = h("button", { class: "step", type: "button", "aria-label": "Minus one", html: icon.minus });
    const plus = h("button", { class: "step plus", type: "button", "aria-label": "Plus one", html: icon.plus });
    const render = (bump) => {
      value.textContent = state.n;
      of.textContent = goal ? `of ${goal}${unit ? " " + unit : ""}` : unit;
      minus.disabled = state.n <= 0;
      el.classList.toggle("met", goal > 0 && state.n >= goal);
      if (goal && goal <= 16) pips.replaceChildren(...Array.from({ length: goal }, (_, i) => h("i", { class: i < state.n ? "on" : "" })));
      else if (goal) pips.replaceChildren(h("span", { class: "meter" }, h("i", { style: `width:${Math.min(100, (state.n / goal) * 100)}%` })));
      if (bump && !calm) value.animate([{ transform: `translateY(${bump > 0 ? -6 : 6}px)`, opacity: 0.4 }, { transform: "none", opacity: 1 }], { duration: 220, easing: "ease-out" });
    };
    minus.addEventListener("click", () => { if (state.n > 0) { state.n--; save(); render(-1); } });
    plus.addEventListener("click", () => { state.n++; save(); render(1); });
    el.replaceChildren(
      h("div", { class: "top" }, h("span", { class: "label", text: label }), daily ? h("span", { class: "reset", text: "Resets daily" }) : null),
      h("div", { class: "row" }, minus, h("div", { class: "readout", "aria-live": "polite" }, value, of), plus),
      goal ? pips : null,
    );
    render();
  });

  // ── Sliders ─────────────────────────────────────────────────
  upgrade(".hn-sliders", "sliders", (el, st) => {
    const rows = [...el.querySelectorAll("label")].map((l) => ({ t: l.textContent.trim(), v: Math.round(percentOf(l.dataset.value)) }));
    const state = st.state && st.state.v ? st.state : { v: {} };
    const items = rows.map((r) => {
      const v = state.v[r.t] ?? r.v;
      const out = h("output", { text: v + "%" });
      const range = h("input", { type: "range", min: 0, max: 100, step: 1, value: v, "aria-label": r.t });
      const set = () => { range.style.setProperty("--v", range.value + "%"); out.textContent = range.value + "%"; out.classList.toggle("full", range.value === "100"); };
      range.addEventListener("input", set);
      range.addEventListener("change", () => { state.v[r.t] = +range.value; st.save(state); });
      set();
      return h("div", { class: "slider" }, h("div", { class: "row" }, h("span", { text: r.t }), out), range);
    });
    el.replaceChildren(...items);
  });
  function percentOf(raw) {
    raw = String(raw || "0");
    if (raw.includes("/")) { const [a, b] = raw.split("/").map(parseFloat); return b ? Math.min(100, (a / b) * 100) : 0; }
    return Math.min(100, Math.max(0, parseFloat(raw) || 0));
  }

  // ── World clocks ────────────────────────────────────────────
  document.querySelectorAll(".hn-clocks").forEach((el) => {
    if (el.dataset.live) return;
    el.dataset.live = "1";
    const zones = [...el.querySelectorAll("li[data-tz]")].map((li) => ({ tz: li.dataset.tz, name: li.textContent.trim() }))
      .filter((z) => { try { new Intl.DateTimeFormat(undefined, { timeZone: z.tz }); return true; } catch (e) { return false; } });
    const cards = zones.map((z) => {
      const time = h("b", { class: "time" }), ampm = h("span", { class: "ampm" }), meta = h("span", { class: "meta" }), dial = h("span", { class: "dial", "aria-hidden": "true" }, h("i", { class: "hr" }), h("i", { class: "mn" }));
      return { z, time, ampm, meta, dial, li: h("li", {}, dial, h("div", {}, h("span", { class: "city", text: z.name }), h("div", { class: "line" }, time, ampm), meta)) };
    });
    const offset = (tz, at) => {
      const parts = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone: tz, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric" }).formatToParts(at).map((p) => [p.type, p.value]));
      return { date: new Date(+parts.year, parts.month - 1, +parts.day, +parts.hour, +parts.minute) };
    };
    const tick = () => {
      const now = new Date();
      cards.forEach((c) => {
        const { date } = offset(c.z.tz, now);
        const text = date.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
        const m = /^(.*?)\s?([AaPp]\.?[Mm]\.?)$/.exec(text);
        c.time.textContent = m ? m[1] : text;
        c.ampm.textContent = m ? m[2] : "";
        const diffH = Math.round((date - new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours(), now.getMinutes())) / 36e5 * 2) / 2;
        const dd = daysFrom(now, date);
        const dayWord = dd === 0 ? "Today" : dd > 0 ? "Tomorrow" : "Yesterday";
        c.meta.textContent = `${dayWord}, ${diffH === 0 ? "same time" : (diffH > 0 ? "+" : "−") + Math.abs(diffH) + "h"}`;
        const hour = date.getHours() + date.getMinutes() / 60;
        c.li.classList.toggle("night", hour < 6.5 || hour >= 19.5);
        c.dial.style.setProperty("--h", ((hour % 12) / 12) * 360 + "deg");
        c.dial.style.setProperty("--m", (date.getMinutes() / 60) * 360 + "deg");
      });
    };
    el.classList.add("is-live");
    el.replaceChildren(h("ul", {}, cards.map((c) => c.li)));
    tick();
    setInterval(tick, 15000);
  });

  // ── Focus timer ─────────────────────────────────────────────
  upgrade(".hn-timer", "timer", (el, st) => {
    const focus = (parseFloat(el.dataset.minutes) || 25) * 6e4, rest = (parseFloat(el.dataset.break) || 5) * 6e4;
    const state = st.state && st.state.day === dayKey() ? st.state : { day: dayKey(), s: 0 };
    let mode = "focus", length = focus, left = focus, endsAt = 0, timer = 0;
    const face = h("b", { class: "face" }), label = h("small", { class: "mode" });
    const ring = h("div", { class: "ring", role: "timer" }, h("div", {}, face, label));
    const go = h("button", { class: "hn-button primary", type: "button" });
    const reset = h("button", { class: "hn-button", type: "button", text: "Reset" });
    const skip = h("button", { class: "hn-button", type: "button", text: "Skip" });
    const count = h("p", { class: "sessions" });
    const fmt = (ms) => { const s = Math.ceil(ms / 1000); return `${Math.floor(s / 60)}:${pad(s % 60)}`; };
    const draw = () => {
      face.textContent = fmt(left);
      label.textContent = mode === "focus" ? "Focus" : "Break";
      ring.style.setProperty("--p", ((1 - left / length) * 100).toFixed(2) + "%");
      el.classList.toggle("resting", mode !== "focus");
      el.classList.toggle("running", !!timer);
      go.textContent = timer ? "Pause" : left < length ? "Resume" : "Start";
      count.textContent = state.s ? `${state.s} ${state.s === 1 ? "session" : "sessions"} today` : "No sessions yet today";
    };
    const switchMode = (next) => { mode = next; length = left = next === "focus" ? focus : rest; };
    const stop = () => { clearInterval(timer); timer = 0; };
    const step = () => {
      left = Math.max(0, endsAt - Date.now());
      if (left === 0) {
        stop();
        if (mode === "focus") { state.s++; st.save(state); }
        switchMode(mode === "focus" ? "rest" : "focus");
        if (!calm) ring.animate([{ transform: "scale(1.04)" }, { transform: "none" }], { duration: 500, easing: "ease-out" });
      }
      draw();
    };
    go.addEventListener("click", () => {
      if (timer) { stop(); left = Math.max(0, endsAt - Date.now()); }
      else { endsAt = Date.now() + left; timer = setInterval(step, 250); }
      draw();
    });
    reset.addEventListener("click", () => { stop(); switchMode("focus"); draw(); });
    skip.addEventListener("click", () => { stop(); switchMode(mode === "focus" ? "rest" : "focus"); draw(); });
    el.replaceChildren(ring, h("div", { class: "controls" }, go, reset, skip), count);
    draw();
  });
})();
