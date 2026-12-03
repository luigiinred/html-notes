---
name: html-notes-templates
description: Build or edit HTML Notes pages and templates with the shared kit — components, snippets, themes, the template manifest, interactive state (hn-state), breadcrumbs, subpages and file embeds — and how Siri and the in-app agent create pages from them. Use when asked to make a note, dashboard, template or design system page for the HTML Notes app, add a component to a note, restyle a page, or add a new template to Templates/.
---

# HTML Notes templates and pages

A note is a single `.html` file. The app injects a theme stylesheet, the kit stylesheet and the kit script into it, so a page only needs semantic markup with `hn-*` classes.

## How much to use the kit

- **Strong models (Opus and similar): design freely.** Pick whatever layout, styles, scripts and libraries suit the content. Templates, snippets, themes and `hn-*` classes are optional parts to borrow from, not rules. A page that ignores the kit entirely is fine.
- **Smaller models: build from parts.** Start from the closest template, fill its fields, and add kit components and snippets instead of writing layout and styles from scratch.
- Either way, the page should work on a phone as well as a desktop, and interactive parts should save through `hn-state` (below).
- Themes are starting looks for new pages, not something the user switches later. The app has no theme switcher.

## Start from a template

Every way of making a page goes through the templates and the kit, so pages look the same however they were made:

| Who | How |
|---|---|
| You, writing files | Copy the closest `Templates/notes/*.html`, fill its fields, and keep the manifest's `htmlnotes-template` meta. With the MCP server, write the finished page with `write_note` |
| In-app agents (Claude API, servers) | `list_templates`, then `template_fields` for the JSON Schema, then `create_from_template` with `id` and `values` |
| Apple Intelligence | `list_templates`, then `create_from_template` with `id` and a `description`; the app fills the fields with guided generation |
| Siri and Shortcuts | **Create from Template** (template, description, folder), for example "Make a Trip in HTML Notes" |

