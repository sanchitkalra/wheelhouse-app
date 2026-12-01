// Unified diff drawing from the parsed FileDiff payload (contract 5.2). Swift parses; JS only draws. No colours here: CSS vars.
(() => {
  'use strict';
  const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  const MARK = { add: '+', del: '-', context: ' ', meta: '' };

  function row(l) {
    const o = l.o == null ? '' : l.o, n = l.n == null ? '' : l.n;   // old / new gutters are decoration, not selectable
    return '<div class="d ' + esc(l.k) + '"><span class="on" data-n="' + o + '"></span><span class="nn" data-n="' + n + '"></span>' +
      '<span class="mk" data-m="' + MARK[l.k] + '"></span><span class="tx">' + esc(l.t) + '</span></div>';
  }

  // Returns the number of diff lines drawn.
  function render(container, d, title) {
    const head = d.status === 'renamed' && d.oldPath ? esc(d.oldPath) + ' → ' + esc(d.path) : esc(title || d.path);
    let h = '<div class="diff"><div class="diff-head"><span class="diff-title">' + head + '</span><span class="diff-base">vs ' + esc(d.baseLabel) + '</span></div>';
    let count = 0;
    if (d.binary) h += '<div class="notice">Binary file differs. No text diff available.</div>';
    else if (!d.hunks || d.hunks.length === 0) h += '<div class="notice">No changes against ' + esc(d.baseLabel) + '.</div>';
    for (const hunk of d.hunks || []) {
      h += '<div class="hunk">' + esc(hunk.header) + '</div>';
      for (const l of hunk.lines) { h += row(l); count++; }
    }
    if (d.truncated) h += '<div class="notice">Diff truncated: the file has more changes than are shown.</div>';
    container.innerHTML = h + '</div>';
    return count;
  }
  window.wheelhouseDiff = { render };
})();
