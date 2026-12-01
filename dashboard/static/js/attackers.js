/* Attackers: search and profile filter for the session profiles table. */

(() => {
  'use strict';
  const { $, $$, flip } = window.Mirage;

  document.addEventListener('DOMContentLoaded', () => {
    const body = $('#profilesBody');
    if (!body) return;
    const rows = $$('tr', body);
    const search = $('#profileSearch');
    const select = $('#profileFilter');

    function render() {
      const q = search.value.toLowerCase().trim();
      let shown = 0;
      rows.forEach((row) => {
        const match = (!q || row.dataset.text.includes(q)) && (!select.value || row.dataset.profile === select.value);
        row.hidden = !match;
        if (match) shown += 1;
      });
      const filtered = Boolean(q || select.value);
      $('#profilesRegion').hidden = shown === 0;
      $('#noProfiles').hidden = shown > 0;
      $('#profileFilters [data-clear-profiles]').hidden = !filtered;
      $('#profileCount').textContent = filtered
        ? `${shown} of ${rows.length} sessions shown, highest risk first`
        : `${rows.length} ${rows.length === 1 ? 'session' : 'sessions'}, highest risk first`;
      $$('button[data-profile]').forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.profile === select.value)));
    }

    $('#profileFilters').addEventListener('submit', (e) => e.preventDefault());
    const update = () => flip(body, render);
    search.addEventListener('input', update);
    select.addEventListener('change', update);
    $$('[data-clear-profiles]').forEach((b) => b.addEventListener('click', () => {
      search.value = '';
      select.value = '';
      update();
      search.focus();
    }));
    $$('button[data-profile]').forEach((b) => b.addEventListener('click', () => {
      select.value = select.value === b.dataset.profile ? '' : b.dataset.profile;
      update();
    }));
    render();
  });
})();
