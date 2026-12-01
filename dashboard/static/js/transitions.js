/* Page-to-page view transitions. Loaded in the head so the listeners exist before the first
   frame. Browsers without cross-document view transitions simply load the next page. */

(() => {
  'use strict';
  if (!('onpagereveal' in window)) return;

  /* A transition the browser abandons (a resize, a hidden tab) is expected, not an error. */
  const calm = (transition) => {
    if (transition.ready) transition.ready.catch(() => {});
  };

  const moving = () => document.documentElement.classList.contains('motion');
  const isSession = (url) => Boolean(url) && new URL(url, location.href).pathname.startsWith('/session/');

  /* Morph a session link into the session page title, and back again. */
  function carryTitle(url, transition) {
    if (!isSession(url) || isSession(location.href)) return;
    const path = new URL(url, location.href).pathname;
    const link = Array.from(document.querySelectorAll('main a[href]'))
      .find((a) => a.getAttribute('href').split('#')[0] === path && !a.classList.contains('btn') && a.getClientRects().length);
    if (!link) return;
    link.style.viewTransitionName = 'session-title';
    transition.finished.finally(() => { link.style.viewTransitionName = ''; });
  }

  window.addEventListener('pageswap', (e) => {
    if (!e.viewTransition) return;
    calm(e.viewTransition);
    if (!moving()) { e.viewTransition.skipTransition(); return; }
    if (e.activation && e.activation.entry) carryTitle(e.activation.entry.url, e.viewTransition);
  });

  window.addEventListener('pagereveal', (e) => {
    if (!e.viewTransition) return;
    calm(e.viewTransition);
    const root = document.documentElement;
    /* A reload (auto-refresh, demo run) should not look like moving to another page. */
    const from = window.navigation && window.navigation.activation && window.navigation.activation.from;
    if (!moving() || (from && from.url === location.href)) { e.viewTransition.skipTransition(); return; }
    root.classList.add('page-vt');
    e.viewTransition.finished.finally(() => root.classList.remove('page-vt'));
    if (from) carryTitle(from.url, e.viewTransition);
  });
})();
