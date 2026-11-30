// Nekomimi companion — pure clock + persisted-settings logic.
//
// Framework-free browser ES module: no imports, no DOM, no Übersicht globals.
// The standalone scene and the tests both consume these exact exports.

export const DEFAULTS = {
  layout: 'parade',
  palette: 'sumi',
  scale: 1.5,
  hour24: true,
  calendar: true,
  motion: true,
  position: 'left',
};

// Ink is the sign/date text color; accent marks today / highlights.
// Keep every palette the same shape: { label, ink, accent }.
export const PALETTES = {
  sumi: { label: 'Sumi', ink: '#454344', accent: '#aa4c41' },
  sakura: { label: 'Sakura', ink: '#784953', accent: '#b7647b' },
  moss: { label: 'Moss', ink: '#465c48', accent: '#647853' },
};

const LAYOUTS = ['parade', 'clock', 'small', 'desk'];
const POSITIONS = ['left', 'center', 'right'];
const SCALES = [1, 1.5, 2];
const BOOLEAN_KEYS = ['hour24', 'calendar', 'motion'];

const WEEKDAYS = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];
const MONTHS = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const hasOwn = (value, key) =>
  value !== null && typeof value === 'object' && Object.prototype.hasOwnProperty.call(value, key);

const isPlainObject = (value) =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

const pad2 = (value) => String(value).padStart(2, '0');

function assertValidDate(date, caller) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) {
    throw new TypeError(`${caller}: date must be a valid Date`);
  }
}

/**
 * Merge a persisted/incoming settings object over DEFAULTS.
 *
 * Only known keys with valid types/values are copied; null, malformed values,
 * arrays and unknown keys fall back to the matching default. The input is
 * never mutated and the result is always a fresh, complete settings object.
 */
export function normalizeSettings(raw) {
  const source = isPlainObject(raw) ? raw : {};
  const settings = { ...DEFAULTS };

  if (hasOwn(source, 'layout') && LAYOUTS.includes(source.layout)) {
    settings.layout = source.layout;
  }
  if (hasOwn(source, 'palette') && hasOwn(PALETTES, source.palette)) {
    settings.palette = source.palette;
  }
  if (hasOwn(source, 'scale') && SCALES.includes(source.scale)) {
    settings.scale = source.scale;
  }
  for (const key of BOOLEAN_KEYS) {
    if (hasOwn(source, key) && typeof source[key] === 'boolean') {
      settings[key] = source[key];
    }
  }
  if (hasOwn(source, 'position') && POSITIONS.includes(source.position)) {
    settings.position = source.position;
  }

  return settings;
}

/**
 * Break a local Date into everything the scene renders.
 *
 * hour24=false renders a 12-hour clock (midnight is 12 AM, noon is 12 PM).
 * isoDate is intentionally built from local components so a local midnight
 * never shifts to the previous UTC day.
 */
export function clockParts(date, hour24 = true) {
  assertValidDate(date, 'clockParts');

  const h24 = date.getHours();
  const minute = date.getMinutes();
  const use24 = hour24 !== false;
  const displayHour = use24 ? h24 : (h24 % 12 || 12);
  const hourText = pad2(displayHour);
  const minuteText = pad2(minute);
  const day = date.getDate();
  const monthIndex = date.getMonth();
  const year = date.getFullYear();

  return {
    digits: [...hourText, ...minuteText],
    hour: hourText,
    minute: minuteText,
    seconds: date.getSeconds(),
    meridiem: h24 < 12 ? 'AM' : 'PM',
    weekday: WEEKDAYS[date.getDay()],
    day,
    month: MONTHS[monthIndex],
    year,
    isoDate: `${String(year).padStart(4, '0')}-${pad2(monthIndex + 1)}-${pad2(day)}`,
  };
}

function isLeapYear(year) {
  return year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
}

function daysInMonth(year, month) {
  if (month === 1) return isLeapYear(year) ? 29 : 28;
  return [31, 0, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month];
}

/**
 * Exactly 42 calendar cells (6 weeks) for a month. Monday-first by default;
 * pass weekStartsOn=0 for the original clock's Sunday-first calendar.
 *
 * Cells belonging to adjacent months are null. Day numbers are local calendar
 * days, so no timezone offset can move the grid.
 */
export function calendarCells(year, month, weekStartsOn = 1) {
  if (!Number.isInteger(year)) {
    throw new TypeError('calendarCells: year must be an integer');
  }
  if (!Number.isInteger(month) || month < 0 || month > 11) {
    throw new TypeError('calendarCells: month must be an integer from 0 to 11');
  }
  if (weekStartsOn !== 0 && weekStartsOn !== 1) {
    throw new TypeError('calendarCells: weekStartsOn must be 0 (Sunday) or 1 (Monday)');
  }

  const first = new Date(0);
  first.setFullYear(year, month, 1);
  first.setHours(0, 0, 0, 0);
  const firstOffset = (first.getDay() - weekStartsOn + 7) % 7;
  const totalDays = daysInMonth(year, month);
  const cells = new Array(42).fill(null);

  for (let day = 1; day <= totalDays; day += 1) {
    cells[firstOffset + day - 1] = day;
  }

  return cells;
}

/**
 * Calendar month offset without end-of-month rollover.
 *
 * Adding one month to January 31 yields February, never March.
 */
export function monthAtOffset(date, offset) {
  assertValidDate(date, 'monthAtOffset');
  if (!Number.isInteger(offset)) {
    throw new TypeError('monthAtOffset: offset must be an integer');
  }

  const total = date.getFullYear() * 12 + date.getMonth() + offset;
  const year = Math.floor(total / 12);
  const month = total - year * 12;

  return { year, month };
}

/**
 * Unique pose indices (0..9), five by default, shuffled with Fisher-Yates.
 *
 * random is injectable so tests can use a deterministic source.
 */
export function createCast(random = Math.random, count = 5) {
  if (typeof random !== 'function') {
    throw new TypeError('createCast: random must be a function');
  }
  if (!Number.isInteger(count) || count < 1 || count > 10) {
    throw new TypeError('createCast: count must be an integer from 1 to 10');
  }

  const poses = Array.from({ length: 10 }, (_, index) => index);

  for (let i = poses.length - 1; i > 0; i -= 1) {
    const sample = random();
    if (typeof sample !== 'number' || Number.isNaN(sample)) {
      throw new TypeError('createCast: random must return a number');
    }
    // Clamp so an injected RNG returning exactly 1 stays in bounds.
    const bounded = Math.min(Math.max(sample, 0), 0.9999999999999999);
    const j = Math.floor(bounded * (i + 1));
    const tmp = poses[i];
    poses[i] = poses[j];
    poses[j] = tmp;
  }

  return poses.slice(0, count);
}
