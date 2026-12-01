# dashboard/static/

Vanilla CSS and JavaScript. No build step and no external network requests.

- `css/style.css`: colour, spacing and type tokens for light and dark themes (`light-dark()` with a fallback), layout, components, narrow-screen rules, presentation mode and reduced motion.
- `js/main.js`: shared behaviour on every page, exposed as `window.Mirage` (API calls with the CSRF token, notifications, dialogs, tabs, tooltips, theme, auto-refresh, presentation mode, keyboard shortcuts, form validation).
- `js/trace.js`: the tripwire trace drawing (`window.MirageTrace`).
- `js/replay.js`: session replay, full-path toggle and ending a session.
- `js/overview.js`, `js/sessions.js`, `js/attackers.js`, `js/operate.js`, `js/system.js`: one script per page.
- `js/charts.js`: the two research charts.
- `vendor/chart.umd.min.js`: bundled Chart.js, loaded only on the Research page when a summary exists.
- `fonts/`: unused. The interface uses the system font.

## Browser support

Current Chrome, Edge, Firefox and Safari. Colour tokens use `light-dark()` where it is supported, with plain fallback values for browsers that lack it.
