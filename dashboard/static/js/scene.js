/* The Overview "mirage": a perspective desert drawn on a 2D canvas, with no library.
   Every pillar is a recorded session. Height is its risk score, colour its risk level,
   and a diamond marks a canary sighting. The same sessions are listed as links under
   the scene, so nothing here depends on seeing or pointing at the canvas. */

window.MirageScene = (() => {
  'use strict';

  const TAU = Math.PI * 2;
  const CAM_Y = 3.2;
  const NEAR = 10;
  const FAR = 14.5;
  const STILL_TIME = 7.3; /* the composed frame shown when motion is off */

  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
  const easeOut = (t) => 1 - (1 - t) ** 3;
  const mix = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
  const rgb = (c, a = 1) => `rgba(${c[0] | 0}, ${c[1] | 0}, ${c[2] | 0}, ${a})`;
  const hash = (n) => { const s = Math.sin(n * 127.1 + 311.7) * 43758.5453; return s - Math.floor(s); };
  const title = (s) => String(s || '').charAt(0).toUpperCase() + String(s || '').slice(1);

  function mount(hero) {
    const box = hero.querySelector('.hero-canvas-box');
    const canvas = hero.querySelector('canvas');
    const stage = hero.querySelector('.hero-stage');
    const tip = hero.querySelector('.hero-tip');
    const list = hero.querySelector('.hero-sessions');
    const key = hero.querySelector('.hero-key');
    const ctx = canvas && canvas.getContext('2d');
    if (!ctx) { hero.classList.add('hero-flat'); return { setSessions() {} }; }

    let W = 0; let H = 0; let view = null;
    let colours = null;
    let all = [];
    let pillars = [];
    let loaded = false;
    let active = -1;          /* highlighted pillar */
    let pinned = false;       /* highlighted by touch, stays until another tap */
    let visible = true;
    let frame = 0;
    let clock = 0;
    let last = 0;
    let introAt = null;
    let twang = 0;
    let listKey = '';
    const pointer = { x: 0, y: 0, inside: false };
    const cam = { x: 0, tx: 0, yaw: 0, drag: 0, dragging: false, startX: 0, startDrag: 0, moved: 0 };

    const moving = () => document.documentElement.classList.contains('motion');

    /* ---------- colours come from CSS so both themes stay in one place ---------- */
    function readColours() {
      const probe = document.createElement('span');
      probe.hidden = true;
      hero.appendChild(probe);
      const read = (name) => {
        probe.style.color = `var(${name})`;
        const parts = getComputedStyle(probe).color.match(/[\d.]+/g) || [0, 0, 0];
        return parts.slice(0, 3).map(Number);
      };
      colours = {
        skyTop: read('--scene-sky-top'), skyLow: read('--scene-sky-low'), sun: read('--scene-sun'),
        sunLow: read('--scene-sun-low'), range: read('--scene-range'), near: read('--scene-ground-near'),
        far: read('--scene-ground-far'), line: read('--scene-line'), wire: read('--scene-wire'),
        low: read('--ok'), medium: read('--warn'), high: read('--mark-2'), critical: read('--crit'),
      };
      probe.remove();
      colours.night = colours.skyTop[0] + colours.skyTop[1] + colours.skyTop[2] < 300;
    }

    /* ---------- layout ---------- */
    function resize() {
      /* Layout sizes, because the entrance animation scales the hero while it is measured. */
      W = Math.max(1, hero.clientWidth);
      H = Math.max(1, hero.clientHeight);
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round(W * dpr);
      canvas.height = Math.round(H * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      const top = stage.offsetTop;
      const tallStage = stage.offsetHeight;
      const horizon = top + tallStage * 0.16;
      const base = top + tallStage - 36;
      const f = ((base - horizon) * NEAR) / CAM_Y;
      view = { horizon, base, f, cx: stage.offsetLeft + stage.offsetWidth / 2, width: stage.offsetWidth, top, height: tallStage };
      layout();
      draw();
    }

    function layout() {
      if (!view) return;
      const narrow = view.width < 560;
      const limit = narrow ? 8 : 16;
      const chosen = all.slice(0, limit);
      const n = chosen.length;
      const rows = n > (narrow ? 4 : 8) ? 2 : 1;
      const front = Math.ceil(n / rows);
      const half = ((view.width / 2) * NEAR) / view.f;
      const tallest = (view.height * 0.66 * NEAR) / view.f;
      pillars = chosen.map((s, i) => {
        const row = i < front ? 0 : 1;
        const count = row === 0 ? front : n - front;
        const k = row === 0 ? i : i - front;
        /* Newest in the middle, then alternately left and right. */
        const slot = (k % 2 ? -1 : 1) * Math.ceil(k / 2) + (count % 2 ? 0 : 0.5);
        const gap = Math.min((half * 1.72) / Math.max(1, count - 1), half * 0.34);
        const z = row === 0 ? NEAR + (Math.abs(slot) % 2) * 0.7 : FAR;
        const x = slot * gap * (row === 0 ? 1 : 1.16) + (row === 1 ? gap * 0.45 : 0);
        const score = clamp(Number(s.risk_score) || 0, 0, 100);
        const w = clamp(gap * 0.4, (14 * NEAR) / view.f, (40 * NEAR) / view.f);
        return {
          s, x, z, w,
          h: tallest * (0.14 + 0.86 * (score / 100)),
          level: ['low', 'medium', 'high', 'critical'].includes(s.risk_level) ? s.risk_level : 'low',
          canary: Number(s.canary_hits) > 0,
          delay: i * 0.09,
          box: null,
        };
      });
      if (active >= pillars.length) setActive(-1);
    }

    /* ---------- projection ---------- */
    function project(x, y, z) {
      const s = view.f / Math.max(0.5, z);
      return [view.cx + (x - cam.x) * s, view.horizon + (CAM_Y - y) * s, s];
    }
    function turn(x, z) {
      const pivot = (NEAR + FAR) / 2;
      const c = Math.cos(cam.yaw); const n = Math.sin(cam.yaw);
      return [x * c - (z - pivot) * n, x * n + (z - pivot) * c + pivot];
    }
    function path(points) {
      ctx.beginPath();
      points.forEach((p, i) => (i ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])));
      ctx.closePath();
    }

    /* ---------- sky ---------- */
    function sky(t) {
      const g = ctx.createLinearGradient(0, 0, 0, view.horizon + 20);
      g.addColorStop(0, rgb(colours.skyTop));
      g.addColorStop(1, rgb(colours.skyLow));
      ctx.fillStyle = g;
      ctx.fillRect(0, 0, W, H);

      if (colours.night) {
        for (let i = 0; i < 90; i += 1) {
          const x = (hash(i) * W + t * (1 + hash(i + 3) * 2)) % W;
          const y = hash(i + 91) * view.horizon * 0.96;
          const a = 0.22 + 0.4 * hash(i + 7) + 0.14 * Math.sin(t * 0.9 + i);
          ctx.fillStyle = rgb(colours.line, clamp(a, 0, 0.8));
          ctx.fillRect(x, y, hash(i + 13) > 0.86 ? 2 : 1, hash(i + 13) > 0.86 ? 2 : 1);
        }
      }

      /* Sun or moon, sinking into the horizon and broken into wavering bands. */
      const r = clamp(W * 0.085, 44, 108);
      const sx = view.cx + view.width * 0.34 - cam.x * 6;
      const sy = view.horizon - r * 0.42;
      const glow = ctx.createRadialGradient(sx, sy, r * 0.6, sx, sy, r * 3.2);
      glow.addColorStop(0, rgb(colours.sun, colours.night ? 0.16 : 0.42));
      glow.addColorStop(1, rgb(colours.sun, 0));
      ctx.fillStyle = glow;
      ctx.fillRect(sx - r * 3.2, sy - r * 3.2, r * 6.4, r * 6.4);
      const disc = ctx.createLinearGradient(0, sy - r, 0, sy + r);
      disc.addColorStop(0, rgb(colours.sun));
      disc.addColorStop(1, rgb(colours.sunLow));
      ctx.fillStyle = disc;
      /* The top is a clean arc; below it the disc breaks into bands that waver like heat haze. */
      const split = -0.1;
      ctx.beginPath();
      ctx.arc(sx, sy, r, Math.PI - Math.asin(split), Math.PI * 2 + Math.asin(split));
      ctx.closePath();
      ctx.fill();
      const bands = 16;
      const tall = (r * (1 - split)) / bands;
      for (let i = 0; i < bands; i += 1) {
        const y0 = split * r + i * tall;
        const mid = y0 + tall / 2;
        const chord = Math.sqrt(Math.max(0, r * r - mid * mid));
        const low = smooth(split, 1, mid / r);
        const shift = Math.sin(t * 1.3 + i * 0.8) * low * 9;
        ctx.fillRect(sx - chord + shift, sy + y0 - 0.3, chord * 2, tall * (1 - low * 0.55) + 0.6);
      }

      /* Two far mountain ranges. */
      [[0.55, 46, 0.35], [1, 26, 0.7]].forEach(([depth, tall, alpha], layer) => {
        ctx.beginPath();
        ctx.moveTo(0, view.horizon + 2);
        for (let x = 0; x <= W + 12; x += 12) {
          const u = (x + cam.x * 14 * depth) * 0.006 + layer * 9;
          const y = Math.abs(Math.sin(u) * 0.6 + Math.sin(u * 2.7 + 1) * 0.28 + Math.sin(u * 6.1) * 0.08);
          ctx.lineTo(x, view.horizon - y * tall);
        }
        ctx.lineTo(W, view.horizon + 2);
        ctx.closePath();
        ctx.fillStyle = rgb(mix(colours.skyLow, colours.range, alpha));
        ctx.fill();
      });
    }

    /* ---------- dunes, scrolling slowly toward the viewer ---------- */
    function height(x, wz) {
      const open = smooth(4.5, 11, Math.abs(x));
      const wave = Math.sin(x * 0.33 + wz * 0.21) * 0.62
        + Math.sin(x * 0.13 - wz * 0.34 + 2) * 0.86
        + Math.sin(wz * 0.55 + x * 0.78) * 0.16;
      return wave * (0.07 + open * 0.95);
    }

    function dunes(t) {
      ctx.fillStyle = rgb(colours.far);
      ctx.fillRect(0, view.horizon, W, H - view.horizon);
      const spacing = 1.15;
      const travel = t * 0.75;
      const offset = travel % spacing;
      const step = W < 600 ? 9 : 12;
      for (let i = 34; i >= 0; i -= 1) {
        const z = 4.2 + i * spacing - offset;
        if (z < 3.4) continue;
        const wz = z + travel;
        const depth = clamp((z - 5) / 34, 0, 1);
        ctx.beginPath();
        let started = false;
        for (let sx = -step; sx <= W + step * 2; sx += step) {
          const x = cam.x + ((sx - view.cx) * z) / view.f;
          const y = view.horizon + (view.f * (CAM_Y - height(x, wz))) / z;
          if (started) ctx.lineTo(sx, y); else { ctx.moveTo(sx, y); started = true; }
        }
        ctx.strokeStyle = rgb(colours.line, 0.04 + (1 - depth) * 0.3);
        ctx.lineWidth = 0.6 + (1 - depth) * 1.1;
        ctx.stroke();
        ctx.lineTo(W + step, H + 40);
        ctx.lineTo(-step, H + 40);
        ctx.closePath();
        ctx.fillStyle = rgb(mix(colours.near, colours.far, Math.sqrt(depth)), 0.8);
        ctx.fill();
      }
      /* Heat haze resting on the horizon. */
      for (let k = 0; k < 4; k += 1) {
        ctx.beginPath();
        for (let x = 0; x <= W; x += 14) {
          const y = view.horizon + k * 4 + Math.sin(x * 0.028 + t * (1.1 + k * 0.25) + k) * (1.4 + k * 0.5);
          if (x) ctx.lineTo(x, y); else ctx.moveTo(x, y);
        }
        ctx.strokeStyle = rgb(colours.skyLow, 0.55 - k * 0.1);
        ctx.lineWidth = 1.5;
        ctx.stroke();
      }
    }

    /* ---------- pillars ---------- */
    function pillar(p, i, t, rise) {
      const h = p.h * rise;
      const half = p.w / 2;
      const [px, pz] = turn(p.x, p.z);
      const c = Math.cos(cam.yaw + 0.42); const n = Math.sin(cam.yaw + 0.42);
      const corner = (dx, dz, y) => project(px + dx * c - dz * n, y, pz + dx * n + dz * c);
      const lift = active === i ? 0.16 : 0;
      const bottom = [[-half, -half], [half, -half], [half, half], [-half, half]].map(([dx, dz]) => corner(dx, dz, lift));
      const top = [[-half, -half], [half, -half], [half, half], [-half, half]].map(([dx, dz]) => corner(dx * 0.72, dz * 0.72, h + lift));
      const base = colours[p.level];
      const dim = active >= 0 && active !== i ? 0.45 : 1;
      const centre = project(px, 0, pz);

      /* Wavering reflection: the mirage itself. */
      const tall = centre[1] - project(px, h, pz)[1];
      const slices = 12;
      for (let k = 0; k < slices; k += 1) {
        const y = centre[1] + 3 + (k * tall * 0.55) / slices;
        const wide = p.w * centre[2] * (1 - k / (slices * 2.4));
        const sway = Math.sin(t * 2.1 + k * 0.85 + i) * (0.5 + k * 0.55);
        ctx.fillStyle = rgb(base, (0.3 - (k / slices) * 0.27) * dim);
        ctx.fillRect(centre[0] - wide / 2 + sway, y, wide, Math.max(1.5, (tall * 0.55) / slices - 1.5));
      }

      /* Ground ring. */
      const ring = (radius, alpha, colour) => {
        ctx.beginPath();
        ctx.ellipse(centre[0], centre[1], radius * centre[2], radius * centre[2] * 0.26, 0, 0, TAU);
        ctx.strokeStyle = rgb(colour, alpha);
        ctx.lineWidth = 1.5;
        ctx.stroke();
      };
      ring(p.w * 0.95, 0.5 * dim, base);
      if (p.canary && rise >= 1) {
        const phase = (t * 0.42 + hash(i)) % 1;
        ring(p.w * (0.95 + phase * 2.2), (1 - phase) * 0.55 * dim, colours.critical);
      }

      if (active === i) {
        const peak = project(px, h + lift, pz);
        const beam = ctx.createLinearGradient(0, peak[1], 0, 0);
        beam.addColorStop(0, rgb(base, 0.45));
        beam.addColorStop(1, rgb(base, 0));
        ctx.fillStyle = beam;
        const bw = p.w * peak[2] * 0.6;
        ctx.fillRect(peak[0] - bw / 2, 0, bw, peak[1]);
        ring(p.w * 1.5 + Math.sin(t * 3) * p.w * 0.12, 0.9, base);
      }

      const dark = mix(base, [0, 0, 0], 0.38);
      const faces = [0, 1, 2, 3].map((s) => {
        const e = (s + 1) % 4;
        const quad = [bottom[s], bottom[e], top[e], top[s]];
        const area = quad.reduce((sum, a, j) => { const b = quad[(j + 1) % 4]; return sum + a[0] * b[1] - b[0] * a[1]; }, 0);
        return { quad, s, area };
      }).filter((face) => face.area < 0);

      ctx.save();
      ctx.globalAlpha = dim;
      if (active === i) { ctx.shadowColor = rgb(base, 0.85); ctx.shadowBlur = 26; }
      faces.forEach((face) => {
        const tone = face.s === 0 ? base : mix(base, [0, 0, 0], 0.2 + 0.08 * face.s);
        const y0 = Math.max(face.quad[0][1], face.quad[1][1]);
        const y1 = Math.min(face.quad[2][1], face.quad[3][1]);
        const g = ctx.createLinearGradient(0, y0, 0, y1 - 0.5);
        g.addColorStop(0, rgb(mix(tone, dark, 0.7)));
        g.addColorStop(1, rgb(mix(tone, [255, 250, 232], 0.14)));
        path(face.quad);
        ctx.fillStyle = g;
        ctx.fill();
        ctx.shadowBlur = 0;
        ctx.strokeStyle = rgb(mix(base, [255, 250, 232], 0.45), 0.55);
        ctx.lineWidth = 1;
        ctx.stroke();
      });
      path(top);
      ctx.fillStyle = rgb(mix(base, [255, 250, 232], 0.42));
      ctx.fill();

      /* Light climbing the front edge. */
      if (rise >= 1) {
        const u = (t * 0.28 + hash(i + 5)) % 1;
        const front = bottom.reduce((best, v, j) => (v[1] > bottom[best][1] ? j : best), 0);
        const a = bottom[front]; const b = top[front];
        const x = a[0] + (b[0] - a[0]) * u; const y = a[1] + (b[1] - a[1]) * u;
        ctx.beginPath();
        ctx.arc(x, y, 2.2, 0, TAU);
        ctx.fillStyle = rgb([255, 250, 232], Math.sin(u * Math.PI) * 0.9);
        ctx.fill();
      }
      ctx.restore();

      const crown = project(px, h + lift, pz);
      if (p.canary && rise >= 1) {
        const y = crown[1] - 16 + Math.sin(t * 1.8 + i) * 3;
        const d = 7;
        const squash = 0.35 + 0.65 * Math.abs(Math.cos(t * 1.1 + i));
        path([[crown[0], y - d], [crown[0] + d * squash, y], [crown[0], y + d], [crown[0] - d * squash, y]]);
        ctx.fillStyle = rgb(colours.critical, dim);
        ctx.fill();
        ctx.strokeStyle = rgb(colours.skyTop, 0.9 * dim);
        ctx.lineWidth = 1.5;
        ctx.stroke();
      }

      const xs = [...bottom, ...top].map((v) => v[0]);
      const ys = [...bottom, ...top].map((v) => v[1]);
      p.box = { x0: Math.min(...xs) - 6, x1: Math.max(...xs) + 6, y0: Math.min(...ys) - (p.canary ? 26 : 6), y1: Math.max(...ys) + 8, z: pz, crown };
    }

    /* ---------- tripwire and dust ---------- */
    function wire(t) {
      const y = view.base + 20;
      const x0 = view.cx - view.width / 2 + 14;
      const x1 = view.cx + view.width / 2 - 14;
      const shake = twang * Math.sin(t * 38) * 9;
      const points = [];
      for (let i = 0; i <= 60; i += 1) {
        const u = i / 60;
        const sag = Math.sin(u * Math.PI);
        points.push([x0 + (x1 - x0) * u, y + sag * (5 + Math.sin(t * 0.9 + u * 5) * 1.2) + sag * shake * Math.sin(u * Math.PI * 3)]);
      }
      ctx.beginPath();
      points.forEach((p, i) => (i ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])));
      ctx.strokeStyle = rgb(colours.wire, 0.9);
      ctx.lineWidth = 1.5;
      ctx.stroke();
      [points[0], points[60]].forEach((p) => {
        ctx.fillStyle = rgb(colours.wire);
        ctx.fillRect(p[0] - 2, p[1] - 12, 4, 16);
      });
      const head = (t * 0.17) % 1;
      for (let k = 0; k < 14; k += 1) {
        const at = Math.round((head - k * 0.008) * 60);
        if (at < 0) continue;
        ctx.beginPath();
        ctx.arc(points[at][0], points[at][1], 3.4 - k * 0.2, 0, TAU);
        ctx.fillStyle = rgb(colours.wire, 0.85 - k * 0.058);
        ctx.fill();
      }
    }

    function dust(t) {
      for (let i = 0; i < 46; i += 1) {
        const speed = 7 + hash(i + 2) * 22;
        const x = ((hash(i + 31) * (W + 80) + t * speed) % (W + 80)) - 40;
        const y = view.horizon - 40 + hash(i + 57) * (H - view.horizon + 30) + Math.sin(t * 0.6 + i) * 7;
        ctx.fillStyle = rgb(colours.line, 0.1 + hash(i + 71) * 0.26);
        ctx.beginPath();
        ctx.arc(x, y, 0.7 + hash(i + 83) * 1.4, 0, TAU);
        ctx.fill();
      }
    }

    /* ---------- frame ---------- */
    function draw() {
      if (!view || !colours) return;
      const t = moving() ? clock : STILL_TIME;
      sky(t);
      dunes(t);
      if (!pillars.length && loaded) {
        const a = project(-0.45, 0, NEAR); const b = project(0.45, 2.1, NEAR);
        ctx.setLineDash([5, 5]);
        ctx.strokeStyle = rgb(colours.line, 0.75);
        ctx.strokeRect(a[0], b[1], b[0] - a[0], a[1] - b[1]);
        ctx.setLineDash([]);
      }
      pillars
        .map((p, i) => ({ p, i, z: turn(p.x, p.z)[1] }))
        .sort((a, b) => b.z - a.z)
        .forEach(({ p, i }) => {
          const age = introAt === null ? 0 : clock - introAt - p.delay;
          const rise = !moving() ? 1 : easeOut(clamp(age / 1.5, 0, 1));
          pillar(p, i, t, rise);
        });
      wire(t);
      dust(t);
      placeTip();
    }

    function tick(now) {
      frame = 0;
      const dt = last ? Math.min(0.05, (now - last) / 1000) : 0.016;
      last = now;
      clock += dt;
      const sway = Math.sin(clock * 0.17) * 0.09;
      /* Hold the camera while the mouse rests on a pillar, so the target does not drift away. */
      const hold = !cam.dragging && stage.classList.contains('is-over');
      if (!hold) {
        cam.tx = pointer.inside ? ((pointer.x / W) - 0.5) * 0.9 : Math.sin(clock * 0.11) * 0.3;
        cam.x += (cam.tx - cam.x) * Math.min(1, dt * 2.6);
        if (!cam.dragging) cam.drag += (0 - cam.drag) * Math.min(1, dt * 0.7);
        cam.yaw += (sway + cam.drag - cam.yaw) * Math.min(1, dt * 5);
      }
      twang *= Math.exp(-dt * 2.4);
      draw();
      run();
    }

    function run() {
      if (!frame && visible && moving() && !document.hidden) frame = requestAnimationFrame(tick);
    }
    function stop() {
      cancelAnimationFrame(frame);
      frame = 0;
      last = 0;
    }
    const redrawIfStill = () => { if (!frame) draw(); };

    /* ---------- highlight, tooltip, list ---------- */
    function setActive(i, { pin = false } = {}) {
      if (i === active && pin === pinned) return;
      active = i;
      pinned = pin && i >= 0;
      if (i >= 0 && pillars[i] && pillars[i].canary) twang = 1;
      list.querySelectorAll('a[data-i]').forEach((a) => a.classList.toggle('is-active', Number(a.dataset.i) === i));
      if (i < 0 || !pillars[i]) { tip.hidden = true; redrawIfStill(); return; }
      const s = pillars[i].s;
      tip.replaceChildren();
      const line = (tag, cls, text) => { const n = document.createElement(tag); n.className = cls; n.textContent = text; tip.appendChild(n); return n; };
      line('strong', 'hero-tip-id', s.session_id);
      line('span', 'hero-tip-risk', `${title(pillars[i].level)} risk, ${Number(s.risk_score) || 0} of 100`).dataset.level = pillars[i].level;
      line('span', 'hero-tip-note', `Apparent interest: ${s.primary_interest || 'none'}`);
      const sightings = Number(s.canary_hits) || 0;
      line('span', 'hero-tip-note', sightings ? `${sightings} canary event${sightings === 1 ? '' : 's'}` : 'No canary events');
      if (pinned) { const a = line('a', 'btn btn-primary', 'Open session'); a.href = `/session/${encodeURIComponent(s.session_id)}`; }
      tip.classList.toggle('is-pinned', pinned);
      tip.hidden = false;
      redrawIfStill();
      placeTip();
    }

    function placeTip() {
      if (active < 0 || tip.hidden || !pillars[active] || !pillars[active].box) return;
      const b = pillars[active].box;
      const w = tip.offsetWidth; const h = tip.offsetHeight;
      let x = b.x1 + 8;
      if (x + w > W - 8) x = b.x0 - w - 8;
      x = clamp(x, 8, Math.max(8, W - w - 8));
      const y = clamp(b.crown[1] - h / 2, 8, Math.max(8, view.top + view.height - h - 4));
      tip.style.translate = `${Math.round(x)}px ${Math.round(y)}px`;
    }

    function hitAt(x, y) {
      let best = -1; let z = Infinity;
      pillars.forEach((p, i) => {
        const b = p.box;
        if (b && x >= b.x0 && x <= b.x1 && y >= b.y0 && y <= b.y1 && b.z < z) { best = i; z = b.z; }
      });
      return best;
    }

    const local = (e) => {
      const r = canvas.getBoundingClientRect();
      return [((e.clientX - r.left) * W) / (r.width || W), ((e.clientY - r.top) * H) / (r.height || H)];
    };
    const open = (p) => { location.href = `/session/${encodeURIComponent(p.s.session_id)}`; };

    stage.addEventListener('pointermove', (e) => {
      const [x, y] = local(e);
      if (cam.dragging) {
        const dx = e.clientX - cam.startX;
        cam.moved = Math.max(cam.moved, Math.abs(dx));
        cam.drag = clamp(cam.startDrag + dx * 0.0032, -0.6, 0.6);
      }
      if (e.pointerType !== 'mouse') return;
      pointer.x = x; pointer.y = y; pointer.inside = true;
      const i = cam.moved > 6 && cam.dragging ? -1 : hitAt(x, y);
      stage.classList.toggle('is-over', i >= 0);
      setActive(i);
    });
    stage.addEventListener('pointerleave', (e) => {
      pointer.inside = false;
      stage.classList.remove('is-over');
      if (e.pointerType === 'mouse' && !pinned) setActive(-1);
    });
    stage.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || e.target.closest('.hero-tip')) return;
      cam.dragging = true; cam.startX = e.clientX; cam.startDrag = cam.drag; cam.moved = 0;
    });
    const release = () => { cam.dragging = false; };
    window.addEventListener('pointerup', release);
    window.addEventListener('pointercancel', release);
    stage.addEventListener('click', (e) => {
      if (e.target.closest('.hero-tip') || cam.moved > 6) return;
      const [x, y] = local(e);
      const i = hitAt(x, y);
      if (e.pointerType === 'mouse' || e.pointerType === undefined) { if (i >= 0) open(pillars[i]); return; }
      setActive(i, { pin: true });
    });

    function fillList() {
      /* Rebuild only when the sessions shown change, so keyboard focus is not lost. */
      const next = pillars.map((p) => p.s.session_id).join('|');
      if (next === listKey) return;
      listKey = next;
      list.replaceChildren(...pillars.map((p, i) => {
        const item = document.createElement('li');
        item.style.setProperty('--i', i);
        const a = document.createElement('a');
        a.href = `/session/${encodeURIComponent(p.s.session_id)}`;
        a.dataset.i = i;
        a.dataset.level = p.level;
        const swatch = document.createElement('span');
        swatch.className = p.canary ? 'swatch swatch-canary' : 'swatch';
        swatch.setAttribute('aria-hidden', 'true');
        const name = document.createElement('span');
        name.className = 'hero-chip-id';
        name.textContent = p.s.session_id;
        const score = document.createElement('span');
        score.className = 'hero-chip-score';
        score.textContent = `${title(p.level)} ${Number(p.s.risk_score) || 0}`;
        const extra = document.createElement('span');
        extra.className = 'sr-only';
        extra.textContent = p.canary ? ', canary seen' : '';
        a.append(swatch, name, score, extra);
        a.addEventListener('focus', () => setActive(i));
        a.addEventListener('blur', () => setActive(-1));
        a.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { setActive(i); tip.hidden = true; } });
        a.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') setActive(-1); });
        item.appendChild(a);
        return item;
      }));
      list.hidden = !pillars.length;
    }

    function describe() {
      if (!pillars.length) { key.textContent = 'No sessions yet. Run the demo replay to raise the first pillar.'; return; }
      const count = pillars.length < all.length ? `The ${pillars.length} latest of ${all.length} sessions. ` : '';
      key.textContent = `${count}Each pillar is a session: taller means higher risk, and a diamond marks a canary event.`;
    }

    /* ---------- lifecycle ---------- */
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && active >= 0) setActive(-1); });
    document.addEventListener('mirage:theme', () => requestAnimationFrame(() => { readColours(); draw(); }));
    document.addEventListener('mirage:motion', () => { stop(); draw(); run(); });
    document.addEventListener('visibilitychange', () => { stop(); run(); });
    const setVisible = (on) => { visible = on; stop(); run(); };
    /* Stop drawing while the browser is not rendering the scene. */
    if ('contentVisibility' in document.documentElement.style) {
      box.addEventListener('contentvisibilityautostatechange', (e) => setVisible(!e.skipped));
    } else if ('IntersectionObserver' in window) {
      new IntersectionObserver((entries) => setVisible(entries[0].isIntersecting), { rootMargin: '200px' }).observe(hero);
    }

    readColours();
    let sizeKey = '';
    new ResizeObserver(() => {
      const next = `${hero.clientWidth}x${hero.clientHeight}`;
      if (next === sizeKey) return;
      sizeKey = next;
      resize();
      fillList();
      describe();
    }).observe(hero);
    resize();
    run();

    return {
      setSessions(sessions) {
        all = sessions.slice().sort((a, b) => String(b.created_at || '').localeCompare(String(a.created_at || '')));
        loaded = true;
        introAt = document.documentElement.classList.contains('quiet') ? clock - 10 : clock;
        layout();
        fillList();
        describe();
        draw();
        /* The list changes the hero height; measure again. */
        requestAnimationFrame(resize);
      },
      fail(message) { key.textContent = `The scene has no session data. ${message}`; },
    };
  }

  return { mount };
})();
