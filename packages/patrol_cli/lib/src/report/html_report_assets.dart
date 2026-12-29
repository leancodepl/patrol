/// Static assets inlined into the generated dashboard, so the report is a
/// single self-contained file that opens from disk without a web server.
library;

/// The Patrol logo mark, with the brand yellow kept in both themes.
const patrolLogoSvg = '''
<svg class="logo-mark" viewBox="0 0 36.23 40" role="img" aria-label="Patrol" xmlns="http://www.w3.org/2000/svg">
<path d="M33.2794 33.2344H2.95024C2.24217 33.2344 1.65211 32.6409 1.77012 31.9288L5.90055 4.27301C6.25459 1.78042 8.37883 0 10.8571 0H25.2546C27.7328 0 29.8571 1.78042 30.2111 4.27301L34.3416 31.9288C34.5776 32.6409 33.9875 33.2344 33.2794 33.2344Z" fill="#F0FF00"/>
<path d="M11.5651 13.7689H13.5713C13.9254 13.7689 14.2794 14.125 14.2794 14.4811V16.4989C14.2794 16.8549 13.9254 17.211 13.5713 17.211H11.5651C11.2111 17.211 10.8571 16.8549 10.8571 16.4989V14.4811C10.8571 14.0063 11.2111 13.7689 11.5651 13.7689Z" fill="#1D1D1B"/>
<path d="M7.78877 17.9236H9.79498C10.149 17.9236 10.5031 18.2797 10.5031 18.6358V20.6535C10.5031 21.0096 10.149 21.3657 9.79498 21.3657H7.78877C7.43473 21.3657 7.08069 21.0096 7.08069 20.6535V18.6358C7.19872 18.2797 7.43473 17.9236 7.78877 17.9236Z" fill="#1D1D1B"/>
<path d="M11.5651 22.0773H13.5713C13.9254 22.0773 14.2794 22.4334 14.2794 22.7894V24.8072C14.2794 25.1633 13.9254 25.5194 13.5713 25.5194H11.5651C11.2111 25.5194 10.8571 25.1633 10.8571 24.8072V22.7894C10.8571 22.3147 11.2111 22.0773 11.5651 22.0773Z" fill="#1D1D1B"/>
<path d="M24.6645 3.79846H22.6583C22.3042 3.79846 21.9502 4.15455 21.9502 4.51064V6.52845C21.9502 6.88453 22.3042 7.24062 22.6583 7.24062H24.6645C25.0185 7.24062 25.3726 6.88453 25.3726 6.52845V4.39194C25.3726 4.03585 25.0185 3.79846 24.6645 3.79846Z" fill="#1D1D1B"/>
<path d="M28.4409 7.95312H26.4346C26.0806 7.95312 25.7266 8.30921 25.7266 8.66529V10.6831C25.7266 11.0391 26.0806 11.3952 26.4346 11.3952H28.4409C28.7949 11.3952 29.1489 11.0391 29.1489 10.6831V8.66529C29.0309 8.30921 28.7949 7.95312 28.4409 7.95312Z" fill="#1D1D1B"/>
<path d="M24.6645 12.1069H22.6583C22.3042 12.1069 21.9502 12.463 21.9502 12.8191V14.8369C21.9502 15.193 22.3042 15.5491 22.6583 15.5491H24.6645C25.0185 15.5491 25.3726 15.193 25.3726 14.8369V12.8191C25.3726 12.3443 25.0185 12.1069 24.6645 12.1069Z" fill="#1D1D1B"/>
<path d="M17.1116 4.39221H19.1179C19.4719 4.39221 19.8259 4.7483 19.8259 5.10438V28.8433C19.8259 29.1994 19.4719 29.5555 19.1179 29.5555H17.1116C16.7576 29.5555 16.4036 29.1994 16.4036 28.8433V5.10438C16.5216 4.6296 16.7576 4.39221 17.1116 4.39221Z" fill="#1D1D1B"/>
<path d="M35.0497 39.9996H1.18012C0.47205 39.9996 0 39.5249 0 38.8127V37.3884C0 36.6762 0.47205 36.2014 1.18012 36.2014H35.0497C35.7578 36.2014 36.2298 36.6762 36.2298 37.3884V38.8127C36.2298 39.4062 35.7578 39.9996 35.0497 39.9996Z" fill="#F0FF00"/>
</svg>''';

