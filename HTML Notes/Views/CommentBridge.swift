import Foundation
import WebKit

/// The script that lets a page take comments: it reports selections and image clicks, and marks
/// commented text with CSS highlights so the page's own DOM is never changed.
enum CommentBridge {
    static let handlerName = "htmlNotes"

    struct Payload: Encodable {
        let id: String
        let target: String
        let quote: String
        let prefix: String
        let suffix: String
        let source: String?
    }

    static func json(for comments: [NoteComment]) -> String {
        let payload = comments.filter { !$0.resolved }.map {
            Payload(id: $0.id.uuidString, target: $0.target.rawValue, quote: $0.quote, prefix: $0.prefix, suffix: $0.suffix, source: $0.source)
        }
        let data = (try? JSONEncoder().encode(payload)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    enum Event {
        case select(CommentAnchor)
        case clear
        case open(UUID, CGRect)
        case state(id: String, json: String)
        case newSubpage
        /// The user asked to comment on what they right-clicked or selected.
        case compose(CommentAnchor)
        case editText(PageEdit.Target, html: String)
        case dropFiles([PageEditor.DroppedFile], near: PageEdit.Target?, after: Bool)
    }

    static func event(from body: Any) -> Event? {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return nil }
        let rect: CGRect = {
            guard let r = message["rect"] as? [String: Any] else { return .zero }
            func number(_ key: String) -> CGFloat { CGFloat((r[key] as? NSNumber)?.doubleValue ?? 0) }
            return CGRect(x: number("x"), y: number("y"), width: number("width"), height: number("height"))
        }()
        switch type {
        case "select":
            guard let quote = message["quote"] as? String else { return nil }
            return .select(CommentAnchor(
                target: message["target"] as? String == "image" ? .image : .text,
                quote: String(quote.prefix(500)),
                prefix: message["prefix"] as? String ?? "",
                suffix: message["suffix"] as? String ?? "",
                source: message["source"] as? String,
                rect: rect
            ))
        case "newSubpage":
            return .newSubpage
        case "editText":
            guard let target = PageEditor.target(from: message["target"]), let html = message["html"] as? String else { return nil }
            return .editText(target, html: html)
        case "dropFiles":
            let files = PageEditor.files(from: message["files"])
            return files.isEmpty ? nil : .dropFiles(files, near: PageEditor.target(from: message["target"]), after: message["after"] as? Bool ?? true)
        case "widgetState":
            guard let id = message["id"] as? String, let json = message["state"] as? String else { return nil }
            return .state(id: id, json: json)
        case "open":
            guard let id = (message["id"] as? String).flatMap(UUID.init) else { return nil }
            return .open(id, rect)
        default:
            return .clear
        }
    }

    static let script = #"""
    (() => {
      if (window.__htmlNotes) return;
      const post = (message) => { try { window.webkit.messageHandlers.htmlNotes.postMessage(message); } catch (e) {} };
      const rectOf = (r) => ({ x: r.left, y: r.top, width: r.width, height: r.height });
      const CONTEXT = 32;
      let comments = [];
      const anchors = new Map();
      const canHighlight = !!(window.CSS && CSS.highlights && window.Highlight);

      const style = document.createElement('style');
      style.textContent = `
        ::highlight(htmlnotes-comment) { background-color: rgba(255, 196, 0, 0.32); text-decoration: underline 2px rgba(224, 150, 0, 0.9); }
        ::highlight(htmlnotes-active) { background-color: rgba(255, 160, 0, 0.6); }
        [data-htmlnotes-comment] { outline: 3px solid rgba(255, 180, 0, 0.9) !important; outline-offset: 2px; cursor: pointer; }`;
      (document.head || document.documentElement).appendChild(style);

      function textIndex() {
        const nodes = []; let text = '';
        if (!document.body) return { nodes, text };
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
          acceptNode: (n) => n.parentElement && /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE)$/.test(n.parentElement.tagName) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
        });
        let node;
        while ((node = walker.nextNode())) { nodes.push({ node, start: text.length }); text += node.data; }
        return { nodes, text };
      }

