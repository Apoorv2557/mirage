/* Decorative behaviour that sits on top of the working pages: kinetic titles, tilt and
   magnetism, ripples, counting totals, scroll reveals, the sliding tab line and the radar.
   Everything here checks the motion switch and leaves the page in its final state. */

(() => {
  'use strict';
  const { $, $$, motionOn } = window.Mirage;
  const root = document.documentElement;
  const finePointer = window.matchMedia('(hover: hover) and (pointer: fine)');
  const quiet = () => root.classList.contains('quiet');
  const span = (cls, text) => {
    const node = document.createElement('span');
    node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  };

  function dunes() {
    $$('.page-head').filter((head) => $('h1', head)).forEach((head) => {
      const layer = span('dunes');
      layer.setAttribute('aria-hidden', 'true');
      layer.append(document.createElement('i'), document.createElement('i'));
      head.prepend(layer);
    });
  }

  /* Titles arrive letter by letter, then go back to plain text so kerning is untouched. */
  function titles() {
    if (!motionOn() || quiet()) return;
    $$('[data-kinetic], .page-head h1:not(.session-title)').forEach((heading) => {
      if (heading.children.length) return;
      const text = heading.textContent.trim();
      let index = 0;
      const words = text.split(/\s+/).map((word) => {
        const holder = span('word');
        holder.setAttribute('aria-hidden', 'true');
        Array.from(word).forEach((letter) => {
          const node = span('ch', letter);
          node.style.setProperty('--i', index);
          index += 1;
          holder.appendChild(node);
        });
        return holder;
      });
      heading.setAttribute('aria-label', text);
      heading.replaceChildren(...words.flatMap((word, i) => (i ? [document.createTextNode(' '), word] : [word])));
      setTimeout(() => {
        heading.textContent = text;
        heading.removeAttribute('aria-label');
      }, 1300 + index * 34);
    });
  }

  function totals() {
    if (!motionOn() || quiet()) return;
    $$('.stat-value, .facts .big').forEach((node) => {
      const final = node.textContent;
      const target = Number(final.trim());
      if (!Number.isInteger(target) || target <= 0) return;
      let from = null;
      const step = (now) => {
        if (from === null) from = now;
        const t = motionOn() ? Math.min(1, (now - from) / 1500) : 1;
        node.textContent = t < 1 ? String(Math.round(target * (1 - (1 - t) ** 4))) : final;
        if (t < 1) requestAnimationFrame(step);
      };
      node.textContent = '0';
      requestAnimationFrame(step);
    });
  }

  function reveals() {
    if (!motionOn() || quiet() || !('IntersectionObserver' in window)) return;
    const below = $$('.page > :not(.columns), .columns > .panel, .columns > .stack > *')
      .filter((node) => !node.hidden && node.getBoundingClientRect().top > window.innerHeight);
    if (!below.length) return;
    const watcher = new IntersectionObserver((entries) => entries.forEach((entry) => {
      if (!entry.isIntersecting) return;
      entry.target.classList.add('in');
      watcher.unobserve(entry.target);
    }));
    below.forEach((node) => {
      node.classList.add('reveal');
      watcher.observe(node);
      node.addEventListener('focusin', () => node.classList.add('in'));
    });
  }

  /* The first rows of each table sweep in once. Later reordering is handled by Mirage.flip. */
  function rows() {
    if (!motionOn() || quiet()) return;
    $$('table tbody').forEach((body) => {
      Array.from(body.rows).filter((row) => !row.hidden).slice(0, 14).forEach((row, i) => {
        row.animate([{ opacity: 0, transform: 'translateX(-40px)' }, { opacity: 1, transform: 'none' }],
          { duration: 620, delay: 260 + i * 40, easing: 'cubic-bezier(0.18, 0.9, 0.22, 1)', fill: 'backwards' });
      });
    });
  }

  function pointer() {
    let latest = null;
    let queued = 0;
    let tilted = null;
    let pulled = null;
    const settle = () => {
      if (tilted) { tilted.style.removeProperty('--rx'); tilted.style.removeProperty('--ry'); tilted = null; }
      if (pulled) { pulled.style.translate = ''; pulled = null; }
    };
    const limit = (v, max) => Math.max(-max, Math.min(max, v));
    function apply() {
      queued = 0;
      const e = latest;
      const target = e.target instanceof Element ? e.target : null;
      if (!target || !motionOn()) { settle(); return; }
      const lit = target.closest('.stat') || target.closest('.panel');
      if (lit) {
        const r = lit.getBoundingClientRect();
        lit.style.setProperty('--mx', `${e.clientX - r.left}px`);
        lit.style.setProperty('--my', `${e.clientY - r.top}px`);
      }
      const card = target.closest('.stat');
      const button = target.closest('.btn-primary:not(:disabled)');
      if ((tilted && tilted !== card) || (pulled && pulled !== button)) settle();
      if (card && finePointer.matches) {
        const r = card.getBoundingClientRect();
        card.style.setProperty('--ry', `${limit(((e.clientX - r.left) / r.width - 0.5) * 22, 11)}deg`);
        card.style.setProperty('--rx', `${limit((0.5 - (e.clientY - r.top) / r.height) * 22, 11)}deg`);
        tilted = card;
      }
      if (button && finePointer.matches) {
        const r = button.getBoundingClientRect();
        button.style.translate = `${limit((e.clientX - r.left - r.width / 2) * 0.12, 5)}px ${limit((e.clientY - r.top - r.height / 2) * 0.2, 4)}px`;
        pulled = button;
      }
    }
    document.addEventListener('pointermove', (e) => {
      if (e.pointerType !== 'mouse') return;
      latest = e;
      if (!queued) queued = requestAnimationFrame(apply);
    }, { passive: true });
    document.documentElement.addEventListener('pointerleave', settle);
    document.addEventListener('mirage:motion', settle);

    const ripple = (node, x, y) => {
      if (!node || node.disabled || !motionOn()) return;
      const r = node.getBoundingClientRect();
      node.style.setProperty('--px', `${x === undefined ? r.width / 2 : x - r.left}px`);
      node.style.setProperty('--py', `${y === undefined ? r.height / 2 : y - r.top}px`);
      node.classList.remove('rippling');
      void node.offsetWidth;
      node.classList.add('rippling');
      clearTimeout(node.rippleTimer);
      node.rippleTimer = setTimeout(() => node.classList.remove('rippling'), 700);
    };
    const RIPPLES = '.btn, .nav-link, .tab, .step-btn';
    document.addEventListener('pointerdown', (e) => ripple(e.target.closest(RIPPLES), e.clientX, e.clientY));
    document.addEventListener('keydown', (e) => {
      if ((e.key === 'Enter' || e.key === ' ') && !e.repeat && e.target.closest) ripple(e.target.closest(RIPPLES));
    });
  }

  function tabLines() {
    $$('.tablist').forEach((list) => {
      const ink = span('tab-ink');
      ink.setAttribute('aria-hidden', 'true');
      list.appendChild(ink);
      list.classList.add('has-ink');
      const place = () => {
        const tab = $('[aria-selected="true"]', list);
        if (tab) ink.style.transform = `translateX(${tab.offsetLeft}px) scaleX(${tab.offsetWidth})`;
      };
      place();
      document.addEventListener('mirage:tab', place);
      if ('ResizeObserver' in window) new ResizeObserver(place).observe(list);
    });
  }

  /* One dot per remote session found in the latest gateway events. */
  function radar() {
    const figure = $('.radar');
    if (!figure) return;
    const dish = $('.radar-dish', figure);
    const note = $('.radar-note', figure);
    let shown = null;
    document.addEventListener('mirage:events', (e) => {
      const ids = Array.from(new Set(e.detail.map((event) => event.session_id).filter(Boolean))).slice(0, 8);
      if (ids.join() === shown) return;
      shown = ids.join();
      $$('.blip', dish).forEach((blip) => blip.remove());
      ids.forEach((id) => {
        const seed = Array.from(id).reduce((sum, c) => ((sum * 31) + c.charCodeAt(0)) >>> 0, 7);
        const angle = seed % 360;
        const reach = 16 + ((seed >>> 9) % 28);
        const blip = span('blip');
        blip.style.left = `${50 + Math.sin((angle * Math.PI) / 180) * reach}%`;
        blip.style.top = `${50 - Math.cos((angle * Math.PI) / 180) * reach}%`;
        blip.style.setProperty('--delay', `${(angle / 360) * 4 - 4}s`);
        dish.appendChild(blip);
      });
      note.textContent = ids.length
        ? `Dots: ${ids.length} remote session${ids.length === 1 ? '' : 's'} in recent events`
        : 'No remote events to plot yet';
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    dunes();
    titles();
    totals();
    rows();
    reveals();
    pointer();
    tabLines();
    radar();
    setTimeout(() => root.classList.remove('intro'), 2200);
  });
})();
