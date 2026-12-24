import { copyFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { BOARDS, SIGN_INSET } from '../uebersicht-widgets/lib/companion/sign-art.js';
import { OVERLAYS } from '../uebersicht-widgets/lib/signs.js';
import { REFERENCE_DIGITS, REFERENCE_WORDS } from '../uebersicht-widgets/lib/companion/reference-bitmaps.js';

// Reuse the studio's art and glyph data. The Mac app needs neither Node nor
// a web view once built, and no archived or local settings files are copied.
const destination = process.argv[2];
const art = new URL('../uebersicht-widgets/img/girls/', import.meta.url);
const poses = BOARDS.map((board, index) => ({ board, overlay: Boolean(OVERLAYS[index]) }));
const digits = REFERENCE_DIGITS.map(digit => digit.rows);
const words = Object.fromEntries(Object.entries(REFERENCE_WORDS).map(([name, glyph]) => [name, glyph.rows]));
for (const [index, { overlay }] of poses.entries()) {
  await copyFile(new URL(`pose${index}.png`, art), join(destination, `pose${index}.png`));
  if (overlay) await copyFile(new URL(`ov${index}.png`, art), join(destination, `ov${index}.png`));
}
await writeFile(join(destination, 'ClockArt.json'), JSON.stringify({ poses, digits, words, inset: SIGN_INSET }));
