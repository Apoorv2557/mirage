/* Tripwire trace: MIRAGE responses above the wire, attacker actions below it,
   canary sightings on the wire. Positions follow the order events were recorded. */

window.MirageTrace = (() => {
  'use strict';
  const NS = 'http://www.w3.org/2000/svg';
  const MIN_GAP = 16;

  function el(name, attrs = {}, parent) {
    const node = document.createElementNS(NS, name);
    Object.entries(attrs).forEach(([k, v]) => node.setAttribute(k, v));
    if (parent) parent.appendChild(node);
    return node;
  }

  /* Build ordered steps from the /api/session/<id> payload. */
  function stepsFromSession(session) {
    const events = session.events || [];
    const decisions = session.adaptations || [];
    const used = new Set();
    const steps = [];
    const decisionStep = (d) => ({ kind: 'decision', ts: d.event_ts || d.timestamp || '', level: d.level || '', status: d.status || '', category: d.category || '' });
    events.forEach((e) => {
      steps.push({ kind: 'event', ts: e.timestamp || '', type: e.event_type || 'event', category: e.category || '', detail: e.command || e.resource || '', canary: e.event_type === 'canary_seen', decoy: e.decoy_id || '' });
      decisions.forEach((d, i) => {
        if (e.event_id && d.event_id === e.event_id) { steps.push(decisionStep(d)); used.add(i); }
      });
    });
    decisions.forEach((d, i) => { if (!used.has(i)) steps.push(decisionStep(d)); });
    return steps;
  }

  function create(container, steps, { onSelect, compact = false } = {}) {
    /* Each event owns a column; decisions sit in the column of the event before them. */
    const columns = [];
    const columnOf = [];
    steps.forEach((step, i) => {
      if (step.kind === 'event' || !columns.length) columns.push({ first: i, event: null, decisions: [] });
      const col = columns[columns.length - 1];
      if (step.kind === 'event') col.event = { step, i };
      else col.decisions.push({ step, i });
      columnOf[i] = columns.length - 1;
    });

    const events = steps.filter((s) => s.kind === 'event');
    const applied = steps.filter((s) => s.kind === 'decision' && s.status === 'approved').length;
    const held = steps.filter((s) => s.kind === 'decision').length - applied;
    const canaries = events.filter((s) => s.canary).length;
    const touches = events.filter((s) => s.decoy && !s.canary).length;
    const summary = `Tripwire trace of ${events.length} attacker events: ${touches} decoy reads, ${canaries} canary sightings, ${applied} MIRAGE changes applied and ${held} held back.`;

    const scroller = document.createElement('div');
    scroller.className = 'trace-scroll';
    container.replaceChildren(scroller);

    let current = null;
    let nodes = [];
    let playhead = null;
    let xs = [];
    let lastWidth = 0;
    let drawn = false;

    function draw() {
      const available = Math.floor(container.clientWidth);
      if (!available) return;
      lastWidth = available;
      const pad = 16;
      const width = Math.max(available, pad * 2 + Math.max(0, columns.length - 1) * MIN_GAP);
      const height = compact ? 140 : 168;
      const wire = compact ? 74 : 90;
      const actY = wire + (compact ? 28 : 36);
      const step = compact ? 13 : 16;
      /* The draw-on effect plays once; redrawing after a resize stays still. */
      const svg = el('svg', { width, height, viewBox: `0 0 ${width} ${height}`, role: 'img', 'aria-label': summary, class: drawn ? '' : 'trace-in' });
      drawn = true;

      const top = el('text', { x: 0, y: 12, class: 'lane-label' }, svg);
      top.textContent = 'MIRAGE responses';
      const bottom = el('text', { x: 0, y: height - 4, class: 'lane-label' }, svg);
      bottom.textContent = 'Attacker actions';
      el('line', { x1: 0, y1: wire, x2: width, y2: wire, class: 'wire wire-main', pathLength: 1 }, svg);

      xs = columns.map((_, c) => (columns.length === 1 ? width / 2 : pad + (c * (width - pad * 2)) / (columns.length - 1)));
      nodes = [];
      const roomForLabels = columns.length === 1 || (width - pad * 2) / (columns.length - 1) >= 20;

      columns.forEach((col, c) => {
        const x = xs[c];
        const ordered = col.decisions.slice().sort((a, b) => (a.step.status === 'approved') - (b.step.status === 'approved'));
        ordered.slice(0, 4).forEach((d, k) => {
          const y = wire - 14 - k * step;
          const g = el('g', { class: 'node', style: `--c: ${(x / width).toFixed(3)}` }, svg);
          nodes.push({ i: d.i, g });
          if (d.step.status === 'approved') {
            el('line', { x1: x, y1: wire, x2: x, y2: y, class: 'wire' }, g);
            el('rect', { x: x - 6, y: y - 6, width: 12, height: 12, rx: 2, class: 'resp' }, g);
            if (roomForLabels && d.step.level && k === ordered.slice(0, 4).length - 1) {
              const t = el('text', { x, y: y - 10, 'text-anchor': 'middle', class: 'resp-text' }, g);
              t.textContent = d.step.level;
            }
          } else {
            el('rect', { x: x - 4, y: y - 4, width: 8, height: 8, rx: 1, class: 'resp-held' }, g);
          }
        });

        if (col.event) {
          const e = col.event.step;
          const g = el('g', { class: 'node', style: `--c: ${(x / width).toFixed(3)}` }, svg);
          nodes.push({ i: col.event.i, g });
          if (e.canary) {
            el('circle', { cx: x, cy: wire, r: 10, class: 'ping' }, g);
            el('path', { d: `M${x} ${wire - 8}L${x + 8} ${wire}L${x} ${wire + 8}L${x - 8} ${wire}Z`, class: 'act-canary' }, g);
          } else {
            el('line', { x1: x, y1: wire, x2: x, y2: actY, class: 'stem' }, g);
            if (e.type === 'session_start' || e.type === 'session_end') el('rect', { x: x - 3, y: wire - 6, width: 6, height: 12, class: 'act-start' }, g);
            else el('circle', { cx: x, cy: actY, r: e.decoy ? 6 : 4, class: e.decoy ? 'act act-decoy' : 'act' }, g);
          }
        }
      });

      el('circle', { cx: 0, cy: wire, r: 3.5, class: 'signal', style: `--w: ${width}px` }, svg);

      playhead = el('line', { x1: 0, y1: 18, x2: 0, y2: height - 20, class: 'playhead', visibility: 'hidden' }, svg);

      if (onSelect) {
        const gap = columns.length > 1 ? (width - pad * 2) / (columns.length - 1) : 40;
        columns.forEach((col, c) => {
          const hit = el('rect', { x: xs[c] - gap / 2, y: 18, width: gap, height: height - 38, class: 'step-hit' }, svg);
          hit.addEventListener('click', () => onSelect(col.event ? col.event.i : col.first));
        });
      }
      scroller.replaceChildren(svg);
      /* A trace wider than its box must be scrollable from the keyboard too. */
      if (width > available) {
        scroller.tabIndex = 0;
        scroller.setAttribute('role', 'region');
        scroller.setAttribute('aria-label', 'Tripwire trace, scroll sideways to see every step');
      } else {
        ['tabindex', 'role', 'aria-label'].forEach((name) => scroller.removeAttribute(name));
      }
      paint();
    }

    function paint() {
      nodes.forEach((n) => n.g.classList.toggle('future', current !== null && n.i > current));
      if (!playhead) return;
      if (current === null) { playhead.setAttribute('visibility', 'hidden'); return; }
      const x = xs[columnOf[current]];
      playhead.setAttribute('x1', x);
      playhead.setAttribute('x2', x);
      playhead.setAttribute('visibility', 'visible');
      if (x < scroller.scrollLeft + 24 || x > scroller.scrollLeft + scroller.clientWidth - 24) {
        scroller.scrollLeft = x - scroller.clientWidth / 2;
      }
      /* Keep the playhead behind the marks. */
      const svg = playhead.ownerSVGElement;
      svg.insertBefore(playhead, svg.querySelector('g'));
    }

    draw();
    new ResizeObserver(() => { if (Math.floor(container.clientWidth) !== lastWidth) draw(); }).observe(container);

    return {
      setCurrent(i) { current = i; paint(); },
    };
  }

  return { create, stepsFromSession };
})();
