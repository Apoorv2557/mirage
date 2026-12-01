/* Sessions list: search, filters, sorting, pages and creating an empty session. */

(() => {
  'use strict';
  const { $, $$, api, busy, toast, flash, store, validator, rules, flip } = window.Mirage;
  const PAGE_SIZE = 25;
  const NUMERIC = new Set(['risk', 'events', 'decoys', 'canary']);
  const KEY = 'mirage_session_filters';

  function initList() {
    const body = $('#sessionsBody');
    if (!body) return;
    const rows = $$('tr', body);
    const search = $('#sessionSearch');
    const source = $('#sourceFilter');
    const sortSelect = $('#sortSelect');
    const riskButtons = $$('#riskFilter button');
    const clear = $('#clearFilters');
    const state = { q: '', source: 'all', risk: 'all', sort: 'started', dir: 'descending', page: 1 };

    try { Object.assign(state, JSON.parse(store.get(KEY, 'sessionStorage') || '{}')); } catch (_) {}
    const params = new URLSearchParams(location.search);
    if (params.has('risk') || params.has('interest') || params.has('source')) {
      state.q = params.get('interest') || '';
      state.risk = params.get('risk') || 'all';
      state.source = params.get('source') || 'all';
      state.page = 1;
      history.replaceState(null, '', location.pathname);
    }
    if (!riskButtons.some((b) => b.dataset.risk === state.risk)) state.risk = 'all';
    if (!['all', 'remote', 'simulation'].includes(state.source)) state.source = 'all';

    function compare(a, b) {
      const key = state.sort;
      const result = NUMERIC.has(key)
        ? Number(a.dataset[key]) - Number(b.dataset[key])
        : a.dataset[key].localeCompare(b.dataset[key]);
      const directed = state.dir === 'ascending' ? result : -result;
      return directed || b.dataset.started.localeCompare(a.dataset.started) || a.dataset.id.localeCompare(b.dataset.id);
    }

    function render() {
      rows.sort(compare).forEach((r) => body.appendChild(r));
      const q = state.q.toLowerCase().trim();
      const matches = rows.filter((r) => (!q || r.dataset.text.includes(q))
        && (state.source === 'all' || r.dataset.source === state.source)
        && (state.risk === 'all' || r.dataset.level === state.risk));
      const pages = Math.max(1, Math.ceil(matches.length / PAGE_SIZE));
      state.page = Math.min(Math.max(1, state.page), pages);
      const from = (state.page - 1) * PAGE_SIZE;
      const shown = new Set(matches.slice(from, from + PAGE_SIZE));
      rows.forEach((r) => { r.hidden = !shown.has(r); });

      $('#noMatches').hidden = matches.length > 0;
      $('#sessionsTable').closest('.table-region').hidden = matches.length === 0;
      $('#pageInfo').textContent = matches.length
        ? `Showing ${from + 1} to ${from + shown.size} of ${matches.length}${matches.length === rows.length ? '' : ` (filtered from ${rows.length})`}`
        : `0 of ${rows.length} sessions shown`;
      $('#prevPage').disabled = state.page <= 1;
      $('#nextPage').disabled = state.page >= pages;
      clear.hidden = !(state.q || state.source !== 'all' || state.risk !== 'all');

      search.value = state.q;
      source.value = state.source;
      sortSelect.value = `${state.sort}:${state.dir}`;
      riskButtons.forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.risk === state.risk)));
      $$('#sessionsTable th[data-sort]').forEach((th) => {
        if (th.dataset.sort === state.sort) th.setAttribute('aria-sort', state.dir);
        else th.removeAttribute('aria-sort');
      });
      store.set(KEY, JSON.stringify(state), 'sessionStorage');
    }

    function change(patch, { keepPage = false } = {}) {
      Object.assign(state, patch);
      if (!keepPage) state.page = 1;
      flip(body, render);
    }

    $('#sessionFilters').addEventListener('submit', (e) => e.preventDefault());
    search.addEventListener('input', () => change({ q: search.value }));
    source.addEventListener('change', () => change({ source: source.value }));
    sortSelect.addEventListener('change', () => { const [sort, dir] = sortSelect.value.split(':'); change({ sort, dir }); });
    riskButtons.forEach((b) => b.addEventListener('click', () => change({ risk: b.dataset.risk })));
    $$('#sessionsTable th[data-sort] .sort').forEach((button) => button.addEventListener('click', () => {
      const key = button.closest('th').dataset.sort;
      const first = key === 'id' || key === 'interest' ? 'ascending' : 'descending';
      const flip = state.dir === 'ascending' ? 'descending' : 'ascending';
      change({ sort: key, dir: state.sort === key ? flip : first });
    }));
    $$('#clearFilters, [data-clear-filters]').forEach((b) => b.addEventListener('click', () => {
      change({ q: '', source: 'all', risk: 'all' });
      search.focus();
    }));
    $('#prevPage').addEventListener('click', () => change({ page: state.page - 1 }, { keepPage: true }));
    $('#nextPage').addEventListener('click', () => change({ page: state.page + 1 }, { keepPage: true }));
    render();
  }

  function initCreate() {
    const form = $('#createForm');
    if (!form) return;
    const check = validator(form, { session_id: rules.id() });
    const problem = $('#createError');
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      problem.hidden = true;
      if (!check.validate()) return;
      const payload = { arm: form.elements.arm.value };
      const id = form.elements.session_id.value.trim();
      if (id) payload.session_id = id;
      busy($('button[type="submit"]', form), 'Creating session', async () => {
        /* The engine would reset an existing session of the same name, so refuse it here. */
        if (id) {
          const existing = await api(`/api/session/${encodeURIComponent(id)}`);
          if (existing.ok) {
            const input = form.elements.session_id;
            const box = $(`#${input.id}-error`);
            input.setAttribute('aria-invalid', 'true');
            box.textContent = 'A session with this ID already exists. Choose another.';
            box.hidden = false;
            input.focus();
            return;
          }
          if (existing.status !== 404) { problem.textContent = `Could not check that ID. ${existing.message}`; problem.hidden = false; return; }
        }
        const res = await api('/api/session/create', { method: 'POST', body: payload });
        if (!res.ok) {
          problem.textContent = /timed out/i.test(res.message)
            ? `Setup took longer than the server's 10 second limit, so any session it started is unfinished. Choose Adaptive or Static minimal, or run this from the project folder with a new ID: ./core/session.sh new ${payload.arm} my-session`
            : `The session was not created. ${res.message}`;
          problem.hidden = false;
          return;
        }
        const made = (res.data && res.data.session_id) || id;
        flash(`Session ${made} created.`);
        location.href = made ? `/session/${encodeURIComponent(made)}` : '/sessions';
        await new Promise(() => {});
      });
    });
  }

  document.addEventListener('DOMContentLoaded', () => { initList(); initCreate(); });
})();
