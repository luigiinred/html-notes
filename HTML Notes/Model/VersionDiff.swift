import Foundation

/// Compares two versions of a note: a count of changed blocks for the scrubber, and a script that marks them on the page.
enum VersionDiff {
    struct Summary: Equatable {
        var added = 0
        var removed = 0
        var isEmpty: Bool { added == 0 && removed == 0 }
    }

    static func summary(from old: String, to new: String, kind: NoteKind) -> Summary {
        let before = blocks(of: old, kind: kind), after = blocks(of: new, kind: kind)
        let difference = after.difference(from: before)
        return Summary(added: difference.insertions.count, removed: difference.removals.count)
    }

    /// Visible text of a note, one block per line.
    static func blocks(of source: String, kind: NoteKind) -> [String] {
        var text = source
        if kind == .html {
            for tag in ["script", "style", "head"] {
                text = text.replacingOccurrences(of: "<\(tag)\\b[\\s\\S]*?</\(tag)>", with: "", options: [.regularExpression, .caseInsensitive])
            }
            text = text.replacingOccurrences(of: "</?(p|div|li|h[1-6]|tr|td|th|section|header|footer|article|blockquote|pre|figure|figcaption|ul|ol|br|dt|dd|summary|details|label)\\b[^>]*>",
                                             with: "\n", options: [.regularExpression, .caseInsensitive])
            text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        }
        return text.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The page with its changes from `previous` marked: added and changed blocks tinted, removed ones struck through.
    static func annotated(_ html: String, previous: String) -> String {
        let payload = (try? JSONSerialization.data(withJSONObject: [previous, html])).map { String(decoding: $0, as: UTF8.self) } ?? "[\"\",\"\"]"
        // A literal "</" would end the inline script early.
        let safe = payload.replacingOccurrences(of: "</", with: "<\\/")
        let block = "<style id=\"hn-diff-css\">\(css)</style>\n<script id=\"hn-diff-js\">window.__hnDiff=\(safe);\n\(script)</script>"
        return TemplateCatalog.insert(block, beforeClosing: "body", in: html)
    }

    static let css = """
    .hn-diff-added{background:color-mix(in srgb,#34c759 16%,transparent)!important;box-shadow:inset 3px 0 0 #34c759;border-radius:6px}
    .hn-diff-changed{background:color-mix(in srgb,#ffb300 16%,transparent)!important;box-shadow:inset 3px 0 0 #ffb300;border-radius:6px}
    ins.hn-diff-ins{background:color-mix(in srgb,#34c759 32%,transparent);text-decoration:none;border-radius:3px;padding:0 1px}
    del.hn-diff-del{color:#e5484d;text-decoration:line-through;opacity:.75}
    .hn-diff-removed{color:#e5484d!important;text-decoration:line-through;opacity:.7;background:color-mix(in srgb,#e5484d 9%,transparent)!important;border-radius:6px;box-shadow:inset 3px 0 0 #e5484d}
    img.hn-diff-added{outline:3px solid #34c759;outline-offset:3px}
    @keyframes hn-diff-pulse{0%{filter:brightness(1.25)}100%{filter:none}}
    .hn-diff-pulse{animation:hn-diff-pulse 1.2s ease-out}
    """

    static let script = #"""
    (function () {
      var SEL = 'h1,h2,h3,h4,h5,h6,p,li,td,th,pre,blockquote,figcaption,dt,dd,summary,label,.hn-kpi,.hn-chip,.hn-tag';
      function norm(t) { return (t || '').replace(/\s+/g, ' ').trim(); }
      function leaves(root) {
        return Array.prototype.filter.call(root.querySelectorAll(SEL), function (el) {
          return !el.closest('script,style,template,.hn-diff-removed') && !el.querySelector(SEL) && norm(el.textContent);
        });
      }
      function lcs(a, b, same) {
        var n = a.length, m = b.length, ops = [];
        if (n * m > 4000000) {
          var seen = new Set(a);
          b.forEach(function (x, j) { ops.push(seen.has(x) ? ['=', -1, j] : ['+', -1, j]); });
          return ops;
        }
        var t = [];
        for (var i = 0; i <= n; i++) t.push(new Uint32Array(m + 1));
        for (i = n - 1; i >= 0; i--) for (var j = m - 1; j >= 0; j--)
          t[i][j] = same(a[i], b[j]) ? t[i + 1][j + 1] + 1 : Math.max(t[i + 1][j], t[i][j + 1]);
        i = 0; j = 0;
        while (i < n && j < m) {
          if (same(a[i], b[j])) { ops.push(['=', i++, j++]); }
          else if (t[i + 1][j] >= t[i][j + 1]) { ops.push(['-', i++, -1]); }
          else { ops.push(['+', -1, j++]); }
        }
        while (i < n) ops.push(['-', i++, -1]);
        while (j < m) ops.push(['+', -1, j++]);
        return ops;
      }
      function esc(s) { return s.replace(/[&<>]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]; }); }
      function wordDiff(el, before, after) {
        var a = before.split(' '), b = after.split(' ');
        if (a.length * b.length > 250000) { el.classList.add('hn-diff-changed'); return; }
        var html = lcs(a, b, function (x, y) { return x === y; }).map(function (op) {
          if (op[0] === '=') return esc(b[op[2]]);
          if (op[0] === '+') return '<ins class="hn-diff-ins">' + esc(b[op[2]]) + '</ins>';
          return '<del class="hn-diff-del">' + esc(a[op[1]]) + '</del>';
        }).join(' ');
        el.innerHTML = html;
        el.classList.add('hn-diff-changed');
      }
      function run() {
        if (!window.__hnDiff) return;
        var parse = function (s) { return new DOMParser().parseFromString(s, 'text/html').body; };
        var prev = leaves(parse(window.__hnDiff[0])), cur = leaves(parse(window.__hnDiff[1]));
        var prevText = prev.map(function (e) { return norm(e.textContent); });
        var curText = cur.map(function (e) { return norm(e.textContent); });
        var live = leaves(document.body), liveText = live.map(function (e) { return norm(e.textContent); });
        var map = [], k = 0;
        curText.forEach(function (text, j) {
          var at = liveText.indexOf(text, k);
          if (at >= 0) { map[j] = live[at]; k = at + 1; }
        });
        var ops = lcs(prevText, curText, function (x, y) { return x === y; });
        var marked = [], anchor = null, removed = [], added = [];
        function flush() {
          var pairs = Math.min(removed.length, added.length);
          for (var p = 0; p < added.length; p++) {
            var el = map[added[p]];
            if (!el) continue;
            if (p < pairs && el.children.length === 0) wordDiff(el, prevText[removed[p]], curText[added[p]]);
            else el.classList.add(p < pairs ? 'hn-diff-changed' : 'hn-diff-added');
            marked.push(el);
            anchor = el;
          }
          for (var r = pairs; r < removed.length; r++) {
            var src = prev[removed[r]], tag = src.tagName.toLowerCase();
            if (tag === 'td' || tag === 'th') continue;
            var ghostTag = anchor && anchor.tagName === 'LI' ? 'li' : (/^(p|h[1-6]|blockquote|pre)$/.test(tag) ? tag : 'p');
            var ghost = document.createElement(ghostTag);
            ghost.className = 'hn-diff-removed';
            ghost.textContent = prevText[removed[r]];
            if (anchor && anchor.parentNode) anchor.parentNode.insertBefore(ghost, anchor.nextSibling);
            else { var main = document.querySelector('main') || document.body; main.insertBefore(ghost, main.firstChild); }
            anchor = ghost;
            marked.push(ghost);
          }
          removed = []; added = [];
        }
        ops.forEach(function (op) {
          if (op[0] === '=') { flush(); anchor = map[op[2]] || anchor; }
          else if (op[0] === '-') removed.push(op[1]);
          else added.push(op[2]);
        });
        flush();
        var oldImages = new Set(Array.prototype.map.call(parse(window.__hnDiff[0]).querySelectorAll('img'), function (i) { return i.getAttribute('src'); }));
        Array.prototype.forEach.call(document.querySelectorAll('img'), function (img) {
          if (!oldImages.has(img.getAttribute('src'))) { img.classList.add('hn-diff-added'); marked.push(img); }
        });
        marked.forEach(function (el) { el.classList.add('hn-diff-pulse'); });
        if (marked[0]) marked[0].scrollIntoView({ block: 'center', behavior: 'smooth' });
      }
      window.addEventListener('load', function () { setTimeout(run, 60); });
    })();
    """#
}
