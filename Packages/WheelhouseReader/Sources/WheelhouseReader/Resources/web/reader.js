// Wheelhouse reader renderer (contract 6.3). Plain ES2020, no framework. Colours/fonts come only from CSS vars set by `theme`.
(() => {
  'use strict';
  const MD_VERSION = '14.1.0';                 // markdown-it exposes no version at runtime; asserted against vendor.lock by tests
  const MAX_HL_BYTES = 1 << 20, MAX_HL_LINES = 20000;
  const app = document.getElementById('app');
  const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  let cur = null;                              // { tabId, render, data } of the tab on screen

  // ---- bridge (JS -> Swift): flat JSON string, v + ch on every frame
  function post(type, fields) {
    try { window.webkit.messageHandlers.wheelhouse.postMessage(JSON.stringify(Object.assign({ v: 1, ch: 'reader', type }, fields))); } catch (_) { /* no host (tests) */ }
  }

  // ---- markdown: html:false (R5), linkify, own link allow-list, data-line on blocks, unique heading slugs, task lists
  const md = window.markdownit({ html: false, linkify: true, typographer: false, highlight: (s, lang) => highlightBlock(s, lang) });
  const baseValidate = md.validateLink.bind(md);
  md.validateLink = (u) => baseValidate(u) && (() => { const m = /^([a-z][a-z0-9+.-]*):/i.exec(u.trim()); return !m || /^https?$/i.test(m[1]); })();
  md.core.ruler.push('wheelhouse_lines', (st) => {
    const seen = Object.create(null);
    for (let i = 0; i < st.tokens.length; i++) {
      const t = st.tokens[i];
      if (t.map && t.nesting >= 0 && t.block) t.attrSet('data-line', String(t.map[0] + 1));
      if (t.type === 'heading_open') {
        const base = slug(st.tokens[i + 1].content) || 'section';
        let id = base, n = 1;
        while (seen[id]) id = base + '-' + (++n);
        seen[id] = true; t.attrSet('id', id);
      }
      if (t.type === 'inline' && i >= 2 && st.tokens[i - 1].type === 'paragraph_open' && st.tokens[i - 2].type === 'list_item_open') {
        const m = /^\[([ xX])\] /.exec(t.content), c = t.children[0];
        if (!m || !c || c.type !== 'text') continue;
        c.content = c.content.slice(4);
        const cb = new st.Token('html_inline', '', 0);
        cb.content = '<input type="checkbox" disabled' + (m[1] === ' ' ? '' : ' checked') + '> ';
        t.children.unshift(cb); st.tokens[i - 2].attrJoin('class', 'task');
      }
    }
  });
  md.renderer.rules.image = (tokens, i) => '<span class="img-ph">Image not loaded: ' + esc(tokens[i].content) + '</span>';   // remote/relative assets are blocked in v1
  const slug = (s) => s.toLowerCase().trim().replace(/[^\p{L}\p{N}\s-]/gu, '').replace(/\s+/g, '-');

  function highlightBlock(src, lang) {
    if (lang && window.hljs.getLanguage(lang)) { try { return window.hljs.highlight(src, { language: lang, ignoreIllegals: true }).value; } catch (_) { /* fall through */ } }
    return '';                                  // '' -> markdown-it escapes
  }

  // ---- code: one div per line, non-selectable gutter (CSS ::before), highlighted spans re-balanced per line
  function splitLines(html) {
    const out = [], stack = [], re = /<span[^>]*>|<\/span>|\n|[^<\n]+|</g;
    let line = '', m;
    while ((m = re.exec(html))) {
      const t = m[0];
      if (t === '\n') { out.push(line + '</span>'.repeat(stack.length)); line = stack.join(''); continue; }
      if (t.startsWith('<span')) stack.push(t); else if (t === '</span>') stack.pop();
      line += t;
    }
    out.push(line + '</span>'.repeat(stack.length));
    return out;
  }
  function renderCode(d) {
    const text = d.text || '', raw = text.split('\n');
    if (raw.length > 1 && raw[raw.length - 1] === '') raw.pop();           // trailing newline is not a line
    const lines = raw.map((l) => l.replace(/\r$/, ''));
    let html = null;
    if (text.length <= MAX_HL_BYTES && lines.length <= MAX_HL_LINES && d.lang && d.lang !== 'plaintext' && window.hljs.getLanguage(d.lang)) {
      try { const parts = splitLines(window.hljs.highlight(lines.join('\n'), { language: d.lang, ignoreIllegals: true }).value); if (parts.length === lines.length) html = parts; } catch (_) { /* unhighlighted */ }
    }
    const rows = new Array(lines.length);
    for (let i = 0; i < lines.length; i++) rows[i] = '<div class="ln" data-line="' + (i + 1) + '"><span class="gutter" data-n="' + (i + 1) + '"></span><span class="src">' + (html ? html[i] : esc(lines[i])) + '</span></div>';
    app.innerHTML = '<div class="code">' + rows.join('') + '</div>';
    return lines.length;
  }

  // ---- markdown view + outline
  function renderMarkdown(d) {
    app.innerHTML = '<article class="md">' + md.render(d.text || '') + '</article>';
    const items = [...app.querySelectorAll('h1,h2,h3,h4,h5,h6')].map((h) => ({ id: h.id, level: Number(h.tagName[1]), title: h.textContent }));
    post('outline', { tabId: cur.tabId, items });
    return (d.text || '').split('\n').length;
  }

  function renderImage(d) {
    app.innerHTML = '<figure class="image"><img alt=""><figcaption></figcaption></figure>';
    const img = app.querySelector('img'), tabId = cur.tabId;
    img.addEventListener('error', () => post('imageFailed', { tabId }));
    img.alt = d.title || ''; app.querySelector('figcaption').textContent = d.title || '';
    img.src = d.assetURL || '';
    return 0;
  }

  const renderers = { markdown: renderMarkdown, code: renderCode, diff: (d) => window.wheelhouseDiff.render(app, d.diff, d.title), image: renderImage };

  // ---- scrolling
  const scroller = () => document.scrollingElement || document.documentElement;
  function scrollToLine(line) {
    const els = [...app.querySelectorAll('[data-line]')];
    let best = null;
    for (const el of els) { if (Number(el.dataset.line) <= line) best = el; else if (best) break; }
    best = best || els[0];
    if (!best) return;
    document.querySelectorAll('.hl').forEach((e) => e.classList.remove('hl'));
    best.scrollIntoView({ block: 'center' });
    best.classList.add('hl');                    // CSS animates the flash only when motion is not reduced
  }
  function scrollToHeading(id) { const el = document.getElementById(id); if (el) el.scrollIntoView({ block: 'start' }); }
  let scrollTimer = 0;
  window.addEventListener('scroll', () => {
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(() => {
      if (!cur) return;
      const s = scroller(), max = Math.max(1, s.scrollHeight - s.clientHeight);
      post('scroll', { tabId: cur.tabId, y: s.scrollTop, fraction: Math.min(1, s.scrollTop / max) });
    }, 100);
  }, { passive: true });

  // ---- host -> JS
  function draw(data) {
    const t0 = performance.now();
    try {
      app.className = 'r-' + data.render;
      const lines = renderers[data.render](data);
      post('rendered', { tabId: cur.tabId, ms: performance.now() - t0, lines });
      return true;
    } catch (_) { post('error', { tabId: cur.tabId, code: 'renderFailed' }); return false; }   // code only, never text
  }
  function show(m) {
    cur = { tabId: m.tabId, render: m.render, data: m };
    if (m.measure != null) document.documentElement.style.setProperty('--measure', m.measure ? m.measure + 'px' : 'none');   // absent = keep what the theme message set (size-driven), else a re-show (Source -> Preview) lost the 600 px measure
    if (!draw(m)) return;
    if (m.line != null) scrollToLine(m.line);
    else scroller().scrollTop = m.scrollY || 0;
  }
  function update(m) {
    if (!cur || m.tabId !== cur.tabId) return;
    const y = scroller().scrollTop;              // live reload keeps the scroll position
    if (m.text != null) cur.data.text = m.text;
    if (m.diff != null) cur.data.diff = m.diff;
    if (draw(cur.data)) scroller().scrollTop = y;
  }
  function theme(m) {
    const root = document.documentElement;
    root.dataset.scheme = m.scheme;
    root.style.colorScheme = m.scheme;
    for (const k of Object.keys(m.vars || {})) if (k.startsWith('--')) root.style.setProperty(k, m.vars[k]);
  }
  function receive(m) {
    if (!m || m.ch !== 'reader' || m.v > 1) return;
    switch (m.type) {
      case 'show': return show(m);
      case 'update': return update(m);
      case 'scrollTo': if (cur && m.tabId === cur.tabId) { if (m.headingId) scrollToHeading(m.headingId); else if (m.line != null) scrollToLine(m.line); } return;
      case 'theme': return theme(m);
      case 'clear': cur = null; app.innerHTML = ''; return;
      default: return;                           // unknown type ignored
    }
  }
  window.wheelhouse = { receive };

  // ---- links never navigate: click -> bridge event (swift resolves web / file / ignore)
  document.addEventListener('click', (e) => {
    const a = e.target.closest && e.target.closest('a[href]');
    if (!a) return;
    e.preventDefault();
    const href = a.getAttribute('href') || '';
    if (href.startsWith('#')) { let id = href.slice(1); try { id = decodeURIComponent(id); } catch (_) { /* raw id */ } scrollToHeading(id); return; }
    if (cur && href) post('openLink', { tabId: cur.tabId, href });
  });
  document.addEventListener('auxclick', (e) => { if (e.target.closest && e.target.closest('a[href]')) e.preventDefault(); });

  post('ready', { proto: 1, markdownIt: MD_VERSION, highlightJS: window.hljs.versionString });
})();
