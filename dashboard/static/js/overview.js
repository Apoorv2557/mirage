/* Overview: lead-session trace and session distributions from the dashboard API. */

(() => {
  'use strict';
  const { $, api } = window.Mirage;

  function problem(box, message, retry) {
    const note = document.createElement('div');
    note.className = 'note note-bad';
    note.setAttribute('role', 'alert');
    const text = document.createElement('p');
    text.textContent = message;
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'btn';
    button.textContent = 'Try again';
    button.addEventListener('click', retry);
    note.append(text, button);
    box.replaceChildren(note);
  }

  async function loadTrace() {
    const box = $('#leadTrace');
    if (!box) return;
    const id = box.dataset.session;
    const res = await api(`/api/session/${encodeURIComponent(id)}`);
    if (!res.ok) { problem(box, `The trace did not load. ${res.message}`, loadTrace); return; }
    const steps = window.MirageTrace.stepsFromSession(res.data);
    if (!steps.length) { box.textContent = 'This session has no events yet.'; return; }
    window.MirageTrace.create(box, steps, {
      compact: true,
      onSelect: () => { location.href = `/session/${encodeURIComponent(id)}`; },
    });
  }

  function bars(box, entries, href) {
    const max = Math.max(1, ...entries.map((e) => e.count));
    const list = document.createElement('ul');
    list.className = 'bars';
    entries.forEach(({ key, label, count }) => {
      const row = document.createElement('li');
      row.className = 'bar';
      row.dataset.key = String(key).toLowerCase();
      const name = document.createElement('a');
      name.className = 'cell-link';
      name.href = href(key);
      name.textContent = label;
      const track = document.createElement('span');
      track.className = 'bar-track';
      track.setAttribute('aria-hidden', 'true');
      const fill = document.createElement('span');
      fill.className = 'bar-fill';
      fill.style.setProperty('--w', `${(count / max) * 100}%`);
      track.appendChild(fill);
      const value = document.createElement('span');
      value.className = 'bar-value';
      value.textContent = String(count);
      const unit = document.createElement('span');
      unit.className = 'sr-only';
      unit.textContent = count === 1 ? ' session' : ' sessions';
      value.appendChild(unit);
      row.append(name, track, value);
      list.appendChild(row);
    });
    box.replaceChildren(list);
  }

  const title = (s) => s.charAt(0).toUpperCase() + s.slice(1);

  let scene = null;

  async function loadDistributions() {
    const riskBox = $('#riskBars');
    const interestBox = $('#interestBars');
    const res = await api('/api/sessions');
    if (!res.ok || !res.data || !Array.isArray(res.data.sessions)) {
      if (scene) scene.fail(res.message);
      [riskBox, interestBox].forEach((box) => problem(box, `Sessions did not load. ${res.message}`, loadDistributions));
      return;
    }
    const sessions = res.data.sessions;
    if (scene) scene.setSessions(sessions);
    if (!sessions.length) {
      [riskBox, interestBox].forEach((box) => {
        const p = document.createElement('p');
        p.className = 'muted small';
        p.textContent = 'Nothing to compare until a session is recorded.';
        box.replaceChildren(p);
      });
      return;
    }
    const tally = (field, fallback) => sessions.reduce((map, s) => {
      const key = String(s[field] || fallback).toLowerCase();
      map.set(key, (map.get(key) || 0) + 1);
      return map;
    }, new Map());

    const levels = tally('risk_level', 'low');
    bars(riskBox, ['critical', 'high', 'medium', 'low'].map((key) => ({ key, label: title(key), count: levels.get(key) || 0 })),
      (key) => `/sessions?risk=${key}`);

    const interests = Array.from(tally('primary_interest', 'none'))
      .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
      .map(([key, count]) => ({ key, label: title(key), count }));
    bars(interestBox, interests, (key) => `/sessions?interest=${encodeURIComponent(key)}`);
  }

  document.addEventListener('DOMContentLoaded', () => {
    const hero = $('.hero');
    if (hero && window.MirageScene) scene = window.MirageScene.mount(hero);
    loadTrace();
    loadDistributions();
  });
})();
