// Nekomaci — native macOS system stats.
//
// Pure parsers plus one small, opt-in sampler. Nothing here touches the DOM,
// and no shell command runs until a caller explicitly subscribes. host.js owns
// the postMessage channel; this module owns the fixed read-only probe and the
// validation of everything that comes back.
//
// Übersicht's `run` does not expose an exit status, and login shells may print
// banners/EXIT output around a command. A reading is therefore trusted only
// when it appears inside the explicit BEGIN/END frame below. A missing or
// malformed section produces null, never a guessed number.

export const STATS_INTERVAL_MS = 15000;
export const STATS_OS_NAME = 'macOS';

// Fixed command. No caller input is ever interpolated into it.
//
// * top -l 2 -s 1 -n 0, filtered by awk — two samples one second apart. awk
//   keeps only the "CPU usage" lines, so the captured host output never
//   contains unrelated process/network/disk summary headers. The parser keeps
//   the last line, i.e. the second snapshot (recent CPU, not uptime). A failed
//   top yields no CPU lines, which the parser treats as missing (error), not 0.
// * vm_stat + sysctl hw.memsize/hw.pagesize — physical memory pages.
// * df -Pk /System/Volumes/Data, falling back to / — data volume capacity.
// * sw_vers — the OS version string.
//
// Only built-in macOS tools are used. No identifiers, process lists, network
// data or user-provided text is collected.
export const STATS_COMMAND = [
  'export LC_ALL=C',
  "printf '\\nNEKOMACI_STATS_BEGIN\\n'",
  "printf 'NEKOMACI_CPU_BEGIN\\n'",
  "/usr/bin/top -l 2 -s 1 -n 0 2>/dev/null | /usr/bin/awk '/^CPU usage:/{print}'",
  "printf 'NEKOMACI_CPU_END\\n'",
  "printf 'NEKOMACI_MEM_BEGIN\\n'",
  '/usr/bin/vm_stat 2>/dev/null',
  "printf 'NEKOMACI_MEM_END\\n'",
  "printf 'NEKOMACI_HW_BEGIN\\n'",
  '/usr/sbin/sysctl -n hw.memsize hw.pagesize 2>/dev/null',
  "printf 'NEKOMACI_HW_END\\n'",
  "printf 'NEKOMACI_DISK_BEGIN\\n'",
  '/bin/df -Pk /System/Volumes/Data 2>/dev/null || /bin/df -Pk / 2>/dev/null',
  "printf 'NEKOMACI_DISK_END\\n'",
  "printf 'NEKOMACI_OS_BEGIN\\n'",
  '/usr/bin/sw_vers 2>/dev/null',
  "printf 'NEKOMACI_OS_END\\n'",
  "printf 'NEKOMACI_STATS_END\\n'",
].join('\n');

const ISO_TIMESTAMP = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?Z$/;
const OS_VERSION = /^\d+(?:\.\d+)*$/;
const MAX_OS_VERSION_LENGTH = 32;

const clampPercent = (value) => Math.min(100, Math.max(0, value));

const isPercent = (value) =>
  typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 100;

/**
 * Concatenate parser sections without a leading newline: the BEGIN marker and
 * its newline are consumed, and END must follow. Returns null when either
 * marker is missing. Text outside the frame is ignored.
 */
function between(text, begin, end) {
  if (typeof text !== 'string') return null;
  const start = text.indexOf(begin);
  if (start < 0) return null;
  const contentStart = start + begin.length;
  const stop = text.indexOf(end, contentStart);
  if (stop < 0) return null;
  return text.slice(contentStart, stop);
}

function vmPage(text, label) {
  const match = text.match(new RegExp(`^${label}:[ \\t]+([0-9]+)\\.?[ \\t]*$`, 'm'));
  return match ? Number(match[1]) : null;
}

function rightAlignedInteger(line) {
  const trimmed = String(line ?? '').trim();
  return /^\d+$/.test(trimmed) ? Number(trimmed) : null;
}

/**
 * Recent CPU usage from the last "CPU usage" sample in `top -l 2 -s 1 -n 0`.
 * Busy = 100 - idle, so rounding in the user/sys columns cannot push the
 * result outside 0..100.
 */
export function parseCpuPercent(topOutput) {
  if (typeof topOutput !== 'string') return null;
  const pattern =
    /CPU usage:[ \t]*([0-9]+(?:\.[0-9]+)?)%[ \t]+user,[ \t]*([0-9]+(?:\.[0-9]+)?)%[ \t]+sys,[ \t]*([0-9]+(?:\.[0-9]+)?)%[ \t]+idle/g;
  const matches = [...topOutput.matchAll(pattern)];
  if (matches.length === 0) return null;
  const idle = Number(matches[matches.length - 1][3]);
  if (!Number.isFinite(idle) || idle < 0 || idle > 100) return null;
  return clampPercent(100 - idle);
}

