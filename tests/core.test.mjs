import test from 'node:test';
import assert from 'node:assert/strict';

import {
  DEFAULTS,
  PALETTES,
  normalizeSettings,
  clockParts,
  calendarCells,
  monthAtOffset,
  createCast,
} from '../uebersicht-widgets/lib/companion/core.js';

const SETTINGS_KEYS = ['layout', 'palette', 'scale', 'hour24', 'calendar', 'motion', 'position'];

const nonNull = (cells) => cells.filter((cell) => cell !== null);

test('DEFAULTS exposes the documented default settings', () => {
  assert.deepEqual(DEFAULTS, {
    layout: 'parade',
    palette: 'sumi',
    scale: 1.5,
    hour24: true,
    calendar: true,
    motion: true,
    position: 'left',
  });
  assert.deepEqual(Object.keys(DEFAULTS).sort(), [...SETTINGS_KEYS].sort());
});

test('PALETTES keeps the three named palettes with label/ink/accent colors', () => {
  assert.deepEqual(Object.keys(PALETTES).sort(), ['moss', 'sakura', 'sumi']);
  assert.deepEqual(PALETTES.sumi, {
    label: 'Sumi',
    ink: '#454344',
    accent: '#aa4c41',
  });
  assert.deepEqual(PALETTES.sakura, {
    label: 'Sakura',
    ink: '#784953',
    accent: '#b7647b',
  });
  assert.deepEqual(PALETTES.moss, {
    label: 'Moss',
    ink: '#465c48',
    accent: '#647853',
  });

  for (const [id, palette] of Object.entries(PALETTES)) {
    assert.deepEqual(Object.keys(palette).sort(), ['accent', 'ink', 'label'], id);
    assert.match(palette.ink, /^#[0-9a-f]{6}$/i, `${id}.ink`);
    assert.match(palette.accent, /^#[0-9a-f]{6}$/i, `${id}.accent`);
  }
});

test('normalizeSettings returns fresh defaults for missing or malformed input', () => {
  for (const raw of [undefined, null, 'nope', 42, true, [], [DEFAULTS]]) {
    const settings = normalizeSettings(raw);
    assert.deepEqual(settings, DEFAULTS);
    assert.notEqual(settings, DEFAULTS);
  }
});

test('normalizeSettings accepts every valid value and drops unknown keys', () => {
  const raw = {
    layout: 'clock',
    palette: 'sakura',
    scale: 2,
    hour24: false,
    calendar: false,
    motion: false,
    position: 'right',
    unknown: 'ignored',
    theme: 'neon',
  };

  assert.deepEqual(normalizeSettings(raw), {
    layout: 'clock',
    palette: 'sakura',
    scale: 2,
    hour24: false,
    calendar: false,
    motion: false,
    position: 'right',
  });
  assert.deepEqual(Object.keys(normalizeSettings(raw)).sort(), [...SETTINGS_KEYS].sort());
});

test('normalizeSettings merges a partial object over defaults', () => {
  assert.deepEqual(normalizeSettings({ layout: 'small', scale: 1 }), {
    ...DEFAULTS,
    layout: 'small',
    scale: 1,
  });
  assert.deepEqual(normalizeSettings({ palette: 'moss', position: 'center' }), {
    ...DEFAULTS,
    palette: 'moss',
    position: 'center',
  });
});

test('normalizeSettings rejects invalid persisted values key by key', () => {
  const invalid = {
    layout: 'grid',
    palette: 'neon',
    scale: 3,
    hour24: 'yes',
    calendar: 1,
    motion: null,
    position: 'top',
  };

  assert.deepEqual(normalizeSettings(invalid), DEFAULTS);

  // Each invalid value falls back on its own; valid neighbours survive.
  assert.deepEqual(
    normalizeSettings({
      layout: 'small',
      palette: 'moss',
      scale: '2',
      hour24: true,
      calendar: 'false',
      motion: false,
      position: 'center',
    }),
    {
      ...DEFAULTS,
      layout: 'small',
      palette: 'moss',
      hour24: true,
      motion: false,
      position: 'center',
    },
  );

  assert.equal(normalizeSettings({ scale: 1.5000001 }).scale, DEFAULTS.scale);
  assert.equal(normalizeSettings({ scale: NaN }).scale, DEFAULTS.scale);
  assert.equal(normalizeSettings({ scale: Infinity }).scale, DEFAULTS.scale);
  assert.equal(normalizeSettings({ palette: 'SUMI' }).palette, DEFAULTS.palette);
  assert.equal(normalizeSettings({ layout: 'Parade' }).layout, DEFAULTS.layout);
  assert.equal(normalizeSettings({ position: '' }).position, DEFAULTS.position);
  assert.equal(normalizeSettings({ hour24: 0 }).hour24, DEFAULTS.hour24);
  assert.equal(normalizeSettings({ motion: undefined }).motion, DEFAULTS.motion);
});

test('normalizeSettings does not mutate its input or DEFAULTS', () => {
  const raw = { layout: 'clock', palette: 'moss', extra: true };
  const snapshot = { ...raw };

  const settings = normalizeSettings(raw);
  settings.layout = 'small';
  settings.palette = 'sumi';

  assert.deepEqual(raw, snapshot);
  assert.equal(DEFAULTS.layout, 'parade');
  assert.equal(DEFAULTS.palette, 'sumi');
});

test('clockParts renders a padded 24-hour time with English calendar fields', () => {
  const parts = clockParts(new Date(2024, 0, 15, 9, 5, 7));

  assert.deepEqual(parts, {
    digits: ['0', '9', '0', '5'],
    hour: '09',
    minute: '05',
    seconds: 7,
    meridiem: 'AM',
    weekday: 'MON',
    day: 15,
    month: 'January',
    year: 2024,
    isoDate: '2024-01-15',
  });
});

test('clockParts keeps midnight and late evening in 24-hour form by default', () => {
  const midnight = clockParts(new Date(2024, 0, 15, 0, 5, 9));
  assert.deepEqual(midnight.digits, ['0', '0', '0', '5']);
  assert.equal(midnight.hour, '00');
  assert.equal(midnight.minute, '05');
  assert.equal(midnight.seconds, 9);
  assert.equal(midnight.meridiem, 'AM');

  const late = clockParts(new Date(2024, 0, 15, 23, 59, 59));
  assert.deepEqual(late.digits, ['2', '3', '5', '9']);
  assert.equal(late.hour, '23');
  assert.equal(late.minute, '59');
  assert.equal(late.meridiem, 'PM');
});

test('clockParts renders 12-hour midnight as 12 AM', () => {
  const parts = clockParts(new Date(2024, 0, 15, 0, 5, 9), false);

  assert.deepEqual(parts.digits, ['1', '2', '0', '5']);
  assert.equal(parts.hour, '12');
  assert.equal(parts.minute, '05');
  assert.equal(parts.meridiem, 'AM');
});

test('clockParts renders 12-hour noon as 12 PM', () => {
  const parts = clockParts(new Date(2024, 0, 15, 12, 0, 0), false);

  assert.deepEqual(parts.digits, ['1', '2', '0', '0']);
  assert.equal(parts.hour, '12');
  assert.equal(parts.minute, '00');
  assert.equal(parts.meridiem, 'PM');
});

test('clockParts pads afternoon 12-hour hours and distinguishes PM', () => {
  const parts = clockParts(new Date(2024, 0, 15, 13, 5, 0), false);

  assert.deepEqual(parts.digits, ['0', '1', '0', '5']);
  assert.equal(parts.hour, '01');
  assert.equal(parts.minute, '05');
  assert.equal(parts.meridiem, 'PM');

  const lastHour = clockParts(new Date(2024, 0, 15, 23, 59, 0), false);
  assert.equal(lastHour.hour, '11');
  assert.equal(lastHour.minute, '59');
  assert.equal(lastHour.meridiem, 'PM');
});

test('clockParts formats the local calendar date without UTC shifting', () => {
  const localMidnight = new Date(2024, 0, 1, 0, 0, 0);
  const parts = clockParts(localMidnight);

  assert.equal(parts.isoDate, '2024-01-01');
  assert.equal(parts.weekday, 'MON');
  assert.equal(parts.year, 2024);
  assert.equal(parts.month, 'January');
  assert.equal(parts.day, 1);

  const lastMoment = clockParts(new Date(2024, 11, 31, 23, 59, 59));
  assert.equal(lastMoment.isoDate, '2024-12-31');
  assert.equal(lastMoment.weekday, 'TUE');
  assert.equal(lastMoment.month, 'December');
  assert.equal(lastMoment.year, 2024);
});

test('clockParts handles leap day and single-digit padding', () => {
  const parts = clockParts(new Date(2024, 1, 29, 4, 3, 2), false);

  assert.equal(parts.isoDate, '2024-02-29');
  assert.equal(parts.weekday, 'THU');
  assert.equal(parts.month, 'February');
  assert.equal(parts.day, 29);
  assert.equal(parts.hour, '04');
  assert.equal(parts.minute, '03');
  assert.equal(parts.seconds, 2);
  assert.equal(parts.meridiem, 'AM');
});

test('clockParts rejects invalid dates', () => {
  assert.throws(() => clockParts(new Date('not a date')), /valid Date/);
  assert.throws(() => clockParts(null), /valid Date/);
  assert.throws(() => clockParts({ getTime: () => 0 }), /valid Date/);
});

test('calendarCells returns exactly 42 Monday-first cells', () => {
  const january = calendarCells(2024, 0);

  assert.equal(january.length, 42);
  // 1 Jan 2024 is a Monday, so the first cell is day 1.
  assert.equal(january[0], 1);
  assert.equal(january[30], 31);
  assert.equal(nonNull(january).length, 31);
  assert.deepEqual(january.slice(31), new Array(11).fill(null));
});

test('calendarCells places a Sunday-start month after six leading blanks', () => {
  const september = calendarCells(2024, 8);

  assert.equal(september.length, 42);
  assert.deepEqual(september.slice(0, 6), new Array(6).fill(null));
  assert.equal(september[6], 1);
  assert.equal(september[35], 30);
  assert.deepEqual(september.slice(36), new Array(6).fill(null));
  assert.equal(nonNull(september).length, 30);
});

test('calendarCells handles February in leap and common years', () => {
  const leap = calendarCells(2024, 1);
  assert.equal(leap.length, 42);
  assert.deepEqual(leap.slice(0, 3), new Array(3).fill(null)); // Thursday start
  assert.equal(leap[31], 29);
  assert.equal(nonNull(leap).length, 29);

  const common = calendarCells(2023, 1);
  assert.equal(common.length, 42);
  assert.equal(nonNull(common).length, 28);
  assert.equal(common.includes(29), false);
});

test('calendarCells applies the Gregorian century leap rules', () => {
  assert.equal(nonNull(calendarCells(2000, 1)).length, 29);
  assert.equal(nonNull(calendarCells(1900, 1)).length, 28);
  assert.equal(nonNull(calendarCells(2100, 1)).length, 28);
  assert.equal(nonNull(calendarCells(2400, 1)).length, 29);
});

test('calendarCells handles a December year edge', () => {
  const december = calendarCells(2024, 11);

  assert.equal(december.length, 42);
  assert.deepEqual(december.slice(0, 6), new Array(6).fill(null)); // Sunday start
  assert.equal(december[6], 1);
  assert.equal(december[36], 31);
  assert.equal(nonNull(december).length, 31);

  const january = calendarCells(2025, 0);
  assert.deepEqual(january.slice(0, 2), new Array(2).fill(null)); // Wednesday start
  assert.equal(january[2], 1);
  assert.equal(january[32], 31);
});

test('calendarCells is a contiguous grid for every month of a common year', () => {
  const lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

  lengths.forEach((days, month) => {
    const cells = calendarCells(2023, month);
    assert.equal(cells.length, 42, `month ${month} length`);
    assert.equal(nonNull(cells).length, days, `month ${month} day count`);

    const firstDay = cells.indexOf(1);
    assert.notEqual(firstDay, -1, `month ${month} day 1`);
    for (let day = 1; day <= days; day += 1) {
      assert.equal(cells[firstDay + day - 1], day, `month ${month} day ${day}`);
    }
    assert.deepEqual(cells.slice(0, firstDay), new Array(firstDay).fill(null));
    assert.deepEqual(cells.slice(firstDay + days), new Array(42 - firstDay - days).fill(null));
  });
});

test('calendarCells rejects non-integer years and out-of-range months', () => {
  assert.throws(() => calendarCells(2024.5, 0), /year must be an integer/);
  assert.throws(() => calendarCells('2024', 0), /year must be an integer/);
  assert.throws(() => calendarCells(2024, -1), /month must be an integer/);
  assert.throws(() => calendarCells(2024, 12), /month must be an integer/);
  assert.throws(() => calendarCells(2024, 1.5), /month must be an integer/);
});

test('monthAtOffset avoids end-of-month rollover', () => {
  const january31 = new Date(2024, 0, 31, 12, 0, 0);
  assert.deepEqual(monthAtOffset(january31, 0), { year: 2024, month: 0 });
  assert.deepEqual(monthAtOffset(january31, 1), { year: 2024, month: 1 });
  assert.deepEqual(monthAtOffset(january31, 2), { year: 2024, month: 2 });

  const august31 = new Date(2024, 7, 31, 23, 59, 59);
  assert.deepEqual(monthAtOffset(august31, 1), { year: 2024, month: 8 });
});

test('monthAtOffset crosses year boundaries forwards and backwards', () => {
  const base = new Date(2024, 0, 15, 12, 0, 0);

  assert.deepEqual(monthAtOffset(base, 12), { year: 2025, month: 0 });
  assert.deepEqual(monthAtOffset(base, 13), { year: 2025, month: 1 });
  assert.deepEqual(monthAtOffset(base, -1), { year: 2023, month: 11 });
  assert.deepEqual(monthAtOffset(base, -13), { year: 2022, month: 11 });

  assert.deepEqual(
    monthAtOffset(new Date(2024, 11, 31, 23, 59, 59), 1),
    { year: 2025, month: 0 },
  );
});

test('monthAtOffset rejects invalid dates and non-integer offsets', () => {
  assert.throws(() => monthAtOffset(new Date('nope'), 1), /valid Date/);
  assert.throws(() => monthAtOffset(new Date(2024, 0, 1), 1.5), /offset must be an integer/);
  assert.throws(() => monthAtOffset(new Date(2024, 0, 1), NaN), /offset must be an integer/);
  assert.throws(() => monthAtOffset(new Date(2024, 0, 1), undefined), /offset must be an integer/);
});

test('createCast returns five unique integer poses in range', () => {
  for (let seed = 0; seed < 100; seed += 1) {
    const cast = createCast();
    assert.equal(cast.length, 5);
    assert.equal(new Set(cast).size, 5);
    for (const pose of cast) {
      assert.equal(Number.isInteger(pose), true);
      assert.ok(pose >= 0 && pose <= 9, `pose ${pose} out of range`);
    }
  }
});

test('createCast is deterministic with an injectable RNG', () => {
  const lcg = (seed) => {
    let state = seed >>> 0;
    return () => {
      state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
      return state / 0x100000000;
    };
  };

  assert.deepEqual(createCast(lcg(42)), createCast(lcg(42)));
  assert.deepEqual(createCast(lcg(7)), createCast(lcg(7)));
  assert.deepEqual(createCast(() => 0.5), [0, 9, 1, 7, 2]);
});

test('createCast uses a full Fisher-Yates shuffle (nine RNG draws)', () => {
  let draws = 0;
  const cast = createCast(() => {
    draws += 1;
    return 0.25;
  });

  assert.equal(draws, 9);
  assert.equal(cast.length, 5);
  assert.equal(new Set(cast).size, 5);
});

test('createCast tolerates an injected RNG returning the boundary value 1', () => {
  const cast = createCast(() => 1);
  assert.equal(cast.length, 5);
  assert.equal(new Set(cast).size, 5);
  assert.deepEqual(cast, [0, 1, 2, 3, 4]);
});

test('createCast rejects an invalid RNG', () => {
  assert.throws(() => createCast(null), /random must be a function/);
  assert.throws(() => createCast(() => NaN), /random must return a number/);
});
