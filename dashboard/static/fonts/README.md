# dashboard/static/fonts/

| File | Used for | Licence |
|---|---|---|
| `bricolage-latin.woff2` | Headings, large numbers and the brand name (`--display` in `css/style.css`) | SIL Open Font License 1.1, see `OFL.txt` |

The font is Bricolage Grotesque (variable, Latin subset, optical-size axis), copied from the `@fontsource-variable/bricolage-grotesque` 5.3.0 package. It is served by the dashboard itself, so there are no external requests. Body text, tables and forms keep the system font stack. If the file fails to load, headings fall back to that stack.
