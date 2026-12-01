/* Research comparison charts. One measure per chart, one colour, values written on the bars.
   The results table on the same page carries every number for non-visual reading. */

(() => {
  'use strict';

  const source = document.getElementById('armData');
  if (!source) return;
  const canvases = Array.from(document.querySelectorAll('canvas[data-metric]'));

  function unavailable(canvas) {
    const note = document.createElement('p');
    note.className = 'note note-warn';
    note.textContent = 'The chart could not be drawn. The results table below has the same numbers.';
    canvas.parentElement.replaceWith(note);
  }

  if (typeof window.Chart === 'undefined') { canvases.forEach(unavailable); return; }

  let arms = [];
  try { arms = JSON.parse(source.textContent); } catch (_) { canvases.forEach(unavailable); return; }

  /* Theme tokens use light-dark(), so read the colour the browser actually resolves. */
  function colour(token) {
    const probe = document.createElement('span');
    probe.style.color = `var(${token})`;
    probe.hidden = true;
    document.body.appendChild(probe);
    const value = getComputedStyle(probe).color;
    probe.remove();
    return value;
  }

  /* The values are held in a closure. Chart.js would call a function placed in its options. */
  const valueLabels = (raw, format, colourValue) => ({
    id: 'valueLabels',
    afterDatasetsDraw(chart) {
      const { ctx } = chart;
      ctx.save();
      ctx.font = `600 12px ${window.Chart.defaults.font.family}`;
      ctx.fillStyle = colourValue;
      ctx.textBaseline = 'middle';
      ctx.textAlign = 'left';
      chart.getDatasetMeta(0).data.forEach((bar, i) => {
        ctx.fillText(raw[i] === null ? 'Not measured' : format(raw[i]), bar.x + 6, bar.y);
      });
      ctx.restore();
    },
  });

  const charts = [];

  function draw() {
    charts.splice(0).forEach((c) => c.destroy());
    const ink = colour('--text-2');
    const muted = colour('--text-3');
    const grid = colour('--line');
    const strong = colour('--text');
    window.Chart.defaults.font.family = getComputedStyle(document.body).fontFamily;
    window.Chart.defaults.font.size = 12;

    canvases.forEach((canvas) => {
      const percent = canvas.dataset.kind === 'percent';
      const raw = arms.map((a) => {
        const v = (a.metrics_mean || {})[canvas.dataset.metric];
        return typeof v === 'number' ? (percent ? v * 100 : v) : null;
      });
      const format = (v) => (percent ? `${v.toFixed(1)}%` : v.toFixed(1));
      const peak = Math.max(0, ...raw.filter((v) => v !== null));
      charts.push(new window.Chart(canvas, {
        type: 'bar',
        data: {
          labels: arms.map((a) => a.arm),
          datasets: [{
            data: raw.map((v) => v ?? 0),
            backgroundColor: colour('--mark-1'),
            borderRadius: { topRight: 4, bottomRight: 4 },
            maxBarThickness: 24,
          }],
        },
        options: {
          indexAxis: 'y',
          responsive: true,
          maintainAspectRatio: false,
          animation: window.Mirage.motionOn()
            ? { duration: 1200, easing: 'easeOutQuart', delay: (c) => (c.type === 'data' && c.mode === 'default' ? c.dataIndex * 120 : 0) }
            : false,
          layout: { padding: { right: raw.includes(null) ? 96 : 56 } },
          plugins: {
            legend: { display: false },
            tooltip: {
              backgroundColor: colour('--raised'),
              titleColor: strong,
              bodyColor: strong,
              borderColor: colour('--control'),
              borderWidth: 1,
              displayColors: false,
              callbacks: { label: (item) => (raw[item.dataIndex] === null ? 'Not measured' : format(raw[item.dataIndex])) },
            },
          },
          scales: {
            x: {
              beginAtZero: true,
              suggestedMax: peak > 0 ? peak * 1.05 : 1,
              grid: { color: grid },
              border: { display: false },
              ticks: { color: muted, maxTicksLimit: 5, callback: (v) => (percent ? `${v}%` : v) },
            },
            y: { grid: { display: false }, border: { color: grid }, ticks: { color: ink } },
          },
        },
        plugins: [valueLabels(raw, format, strong)],
      }));
    });
  }

  try { draw(); } catch (error) {
    console.error('MIRAGE charts:', error); canvases.forEach(unavailable); return; }
  document.addEventListener('mirage:theme', () => requestAnimationFrame(draw));
})();
