# Templates, kit and themes

## Files

| Path | What |
|---|---|
| `Templates/notes/*.html` | Full-page templates (over 40) |
| `Templates/snippets/*.html` | Blocks to insert into any note (over 40) |
| `Templates/themes.json` | 14 themes |
| `Templates/kit.css`, `kit.js` | Shared components and behavior |
| `Templates/widgets.css`, `widgets.js` | Tasks, sticky notes, polls, timers |

## A rendered note

```html
<head>
  <title>Weekly Review</title>
  <meta name="tags" content="weekly">
  <meta name="htmlnotes-template" content="weekly-review">
  <meta name="htmlnotes-theme" content="white">
  <style id="hn-theme">…</style>
  <style id="hn-kit">…</style>
</head>
<body>
  <main class="hn-page">…</main>
  <script type="application/json" id="hn-state">{}</script>
  <script id="hn-kit-js">…</script>
</body>
```

A theme is the starting look of a new page. Notes have no theme switcher; agents restyle a page by editing it.

## Template manifest

```html
<script type="application/json" id="htmlnotes-template">
{
  "id": "trip", "title": "Trip", "category": "Travel & Events",
  "symbol": "airplane", "theme": "coastal",
  "description": "Flights, stays and a day-by-day plan.",
  "fields": [
    { "name": "title", "type": "string", "label": "Trip name", "hint": "Like Coast Weekend" },
    { "name": "days", "type": "items", "label": "Days", "fields": [
      { "name": "date", "type": "string" }, { "name": "plan", "type": "string" } ] },
    { "name": "packing", "type": "list", "label": "Packing" }
  ],
  "sample": { "title": "Coast Weekend", "days": [], "packing": ["Rain jacket"] }
}
</script>
```

- `string`: one value. `items`: a list of objects with their own fields. `list`: a list of strings.
- `<!-- htmlnotes:style -->` in the head marks where theme and kit styles go; the kit script is added before `</body>`.
- Categories are ordered Plan, Travel & Events, Food & Home, Work, Design, Personal, Health, Money, Learning, Creative.
- Fields are filled by Apple Intelligence, Claude or the sync server from a description, or from the sample.
- Siri's Create from Template and the agents' `create_from_template` tool use the same templates, in the default theme. Pages made without a template (`create_page`, Create Note) are kit pages in that theme too.

## Placeholder language

| Syntax | Meaning |
|---|---|
| `{{name}}` | The value, HTML-escaped |
| `{{#list}}…{{/list}}` | Repeat for each item; inside, `{{.}}` is the item and `{{@n}}` its 1-based index |
| `{{?name}}…{{/name}}` | Only when the value is set and not empty |
| `{{^name}}…{{/name}}` | Only when the value is empty |
| `{{name\|number}}`, `\|short`, `\|count`, `\|initial` | Format a number, shorten, count a list, first letter |

## Kit components

- **Page:** `.hn-page`, `.hn-hero`, `.hn-masthead`, `section.hn-section` (with `data-nav` for the sticky top nav), `.hn-toc`.
- **Text:** `.hn-eyebrow`, `.hn-title`, `.hn-lede`, `.hn-h2`, `.hn-h3`, `.hn-muted`, `.hn-prose`, `.hn-quote`, `.hn-callout`.
- **Layout:** `.hn-card`, `.hn-grid` (`.two`, `.three`), `.hn-bento`, `.hn-split`, `.hn-stack`, `.hn-full-bleed`.
- **Data:** `.hn-kpis`/`.hn-kpi`, `.hn-stat`, `.hn-table`, `.hn-progress`, `.hn-ring[data-value]`, `.hn-donut`, `.hn-bar`, `figure.hn-line[data-values][data-labels]` (hover shows each value), `.hn-timeline`, `.hn-steps`, `.hn-calendar[data-month]`, `.hn-week`, `.hn-kanban`.
- **Bits:** `.hn-tag`, `.hn-chip`, `.hn-person`, `.hn-avatars`, `.hn-swatches`, `.hn-pros`/`.hn-cons`, `.hn-rating`, `.hn-ticket`.
- **Behavior:** `.hn-collapse`, `.hn-tablist`/`.hn-tabpanel`, `.hn-modal` with `[data-open]`, `[data-countdown]`, `[data-date]`.
- **Navigation:** `.hn-breadcrumb[data-auto]` and `.hn-subpages[data-auto]` fill themselves from the app (`window.__hnNav`).
- **Interactive:** see [Interactive state](interactive-state.md).

## Themes

paper, studio, midnight, garden, sunset, mono, ink, coastal, white, basic, sepia, cream, slate, graphite. Each sets CSS variables (`--hn-ink`, `--hn-surface`, `--hn-accent`, …) for light and dark, and a density setting scales spacing.
