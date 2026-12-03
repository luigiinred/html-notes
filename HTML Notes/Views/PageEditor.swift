import Foundation
import WebKit

/// Makes an HTML note's text editable in place and takes files dropped onto the page.
/// Edits name their element by tag, text and match number; `PageEdit` applies them to the source.
enum PageEditor {
    struct DroppedFile {
        var name: String
        var data: Data
    }

    static func target(from value: Any?) -> PageEdit.Target? {
        guard let target = value as? [String: Any], let tag = target["tag"] as? String, let text = target["text"] as? String else { return nil }
        return PageEdit.Target(tag: tag, text: text, occurrence: (target["occurrence"] as? NSNumber)?.intValue ?? 0)
    }

    static func files(from value: Any?) -> [DroppedFile] {
        (value as? [[String: Any]] ?? []).compactMap { file in
            guard let encoded = file["data"] as? String, let data = Data(base64Encoded: encoded) else { return nil }
            let name = ((file["name"] as? String) ?? "").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            return DroppedFile(name: name.isEmpty || name.hasPrefix(".") ? "File" + name : name, data: data)
        }
    }

    static func script(editing: Bool) -> String {
        "window.__hnEdit && window.__hnEdit.\(editing ? "enable" : "disable")()"
    }

    static var userScript: WKUserScript {
        WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    static let script = #"""
    (() => {
      if (window.__hnEdit) return;
      const post = (m) => { try { window.webkit.messageHandlers.htmlNotes.postMessage(m); } catch (e) {} };
      const TAGS = "h1,h2,h3,h4,h5,h6,p,li,td,th,figcaption,blockquote,dt,dd";
      const BLOCKS = "h1,h2,h3,h4,h5,h6,p,ul,ol,table,blockquote,figure,pre,dl";
      const SINGLE = /^(H[1-6]|TD|TH|DT|FIGCAPTION)$/;
      const GENERATED = ".hn-breadcrumb[data-auto],.hn-subpages[data-auto],.hn-toc,.hn-topbar,.hn-line,[data-hn-generated]";
      const SKIP = GENERATED + ",script,style,template,svg,button,label,summary,select,textarea,nav,form,[contenteditable]:not([data-hn-edit]),[data-live],[data-hn-ignore],[data-countdown],[data-date],[data-value],[data-values],.hn-checklist,.hn-toggles,.hn-tasks,.hn-sticky,.hn-poll,.hn-notes,.hn-kanban,.hn-calendar,.hn-week,.hn-chart,.hn-ring,.hn-donut,.hn-tablist,[data-open]";
      const INTERACTIVE = "input,button,select,textarea,canvas,svg,video,audio,iframe,object,[data-live],[data-date],[data-countdown]";
      const norm = (s) => (s || "").replace(/\s+/g, " ").trim();
      let enabled = false;

      const style = document.createElement("style");
      style.textContent = `
        [data-hn-edit] { cursor: text; border-radius: 4px; transition: box-shadow .15s; }
        [data-hn-edit]:hover { box-shadow: 0 0 0 4px rgb(128 128 128 / .08); }
        [data-hn-edit]:focus { outline: none; box-shadow: 0 0 0 4px color-mix(in srgb, var(--hn-accent, #3b82f6) 22%, transparent); }
        .hn-drop-line { position: fixed; height: 3px; border-radius: 3px; background: var(--hn-accent, #3b82f6); pointer-events: none; z-index: 2147483647; display: none; }`;
      (document.head || document.documentElement).appendChild(style);

      const clean = (el) => {
        const copy = el.cloneNode(true);
        copy.querySelectorAll("[data-htmlnotes-comment]").forEach((n) => n.removeAttribute("data-htmlnotes-comment"));
        return copy.innerHTML.replace(/<br>$/, "");
      };
      const textOf = (el) => (el.__hnText !== undefined ? el.__hnText : norm(el.textContent));
      const describe = (el) => {
        const text = textOf(el);
        let occurrence = 0;
        for (const other of document.querySelectorAll(el.tagName)) {
          if (other === el) break;
          if (!other.closest(GENERATED) && textOf(other) === text) occurrence++;
        }
        return { tag: el.tagName.toLowerCase(), text, occurrence };
      };

      function send(el) {
        clearTimeout(el.__hnTimer);
        const html = clean(el);
        if (html === el.__hnHTML) return;
        post({ type: "editText", target: describe(el), html });
        el.__hnText = norm(el.textContent);
        el.__hnHTML = html;
      }

      function enable() {
        enabled = true;
        for (const el of document.querySelectorAll(TAGS)) {
          if (el.hasAttribute("data-hn-edit") || el.closest(SKIP) || el.querySelector(TAGS) || el.querySelector(INTERACTIVE)) continue;
          el.__hnText = norm(el.textContent);
          el.__hnHTML = clean(el);
          el.setAttribute("data-hn-edit", "");
          el.contentEditable = "plaintext-only";
          if (el.contentEditable !== "plaintext-only") el.contentEditable = "true";
        }
      }

      document.addEventListener("input", (e) => {
        const el = enabled && e.target.closest && e.target.closest("[data-hn-edit]");
        if (!el) return;
        clearTimeout(el.__hnTimer);
        el.__hnTimer = setTimeout(() => send(el), 600);
      }, true);
      document.addEventListener("focusout", (e) => {
        const el = e.target.closest && e.target.closest("[data-hn-edit]");
        if (el) send(el);
      }, true);
      document.addEventListener("keydown", (e) => {
        const el = e.target.closest && e.target.closest("[data-hn-edit]");
        if (!el) return;
        if (e.key === "Escape" || (e.key === "Enter" && !e.shiftKey && SINGLE.test(el.tagName))) { e.preventDefault(); el.blur(); }
      }, true);
      // Links inside editable text open with Command-click.
      document.addEventListener("click", (e) => {
        const link = e.metaKey && e.target.closest && e.target.closest("[data-hn-edit] a[href]");
        if (!link) return;
        e.preventDefault();
        const host = link.closest("[data-hn-edit]");
        host.contentEditable = "false";
        link.click();
        host.contentEditable = "plaintext-only";
        if (host.contentEditable !== "plaintext-only") host.contentEditable = "true";
      }, true);

      const line = document.createElement("div");
      line.className = "hn-drop-line";
      const hasFiles = (e) => e.dataTransfer && [...e.dataTransfer.types].includes("Files");
      const spot = (e) => {
        let block = e.target.closest && e.target.closest(BLOCKS);
        while (block && block.closest(GENERATED)) block = block.parentElement && block.parentElement.closest(BLOCKS);
        if (!block) return null;
        const rect = block.getBoundingClientRect();
        return { block, rect, after: e.clientY > rect.top + rect.height / 2 };
      };
      document.addEventListener("dragover", (e) => {
        if (!enabled || !hasFiles(e)) return;
        e.preventDefault();
        e.dataTransfer.dropEffect = "copy";
        const at = spot(e);
        if (!line.isConnected) document.body.appendChild(line);
        if (!at) { line.style.display = "none"; return; }
        Object.assign(line.style, { display: "block", left: at.rect.left + "px", width: at.rect.width + "px", top: (at.after ? at.rect.bottom + 6 : at.rect.top - 8) + "px" });
      }, true);
      document.addEventListener("dragleave", (e) => { if (!e.relatedTarget) line.style.display = "none"; }, true);
      document.addEventListener("drop", (e) => {
        if (!enabled || !hasFiles(e)) return;
        e.preventDefault();
        e.stopPropagation();
        line.style.display = "none";
        const at = spot(e);
        const files = [...e.dataTransfer.files].filter((f) => f.size <= 100 * 1024 * 1024);
        Promise.all(files.map((file) => new Promise((resolve) => {
          const reader = new FileReader();
          reader.onload = () => resolve({ name: file.name, data: String(reader.result).split(",")[1] || "" });
          reader.onerror = () => resolve(null);
          reader.readAsDataURL(file);
        }))).then((read) => {
          const list = read.filter(Boolean);
          if (list.length) post({ type: "dropFiles", files: list, target: at ? describe(at.block) : null, after: at ? at.after : true });
        });
      }, true);

      function disable() {
        enabled = false;
        if (document.activeElement && document.activeElement.closest && document.activeElement.closest("[data-hn-edit]")) document.activeElement.blur();
        for (const el of document.querySelectorAll("[data-hn-edit]")) {
          el.removeAttribute("data-hn-edit");
          el.removeAttribute("contenteditable");
        }
      }

      window.__hnEdit = { enable, disable };
    })();
    """#
}
