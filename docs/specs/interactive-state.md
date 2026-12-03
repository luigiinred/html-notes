# Interactive state

HTML notes can be used, not just read: boxes ticked, habits marked, text typed. Everything a page changes is saved back into the note's own file, so the HTML on disk is always current and syncs like any other edit.

## The state block

```html
<script type="application/json" id="hn-state">
{"packing": {"done": {"Passport": true}}, "fields": {"notes": "Bring snacks"}}
</script>
<script id="hn-kit-js">…</script>
```

- One JSON object, keyed by widget id.
- It sits before the kit script, so the kit can read it as the page loads.
- `</` inside values is escaped, so state can never end the script early.
- A note without the block gets one the first time something is saved.

## What saves

| Markup | State | Notes |
|---|---|---|
| `ul.hn-checklist` | `{done: {text: bool}, added: [{t}], removed: [text]}` | Add and remove items unless `data-fixed` |
| `table.hn-toggles[data-ring]` | `{rows: {key: [bool]}, added, removed}` | Habit grid; the ring shows the week's progress |
| `.hn-tasks` | `{items: [{t, d, due}]}` | Tasks with done and due date |
| `input`, `textarea`, `select`, `[contenteditable]`, `.hn-notes` | `fields: {key: value}` | Key is the element's `id`, `name`, or position |
| Sticky notes, polls, timers (`widgets.js`) | Per widget | |

Add `data-hn-ignore` to anything that shouldn't be saved.

## How the app saves

1. The page calls `window.__hnState.set(id, state)`, which posts a `widgetState` message.
2. The app collects changes for 400 ms, merges them into the block and writes the file.
3. The page is not reloaded for its own saves, so typing and scroll position are kept. Any other change to the file reloads the page in place.

## Editing text on the page

Turn on **Edit Text** in an HTML note's toolbar to edit headings, paragraphs, list items, table cells, captions and quotes in place. It is off by default.

- Only text-only elements are editable. Anything inside interactive widgets, navigation, charts, forms, buttons and generated components is left alone.
- Each edit names its element by tag, its text before the edit, and which match it is. The app finds that element in the source and replaces only its contents.
- If the element can't be found (the file changed elsewhere), the page reloads to show the file as it is.
- Enter in a heading or cell finishes the edit; Escape leaves it. Links inside editable text open with ⌘-click.
- Files dropped onto the page are copied into `Attachments` and placed before or after the block under the pointer.

## Open Items

Unchecked checklist and task items from every HTML note, read the same way the page reads them (saved state applied). Ticking one in Open Items writes the same state the page would.