/// Favicon of the report, so a browser tab full of reports stays recognizable.
const dashboardFavicon =
    'data:image/svg+xml,'
    '%3Csvg xmlns=%22http://www.w3.org/2000/svg%22 viewBox=%220 0 36 40%22%3E'
    '%3Crect width=%2236%22 height=%2240%22 rx=%228%22 fill=%22%231D1D1B%22/%3E'
    '%3Crect x=%228%22 y=%228%22 width=%224%22 height=%2224%22 fill=%22%23F0FF00%22/%3E'
    '%3Crect x=%2216%22 y=%2214%22 width=%224%22 height=%2218%22 fill=%22%23F0FF00%22/%3E'
    '%3Crect x=%2224%22 y=%2220%22 width=%224%22 height=%2212%22 fill=%22%23F0FF00%22/%3E'
    '%3C/svg%3E';

/// Stylesheet of the dashboard.
const dashboardCss = '''
*, *::before, *::after { box-sizing: border-box; }

:root {
  color-scheme: dark;
  --bg: #0b0d0e;
  --surface: #1a1e20;
  --raised: #2a3032;
  --line: #3a4144;
  --control: #7a827f;
  --text: #f3f5f0;
  --muted: #a4aaa3;
  --pass: #55d98a;
  --fail: #ff6b62;
  --warn: #ffc53d;
  --fail-bg: #3b1d1d;
  --warn-bg: #33290f;
  /* Brand yellow is a fill only: as text or a line it vanishes on white. */
  --accent: #f0ff00;
  --focus: #f0ff00;
  --mono: ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, "Liberation Mono", monospace;
}

html[data-theme="light"] {
  color-scheme: light;
  --bg: #f1f2ee;
  --surface: #ffffff;
  --raised: #e8eae4;
  --line: #d3d6ce;
  --control: #7d827b;
  --text: #1f1f1f;
  --muted: #555a53;
  --pass: #117a3c;
  --fail: #b9211a;
  --warn: #8a5700;
  --fail-bg: #fbe9e7;
  --warn-bg: #f7eed8;
  --focus: #1f1f1f;
}

body {
  margin: 0;
  background: var(--bg);
  color: var(--text);
  font-family: Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
  font-size: 15px;
  line-height: 1.5;
  -webkit-font-smoothing: antialiased;
}

.wrap { max-width: 1140px; margin: 0 auto; padding: 0 24px 64px; }
a { color: inherit; }
/* Links standing on their own are targets, not words in a sentence. */
footer a, .video-panel a { display: inline-flex; align-items: center; min-height: 24px; }
:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; }
[hidden] { display: none !important; }

/* The small text style: metadata, durations, code. */
.meta, .btn, .group, .test-file, .duration, .step-index, .step-duration, .log,
.exception-tag, .exception-frames-label, .notice-warning, .video-panel, footer, pre { font-size: 13px; }
.group, .test-file, .log, .exception-summary, pre { font-family: var(--mono); }
.duration, .step-index, .step-duration { color: var(--muted); font-variant-numeric: tabular-nums; white-space: nowrap; text-align: right; }
pre { margin: 0; white-space: pre-wrap; overflow-wrap: anywhere; }

/* Inline icons never stretch to their container. */
.ico { width: 16px; height: 16px; flex: none; display: block; }
.sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* One mapping from status to color, for icons and strip segments alike. */
.s-passed { color: var(--pass); }
.s-failed { color: var(--fail); }
.s-incomplete, .s-running { color: var(--warn); }
.s-skipped { color: var(--muted); }

.btn {
  display: inline-flex;
  align-items: center;
  height: 36px;
  padding: 0 12px;
  border: 1px solid var(--control);
  border-radius: 6px;
  background: var(--surface);
  color: var(--text);
  font-family: inherit;
  text-decoration: none;
  white-space: nowrap;
  cursor: pointer;
}
.btn:hover { background: var(--raised); }
.btn:disabled { opacity: 0.5; cursor: default; }
.btn[aria-pressed="true"] { border-color: var(--text); background: var(--accent); color: #1f1f1f; font-weight: 600; }

/* ---------- header ---------- */

.topbar { display: flex; align-items: center; gap: 12px; padding: 16px 0; }
.brand { display: flex; align-items: center; gap: 8px; }
.logo-mark { width: 22px; height: 24px; display: block; }
.brand-name { font-weight: 700; letter-spacing: -0.02em; }
.brand-tag { color: var(--muted); }
.topbar .btn { margin-left: auto; }

h1 {
  display: flex;
  align-items: flex-start;
  gap: 12px;
  margin: 24px 0 0;
  font-size: 28px;
  line-height: 1.2;
  font-weight: 700;
  letter-spacing: -0.02em;
}
h1 .ico { width: 28px; height: 28px; margin-top: 3px; stroke-width: 2; }

/* Every test in run order. Failures are taller, so color is not the only sign. */
.strip { display: flex; height: 28px; margin-top: 24px; overflow: hidden; cursor: pointer; }
.strip.sparse { gap: 2px; }
.strip i { flex: 0 1 min(4px, 25% / var(--tests)); background: linear-gradient(currentColor, currentColor) bottom / 100% 10px no-repeat; }
.strip i[style] { flex-basis: 0; }
/* Wide enough to hit; together they reserve at most half the strip. */
.strip i.s-failed, .strip i.s-incomplete { flex-basis: min(14px, 50% / var(--failures)); background-size: 100% 100%; }
.strip .is-target { opacity: 0.7; }

.meta { display: flex; flex-wrap: wrap; gap: 4px 24px; margin: 16px 0 0; }
.meta div { display: flex; gap: 8px; }
.meta dt { color: var(--muted); }
.meta dd { margin: 0; overflow-wrap: anywhere; }

.notice { display: flex; gap: 12px; margin-top: 16px; padding: 12px 16px; border-radius: 6px; }
.notice .ico { margin-top: 2px; }
.notice-error { background: var(--fail-bg); }
.notice-warning { background: var(--warn-bg); }

/* ---------- toolbar ---------- */

.toolbar {
  position: sticky;
  top: 0;
  z-index: 1;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin-top: 32px;
  padding: 12px 0;
  background: var(--bg);
}
.search {
  flex: 1 1 220px;
  min-width: 0;
  height: 36px;
  padding: 0 12px;
  border: 1px solid var(--control);
  border-radius: 6px;
  background: var(--surface);
  color: var(--text);
  font: inherit;
}
.search::placeholder { color: var(--muted); opacity: 1; }
.chips { display: flex; flex-wrap: wrap; gap: 8px; }

/* ---------- test list ---------- */

.group { margin: 32px 0 8px; color: var(--muted); font-weight: 400; overflow-wrap: anywhere; }
/* A panel holds one failing test, or the other tests of one file. */
.panel { border: 1px solid var(--line); border-radius: 6px; background: var(--surface); overflow: clip; }
.failed { margin-bottom: 16px; }
.test { scroll-margin-top: 72px; }
.test + .test { border-top: 1px solid var(--line); }

.test-head {
  display: grid;
  grid-template-columns: 16px minmax(0, 1fr) auto 16px;
  align-items: baseline;
  gap: 0 12px;
  width: 100%;
  min-height: 48px;
  padding: 12px 16px;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  text-align: left;
}
button.test-head { cursor: pointer; }
button.test-head:hover { background: var(--raised); }
/* The tint marks where a failing test starts. */
.failed .test-head, .failed .test-head:hover { background: var(--fail-bg); }
.failed [data-status="incomplete"] .test-head { background: var(--warn-bg); }
.test-head:focus-visible, .exception-head:focus-visible { outline-offset: -2px; }
/* Icons have no baseline, so they are centered on the first text line. */
.test-status, .chevron, .step-icon { align-self: start; margin-top: 3px; }
.test-status .ico { stroke-width: 2; }
.test-name { display: block; font-weight: 600; overflow-wrap: anywhere; }
.test-file { display: block; color: var(--muted); overflow-wrap: anywhere; }
.chevron { color: var(--muted); }
.is-open > button > .chevron { transform: rotate(90deg); }

.test-body { display: none; gap: 24px; padding: 8px 16px 16px; }
.failed .test-body { padding-top: 12px; }
.test.is-open .test-body { display: grid; }
.test-body.with-video { grid-template-columns: minmax(0, 1fr) 280px; }

/* ---------- steps ---------- */

.steps { list-style: none; margin: 0; padding: 0; }
/* The icon column lines up with the test's status icon above it. */
.step-row { display: grid; grid-template-columns: 16px 20px minmax(0, 1fr) 72px 64px; align-items: baseline; gap: 0 12px; padding: 4px 0; }
.step-action { color: var(--muted); overflow-wrap: anywhere; }
.step-failed .step-action, .step-running .step-action { color: var(--text); font-weight: 600; }
.step-track { align-self: center; height: 4px; border-radius: 2px; background: var(--raised); }
.step-track::before { content: ""; display: block; width: var(--w, 0%); height: 100%; border-radius: 2px; background: var(--muted); }

.logs { list-style: none; margin: 0; padding: 0 0 4px 60px; }
.logs.prelude { padding: 0 0 8px 28px; }
.log { color: var(--muted); white-space: pre-wrap; overflow-wrap: anywhere; }

/* ---------- exception ---------- */

/* Folded by default: a stack trace is dozens of lines and would otherwise
   push the steps off the screen. */
.exception { margin: 4px 0 8px 60px; border-radius: 6px; background: var(--fail-bg); }
.test-main > .exception { margin: 0 0 16px 28px; }
.exception-head {
  display: flex;
  align-items: baseline;
  gap: 8px;
  width: 100%;
  min-height: 36px;
  padding: 8px 12px;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  text-align: left;
  cursor: pointer;
}
.exception-head .chevron { color: var(--fail); }
.exception-tag { flex: none; color: var(--fail); font-weight: 600; }
/* The reason wraps in full; the clamp only stops a message without a stack
   trace from unrolling a whole widget tree. */
.exception-summary { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 8; min-width: 0; overflow: hidden; font-size: 13px; overflow-wrap: anywhere; }
/* The summary repeats the start of the message, so drop it once open. */
.exception.is-open .exception-summary { display: none; }
.exception-body { display: none; padding: 0 12px 12px 36px; }
.exception.is-open .exception-body { display: block; }
.exception-frames-label { margin: 12px 0 4px; color: var(--muted); }
/* Frames are reference material: dimmer, and scrollable past ~16. */
.exception-frames { max-height: 320px; overflow: auto; color: var(--muted); }

/* ---------- video ---------- */

/* Stays beside a long step list while it scrolls. */
.video-panel { position: sticky; top: 76px; align-self: start; color: var(--muted); }
.video-panel video {
  display: block;
  width: 100%;
  /* Phone recordings are portrait, so cap the height instead of letting one
     video stretch the whole row. */
  max-height: min(460px, 70vh);
  margin-bottom: 4px;
  border-radius: 6px;
  background: #000;
  object-fit: contain;
}

.empty { max-width: 60ch; margin: 24px 0 0; color: var(--muted); }
.empty .btn { margin-left: 8px; }

footer { display: flex; flex-wrap: wrap; align-items: center; gap: 4px 24px; overflow-wrap: anywhere; margin-top: 48px; padding-top: 16px; border-top: 1px solid var(--line); color: var(--muted); }

@media (max-width: 860px) {
  .test-body.with-video { grid-template-columns: minmax(0, 1fr); }
  .video-panel { position: static; }
  /* It wraps to two rows here and would cover the test the strip jumps to. */
  .toolbar { position: static; }
  .test { scroll-margin-top: 16px; }
}

@media (max-width: 640px) {
  .wrap { padding: 0 16px 48px; }
  h1 { font-size: 22px; }
  h1 .ico { width: 22px; height: 22px; }
  .meta { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 4px 16px; }
  .meta div { display: contents; }
  /* Touch targets are 44px. */
  .btn, .search { height: 44px; }
  .search { flex-basis: 100%; }
  .step-row { grid-template-columns: 16px 20px minmax(0, 1fr) auto; gap: 0 8px; }
  .step-track { display: none; }
  .logs, .logs.prelude { padding-left: 52px; }
  .test-head, .test-body { padding-left: 12px; padding-right: 12px; }
  .exception, .test-main > .exception { margin-left: 0; }
  .exception-head { flex-wrap: wrap; min-height: 44px; padding: 12px; }
  .exception-summary { flex-basis: 100%; }
  .exception-body { padding-left: 12px; }
  footer a, .video-panel a { min-height: 44px; }
}
''';

