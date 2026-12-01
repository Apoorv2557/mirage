/* MIRAGE dashboard shell: API helper, theme, refresh, presentation, shortcuts,
   tooltips, dialogs, tabs, menus, copy and toasts. Page scripts use window.Mirage. */

window.Mirage = (() => {
  'use strict';

  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  /* ---------- storage (can throw in private windows) ---------- */
  const store = {
    get(key, area = 'localStorage') { try { return window[area].getItem(key); } catch (_) { return null; } },
    set(key, value, area = 'localStorage') { try { window[area].setItem(key, value); } catch (_) {} },
    remove(key, area = 'localStorage') { try { window[area].removeItem(key); } catch (_) {} },
  };

  /* ---------- motion: one switch for CSS and canvas ---------- */
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const motionOn = () => document.documentElement.classList.contains('motion');

  function initMotionSwitch() {
    const root = document.documentElement;
    const buttons = $$('[data-action="motion"]');
    const paused = () => root.getAttribute('data-motion') === 'off';
    function apply() {
      const still = reducedMotion.matches;
      root.classList.toggle('motion', !still && !paused());
      buttons.forEach((b) => {
        const text = still ? 'Animations are off (system setting)' : paused() ? 'Resume animations' : 'Pause animations';
        b.setAttribute('aria-label', text);
        if (b.hasAttribute('data-tip')) b.dataset.tip = text;
        else $('span', b).textContent = text;
        b.dataset.state = still || paused() ? 'off' : 'on';
      });
      document.dispatchEvent(new CustomEvent('mirage:motion'));
    }
    function set(off) {
      if (off) { root.setAttribute('data-motion', 'off'); store.set('mirage_motion', 'off'); }
      else { root.removeAttribute('data-motion'); store.remove('mirage_motion'); }
    }
    buttons.forEach((b) => b.addEventListener('click', () => {
      hideTip();
      if (reducedMotion.matches) { toast('Your system asks for reduced motion, so animations stay off.', 'info'); return; }
      set(!paused());
      /* The entrance effects belong to page load; do not replay them on resume. */
      root.classList.add('quiet');
      apply();
      toast(paused() ? 'Animations paused.' : 'Animations resumed.', 'info');
    }));
    reducedMotion.addEventListener('change', apply);
    window.addEventListener('storage', (e) => {
      if (e.key !== 'mirage_motion' && e.key !== null) return;
      set(store.get('mirage_motion') === 'off');
      apply();
    });
    apply();
  }

  /* Reorder or filter rows and let each one glide from where it was. */
  function flip(container, change) {
    if (!motionOn() || !container) { change(); return; }
    const before = new Map();
    Array.from(container.children).forEach((n) => { if (!n.hidden) before.set(n, n.getBoundingClientRect().top); });
    change();
    let fresh = 0;
    Array.from(container.children).forEach((n) => {
      if (n.hidden) return;
      n.getAnimations().forEach((a) => a.cancel());
      if (before.has(n)) {
        const dy = before.get(n) - n.getBoundingClientRect().top;
        if (Math.abs(dy) > 1) n.animate([{ transform: `translateY(${dy}px)` }, { transform: 'none' }], { duration: 520, easing: 'cubic-bezier(0.2, 0.9, 0.2, 1)' });
      } else {
        n.animate([{ opacity: 0, transform: 'translateX(-28px)' }, { opacity: 1, transform: 'none' }],
          { duration: 420, delay: Math.min(fresh++, 8) * 30, easing: 'cubic-bezier(0.2, 0.9, 0.2, 1)', fill: 'backwards' });
      }
    });
  }

  /* ---------- toasts ---------- */
  function toast(message, type = 'success') {
    const region = $('#toasts');
    if (!region) return;
    const box = document.createElement('div');
    box.className = `toast toast-${type}`;
    const text = document.createElement('span');
    text.textContent = message;
    const close = document.createElement('button');
    close.type = 'button';
    close.className = 'btn btn-quiet';
    close.textContent = 'Dismiss';
    close.addEventListener('click', () => dismiss(box));
    box.append(text, close);
    region.appendChild(box);
    while (region.children.length > 3) region.firstElementChild.remove();
    /* Errors stay until dismissed. */
    if (type !== 'error') setTimeout(() => { if (!box.matches(':hover, :focus-within')) dismiss(box); else box.addEventListener('pointerleave', () => dismiss(box)); }, 6000);
  }

  function dismiss(box) {
    box.classList.add('is-leaving');
    const running = box.getAnimations();
    if (!running.length) { box.remove(); return; }
    Promise.allSettled(running.map((a) => a.finished)).then(() => box.remove());
  }

  /* Show a message after the next page load. */
  function flash(message, type = 'success') {
    store.set('mirage_flash', JSON.stringify({ message, type }), 'sessionStorage');
  }

  /* ---------- API ---------- */
  async function api(path, { method = 'GET', body } = {}) {
    const headers = { Accept: 'application/json' };
    if (method !== 'GET') headers['X-CSRFToken'] = ($('meta[name="csrf-token"]') || {}).content || '';
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    let res;
    try {
      res = await fetch(path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
    } catch (_) {
      return { ok: false, status: 0, data: null, message: 'Could not reach the dashboard. Check that it is still running, then try again.' };
    }
    let payload = null;
    try { payload = await res.json(); } catch (_) {}
    if (!payload) {
      return { ok: false, status: res.status, data: null, message: `The dashboard sent an unreadable reply (HTTP ${res.status}). Reload the page and try again.` };
    }
    const ok = res.ok && payload.success !== false;
    let message = payload.message || '';
    if (!ok) {
      const parts = [payload.message, payload.error].filter(Boolean);
      message = [...new Set(parts)].join(' ') || `Request failed (HTTP ${res.status}).`;
      if (/CSRF/i.test(message)) message = 'This page is out of date. Reload it, then try again.';
    }
    return { ok, status: res.status, data: payload.data, message, payload };
  }

  /* Run an async action once, showing the button as busy meanwhile. */
  async function busy(button, label, work) {
    if (!button) return work();
    if (button.getAttribute('aria-busy') === 'true') return undefined;
    const original = button.innerHTML;
    button.setAttribute('aria-busy', 'true');
    if (label) button.textContent = label;
    try {
      return await work();
    } finally {
      button.removeAttribute('aria-busy');
      button.innerHTML = original;
    }
  }

  /* ---------- forms: validate on blur, clear as soon as the value is fixed ---------- */
  function validator(form, rules) {
    const touched = new Set();
    const check = (name) => {
      const input = form.elements[name];
      const error = rules[name](input.value.trim(), form);
      const box = document.getElementById(`${input.id}-error`);
      input.setAttribute('aria-invalid', error ? 'true' : 'false');
      if (box) { box.textContent = error; box.hidden = !error; }
      return !error;
    };
    Object.keys(rules).forEach((name) => {
      const input = form.elements[name];
      input.addEventListener('blur', () => { if (input.value !== '' || touched.has(name)) { touched.add(name); check(name); } });
      input.addEventListener('input', () => { if (input.getAttribute('aria-invalid') === 'true') check(name); });
    });
    return {
      validate() {
        const bad = Object.keys(rules).filter((name) => { touched.add(name); return !check(name); });
        if (bad.length) form.elements[bad[0]].focus();
        return !bad.length;
      },
    };
  }

  const rules = {
    id: ({ required = false } = {}) => (v) => {
      if (!v) return required ? 'Enter an identifier.' : '';
      if (!/^[A-Za-z0-9_.-]+$/.test(v) || v.includes('..')) return 'Use letters, numbers, dashes, underscores or single dots.';
      return '';
    },
    whole: (min, max) => (v) => {
      const n = Number(v);
      if (v === '' || !Number.isInteger(n) || n < min || n > max) return `Enter a whole number from ${min} to ${max}.`;
      return '';
    },
  };

  /* ---------- theme ---------- */
  function initTheme() {
    const root = document.documentElement;
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    const system = () => (media.matches ? 'dark' : 'light');
    const current = () => root.getAttribute('data-theme') || system();
    const announce = () => document.dispatchEvent(new CustomEvent('mirage:theme'));
    const label = () => $$('[data-action="theme"]').forEach((b) => {
      const text = `Switch to ${current() === 'dark' ? 'light' : 'dark'} theme`;
      b.setAttribute('aria-label', text);
      b.dataset.tip = text;
    });
    $$('[data-action="theme"]').forEach((b) => b.addEventListener('click', () => {
      const next = current() === 'dark' ? 'light' : 'dark';
      const swap = () => {
        if (next === system()) { root.removeAttribute('data-theme'); store.remove('mirage_theme'); }
        else { root.setAttribute('data-theme', next); store.set('mirage_theme', next); }
        label();
        announce();
      };
      hideTip();
      if (!motionOn() || !document.startViewTransition) { swap(); return; }
      /* The new theme spreads out in a circle from the button. */
      const r = b.getBoundingClientRect();
      root.style.setProperty('--vt-x', `${r.left + r.width / 2}px`);
      root.style.setProperty('--vt-y', `${r.top + r.height / 2}px`);
      root.classList.add('theme-vt');
      const transition = document.startViewTransition(swap);
      transition.ready.catch(() => {});
      transition.finished.finally(() => root.classList.remove('theme-vt'));
    }));
    media.addEventListener('change', () => { label(); announce(); });
    /* Follow a theme change made in another tab. */
    window.addEventListener('storage', (e) => {
      if (e.key !== 'mirage_theme' && e.key !== null) return;
      const saved = store.get('mirage_theme');
      if (saved === 'light' || saved === 'dark') root.setAttribute('data-theme', saved);
      else root.removeAttribute('data-theme');
      label();
      announce();
    });
    label();
  }

  /* ---------- auto refresh ---------- */
  const holds = [];
  function holdRefresh(fn) { holds.push(fn); }

  function isUserBusy() {
    const el = document.activeElement;
    if ($('dialog[open], details.menu[open]')) return true;
    if (el && el.matches('input:not([type="checkbox"]):not([type="range"]), select, textarea')) return true;
    if (String(window.getSelection && window.getSelection()).length > 0) return true;
    return holds.some((fn) => fn());
  }

  function initAutoRefresh() {
    const buttons = $$('[data-action="auto-refresh"]');
    let on = store.get('mirage_autorefresh') === '1';
    let timer = null;
    function apply() {
      clearInterval(timer);
      buttons.forEach((b) => b.setAttribute('aria-pressed', String(on)));
      if (on) {
        timer = setInterval(() => {
          if (document.hidden || isUserBusy()) return;
          store.set('mirage_scroll', JSON.stringify({ path: location.pathname + location.search, y: window.scrollY }), 'sessionStorage');
          location.reload();
        }, 5000);
      }
    }
    buttons.forEach((b) => b.addEventListener('click', () => {
      on = !on;
      store.set('mirage_autorefresh', on ? '1' : '0');
      apply();
      toast(on ? 'Auto-refresh on. This page reloads every 5 seconds.' : 'Auto-refresh off.', 'info');
    }));
    apply();
  }

  function restoreAfterReload() {
    const raw = store.get('mirage_scroll', 'sessionStorage');
    if (raw) {
      store.remove('mirage_scroll', 'sessionStorage');
      try {
        const saved = JSON.parse(raw);
        if (saved.path === location.pathname + location.search) requestAnimationFrame(() => window.scrollTo(0, saved.y));
      } catch (_) {}
    }
    const note = store.get('mirage_flash', 'sessionStorage');
    if (note) {
      store.remove('mirage_flash', 'sessionStorage');
      try { const n = JSON.parse(note); toast(n.message, n.type); } catch (_) {}
    }
  }

  /* ---------- presentation mode ---------- */
  const tour = ['/overview', '/sessions', '/attackers', '/research', '/system'];
  let tourTimer = null;

  function setPresenting(on, { announce = true } = {}) {
    document.body.classList.toggle('presenting', on);
    document.documentElement.classList.toggle('presenting-root', on);
    store.set('mirage_presentation', on ? '1' : '0');
    $$('[data-action="presentation"][aria-pressed]').forEach((b) => b.setAttribute('aria-pressed', String(on)));
    clearInterval(tourTimer);
    if (on) {
      tourTimer = setInterval(() => {
        if (document.hidden || $('dialog[open]')) return;
        const at = tour.indexOf(location.pathname);
        location.href = tour[(at + 1) % tour.length];
      }, 20000);
    }
    if (announce) toast(on ? 'Presentation mode on. Pages change every 20 seconds. Press Esc to leave.' : 'Presentation mode off.', 'info');
  }

  function initPresentation() {
    if (store.get('mirage_presentation') === '1') setPresenting(true, { announce: false });
    $$('[data-action="presentation"]').forEach((b) => b.addEventListener('click', () => {
      const drawer = b.closest('dialog');
      if (drawer) drawer.close();
      hideTip();
      setPresenting(!document.body.classList.contains('presenting'));
    }));
  }

  /* ---------- dialogs ---------- */
  function openDialog(dialog) {
    if (!dialog || dialog.open) return;
    $$('dialog[open]').forEach((d) => d.close());
    hideTip();
    dialog.removeAttribute('data-closing');
    dialog.showModal();
  }

  /* Exit animations need both `overlay` and a transitionable `display`. */
  let displayTransitions;
  function canTransitionDisplay() {
    if (displayTransitions !== undefined) return displayTransitions;
    if (!(window.CSS && CSS.supports('transition-behavior', 'allow-discrete')) || !document.body) return false;
    const probe = document.createElement('div');
    probe.style.cssText = 'transition: display 1s allow-discrete !important; display: block;';
    document.body.appendChild(probe);
    getComputedStyle(probe).display; // eslint-disable-line no-unused-expressions
    probe.style.display = 'none';
    displayTransitions = getComputedStyle(probe).display === 'block';
    probe.remove();
    return displayTransitions;
  }

  async function closeDialog(dialog) {
    if (!dialog || !dialog.open) return;
    if (!(window.CSS && CSS.supports('overlay', 'auto') && canTransitionDisplay())) {
      dialog.setAttribute('data-closing', '');
      const running = dialog.getAnimations({ subtree: true });
      if (running.length) {
        await Promise.race([
          Promise.allSettled(running.map((a) => a.finished)),
          new Promise((done) => setTimeout(done, 600)),
        ]);
      }
      if (!dialog.hasAttribute('data-closing')) return;
      dialog.removeAttribute('data-closing');
    }
    dialog.close();
  }

  function initDialogs() {
    document.addEventListener('click', (e) => {
      const opener = e.target.closest('[data-open-dialog]');
      if (opener) { openDialog(document.getElementById(opener.dataset.openDialog)); return; }
      const closer = e.target.closest('[data-close-dialog]');
      if (closer) closeDialog(closer.closest('dialog'));
    });
    /* Escape and light dismiss go through the same exit. */
    $$('dialog').forEach((d) => d.addEventListener('cancel', (e) => {
      if (!e.cancelable) return;
      e.preventDefault();
      closeDialog(d);
    }));
    /* Click outside to close, for browsers without the closedby attribute. */
    if (!('closedBy' in HTMLDialogElement.prototype)) {
      $$('dialog[closedby="any"]').forEach((d) => d.addEventListener('click', (e) => {
        if (e.target !== d) return;
        const r = d.getBoundingClientRect();
        const inside = e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
        if (!inside) closeDialog(d);
      }));
    }
    const wide = window.matchMedia('(min-width: 768px)');
    wide.addEventListener('change', () => { const d = $('#navDrawer'); if (wide.matches && d && d.open) d.close(); });
  }

  /* ---------- tooltips (hover and keyboard focus) ---------- */
  let tip = null;
  let tipOwner = null;
  let tipTimer = null;

  function hideTip() {
    clearTimeout(tipTimer);
    if (tip) tip.remove();
    if (tipOwner) tipOwner.removeAttribute('aria-describedby');
    tip = null;
    tipOwner = null;
  }

  function showTip(owner) {
    clearTimeout(tipTimer);
    if (tipOwner === owner) return;
    hideTip();
    tip = document.createElement('div');
    tip.className = 'tooltip';
    tip.id = 'tooltip';
    tip.setAttribute('role', 'tooltip');
    tip.textContent = owner.dataset.tip;
    if (owner.dataset.tipKbd) {
      const k = document.createElement('kbd');
      k.textContent = owner.dataset.tipKbd;
      tip.appendChild(k);
    }
    (owner.closest('dialog') || document.body).appendChild(tip);
    tipOwner = owner;
    if (owner.hasAttribute('data-tip-describes')) owner.setAttribute('aria-describedby', 'tooltip');
    const r = owner.getBoundingClientRect();
    const t = tip.getBoundingClientRect();
    const vw = document.documentElement.clientWidth;
    let left = r.left + r.width / 2 - t.width / 2;
    left = Math.max(8, Math.min(left, vw - t.width - 8));
    let top = r.bottom + 6;
    if (top + t.height > window.innerHeight - 8) top = r.top - t.height - 6;
    tip.style.left = `${left}px`;
    tip.style.top = `${Math.max(8, top)}px`;
    tip.addEventListener('pointerenter', () => clearTimeout(tipTimer));
    tip.addEventListener('pointerleave', scheduleHide);
  }

  function scheduleHide() {
    clearTimeout(tipTimer);
    tipTimer = setTimeout(hideTip, 120);
  }

  function initTooltips() {
    document.addEventListener('pointerover', (e) => {
      if (e.pointerType === 'touch') return;
      const owner = e.target.closest('[data-tip]');
      if (owner) showTip(owner);
    });
    document.addEventListener('pointerout', (e) => {
      const owner = e.target.closest('[data-tip]');
      if (owner && !owner.contains(e.relatedTarget)) scheduleHide();
    });
    document.addEventListener('focusin', (e) => {
      const owner = e.target.closest('[data-tip]');
      if (owner && owner.matches(':focus-visible')) showTip(owner);
    });
    document.addEventListener('focusout', (e) => { if (e.target === tipOwner) hideTip(); });
    document.addEventListener('click', (e) => {
      const helpButton = e.target.closest('.help');
      if (helpButton) showTip(helpButton);
      else if (!e.target.closest('.tooltip')) hideTip();
    });
    window.addEventListener('scroll', hideTip, { passive: true, capture: true });
    window.addEventListener('resize', hideTip);
  }

  /* ---------- keyboard ---------- */
  function initKeyboard() {
    let waiting = false;
    let waitTimer = null;
    const go = { o: '/overview', s: '/sessions', a: '/attackers', p: '/operate', r: '/research', h: '/system' };
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        if (tip) hideTip();
        const menu = $('details.menu[open]');
        if (menu) { menu.open = false; $('summary', menu).focus(); return; }
        if (e.target.matches('input, textarea, select')) { if (!$('dialog[open]')) e.target.blur(); return; }
        if (!$('dialog[open]') && document.body.classList.contains('presenting')) setPresenting(false);
        return;
      }
      if (e.ctrlKey || e.metaKey || e.altKey) return;
      if (e.target.matches('input, textarea, select, [contenteditable="true"]')) return;
      const dialog = $('dialog[open]');
      if (e.key === '?') {
        e.preventDefault();
        if (dialog && dialog.id === 'shortcutsDialog') closeDialog(dialog);
        else openDialog($('#shortcutsDialog'));
        return;
      }
      if (dialog) return;
      if (e.key === '/') {
        const search = $('[data-page-search]');
        if (search) { e.preventDefault(); search.focus(); }
        return;
      }
      const key = e.key.toLowerCase();
      if (waiting) {
        waiting = false;
        if (go[key]) { e.preventDefault(); location.href = go[key]; }
        return;
      }
      if (key === 'g') {
        waiting = true;
        clearTimeout(waitTimer);
        waitTimer = setTimeout(() => { waiting = false; }, 1200);
      }
    });
  }

  /* ---------- copy ---------- */
  async function copyText(text) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch (_) {
      const area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', '');
      area.className = 'sr-only';
      document.body.appendChild(area);
      area.select();
      let done = false;
      try { done = document.execCommand('copy'); } catch (__) {}
      area.remove();
      return done;
    }
  }

  function initCopy() {
    document.addEventListener('click', async (e) => {
      const button = e.target.closest('[data-copy]');
      if (!button) return;
      const done = await copyText(button.dataset.copy);
      button.focus({ preventScroll: true });
      if (done) toast('Copied to the clipboard.');
      else toast('Your browser blocked copying. Select the text and copy it by hand.', 'error');
    });
  }

  /* ---------- tabs ---------- */
  function initTabs() {
    $$('[data-tabs]').forEach((root) => {
      const tabs = $$('[role="tab"]', root);
      const select = (tab, { focus = false, remember = true } = {}) => {
        tabs.forEach((t) => {
          const on = t === tab;
          t.setAttribute('aria-selected', String(on));
          t.tabIndex = on ? 0 : -1;
          document.getElementById(t.dataset.panel).hidden = !on;
        });
        if (focus) tab.focus();
        tab.scrollIntoView({ block: 'nearest', inline: 'nearest' });
        if (remember) history.replaceState(null, '', `#${tab.dataset.key}`);
        document.dispatchEvent(new CustomEvent('mirage:tab', { detail: tab.dataset.key }));
      };
      tabs.forEach((tab, i) => {
        tab.addEventListener('click', () => select(tab));
        tab.addEventListener('keydown', (e) => {
          let to = null;
          if (e.key === 'ArrowRight') to = tabs[(i + 1) % tabs.length];
          if (e.key === 'ArrowLeft') to = tabs[(i - 1 + tabs.length) % tabs.length];
          if (e.key === 'Home') to = tabs[0];
          if (e.key === 'End') to = tabs[tabs.length - 1];
          if (to) { e.preventDefault(); select(to, { focus: true }); }
        });
      });
      const fromHash = () => tabs.find((t) => `#${t.dataset.key}` === location.hash);
      const start = fromHash();
      if (start) {
        const y = window.scrollY;
        select(start, { remember: false });
        window.scrollTo(0, y);
      }
      window.addEventListener('hashchange', () => { const t = fromHash(); if (t) select(t, { remember: false }); });
    });
  }

  /* ---------- menus and clickable rows ---------- */
  function initMenusAndRows() {
    document.addEventListener('click', (e) => {
      $$('details.menu[open]').forEach((menu) => {
        if (!menu.contains(e.target) || e.target.closest('.menu-list a')) menu.open = false;
      });
      const row = e.target.closest('tr[data-href]');
      if (row && !e.target.closest('a, button, input, select, label, summary') && !String(window.getSelection()).length) {
        if (e.ctrlKey || e.metaKey) window.open(row.dataset.href, '_blank', 'noopener');
        else location.href = row.dataset.href;
      }
    });
    document.addEventListener('focusin', (e) => {
      $$('details.menu[open]').forEach((menu) => { if (!menu.contains(e.target)) menu.open = false; });
    });
  }

  /* ---------- demo replay ---------- */
  function initDemo() {
    $$('[data-action="run-demo"]').forEach((button) => button.addEventListener('click', () => {
      busy(button, 'Running demo', async () => {
        const res = await api('/api/demo', { method: 'POST' });
        if (!res.ok) { toast(`The demo did not run. ${res.message}`, 'error'); return; }
        flash('Demo replay finished. The recorded sessions are up to date.');
        location.reload();
        await new Promise(() => {}); /* stay busy until the page reloads */
      });
    }));
  }

  document.addEventListener('DOMContentLoaded', () => {
    initTooltips();
    initMotionSwitch();
    initTheme();
    initDialogs();
    initKeyboard();
    initCopy();
    initTabs();
    initMenusAndRows();
    initDemo();
    initPresentation();
    initAutoRefresh();
    restoreAfterReload();
  });

  return { $, $$, api, busy, toast, flash, store, holdRefresh, openDialog, validator, rules, motionOn, flip };
})();
