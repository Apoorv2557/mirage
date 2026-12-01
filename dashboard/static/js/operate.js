/* Operate: gateway controls, simulation and experiment forms, background runs, remote events. */

(() => {
  'use strict';
  const { $, $$, api, busy, toast, flash, store, holdRefresh, validator, rules } = window.Mirage;

  const readJson = (id, fallback) => {
    try { return JSON.parse(document.getElementById(id).textContent); } catch (_) { return fallback; }
  };
  const el = (tag, props = {}, ...children) => {
    const node = document.createElement(tag);
    Object.entries(props).forEach(([key, value]) => {
      if (value === undefined || value === null) return;
      if (key === 'text') node.textContent = value;
      else node.setAttribute(key, value);
    });
    node.append(...children.filter(Boolean));
    return node;
  };
  const human = (value) => { const s = String(value || '').replace(/_/g, ' '); return s.charAt(0).toUpperCase() + s.slice(1); };
  const clock = (iso) => (iso ? `${iso.slice(0, 10)} ${iso.slice(11, 19)}` : '');
  const show = (node, text) => { node.textContent = text; node.hidden = !text; };
  const forever = () => new Promise(() => {});

  /* ---------- gateway ---------- */
  function initGateway() {
    const problem = $('#gatewayError');
    const { port } = readJson('operateData', { port: 2222 });
    const wanted = {
      start: { running: true, done: `Gateway started on port ${port}.`, failed: 'The gateway did not start.' },
      stop: { running: false, done: 'Gateway stopped.', failed: 'The gateway is still running.' },
      restart: { running: true, done: `Gateway restarted on port ${port}.`, failed: 'The gateway did not come back after restarting.' },
    };
    $$('[data-gateway]').forEach((button) => button.addEventListener('click', () => {
      const action = button.dataset.gateway;
      const plan = wanted[action];
      show(problem, '');
      busy(button, button.dataset.busy, async () => {
        const res = await api(`/api/gateway/${action}`, { method: 'POST' });
        if (res.data && res.data.running === plan.running) {
          flash(plan.done);
          location.reload();
          await forever();
        }
        const detail = (res.payload && res.payload.error) || (res.ok ? '' : res.message);
        const dialog = button.closest('dialog');
        if (dialog) dialog.close();
        show(problem, `${plan.failed}${detail ? `\n${String(detail).trim()}` : ''}`);
        problem.scrollIntoView({ block: 'nearest' });
      });
    }));
  }

  /* ---------- forms ---------- */
  function snapshot(form) {
    const values = {};
    Array.from(form.elements).forEach((input) => {
      if (!input.name || input.name === 'session_id' || input.name === 'exp_id') return;
      if (input.type === 'checkbox') { values[input.name] = values[input.name] || []; if (input.checked) values[input.name].push(input.value); }
      else values[input.name] = input.value;
    });
    return values;
  }

  function remember(form, onChange) {
    const key = `mirage_${form.id}`;
    try {
      const saved = JSON.parse(store.get(key) || 'null');
      if (saved) {
        Array.from(form.elements).forEach((input) => {
          if (!(input.name in saved)) return;
          if (input.type === 'checkbox') input.checked = saved[input.name].includes(input.value);
          else if (input.tagName !== 'SELECT' || Array.from(input.options).some((o) => o.value === saved[input.name])) input.value = saved[input.name];
        });
      }
    } catch (_) {}
    const save = () => { store.set(key, JSON.stringify(snapshot(form))); onChange(); };
    form.addEventListener('input', save);
    form.addEventListener('change', save);
    $(`[data-reset-form="${form.id}"]`).addEventListener('click', () => {
      form.reset();
      store.remove(key);
      $$('[aria-invalid="true"]', form).forEach((n) => n.setAttribute('aria-invalid', 'false'));
      $$('.field-error, .note-bad', form).forEach((n) => { n.hidden = true; });
      onChange();
      toast('Default values restored.', 'info');
    });
    onChange();
  }

  function stamp() {
    return new Date().toISOString().replace(/\D/g, '').slice(0, 14);
  }

  function initSimulation(jobs) {
    const form = $('#simForm');
    const problem = $('#simError');
    const check = validator(form, {
      session_id: rules.id(),
      seed: rules.whole(1, 2147483647),
      steps: rules.whole(1, 100),
      delay: rules.whole(0, 60),
    });
    remember(form, () => {});
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      show(problem, '');
      if (!check.validate()) return;
      const f = form.elements;
      const body = {
        persona: f.persona.value,
        arm: f.arm.value,
        session_id: f.session_id.value.trim() || `s-web-${stamp()}`,
        seed: Number(f.seed.value),
        steps: Number(f.steps.value),
        delay: Number(f.delay.value),
      };
      busy($('button[type="submit"]', form), 'Starting simulation', async () => {
        const res = await api('/api/simulate', { method: 'POST', body });
        if (!res.ok) { show(problem, `The simulation did not start. ${res.message}`); return; }
        toast(`Simulation started on session ${body.session_id}.`);
        f.session_id.value = '';
        await jobs.load();
      });
    });
  }

  function initExperiment(jobs) {
    const form = $('#expForm');
    const problem = $('#expError');
    const seedList = (value) => value.split(',').map((s) => s.trim()).filter(Boolean);
    const check = validator(form, {
      exp_id: rules.id({ required: true }),
      seeds: (value) => {
        const list = seedList(value);
        const good = list.length && list.every((s) => /^\d+$/.test(s) && Number(s) >= 1 && Number(s) <= 2147483647);
        return good ? '' : 'Enter whole numbers from 1 to 2147483647, separated by commas.';
      },
      repetitions: rules.whole(1, 10),
      steps: rules.whole(1, 50),
      delay: rules.whole(0, 60),
    });
    const picked = (name) => $$(`input[name="${name}"]:checked`, form).map((n) => n.value);

    function groupCheck(name, id, message) {
      const ok = picked(name).length > 0;
      const box = $(`#${id}`);
      show(box, ok ? '' : message);
      return ok;
    }

    function count() {
      const reps = Number(form.elements.repetitions.value);
      const total = picked('arms').length * picked('personas').length * seedList(form.elements.seeds.value).length
        * (Number.isInteger(reps) && reps > 0 ? reps : 0);
      $('#expCount').textContent = total
        ? `This starts ${total} ${total === 1 ? 'run' : 'runs'}.${total > 20 ? ' Large experiments can take several minutes.' : ''}`
        : 'Choose at least one arm, persona and seed.';
      if (picked('arms').length) $('#expArms-error').hidden = true;
      if (picked('personas').length) $('#expPersonas-error').hidden = true;
    }

    remember(form, count);
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      show(problem, '');
      const fieldsOk = check.validate();
      const armsOk = groupCheck('arms', 'expArms-error', 'Choose at least one arm.');
      const personasOk = groupCheck('personas', 'expPersonas-error', 'Choose at least one persona.');
      if (!fieldsOk) return;
      if (!armsOk) { $('input[name="arms"]', form).focus(); return; }
      if (!personasOk) { $('input[name="personas"]', form).focus(); return; }
      const f = form.elements;
      const body = {
        exp_id: f.exp_id.value.trim(),
        arms: picked('arms'),
        personas: picked('personas'),
        seeds: seedList(f.seeds.value).map(Number),
        repetitions: Number(f.repetitions.value),
        steps: Number(f.steps.value),
        delay: Number(f.delay.value),
      };
      busy($('button[type="submit"]', form), 'Starting experiment', async () => {
        const res = await api('/api/experiment/launch', { method: 'POST', body });
        if (!res.ok) { show(problem, `The experiment did not start. ${res.message}`); return; }
        toast(`Experiment ${body.exp_id} started.`);
        f.exp_id.value = '';
        await jobs.load();
      });
    });
  }

  /* ---------- background runs ---------- */
  function initJobs() {
    const list = $('#jobsList');
    const empty = $('#jobsEmpty');
    const problem = $('#jobsProblem');
    const open = new Set();
    const seen = new Map();
    let current = readJson('jobsData', []);
    let signature = '';
    let timer = null;

    const STATUS = { queued: ['mark-off', 'Waiting to start'], running: ['mark-live', 'Running'], completed: ['mark-ok', 'Finished'], failed: ['mark-bad', 'Failed'] };
    const active = (j) => j.status === 'queued' || j.status === 'running';

    function row(job) {
      const sim = job.type === 'simulation';
      const [cls, label] = STATUS[job.status] || ['mark-off', human(job.status)];
      const name = `${sim ? 'Simulation' : 'Experiment'} ${job.target_id}`;
      const facts = [];
      if (sim) facts.push(`${human(job.persona)}, ${job.arm}, seed ${job.seed}, ${job.steps} steps`);
      else facts.push(`${(job.arms || []).join(', ')}; ${(job.personas || []).map(human).join(', ')}`);
      if (job.completed_at && job.started_at) {
        const seconds = Math.max(0, Math.round((Date.parse(job.completed_at) - Date.parse(job.started_at)) / 1000));
        facts.push(`Took ${seconds} ${seconds === 1 ? 'second' : 'seconds'}`);
      } else if (job.started_at) facts.push(`Started ${clock(job.started_at)} UTC`);

      const head = el('div', { class: 'row row-between' },
        el('strong', { class: 'break', text: name }),
        el('span', { class: `mark ${cls}`, text: label }));
      const item = el('li', {}, head, ...facts.map((t) => el('span', { class: 'secondary', text: t })));
      if (job.error) item.append(el('p', { class: 'note note-bad', text: job.error }));

      const links = el('div', { class: 'actions' });
      if (sim) links.append(el('a', { class: 'btn', href: `/session/${encodeURIComponent(job.target_id)}`, 'data-focus': `${job.job_id}:link`, text: 'View session' }));
      else if (job.status === 'completed') links.append(el('a', { class: 'btn', href: `/experiment/${encodeURIComponent(job.target_id)}`, 'data-focus': `${job.job_id}:link`, text: 'View results' }));
      if (links.children.length) item.append(links);

      if (job.logs && job.logs.length) {
        const summary = el('summary', { class: 'btn btn-quiet', 'data-focus': `${job.job_id}:log`, text: 'Show or hide output' });
        const log = el('details', { class: 'log' }, summary, el('pre', { tabindex: '0', 'aria-label': `Output of ${name}`, text: job.logs.join('\n') }));
        log.open = open.has(job.job_id);
        log.addEventListener('toggle', () => { if (log.open) open.add(job.job_id); else open.delete(job.job_id); });
        item.append(log);
      }
      return item;
    }

    function render() {
      const next = JSON.stringify(current.map((j) => [j.job_id, j.status, j.started_at, (j.logs || []).length]));
      if (next === signature) return;
      signature = next;
      const focused = document.activeElement && document.activeElement.dataset ? document.activeElement.dataset.focus : null;
      list.replaceChildren(...current.slice(0, 10).map(row));
      empty.hidden = current.length > 0;
      list.hidden = current.length === 0;
      if (focused) { const again = list.querySelector(`[data-focus="${CSS.escape(focused)}"]`); if (again) again.focus({ preventScroll: true }); }
    }

    function announce() {
      current.forEach((job) => {
        const before = seen.get(job.job_id);
        if (before && before !== job.status && !active(job)) {
          const what = `${job.type === 'simulation' ? 'Simulation' : 'Experiment'} ${job.target_id}`;
          if (job.status === 'completed') toast(`${what} finished.`);
          else toast(`${what} failed. ${job.error || ''}`.trim(), 'error');
        }
        seen.set(job.job_id, job.status);
      });
    }

    function schedule() {
      clearTimeout(timer);
      if (current.some(active)) timer = setTimeout(load, 2000);
    }

    async function load() {
      const res = await api('/api/jobs');
      if (res.ok && res.data && Array.isArray(res.data.jobs)) {
        show(problem, '');
        current = res.data.jobs;
        announce();
        render();
        schedule();
        return true;
      }
      show(problem, `The list of runs could not be updated. ${res.message}`);
      clearTimeout(timer);
      if (current.some(active)) timer = setTimeout(load, 5000);
      return false;
    }

    announce();
    render();
    schedule();
    $('#jobsRefresh').addEventListener('click', (e) => busy(e.currentTarget, 'Refreshing', async () => {
      if (await load()) toast('List of runs updated.', 'info');
    }));
    /* A reload would only repeat what polling already does, so hold it while output is open. */
    holdRefresh(() => open.size > 0);
    return { load };
  }

  /* ---------- remote events ---------- */
  function initEvents() {
    const body = $('#eventsBody');
    const region = $('#eventsRegion');
    const empty = $('#eventsEmpty');
    const problem = $('#eventsProblem');
    const { running } = readJson('operateData', { running: false });
    const NAMES = {
      remote_connect: 'Connected', remote_disconnect: 'Disconnected', auth_success: 'Sign-in succeeded', auth_failure: 'Sign-in failed',
      command_exec: 'Command', file_access: 'File read', dir_access: 'Folder opened', canary_seen: 'Canary seen',
      credential_discovered: 'Credential found', session_start: 'Session started', session_end: 'Session ended',
    };
    let signature = '';
    let timer = null;

    const cell = (label, child, wide) => el('td', { role: 'cell', 'data-label': label, class: wide ? 'cell-wide' : null }, child);

    function row(ev) {
      const kind = (ev.detail && ev.detail.gateway_event) || ev.event_type || ev.type;
      const what = ev.command || ev.resource || '';
      const name = el('span', { text: NAMES[kind] || human(kind) });
      const eventCell = el('div', { class: 'stack-tight' }, name, ev.canary_id ? el('span', { class: 'mark mark-canary', text: 'Canary token' }) : null);
      const session = ev.session_id
        ? el('a', { class: 'cell-link', href: `/session/${encodeURIComponent(ev.session_id)}`, text: ev.session_id })
        : el('span', { class: 'muted', text: 'Not recorded' });
      return el('tr', { role: 'row' },
        cell('Time (UTC)', el('time', { class: 'num', datetime: ev.timestamp, text: clock(ev.timestamp) })),
        cell('Session', session),
        cell('Event', eventCell),
        cell('Command or file', what ? el('code', { text: what }) : el('span', { class: 'muted', text: 'No command or file' }), true),
        cell('From', el('span', { class: 'num', text: ev.remote_address || (ev.detail && ev.detail.remote_ip) || 'Not recorded' })));
    }

    function message(title, text) {
      region.hidden = true;
      empty.hidden = false;
      $('#eventsEmptyTitle').textContent = title;
      $('#eventsEmptyText').textContent = text;
    }

    async function load() {
      clearTimeout(timer);
      const res = await api('/api/gateway/events?limit=25');
      const ok = res.ok && res.data && Array.isArray(res.data.events);
      if (!ok) {
        show(problem, `Remote events could not be loaded. ${res.message} Use Refresh events to try again.`);
        if (!signature) message('Remote events are unavailable', 'The list appears once the dashboard answers.');
      } else {
        show(problem, '');
        const events = res.data.events;
        document.dispatchEvent(new CustomEvent('mirage:events', { detail: events }));
        const next = JSON.stringify(events.map((e) => [e.session_id, e.event_id, e.timestamp]));
        if (!events.length) {
          signature = '';
          message('No remote events yet', running ? 'Connect with the SSH command above. Actions appear here within a few seconds.' : 'Start the gateway, then connect with the SSH command above.');
        } else if (next !== signature && !body.contains(document.activeElement)) {
          signature = next;
          body.replaceChildren(...events.map(row));
          region.hidden = false;
          empty.hidden = true;
        }
      }
      if (running) timer = setTimeout(() => { if (document.hidden) { timer = setTimeout(load, 5000); } else load(); }, 5000);
      return ok;
    }

    if (running) $('#eventsNote').textContent = 'The latest 25 actions recorded by the gateway. Updates every 5 seconds.';
    $('#eventsRefresh').addEventListener('click', (e) => busy(e.currentTarget, 'Refreshing', async () => {
      if (await load()) toast('Remote events updated.', 'info');
    }));
    load();
  }

  document.addEventListener('DOMContentLoaded', () => {
    initGateway();
    const jobs = initJobs();
    initSimulation(jobs);
    initExperiment(jobs);
    initEvents();
  });
})();
