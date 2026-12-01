/* System & Help: glossary search. */

(() => {
  'use strict';
  const { $, $$ } = window.Mirage;

  document.addEventListener('DOMContentLoaded', () => {
    const search = $('#glossarySearch');
    if (!search) return;
    const entries = $$('#glossaryList details');
    const before = new Map(entries.map((d) => [d, d.open]));
    let searching = false;

    function filter() {
      const q = search.value.toLowerCase().trim();
      if (q && !searching) entries.forEach((d) => before.set(d, d.open));
      let shown = 0;
      entries.forEach((d) => {
        const match = !q || d.textContent.toLowerCase().includes(q);
        d.hidden = !match;
        if (match) shown += 1;
        if (q) d.open = match;
        else if (searching) d.open = before.get(d);
      });
      searching = Boolean(q);
      $('#glossaryList').hidden = shown === 0;
      $('#glossaryEmpty').hidden = shown > 0;
      $('#glossaryCount').textContent = q ? `${shown} ${shown === 1 ? 'term matches' : 'terms match'}` : '';
    }

    search.addEventListener('input', filter);
    $('#glossaryClear').addEventListener('click', () => { search.value = ''; filter(); search.focus(); });
  });
})();