/// Picks the theme before the first paint: the stored choice, else the
/// system's.
const dashboardThemeJs = '''
(function () {
  var theme = null;
  try { theme = localStorage.getItem('patrol-report-theme'); } catch (e) {}
  if (!theme && window.matchMedia) {
    theme = matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
  }
  if (theme) { document.documentElement.dataset.theme = theme; }
})();
''';

/// Behavior of the dashboard: filtering, search and expanding tests.
const dashboardJs = '''
(function () {
  var root = document.documentElement;
  var themeButton = document.getElementById('theme-toggle');
  if (themeButton) {
    themeButton.addEventListener('click', function () {
      var next = root.dataset.theme === 'light' ? 'dark' : 'light';
      root.dataset.theme = next;
      try { localStorage.setItem('patrol-report-theme', next); } catch (e) {}
    });
  }

  var blocks = Array.prototype.slice.call(document.querySelectorAll('section, .panel'));
  var tests = Array.prototype.slice.call(document.querySelectorAll('.test'));
  var chips = Array.prototype.slice.call(document.querySelectorAll('.chip'));
  var search = document.getElementById('search');
  var empty = document.getElementById('empty');
  var live = document.getElementById('live');
  var filter = 'all';

  // What the search looks in: the file, the row, the steps, logs and exception.
  function textOf(test) {
    var file = test.closest('section').querySelector('h2');
    return [file, test.querySelector('.test-head'), test.querySelector('.test-main')]
      .map(function (node) { return node ? node.textContent : ''; }).join(' ').toLowerCase();
  }

  function apply() {
    var needle = (search && search.value || '').trim().toLowerCase();
    var visible = 0;
    tests.forEach(function (test) {
      var show = filter === 'all' || test.dataset.bucket === filter;
      if (show && needle) {
        if (test.haystack === undefined) { test.haystack = textOf(test); }
        show = test.haystack.indexOf(needle) !== -1;
      }
      test.hidden = !show;
      if (show) { visible++; }
    });
    // A panel and its heading show only while one of the tests does.
    blocks.forEach(function (block) {
      block.hidden = !block.querySelector('.test:not([hidden])');
    });
    if (empty) { empty.hidden = visible !== 0; }
    if (live) { live.textContent = visible + (visible === 1 ? ' test shown' : ' tests shown'); }
    updateToggleAll();
  }

  function setFilter(next) {
    filter = next;
    chips.forEach(function (chip) {
      chip.setAttribute('aria-pressed', String(chip.dataset.filter === next));
    });
    apply();
  }

  function showAll() {
    if (search) { search.value = ''; }
    setFilter('all');
  }

  chips.forEach(function (chip) {
    chip.addEventListener('click', function () { setFilter(chip.dataset.filter); });
  });

  if (search) {
    search.addEventListener('input', apply);
    search.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') { search.value = ''; apply(); }
    });
  }

  var reset = document.getElementById('reset');
  if (reset) {
    reset.addEventListener('click', function () {
      showAll();
      // The button hides itself, which would drop the keyboard focus.
      search.focus();
    });
  }

  function setOpen(test, open) {
    test.classList.toggle('is-open', open);
    var head = test.querySelector('.test-head');
    if (head) { head.setAttribute('aria-expanded', String(open)); }
  }

  tests.forEach(function (test) {
    var head = test.querySelector('button.test-head');
    if (!head) { return; }
    head.addEventListener('click', function () {
      setOpen(test, !test.classList.contains('is-open'));
      updateToggleAll();
    });
  });

  // The exception under a failing step folds on its own, so a long stack
  // trace does not bury the steps.
  Array.prototype.slice.call(document.querySelectorAll('.exception')).forEach(
    function (exception) {
      var head = exception.querySelector('.exception-head');
      if (!head) { return; }
      head.addEventListener('click', function () {
        var open = !exception.classList.contains('is-open');
        exception.classList.toggle('is-open', open);
        head.setAttribute('aria-expanded', String(open));
      });
    }
  );

  // A strip segment jumps to its test; segment n is the n-th test of the run.
  var strip = document.getElementById('strip');
  if (strip) {
    var segments = Array.prototype.slice.call(strip.children);

    // A failure close to the pointer wins, so a narrow one is easy to hit.
    var segmentAt = function (x) {
      var best = null;
      var distance = Infinity;
      segments.forEach(function (segment) {
        var box = segment.getBoundingClientRect();
        var away = Math.max(box.left - x, x - box.right, 0);
        if (away <= 10 && !segment.matches('.s-passed, .s-skipped')) { away -= 10; }
        if (away < distance) { distance = away; best = segment; }
      });
      return best;
    };
    var testOf = function (segment) {
      return document.getElementById('test-' + segments.indexOf(segment));
    };
    var target = null;
    var setTarget = function (next) {
      if (next === target) { return; }
      if (target) { target.classList.remove('is-target'); }
      target = next;
      if (target) {
        target.classList.add('is-target');
        strip.title = testOf(target).querySelector('.test-name').textContent;
      }
    };

    strip.addEventListener('mousemove', function (event) { setTarget(segmentAt(event.clientX)); });
    strip.addEventListener('mouseleave', function () { setTarget(null); });
    strip.addEventListener('click', function (event) {
      var test = testOf(segmentAt(event.clientX));
      if (test.hidden) { showAll(); }
      if (test.querySelector('button.test-head')) { setOpen(test, true); }
      updateToggleAll();
      test.scrollIntoView();
    });
  }

  var toggleAll = document.getElementById('toggle-all');

  function expandable() {
    return tests.filter(function (test) {
      return !test.hidden && test.querySelector('button.test-head');
    });
  }

  // The button expands while any visible test is still folded.
  function shouldExpand() {
    return expandable().some(function (test) { return !test.classList.contains('is-open'); });
  }

  function updateToggleAll() {
    if (!toggleAll) { return; }
    toggleAll.disabled = expandable().length === 0;
    toggleAll.textContent = toggleAll.disabled || shouldExpand() ? 'Expand all' : 'Collapse all';
  }

  if (toggleAll) {
    toggleAll.addEventListener('click', function () {
      var open = shouldExpand();
      expandable().forEach(function (test) { setOpen(test, open); });
      updateToggleAll();
    });
  }

  apply();
})();
''';

/// Inline icons, so the report needs no icon font. Constants rather than
/// builders: a report has hundreds of tests, each stamping the same markup.
const _svgOpen =
    '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" '
    'stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" '
    'aria-hidden="true">';

/// Tick marking a passing test.
const iconCheck = '$_svgOpen<path d="M3 8.5 6.2 11.7 13 4.9"/></svg>';

/// Cross marking a failing test or step.
const iconCross = '$_svgOpen<path d="M4 4l8 8M12 4l-8 8"/></svg>';

/// Dash marking a skipped test.
const iconSkip = '$_svgOpen<path d="M4 8h8"/></svg>';

/// Clock, for a test or a step that never finished.
const iconClock =
    '$_svgOpen<circle cx="8" cy="8" r="5.6"/>'
    '<path d="M8 5v3.2l2.2 1.3"/></svg>';

/// Disclosure arrow of an expandable row.
const iconChevron = '$_svgOpen<path d="M6 3.5 10.5 8 6 12.5"/></svg>';

/// Warning triangle, marking a run-level warning.
const iconAlert =
    '$_svgOpen<path d="M8 2.6l5.8 10.2H2.2z"/><path d="M8 6.4v3"/>'
    '<path d="M8 11.3h.01"/></svg>';