/**
 * Physical RAM in use.
 *
 * Definition: used = (Pages active + Pages wired down + Pages occupied by
 * compressor) * page size. Free, inactive, speculative and purgeable pages are
 * treated as reclaimable and are not counted. "Pages occupied by compressor"
 * is the physical footprint of compressed memory, not its uncompressed size.
 * This is a deliberate committed-memory measure; it is not Activity Monitor's
 * "Memory Used" and makes no claim to match it.
 *
 * `vmStat` is the full vm_stat output (the page size comes from its header);
 * `hw` is `sysctl -n hw.memsize hw.pagesize`, two lines. The sysctl page size
 * is a fallback when a vm_stat header is unavailable.
 */
export function parseMemoryPercent(vmStat, hw) {
  if (typeof vmStat !== 'string' || typeof hw !== 'string') return null;
  const active = vmPage(vmStat, 'Pages active');
  const wired = vmPage(vmStat, 'Pages wired down');
  const compressed = vmPage(vmStat, 'Pages occupied by compressor');
  if (active === null || wired === null || compressed === null) return null;

  const hwLines = hw
    .replace(/\r\n?/g, '\n')
    .split('\n')
    .filter((line) => line.trim() !== '');
  const memSize = rightAlignedInteger(hwLines[0]);
  const sysctlPageSize = rightAlignedInteger(hwLines[1]);
  const headerMatch = vmStat.match(/page size of[ \t]+(\d+)[ \t]+bytes/i);
  const pageSize = headerMatch ? Number(headerMatch[1]) : sysctlPageSize;

  if (
    memSize === null ||
    memSize <= 0 ||
    pageSize === null ||
    !Number.isFinite(pageSize) ||
    pageSize <= 0 ||
    pageSize > 1024 * 1024
  ) {
    return null;
  }

  const usedBytes = (active + wired + compressed) * pageSize;
  return clampPercent((usedBytes / memSize) * 100);
}

/**
 * Capacity percentage of the filesystem described by `df -Pk` output. The
 * "Capacity" column is only a sanity check; the number is recomputed from
 * used and available blocks so the result is consistent with the contract.
 * The first well-formed data row wins (data volume, or root on fallback).
 */
export function parseDiskPercent(dfOutput) {
  if (typeof dfOutput !== 'string') return null;
  for (const line of dfOutput.replace(/\r\n?/g, '\n').split('\n')) {
    const fields = line.trim().split(/[ \t]+/);
    if (fields.length < 6) continue;
    if (!/^\d+$/.test(fields[1] ?? '')) continue;
    if (!/^\d+%$/.test(fields[4] ?? '')) continue;
    const used = Number(fields[2]);
    const available = Number(fields[3]);
    if (!Number.isFinite(used) || !Number.isFinite(available)) continue;
    if (used < 0 || available < 0) continue;
    const total = used + available;
    if (total <= 0) continue;
    return clampPercent((used / total) * 100);
  }
  return null;
}

/** ProductVersion only, restricted to digits and dots. */
export function parseOsVersion(swVersOutput) {
  if (typeof swVersOutput !== 'string') return null;
  const match = swVersOutput.match(/^ProductVersion:[ \t]*(\S+)[ \t]*$/m);
  if (!match) return null;
  const version = match[1];
  if (version.length > MAX_OS_VERSION_LENGTH) return null;
  return OS_VERSION.test(version) ? version : null;
}

/**
 * Validate a complete stats payload. Kept separate from parsing so a caller
 * can defensively check anything before posting it to the scene.
 */
export function isStatsData(value) {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return false;
  if (value.osName !== STATS_OS_NAME) return false;
  if (!isPercent(value.cpuPercent)) return false;
  if (!isPercent(value.memoryPercent)) return false;
  if (!isPercent(value.diskPercent)) return false;
  if (typeof value.osVersion !== 'string') return false;
  if (value.osVersion.length > MAX_OS_VERSION_LENGTH) return false;
  if (!OS_VERSION.test(value.osVersion)) return false;
  if (typeof value.sampledAt !== 'string' || !ISO_TIMESTAMP.test(value.sampledAt)) return false;
  return Number.isFinite(Date.parse(value.sampledAt));
}

/**
 * Parse one framed run() result. Returns a fully validated stats object or
 * null when any marker/value is missing or malformed. Never invents a field.
 */