- Pages from a template use the user's default theme and density (Settings › Style), or the template's own theme when none is set.
- When no template fits, `create_page` (or Siri's Create Note) makes a themed kit page: `main.hn-page` with a breadcrumb and an `hn-hero`. `add_section` then adds or replaces `section.hn-section` blocks by heading, so `id` is the heading's slug and `data-nav` puts it in the top nav. Lines starting with `- ` become a list and `**bold**` works; everything else is escaped.
- If filling a template fails (no model available), the page is created with empty fields and the reply says so.
- The code for all of this is `HTML Notes/Model/LibraryActions.swift` (`createFromTemplate`, `createPage`) and `PageBuilder.swift`.

## Where things live

| Path | What |
|---|---|
| `Templates/notes/*.html` | Full-page templates shown in New from Template and Examples |
| `Templates/snippets/*.html` | Blocks the user can insert into any note |
| `Templates/themes.json` | Themes: paper, studio, midnight, garden, sunset, mono, ink, coastal, white, basic, sepia, cream, slate, graphite |
| `Templates/kit.css`, `kit.js` | Shared components and their behavior |
| `Templates/widgets.css`, `widgets.js` | Heavier widgets: tasks, sticky notes, polls, timers |
| `HTML Notes/Model/Templates.swift` | Renderer: manifest parsing, placeholders, themes, snippet insertion |

## Anatomy of a rendered note

```html
<head>
  <title>Weekly Review</title>
  <meta name="tags" content="weekly, review">
  <meta name="htmlnotes-template" content="weekly-review">
  <meta name="htmlnotes-theme" content="white">
  <style id="hn-theme">…</style>   <!-- swapped when the theme changes -->
  <style id="hn-kit">…</style>
</head>
<body>
  <main class="hn-page">…</main>
  <script type="application/json" id="hn-state">{…}</script>  <!-- must stay before the kit script -->
  <script id="hn-kit-js">…</script>
</body>
```

When editing an existing kit note, keep `hn-theme`, `hn-kit`, `hn-state` and `hn-kit-js` intact and in that order. To restyle a page, edit its styles directly.

## Layout and components

- Page: `main.hn-page` > `header.hn-hero` or `.hn-masthead`, then `section.hn-section` blocks. A `data-nav="Label"` on a section adds it to the sticky top nav.
- Text: `.hn-eyebrow`, `.hn-title`, `.hn-lede`, `.hn-h2`, `.hn-h3`, `.hn-muted`, `.hn-prose`.
- Containers: `.hn-card`, `.hn-grid` (`.two`, `.three`), `.hn-bento`, `.hn-split`, `.hn-stack`.
- Data: `.hn-kpis` / `.hn-kpi`, `.hn-stat`, `.hn-table-wrap` > `table.hn-table`, `.hn-progress`, `.hn-ring[data-value]`, `.hn-donut`, `.hn-bar`, `figure.hn-line[data-values][data-labels]` (optional `data-prefix`, `data-suffix`; hover shows each value), `.hn-timeline`, `.hn-steps`, `.hn-calendar[data-month]`, `.hn-week`, `.hn-kanban`.
- Bits: `.hn-tag`, `.hn-chip`, `.hn-callout`, `.hn-quote`, `.hn-person`, `.hn-avatars`, `.hn-swatches`, `.hn-pros` / `.hn-cons`.
- Behavior: `.hn-collapse` (details), `.hn-tablist` + `.hn-tabpanel`, `.hn-modal` with a `data-open` trigger, `[data-countdown]`, `[data-date]`.

The fastest way to get markup right is to copy the matching file from `Templates/snippets/`; each starts with a `<!-- snippet {...} -->` header.

## Interactive state

Interactive parts save into the note's `hn-state` block, so the file is always current. Give each one a stable `id`.

| Markup | Saves |
|---|---|
| `ul.hn-checklist` with `<li><label><input type="checkbox"> Text</label></li>` | Ticks, added and removed items. `data-fixed` turns off add and remove. |
| `table.hn-toggles[data-ring]` with `.hn-day` buttons | Habit grid cells, added habits |
| `.hn-tasks` (widgets.js) | Tasks with done and due |
| `input`, `textarea`, `select`, `[contenteditable]`, `.hn-notes` | Field values, under the `fields` key |

Add `data-hn-ignore` to a field that should not be saved (a demo input, for example). Unchecked checklist and task items show up in the app's Open Items list. When you rewrite a note, keep its `hn-state` block, or the user's ticks and typed text are lost.

## Subpages and navigation

- Subpages of `Folder/Name.html` live in `Folder/Name/`. See the html-notes-restructure skill.
- `<nav class="hn-breadcrumb" data-auto></nav>` fills in the trail to the page.
- `<div class="hn-subpages" data-auto></div>` lists the page's subpages with an Add button.
- Link between notes with relative paths (`<a href="Name/Vendors.html">`); the app opens them in place with Back.

## Files

Files go in an `Attachments` folder beside the note and are linked by relative path. Images use `<figure class="hn-embed image"><img src="Attachments/x.png" alt="…"></figure>`; PDFs use an `iframe`; anything else is a file card link. `HTML Notes/Model/Embed.swift` has the exact markup.

## Writing a template

1. Add `Templates/notes/<id>.html` with a manifest:
   ```html
   <script type="application/json" id="htmlnotes-template">
   { "id": "…", "title": "…", "category": "…", "symbol": "<SF Symbol>", "theme": "white",
     "description": "…",
     "fields": [ { "name": "title", "type": "string", "label": "…", "hint": "…" },
                 { "name": "items", "type": "items", "label": "…", "fields": [ … ] },
                 { "name": "tips", "type": "list", "label": "…" } ],
     "sample": { … } }
   </script>
   ```
2. Put `<!-- htmlnotes:style -->` in the head where the styles go. The kit script is added before `</body>`.
3. Placeholders: `{{name}}`, `{{#list}}…{{/list}}` (loop, `{{.}}` is the item, `{{@n}}` the 1-based index), `{{?name}}…{{/name}}` (only if set or non-empty), `{{^name}}…{{/name}}` (only if empty). Filters: `|number`, `|short`, `|count`, `|initial`. Guard optional sections with `{{?list}}`, not `{{#list|count}}`.
4. Sample data must be synthetic: no real names, emails, money figures or other personal or company data.
5. Check it renders with nothing left over:
   ```bash
   build/render-templates build/template-previews white
   grep -l "{{" build/template-previews/*.html
   ```
   The `TemplateTests` in `HTMLNotesTests` check the same for every template.
6. Never write a literal `</script>` inside an inline script or a kit.js comment; it ends the script early.

## Design system pages

Use the **Design System** template (`Templates/notes/design-system.html`, theme white) for a product's design system: brand, neutral and status colors with contrast badges and click-to-copy, the type scale drawn in each real font, font families, spacing, corner radii, shadows, a live component preview drawn from the system's own primary, text, border and radius values, a component status table, principles, do's and don'ts, and a changelog. To make one, fill the fields from the source (Figma tokens, a CSS or JSON tokens file); keep the page accent tied to `brand_hex`.
