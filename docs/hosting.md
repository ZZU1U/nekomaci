# Hosting the static studio

The browser studio can be built into plain static files and served by any static
host. The Mac desktop widget does not need hosting at all.

> **Read the rights note first.** The build contains the original character
> sprites, the derived bitmap lettering, and other artwork that is **not**
> covered by the WTFPL code license. Public redistribution and hosting rights
> have not been cleared. The repository is private and should stay private until
> the rights holder clears that use. Do not publish a public demo or add a
> deploy button to this project without permission. See the
> [README's rights section](../README.md#art-code-and-rights) and `NOTICE`.

## Build

Requires Node.js 20+. There are no npm packages to install.

```sh
npm run build
# → dist/
```

The output is a portable site:

```text
dist/
  index.html
  lib/companion/      scene modules, styles and lettering data
  img/girls/          character poses and overlays
```

- `dist/index.html` is the entry point; no `/lib/companion/` redirect is needed.
- Module and artwork URLs are relative, so the site works at a domain root
  (`https://example.com/`) or under a project prefix
  (`https://example.com/nekomaci/`). No base-path setting is required.
- There is no server-side rendering, API, database, environment variable, secret,
  or analytics script. The only requests are for the site's own HTML, modules,
  styles and art.
- The desktop widget does not read `dist/`; it runs from the project source.

Opening `dist/index.html` directly through `file://` will not work in modern
browsers because ES modules require HTTP. Use a static host or a local file
server; that is a delivery detail, not an application server.

## Host setup

These are starting points; hosting dashboards change. This repository provides
build/test CI, but **no** deployment workflow, deployment credentials, or automatic publishing.

| Host | Project type / framework preset | Build command | Publish directory |
| --- | --- | --- | --- |
| **Netlify** | Other | `npm run build` | `dist` |
| **Vercel** | Other | `npm run build` | `dist` |
| **Cloudflare Pages** | None | `npm run build` | `dist` |
| **GitHub Pages** | Manual | `npm run build` | `dist` (published by you) |
| **Generic static host** | — | `npm run build` | upload the contents of `dist` |

### GitHub Pages

Pages needs you to configure the repository; nothing here does it for you. Build
`dist` and publish those files with the method you choose — for example, copy
them to a `gh-pages` branch, or write your own Actions workflow. This project
does **not** include a Pages workflow, a deployment action, or a promise that
Pages will build automatically. A project site served from
`https://<user>.github.io/nekomaci/` works because URLs are relative, but you
still need to make that deployment yourself and confirm the art rights first.

### Generic static hosting

Build, then upload the **contents** of `dist/` (not the parent folder). Any
ordinary web server, object-storage website, or static host works: no rewrite
rules, functions, redirects, or special headers are required. HTTPS and caching
are handled by the host.

### Root vs. `/repo/` prefix

No configuration changes between the two. Resources resolve from their entry or
module URL, so the same `dist/` can move from a custom domain root to a project
subpath without rebuilding. If you later introduce client-side routes, that
assumption would need revisiting; the studio currently has none.

## Check a local build

Use the included loopback-only server:

```sh
npm run preview
# Open http://127.0.0.1:4174/
# Optional project-prefix check:
node tools/preview.mjs --dist --base=/nekomaci
# Open http://127.0.0.1:4174/nekomaci/
```

Then confirm:

- the studio loads and the clock advances;
- character art, overlays, calendar and lettering all render (no missing
  `img/girls` or module requests in the browser console);
- changing theme, scale, time format, calendar and motion survives a reload;
- the Classic desk arrangement shows its sample values with the SAMPLE label
  visible — in the browser these are always samples, never the visitor's machine;
- under a subpath test, all of the above still works without 404s.

The source preview server (`npm run dev`) serves the project, not `dist/`;
`npm run preview` serves the actual build.

## Operational notes

- **No telemetry.** The hosted studio makes no analytics or tracking requests.
  The only network traffic is fetching the site's own files.
- **No secrets.** There is nothing to configure and no server code to harden.
- **No automatic deployment.** Publishing is a deliberate manual action by
  whoever controls the repository.
- **Do not add public deploy buttons or badges** to the README while the art
  rights and repository visibility are unresolved.
- The Classic desk's real system readings appear only in the Mac/Übersicht host;
  a hosted browser studio intentionally shows labelled sample values. Hosting
  cannot turn those into real readings.

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| Blank page | Opened with `file://`, or the host is publishing the repository root instead of `dist`. |
| Missing art or modules under `/repo/` | Only part of `dist/` was uploaded, or a host-specific base path was added unnecessarily. Upload the whole output and keep the relative structure. |
| An old version appears | The host is caching an earlier build; rebuild, redeploy, and hard-reload. |
| Clock shows an unexpected time | The clock uses the browser/OS local time and time zone, not a fixed demo time. |
| Desk stats look identical / say SAMPLE | Expected in the browser studio; real readings require the Übersicht desktop host with the desk arrangement selected and visible. |
| Desk stats stop updating | Expected when the arrangement is left, the page is hidden, or the host disconnects; sampling resumes when the desk is active and visible again. |