export function parseStatsOutput(output, sampledAt = new Date().toISOString()) {
  if (typeof output !== 'string') return null;
  const text = output.replace(/\r\n?/g, '\n');
  const frame = between(text, 'NEKOMACI_STATS_BEGIN', 'NEKOMACI_STATS_END');
  if (frame === null) return null;

  const data = {
    cpuPercent: parseCpuPercent(between(frame, 'NEKOMACI_CPU_BEGIN', 'NEKOMACI_CPU_END')),
    memoryPercent: parseMemoryPercent(
      between(frame, 'NEKOMACI_MEM_BEGIN', 'NEKOMACI_MEM_END'),
      between(frame, 'NEKOMACI_HW_BEGIN', 'NEKOMACI_HW_END'),
    ),
    diskPercent: parseDiskPercent(between(frame, 'NEKOMACI_DISK_BEGIN', 'NEKOMACI_DISK_END')),
    osName: STATS_OS_NAME,
    osVersion: parseOsVersion(between(frame, 'NEKOMACI_OS_BEGIN', 'NEKOMACI_OS_END')),
    sampledAt,
  };

  return isStatsData(data) ? data : null;
}

/**
 * Opt-in stats sampler.
 *
 * subscribe(true) samples immediately and then every `intervalMs` after each
 * sample completes, so shell probes never overlap. subscribe(false) stops
 * immediately, disposes any pending result, and clears the timer. A pending
 * result that finishes after a stop/resubscribe is ignored (never posted).
 * Sampling also stops as soon as `isConnected()` turns false.
 *
 * `setTimer`/`clearTimer`/`now` are injectable so Node tests can run without
 * real time or shell access.
 */
export function createStatsSampler(options = {}) {
  const {
    run,
    post,
    isConnected = () => true,
    intervalMs = STATS_INTERVAL_MS,
    setTimer = (callback, delay) => setTimeout(callback, delay),
    clearTimer = (id) => clearTimeout(id),
    now = () => new Date().toISOString(),
  } = options;

  if (typeof post !== 'function') {
    throw new TypeError('createStatsSampler: post must be a function');
  }
  if (!Number.isFinite(intervalMs) || intervalMs <= 0) {
    throw new TypeError('createStatsSampler: intervalMs must be a positive number');
  }
  if (typeof setTimer !== 'function' || typeof clearTimer !== 'function') {
    throw new TypeError('createStatsSampler: timers must be functions');
  }

  let enabled = false;
  let disposed = false;
  let inFlight = false;
  let timer = null;
  let generation = 0;

  const emit = (status, data) => {
    const message = { type: 'nekomaci:stats', status };
    if (data !== undefined) message.data = data;
    try {
      post(message);
    } catch {
      // The host window can go away between a sample and its result.
    }
  };

  const connected = () => {
    try {
      return Boolean(isConnected());
    } catch {
      return false;
    }
  };

  function clearTimerIfAny() {
    if (timer !== null) {
      clearTimer(timer);
      timer = null;
    }
  }

  function stop() {
    if (!enabled) {
      clearTimerIfAny();
      return;
    }
    enabled = false;
    generation += 1; // invalidate a pending sample's result
    clearTimerIfAny();
  }

  function schedule() {
    if (!enabled || disposed || inFlight || timer !== null) return;
    if (!connected()) {
      stop();
      return;
    }
    timer = setTimer(sample, intervalMs);
  }

  async function sample() {
    timer = null;
    if (!enabled || disposed) return;
    if (!connected()) {
      stop();
      return;
    }
    if (inFlight) {
      schedule();
      return;
    }

    inFlight = true;
    const ticket = generation;
    let output = null;
    try {
      output = await run(STATS_COMMAND);
    } catch {
      output = null;
    }
    inFlight = false;

    if (disposed || !enabled) return;
    if (!connected()) {
      stop();
      return;
    }
    if (ticket !== generation) {
      // A stop/resubscribe happened while the shell was pending. Discard the
      // stale reading and start the current generation right away.
      sample();
      return;
    }

    let data = null;
    if (typeof output === 'string') {
      try {
        data = parseStatsOutput(output, now());
      } catch {
        // A bad clock or parser surprise is still just an error status.
        data = null;
      }
    }
    if (data) {
      emit('live', data);
    } else {
      // A failed or malformed command never yields a guessed value.
      emit('error');
    }
    if (enabled && !disposed) schedule();
  }

  function start() {
    if (disposed || enabled) return;
    if (typeof run !== 'function') {
      // Browser-only host: report honestly, and start no shell or timer.
      emit('unavailable');
      return;
    }
    if (!connected()) return;
    enabled = true;
    generation += 1;
    emit('loading');
    if (!inFlight) sample();
    // If an older sample is still pending, its stale completion starts this
    // generation after the current shell probe has finished (no overlap).
  }

  return {
    subscribe(value) {
      if (value === true) start();
      else if (value === false) stop();
    },
    dispose() {
      disposed = true;
      stop();
    },
  };
}