      function locate(index, offset) {
        let lo = 0, hi = index.nodes.length - 1;
        while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (index.nodes[mid].start <= offset) lo = mid; else hi = mid - 1; }
        const entry = index.nodes[lo];
        return { node: entry.node, offset: Math.min(Math.max(offset - entry.start, 0), entry.node.data.length) };
      }

      function offsetOf(index, container, offset) {
        if (container.nodeType === Node.TEXT_NODE) {
          const entry = index.nodes.find((e) => e.node === container);
          return entry ? entry.start + offset : -1;
        }
        const child = container.childNodes[offset];
        const first = child ? index.nodes.find((e) => child === e.node || child.contains(e.node)) : null;
        return first ? first.start : -1;
      }

      function findRange(index, c) {
        if (!c.quote || !index.nodes.length) return null;
        let best = -1, at = index.text.indexOf(c.quote);
        while (at >= 0) {
          if (best < 0) best = at;
          const before = index.text.slice(Math.max(0, at - c.prefix.length), at);
          const after = index.text.slice(at + c.quote.length, at + c.quote.length + c.suffix.length);
          if ((c.prefix && before === c.prefix) || (c.suffix && after === c.suffix)) { best = at; break; }
          at = index.text.indexOf(c.quote, at + 1);
        }
        if (best < 0) return null;
        const start = locate(index, best), end = locate(index, best + c.quote.length);
        const range = document.createRange();
        range.setStart(start.node, start.offset); range.setEnd(end.node, end.offset);
        return range;
      }

      function mediaElements() { return [...document.querySelectorAll('img, canvas, svg, video, picture')]; }
      function mediaSource(el) { return el.getAttribute('src') || el.currentSrc || (el.id ? '#' + el.id : null); }
      function mediaName(el) {
        const label = el.getAttribute('alt') || el.getAttribute('aria-label') || el.getAttribute('title');
        if (label) return label;
        const src = el.getAttribute('src');
        if (src) return decodeURIComponent(src.split('/').pop().split('?')[0]);
        const heading = el.closest('section, figure, div')?.querySelector('h1, h2, h3, figcaption');
        return heading ? heading.textContent.trim().slice(0, 80) : (el.tagName === 'CANVAS' ? 'Chart' : 'Image');
      }
      function findMedia(c) {
        const all = mediaElements();
        const bySource = all.filter((el) => c.source && mediaSource(el) === c.source);
        if (bySource.length) return bySource[0];
        const index = parseInt(c.prefix, 10);
        const byIndex = Number.isFinite(index) ? all.filter((el) => el.tagName.toLowerCase() === c.suffix)[index] : null;
        return byIndex || all.find((el) => mediaName(el) === c.quote) || null;
      }

      let applying = false;
      function apply() {
        applying = true;
        anchors.clear();
        document.querySelectorAll('[data-htmlnotes-comment]').forEach((el) => el.removeAttribute('data-htmlnotes-comment'));
        const index = textIndex();
        const ranges = [];
        for (const c of comments) {
          if (c.target === 'image') {
            const el = findMedia(c);
            if (el) { el.setAttribute('data-htmlnotes-comment', c.id); anchors.set(c.id, el); }
          } else {
            const range = findRange(index, c);
            if (range) { ranges.push(range); anchors.set(c.id, range); }
          }
        }
        if (canHighlight) CSS.highlights.set('htmlnotes-comment', new Highlight(...ranges));
        setTimeout(() => { applying = false; }, 0);
      }

      let applyTimer;
      const scheduleApply = () => { clearTimeout(applyTimer); applyTimer = setTimeout(apply, 300); };
      const observer = new MutationObserver(() => { if (!applying) scheduleApply(); });
      const startObserving = () => document.body && observer.observe(document.body, { childList: true, subtree: true, characterData: true });

      function selectionPayload() {
        const selection = getSelection();
        if (!selection || selection.isCollapsed || !selection.rangeCount) return null;
        const range = selection.getRangeAt(0);
        const index = textIndex();
        const start = offsetOf(index, range.startContainer, range.startOffset);
        const end = offsetOf(index, range.endContainer, range.endOffset);
        let quote = selection.toString();
        let prefix = '', suffix = '';
        if (start >= 0 && end > start) {
          quote = index.text.slice(start, end);
          const lead = quote.length - quote.trimStart().length;
          const trail = quote.length - quote.trimEnd().length;
          quote = quote.trim();
          prefix = index.text.slice(Math.max(0, start + lead - CONTEXT), start + lead);
          suffix = index.text.slice(end - trail, end - trail + CONTEXT);
        } else {
          quote = quote.trim();
        }
        if (!quote) return null;
        return { type: 'select', target: 'text', quote, prefix, suffix, rect: rectOf(range.getBoundingClientRect()) };
      }

      function mediaPayload(target) {
        let media = target && target.closest && target.closest('img, canvas, svg, video, picture');
        if (media && media.tagName.toLowerCase() === 'picture') media = media.querySelector('img') || media;
        if (!media) return null;
        const tag = media.tagName.toLowerCase();
        const sameTag = mediaElements().filter((el) => el.tagName.toLowerCase() === tag);
        return { type: 'select', target: 'image', quote: mediaName(media), prefix: String(sameTag.indexOf(media)), suffix: tag,
                 source: mediaSource(media), rect: rectOf(media.getBoundingClientRect()) };
      }

      // Comments start from the context menu, so the page's own clicks are left alone.
      let contextPayload = null;
      document.addEventListener('contextmenu', (event) => {
        contextPayload = selectionPayload() || mediaPayload(event.target);
      }, true);

      document.addEventListener('click', (event) => {
        const marked = event.target.closest && event.target.closest('[data-htmlnotes-comment]');
        if (marked) { post({ type: 'open', id: marked.getAttribute('data-htmlnotes-comment'), rect: rectOf(marked.getBoundingClientRect()) }); return; }
        const caret = document.caretRangeFromPoint ? document.caretRangeFromPoint(event.clientX, event.clientY) : null;
        if (caret) {
          for (const [id, anchor] of anchors) {
            if (anchor instanceof Range && anchor.isPointInRange(caret.startContainer, caret.startOffset)) {
              post({ type: 'open', id, rect: rectOf(anchor.getBoundingClientRect()) });
              return;
            }
          }
        }
      }, true);

      window.__htmlNotes = {
        setComments(list) { comments = list || []; apply(); },
        contextAnchor() { const payload = selectionPayload() || contextPayload; contextPayload = null; return payload; },
        focus(id) {
          const anchor = anchors.get(id);
          if (!anchor) return false;
          const el = anchor instanceof Range ? anchor.startContainer.parentElement : anchor;
          el && el.scrollIntoView({ behavior: 'smooth', block: 'center' });
          if (anchor instanceof Range && canHighlight) {
            CSS.highlights.set('htmlnotes-active', new Highlight(anchor));
            setTimeout(() => CSS.highlights.delete('htmlnotes-active'), 1800);
          }
          return true;
        }
      };
      startObserving();
      window.addEventListener('load', () => setTimeout(apply, 400));
    })();
    """#

    static var userScript: WKUserScript {
        WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }
}

/// Holds the page's message handler weakly, since WebKit retains its handlers.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
