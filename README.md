<div align="center">

# nekomaci.

**A little good company, around the clock.**

A reimagining of the 2004 [ねこみみ時計 / 猫刻](https://web.archive.org/web/20041019215840/http://haka.sakura.ne.jp/neko/) — tiny characters holding the time, a pixel calendar, and an unhurried place on your desktop.

<img src="docs/assets/preview.png" alt="The Nekomaci studio: pixel characters holding the clock, a paper calendar, and the dressing room settings panel." width="900">

[Quickstart](#quickstart) · [Mac desktop](#your-mac-desktop) · [Hosting](#static-studio) · [Privacy](#privacy) · [Rights](#art-code-and-rights) · [Docs](#documentation)

</div>

This is not a dashboard with a cat sticker. The characters *are* the clock.

## What it is

- **A cast, not a widget.** Four characters hold the hour and minute digits; a date companion and an optional pixel calendar keep the day. Ten poses, shuffled into a fresh little gang.
- **A new Classic desk.** The optional fourth arrangement puts the date companion, calendar and a live analog clock along the top, with a small character shelf below for macOS, disk, CPU and memory. The three original arrangements are unchanged.
- **Real time, everywhere.** The analog face and the digital clock use your local time — in the browser and on the Mac. They catch up after sleep and hidden-tab pauses.
- **Make it yours.** Sumi, Sakura or Moss ink; 1×, 1.5× or 2× art; 12- or 24-hour time; a calendar that can turn months; a quiet-motion switch with reduced-motion support.
- **Two homes, one scene.** A browser dressing room with live preview, and a transparent layer on your Mac through Übersicht. Each keeps its own settings.
- **Local-first by construction.** No account, no npm dependencies, no remote fonts, no analytics, no telemetry.

The Classic desk is honest about where numbers come from: real system readings appear only on the Mac desktop, sampled locally through Übersicht about every 15 seconds while that arrangement is selected and visible. The browser studio always shows clearly labelled **sample** values, never a visitor's real machine. Nothing is sent anywhere.

## Quickstart

Requires Node.js 20+. There is nothing to install.

```sh
npm run dev
# Open http://127.0.0.1:4173
```

The studio is a real, local-time clock, not a mockup. If 4173 is occupied, use `PORT=4180 npm run dev`. The preview server binds to `127.0.0.1` only, serves read-only files, and never runs as part of the desktop widget.

## Your Mac desktop

1. Install [Übersicht](https://tracesof.net/uebersicht/), if needed:

   ```sh
   brew install --cask ubersicht
   ```

2. From this project folder:

   ```sh
   ./install.sh --dry-run   # inspect the intended change
   ./install.sh
   ```

3. Open Übersicht or choose **Refresh All Widgets**. Enable **interaction** in its preferences and grant Accessibility access if requested. Click **⚙** beneath the clock for the dressing room; **↻** changes the cast. The desktop controls are mouse-driven.

The installer adds only a `nekomaci` symlink inside the existing widget folder. It never replaces another widget, quits an application, or deletes files; a conflicting name is an error. Your widget visibility settings are preserved. Leave this project where it is — the widget links to it. To remove a normal installation, remove **only the `nekomaci` symlink**. For a custom widget folder, use `./install.sh --widgets-dir '/your/widget/folder'`.

Desktop choices are validated and saved atomically in a small JSON file inside the widget's companion folder, so they survive Übersicht restarts. For settings, a shell runs only on load or when you save a change — **never once a second to tick the clock**. A failed disk write is reported in the dressing room. Browser settings are separate. (The Classic desk's local stats sampling is separate; see [Privacy](#privacy).)

## Static studio

The browser studio can be built as a plain static site:

```sh
npm run build
# → dist/
```

`dist/index.html` is a portable entry point with the companion modules and `img/girls` mirrored alongside it. Asset URLs are relative, so the same build works at a domain root or under a `/repo/` prefix. There is no server-side code and no automatic deployment; [docs/hosting.md](docs/hosting.md) covers Netlify, Vercel, Cloudflare Pages, generic static hosting, GitHub Pages setup, subpaths, local checks, and the rights rules that apply before publishing.

## Privacy

- No accounts, analytics, telemetry, tracking pixels, remote fonts, or third-party network requests. Everything needed to draw the clock ships with the project.
- Browser choices live in this browser's storage. Desktop choices live in the widget folder; they never leave the Mac.
- **Classic desk stats:** built-in Mac tools are sampled about every 15 seconds *only* while the desk arrangement is selected, the page is visible, and the host is connected. Switching away stops new samples and discards any pending result. RAM means active + wired + physical compressor pages, not Activity Monitor's “Memory Used”; disk means the data volume's used capacity. No reading is transmitted.
- The analog clock reads the same local system time as the digital clock, in both the browser and on the desktop.

## Art, code and rights

**New code — WTFPL.** Code written for this project is released under the [Do What The Fuck You Want To Public License (WTFPL)](LICENSE). This applies to the new source code only.

**Not covered, and not cleared for public redistribution or hosting:**

- the original character sprites and their derived overlays (`uebersicht-widgets/img/girls/`);
- the derived bitmap lettering generated from the original clock's graphics (`reference-bitmaps.js` and related lettering data);
- screenshots and preview images that contain that art, including the hero image above.

No permission for public redistribution or hosting of those assets has been established. **The repository is private and should remain private until the rights holder clears that use.** Do not publish the sprites, a public hosted copy, or a public demo of the build without permission.

The archived 2004 page credits **日下こかげ** for the shell art and **八ツ墓** for production and distribution; historical shell metadata also names **もにたー**. The archive asks for notification before redistribution and is **not an open-source art license**. Sign text is composed between the base sprites and the crossing-arm overlays rather than painted over the characters. See [NOTICE](NOTICE) and [lettering provenance and reproduction](uebersicht-widgets/lib/companion/REFERENCE-LETTERING.md).

## Development

```sh
npm test
npm run check
# Optional timezone regression:
TZ=Pacific/Kiritimati npm test
```

See [docs/development.md](docs/development.md) for the architecture, host bridge, installer safety, Classic desk data flow, and verification limits. CI checks the source, runs the tests and builds the static site; it never deploys anything.

## Documentation

- [Development & architecture](docs/development.md)
- [Hosting the static studio](docs/hosting.md)
- [Lettering provenance and reproduction](uebersicht-widgets/lib/companion/REFERENCE-LETTERING.md)
- [License](LICENSE) · [Notice](NOTICE)

<div align="center">

<sub>ねこまち · A small thing, made with care.</sub>

</div>
