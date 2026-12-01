/* Session page: replays recorded steps across the trace, timeline and decoys,
   and ends an active session. */

(() => {
  'use strict';
  const { $, $$, api, busy, toast, flash, holdRefresh } = window.Mirage;

  const NAMES = { command_exec: 'Command', file_access: 'File read', session_start: 'Session started', session_end: 'Session ended', canary_seen: 'Canary seen' };

  function describe(step) {
    if (step.kind === 'decision') {
      const outcome = step.status ? step.status.charAt(0).toUpperCase() + step.status.slice(1) : 'Recorded';
      return {
        title: `MIRAGE ${step.level || 'policy'} decision: ${outcome.toLowerCase()}`,
        detail: [step.triggerText, step.reasonText].filter(Boolean).join('. '),
        mark: step.status === 'approved' ? 'mark mark-approved' : step.status === 'suppressed' ? 'mark mark-suppressed' : 'mark mark-rejected',
      };
    }
    return {
      title: NAMES[step.type] || step.type.replace(/_/g, ' '),
      detail: step.detail,
      code: true,
      mark: step.canary ? 'mark mark-canary' : step.decoy ? 'mark mark-decoy' : 'mark',
    };
  }

  function initReplay() {
    const data = $('#traceData');
    const holder = $('#trace');
    if (!data || !holder) return;
    const steps = JSON.parse(data.textContent);
    if (!steps.length) return;

    const play = $('#replayPlay');
    const prev = $('#replayPrev');
    const next = $('#replayNext');
    const all = $('#replayAll');
    const speed = $('#replaySpeed');
    const scrubber = $('#replayScrubber');
    const readout = $('#replayReadout');
    const rows = $$('#timelineBody tr');
    const decoys = $$('#decoysBody tr');
    const last = steps.length - 1;
    let current = null; /* null means the whole session is shown */
    let timer = null;

    /* A decoy added by MIRAGE appears at the decision that placed it. */
    const addedAt = new Map();
    steps.forEach((s, i) => (s.createdIds || []).forEach((id) => addedAt.set(id, i)));

    const trace = window.MirageTrace.create(holder, steps, { onSelect: (i) => { stop(); show(i); } });
    scrubber.max = String(last);

    function label(button, text, icon) {
      button.setAttribute('aria-label', text);
      button.dataset.tip = text;
      if (icon) button.innerHTML = $(`template#icon-${icon}`).innerHTML;
    }

    function show(i, { announce = true } = {}) {
      current = i === null ? null : Math.max(0, Math.min(last, i));
      const at = current === null ? last : current;
      scrubber.value = String(at);
      scrubber.setAttribute('aria-valuetext', `Step ${at + 1} of ${steps.length}`);
      trace.setCurrent(current);
      rows.forEach((tr, k) => {
        tr.classList.toggle('is-current', k === current);
        tr.classList.toggle('is-later', current !== null && k > current);
      });
      decoys.forEach((tr) => {
        const from = addedAt.get(tr.dataset.decoy);
        tr.classList.toggle('not-yet', current !== null && from !== undefined && from > current);
      });
      prev.disabled = current === 0;
      next.disabled = current === last;
      all.disabled = current === null;

      readout.setAttribute('aria-live', timer ? 'off' : announce ? 'polite' : 'off');
      readout.replaceChildren();
      const head = document.createElement('div');
      head.className = 'readout-title';
      const body = document.createElement('div');
      if (current === null) {
        head.textContent = `Showing all ${steps.length} steps`;
        body.className = 'muted';
        body.textContent = 'Press play to replay the session, or select a point on the trace.';
      } else {
        const step = steps[current];
        const d = describe(step);
        const mark = document.createElement('strong');
        mark.className = d.mark;
        mark.textContent = d.title;
        const meta = document.createElement('span');
        meta.className = 'muted num';
        meta.textContent = [`Step ${current + 1} of ${steps.length}`, step.ts.replace('T', ' ').replace('Z', ' UTC'), step.category].filter(Boolean).join(', ');
        head.append(mark, meta);
        const text = document.createElement(d.code ? 'code' : 'span');
        text.textContent = d.detail || 'No command or file recorded';
        body.appendChild(text);
      }
      readout.append(head, body);
      readout.classList.remove('is-fresh');
      if (announce && !timer) {
        void readout.offsetWidth;
        readout.classList.add('is-fresh');
      }
    }

    function stop() {
      if (!timer) return;
      clearInterval(timer);
      timer = null;
      label(play, 'Play replay', 'play');
    }

    function start() {
      if (current === null || current >= last) show(0, { announce: false });
      clearInterval(timer);
      const delay = Math.max(180, Math.round(900 / parseFloat(speed.value || '1')));
      timer = setInterval(() => {
        if (current >= last) { stop(); show(current); return; }
        show(current + 1, { announce: false });
      }, delay);
      label(play, 'Pause replay', 'pause');
    }

    play.addEventListener('click', () => { if (timer) { stop(); show(current); } else start(); });
    prev.addEventListener('click', () => { stop(); show(current === null ? last - 1 : current - 1); });
    next.addEventListener('click', () => { stop(); show(current === null ? 0 : current + 1); });
    all.addEventListener('click', () => { stop(); show(null); });
    scrubber.addEventListener('input', () => { stop(); show(Number(scrubber.value)); });
    speed.addEventListener('change', () => { if (timer) start(); });
    $$('[data-step]').forEach((b) => b.addEventListener('click', () => {
      stop();
      show(Number(b.dataset.step));
      $('#tracePanel').scrollIntoView({ block: 'start', behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
    }));

    holdRefresh(() => timer !== null || current !== null);
    show(null, { announce: false });
  }

  function initEndSession() {
    const button = $('#confirmEndSession');
    if (!button) return;
    button.addEventListener('click', () => busy(button, 'Ending session', async () => {
      const id = button.dataset.session;
      const res = await api(`/api/session/${encodeURIComponent(id)}/end`, { method: 'POST' });
      $('#endDialog').close();
      if (!res.ok) { toast(`Session ${id} was not ended. ${res.message}`, 'error'); return; }
      flash(`Session ${id} ended.`);
      location.reload();
      await new Promise(() => {});
    }));
  }

  function initFullPaths() {
    const box = $('#showFullPaths');
    const table = $('#decoyTable');
    if (!box || !table) return;
    const apply = () => table.classList.toggle('show-full-paths', box.checked);
    box.checked = window.Mirage.store.get('mirage_full_paths') === '1';
    box.addEventListener('change', () => { window.Mirage.store.set('mirage_full_paths', box.checked ? '1' : '0'); apply(); });
    apply();
  }

  document.addEventListener('DOMContentLoaded', () => {
    initReplay();
    initEndSession();
    initFullPaths();
  });
})();
