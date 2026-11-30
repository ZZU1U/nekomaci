import test from 'node:test';
import assert from 'node:assert/strict';
import {
  STATS_COMMAND,
  STATS_INTERVAL_MS,
  STATS_OS_NAME,
  createStatsSampler,
  isStatsData,
  parseCpuPercent,
  parseDiskPercent,
  parseMemoryPercent,
  parseOsVersion,
  parseStatsOutput,
} from '../uebersicht-widgets/lib/companion/system-stats.js';

const SAMPLED_AT = '2026-12-01T00:00:00.000Z';

// Two top snapshots. The parser must use the last "CPU usage" line (the second
// snapshot), i.e. 20% busy here, not the 10% of the first snapshot.
const TOP_TWO_SAMPLES = [
  'Processes: 500 total, 2 running, 498 sleeping, 2500 threads',
  '2026/12/01 01:00:00',
  'Load Avg: 1.25, 1.10, 0.95',
  'CPU usage: 5.00% user, 5.00% sys, 90.00% idle',
  'PhysMem: 12G used (2000M wired), 9000M unused.',
  '',
  'Processes: 500 total, 2 running, 498 sleeping, 2500 threads',
  '2026/12/01 01:00:01',
  'Load Avg: 1.30, 1.12, 0.96',
  'CPU usage: 12.50% user, 7.50% sys, 80.00% idle',
].join('\n');

const TOP_10_PERCENT = 'CPU usage: 5.00% user, 5.00% sys, 90.00% idle';

const VM_STAT = [
  'Mach Virtual Memory Statistics: (page size of 16384 bytes)',
  'Pages free:                                     1000.',
  'Pages active:                                   1000.',
  'Pages inactive:                                 2000.',
  'Pages speculative:                               100.',
  'Pages throttled:                                   0.',
  'Pages wired down:                                500.',
  'Pages purgeable:                                  10.',
  'File-backed pages:                               300.',
  'Anonymous pages:                                2500.',
  'Pages stored in compressor:                      700.',
  'Pages occupied by compressor:                    500.',
  'Swapins:                                           0.',
].join('\n');

// 10,000 pages total: 1000 active + 500 wired + 500 compressed = 20%.
const HW_LINES = '163840000\n16384';

const DF_DATA = [
  'Filesystem     1024-blocks      Used Available Capacity  Mounted on',
  '/dev/disk3s5     239362496 177546396  34041924    84%    /System/Volumes/Data',
].join('\n');

const DF_ROOT = [
  'Filesystem     1024-blocks      Used Available Capacity  Mounted on',
  '/dev/disk3s1s1   239362496  13335968  34041832    29%    /',
].join('\n');

const SW_VERS = ['ProductName:\t\tmacOS', 'ProductVersion:\t\t14.5', 'BuildVersion:\t\t23F79'].join('\n');

function frameSections({ cpu = TOP_TWO_SAMPLES, mem = VM_STAT, hw = HW_LINES, disk = DF_DATA, os = SW_VERS } = {}) {
  return [
    'NEKOMACI_STATS_BEGIN',
    'NEKOMACI_CPU_BEGIN',
    cpu,
    'NEKOMACI_CPU_END',
    'NEKOMACI_MEM_BEGIN',
    mem,
    'NEKOMACI_MEM_END',
    'NEKOMACI_HW_BEGIN',
    hw,
    'NEKOMACI_HW_END',
    'NEKOMACI_DISK_BEGIN',
    disk,
    'NEKOMACI_DISK_END',
    'NEKOMACI_OS_BEGIN',
    os,
    'NEKOMACI_OS_END',
    'NEKOMACI_STATS_END',
  ].join('\n');
}

function fakeTimers() {
  let now = 0;
  let nextId = 1;
  const pending = new Map();
  return {
    setTimer(callback, delay) {
      const id = nextId++;
      pending.set(id, { callback, at: now + delay });
      return id;
    },
    clearTimer(id) {
      pending.delete(id);
    },
    advance(ms) {
      now += ms;
      const due = [...pending.entries()]
        .filter(([, timer]) => timer.at <= now)
        .sort((a, b) => a[1].at - b[1].at);
      for (const [id, timer] of due) {
        if (!pending.has(id)) continue;
        pending.delete(id);
        timer.callback();
      }
    },
    pendingCount() {
      return pending.size;
    },
    pendingDelays() {
      return [...pending.values()].map((timer) => timer.at - now);
    },
  };
}

const flush = () => new Promise((resolve) => setImmediate(resolve));

function makeSampler({ run, isConnected, now } = {}) {
  const clock = fakeTimers();
  const posted = [];
  const state = { connected: true };
  let calls = 0;
  const sampler = createStatsSampler({
    run: run
      ? async (command) => {
          calls += 1;
          return run(command);
        }
      : async (command) => {
          calls += 1;
          assert.equal(command, STATS_COMMAND);
          return frameSections();
        },
    post: (message) => posted.push(message),
    isConnected: () => (typeof isConnected === 'function' ? isConnected(state) : state.connected),
    setTimer: clock.setTimer,
    clearTimer: clock.clearTimer,
    now: typeof now === 'function' ? now : () => SAMPLED_AT,
  });
  return {
    clock,
    posted,
    sampler,
    state,
    get calls() {
      return calls;
    },
  };
}

test('the probe is one fixed read-only command with no interpolated input', () => {
  assert.equal(STATS_INTERVAL_MS, 15000);
  assert.equal(STATS_OS_NAME, 'macOS');
  assert.match(STATS_COMMAND, /top -l 2 -s 1 -n 0/);
  assert.ok(
    STATS_COMMAND.includes("/usr/bin/top -l 2 -s 1 -n 0 2>/dev/null | /usr/bin/awk '/^CPU usage:/{print}'"),
    'top output must be filtered to CPU usage lines so no other host summary is captured',
  );
  assert.match(STATS_COMMAND, /vm_stat/);
  assert.match(STATS_COMMAND, /sysctl -n hw\.memsize hw\.pagesize/);
  assert.match(STATS_COMMAND, /df -Pk \/System\/Volumes\/Data/);
  assert.match(STATS_COMMAND, /\|\| \/bin\/df -Pk \//);
  assert.match(STATS_COMMAND, /sw_vers/);
  for (const marker of [
    'NEKOMACI_STATS_BEGIN',
    'NEKOMACI_STATS_END',
    'NEKOMACI_CPU_BEGIN',
    'NEKOMACI_CPU_END',
    'NEKOMACI_MEM_BEGIN',
    'NEKOMACI_MEM_END',
    'NEKOMACI_HW_BEGIN',
    'NEKOMACI_HW_END',
    'NEKOMACI_DISK_BEGIN',
    'NEKOMACI_DISK_END',
    'NEKOMACI_OS_BEGIN',
    'NEKOMACI_OS_END',
  ]) {
    assert.ok(STATS_COMMAND.includes(marker), `missing ${marker}`);
  }
  // Fixed text: no variables, command substitution or backticks.
  assert.ok(!STATS_COMMAND.includes('${'));
  assert.ok(!STATS_COMMAND.includes('$('));
  assert.ok(!STATS_COMMAND.includes('`'));
});

test('CPU uses the second top snapshot, never the first', () => {
  assert.equal(parseCpuPercent(TOP_TWO_SAMPLES), 20);
  assert.equal(parseCpuPercent(TOP_10_PERCENT), 10);
  assert.equal(parseCpuPercent('Processes: 1 total\nno cpu here'), null);
  assert.equal(parseCpuPercent('CPU usage: 0.00% user, 0.00% sys, 150.00% idle'), null);
  assert.equal(parseCpuPercent('CPU usage: 100.00% user, 0.00% sys, 0.00% idle'), 100);
  assert.equal(parseCpuPercent(undefined), null);
});

test('CPU parsing still works on awk-filtered output and treats empty output as missing', () => {
  const filteredOnlyCpu = [
    'CPU usage: 5.00% user, 5.00% sys, 90.00% idle',
    'CPU usage: 12.50% user, 7.50% sys, 80.00% idle',
  ].join('\n');
  assert.equal(parseCpuPercent(filteredOnlyCpu), 20);
  // A failed top (or a filter that matches nothing) must stay missing, not 0.
  assert.equal(parseCpuPercent(''), null);
  assert.equal(parseCpuPercent('\n\n'), null);
});

test('memory is active + wired + compressed over physical RAM', () => {
  assert.equal(parseMemoryPercent(VM_STAT, HW_LINES), 20);
  // Page size can come from sysctl when the vm_stat header is unavailable.
  const headerless = VM_STAT.split('\n').slice(1).join('\n');
  assert.equal(parseMemoryPercent(headerless, HW_LINES), 20);
  // Clamped at 100 rather than reporting an impossible number.
  const huge = VM_STAT.replace('Pages active:                                   1000.', 'Pages active:                              900000.');
  assert.equal(parseMemoryPercent(huge, HW_LINES), 100);
  assert.equal(parseMemoryPercent(VM_STAT.replace('Pages wired down:                                500.', ''), HW_LINES), null);
  assert.equal(parseMemoryPercent(VM_STAT.replace('Pages occupied by compressor:                    500.', ''), HW_LINES), null);
  assert.equal(parseMemoryPercent(VM_STAT, 'not-a-size\n16384'), null);
  assert.equal(parseMemoryPercent(headerless, '163840000\n0'), null);
  assert.equal(parseMemoryPercent(null, HW_LINES), null);
});

test('disk uses the data volume row and accepts the root fallback', () => {
  const data = parseDiskPercent(DF_DATA);
  assert.ok(Math.abs(data - 83.913) < 0.01);
  const root = parseDiskPercent(DF_ROOT);
  assert.ok(Math.abs(root - 28.146) < 0.01);
  assert.equal(parseDiskPercent('Filesystem 1024-blocks Used Available Capacity Mounted on'), null);
  assert.equal(parseDiskPercent('total nonsense 1 2 3 4% 5 6'), null);
  assert.equal(parseDiskPercent(''), null);
  assert.equal(parseDiskPercent(123), null);
});

test('OS version is restricted to digits and dots', () => {
  assert.equal(parseOsVersion(SW_VERS), '14.5');
  assert.equal(parseOsVersion('ProductVersion:\t14'), '14');
  assert.equal(parseOsVersion('ProductVersion:\t14.6.1\nBuildVersion:\t23G93'), '14.6.1');
  assert.equal(parseOsVersion('ProductVersion:\t14.5 beta'), null);
  assert.equal(parseOsVersion('ProductVersion:\t'), null);
  assert.equal(parseOsVersion('nothing here'), null);
});

test('the framed aggregate parses into a complete, validated payload', () => {
  const data = parseStatsOutput(frameSections(), SAMPLED_AT);
  assert.deepEqual(data, {
    cpuPercent: 20,
    memoryPercent: 20,
    diskPercent: parseDiskPercent(DF_DATA),
    osName: 'macOS',
    osVersion: '14.5',
    sampledAt: SAMPLED_AT,
  });
});

test('banners and EXIT output around the sentinel frame are ignored', () => {
  const noisy = `Welcome to my shell!\n${frameSections()}\nGoodbye from my shell\n`;
  assert.equal(parseStatsOutput(noisy, SAMPLED_AT).cpuPercent, 20);
  const crlf = frameSections().replace(/\n/g, '\r\n');
  assert.equal(parseStatsOutput(crlf, SAMPLED_AT).osVersion, '14.5');
});

test('missing or malformed sections never produce fabricated values', () => {
  assert.equal(parseStatsOutput(frameSections().replace('NEKOMACI_STATS_END', '[cut off]'), SAMPLED_AT), null);
  assert.equal(parseStatsOutput(frameSections().replace('NEKOMACI_CPU_BEGIN\n', ''), SAMPLED_AT), null);
  assert.equal(
    parseStatsOutput(frameSections({ cpu: 'CPU usage: not a percentage' }), SAMPLED_AT),
    null,
  );
  assert.equal(
    parseStatsOutput(frameSections({ mem: VM_STAT.replace('Pages active:', 'Pages nope:') }), SAMPLED_AT),
    null,
  );
  assert.equal(parseStatsOutput(frameSections({ disk: 'Filesystem 1024-blocks Used' }), SAMPLED_AT), null);
  assert.equal(parseStatsOutput(frameSections({ os: 'ProductVersion:\tnot-a-version' }), SAMPLED_AT), null);
  assert.equal(parseStatsOutput(frameSections(), 'not a timestamp'), null);
  assert.equal(parseStatsOutput(null, SAMPLED_AT), null);
  assert.equal(parseStatsOutput(42, SAMPLED_AT), null);
});

test('isStatsData rejects every out-of-contract shape', () => {
  const valid = {
    cpuPercent: 20,
    memoryPercent: 30,
    diskPercent: 40,
    osName: 'macOS',
    osVersion: '14.5',
    sampledAt: SAMPLED_AT,
  };
  assert.equal(isStatsData(valid), true);
  for (const key of ['cpuPercent', 'memoryPercent', 'diskPercent']) {
    assert.equal(isStatsData({ ...valid, [key]: Number.NaN }), false);
    assert.equal(isStatsData({ ...valid, [key]: Number.POSITIVE_INFINITY }), false, key);
    assert.equal(isStatsData({ ...valid, [key]: -1 }), false, key);
    assert.equal(isStatsData({ ...valid, [key]: 100.01 }), false, key);
    assert.equal(isStatsData({ ...valid, [key]: '20' }), false, key);
  }
  assert.equal(isStatsData({ ...valid, osName: 'Linux' }), false);
  assert.equal(isStatsData({ ...valid, osVersion: '14.5 beta' }), false);
  assert.equal(isStatsData({ ...valid, osVersion: '1'.repeat(33) }), false);
  assert.equal(isStatsData({ ...valid, sampledAt: 'yesterday' }), false);
  assert.equal(isStatsData({ ...valid, sampledAt: '2026-13-40T00:00:00.000Z' }), false);
  assert.equal(isStatsData({ ...valid, cpuPercent: 20.0001 }), true);
  assert.equal(isStatsData(null), false);
  assert.equal(isStatsData([]), false);
  assert.equal(isStatsData('stats'), false);
});

test('sampling stays completely idle without an explicit boolean subscription', async () => {
  const h = makeSampler();
  h.sampler.subscribe(false);
  h.clock.advance(60000);
  await flush();
  assert.deepEqual(h.posted, []);
  assert.equal(h.calls, 0);
  assert.equal(h.clock.pendingCount(), 0);
});

test('enable samples immediately, then every 15s, with loading then live', async () => {
  const h = makeSampler();
  h.sampler.subscribe(true);
  assert.equal(h.calls, 1);
  assert.deepEqual(h.posted.map((message) => message.status), ['loading']);
  assert.equal(h.clock.pendingCount(), 0, 'no timer while the first sample is pending');
  await flush();
  assert.deepEqual(h.posted.map((message) => message.status), ['loading', 'live']);
  const live = h.posted[1];
  assert.equal(live.type, 'nekomaci:stats');
  assert.equal(live.data.sampledAt, SAMPLED_AT);
  assert.equal(live.data.cpuPercent, 20);
  assert.deepEqual(h.clock.pendingDelays(), [STATS_INTERVAL_MS]);
  h.clock.advance(STATS_INTERVAL_MS - 1);
  await flush();
  assert.equal(h.calls, 1);
  h.clock.advance(1);
  await flush();
  assert.equal(h.calls, 2);
  assert.equal(h.posted.filter((message) => message.status === 'live').length, 2);
});

test('samples never overlap even when a probe is slow', async () => {
  const resolvers = [];
  const h = makeSampler({
    run: () => new Promise((resolve) => resolvers.push(resolve)),
  });
  h.sampler.subscribe(true);
  assert.equal(h.calls, 1);
  h.clock.advance(STATS_INTERVAL_MS * 4);
  assert.equal(h.calls, 1, 'no second probe while the first is pending');
  assert.equal(h.clock.pendingCount(), 0);
  resolvers[0](frameSections());
  await flush();
  assert.equal(h.clock.pendingCount(), 1);
  assert.deepEqual(h.clock.pendingDelays(), [STATS_INTERVAL_MS]);
});

test('unsubscribe clears the timer immediately and ignores a pending result', async () => {
  const resolvers = [];
  const h = makeSampler({
    run: () => new Promise((resolve) => resolvers.push(resolve)),
  });
  h.sampler.subscribe(true);
  assert.deepEqual(h.posted.map((message) => message.status), ['loading']);
  h.sampler.subscribe(false);
  assert.equal(h.clock.pendingCount(), 0);
  resolvers[0](frameSections());
  await flush();
  assert.deepEqual(h.posted.map((message) => message.status), ['loading'], 'stale live must not be posted');
  assert.equal(h.clock.pendingCount(), 0);
  h.clock.advance(STATS_INTERVAL_MS * 3);
  await flush();
  assert.equal(h.calls, 1);
});

test('unsubscribe after a live sample removes the scheduled timer', async () => {
  const h = makeSampler();
  h.sampler.subscribe(true);
  await flush();
  assert.equal(h.clock.pendingCount(), 1);
  h.sampler.subscribe(false);
  assert.equal(h.clock.pendingCount(), 0);
  h.clock.advance(STATS_INTERVAL_MS * 3);
  await flush();
  assert.equal(h.calls, 1);
  assert.equal(h.posted.filter((message) => message.status === 'live').length, 1);
});

test('resubscribing while a probe is pending ignores the stale reading', async () => {
  const resolvers = [];
  const h = makeSampler({
    run: () => new Promise((resolve) => resolvers.push(resolve)),
  });
  h.sampler.subscribe(true);
  h.sampler.subscribe(false);
  h.sampler.subscribe(true);
  assert.deepEqual(h.posted.map((message) => message.status), ['loading', 'loading']);
  assert.equal(h.calls, 1, 'the pending probe must finish before the fresh one starts');
  resolvers[0](frameSections({ cpu: TOP_10_PERCENT }));
  await flush();
  assert.equal(h.calls, 2);
  resolvers[1](frameSections({ cpu: TOP_TWO_SAMPLES }));
  await flush();
  const live = h.posted.filter((message) => message.status === 'live');
  assert.equal(live.length, 1);
  assert.equal(live[0].data.cpuPercent, 20, 'only the current generation is reported');
});

test('malformed output reports error, never a guessed value, and retries', async () => {
  const h = makeSampler({ run: async () => 'garbage without sentinels' });
  h.sampler.subscribe(true);
  await flush();
  assert.deepEqual(h.posted.map((message) => message.status), ['loading', 'error']);
  assert.equal(Object.hasOwn(h.posted[1], 'data'), false);
  assert.equal(h.clock.pendingCount(), 1);
  h.clock.advance(STATS_INTERVAL_MS);
  await flush();
  assert.equal(h.calls, 2);
  assert.deepEqual(h.posted.map((message) => message.status), ['loading', 'error', 'error']);
});

test('a rejected or throwing run reports error without a value', async () => {
  const h = makeSampler({
    run: async () => {
      throw new Error('shell unavailable');
    },
  });
  h.sampler.subscribe(true);
  await flush();
  assert.deepEqual(h.posted.map((message) => message.status), ['loading', 'error']);
  assert.ok(h.posted.every((message) => !Object.hasOwn(message, 'data')));
});

test('a failing clock is reported as error instead of an unhandled rejection', async () => {
  const h = makeSampler({
    now: () => {
      throw new Error('clock failure');
    },
  });
  h.sampler.subscribe(true);
  await flush();
  assert.deepEqual(h.posted.map((message) => message.status), ['loading', 'error']);
  assert.equal(h.clock.pendingCount(), 1);
});

test('a disconnected frame stops before probing and schedules nothing', async () => {
  const h = makeSampler();
  h.state.connected = false;
  h.sampler.subscribe(true);
  assert.equal(h.calls, 0);
  assert.deepEqual(h.posted, []);
  assert.equal(h.clock.pendingCount(), 0);
});

test('a frame that disconnects later stops at the next tick', async () => {
  const h = makeSampler();
  h.sampler.subscribe(true);
  await flush();
  assert.equal(h.calls, 1);
  assert.equal(h.clock.pendingCount(), 1);
  h.state.connected = false;
  h.clock.advance(STATS_INTERVAL_MS);
  await flush();
  assert.equal(h.calls, 1);
  assert.equal(h.clock.pendingCount(), 0);
});

test('browser-only sampling reports unavailable without shell or timers', () => {
  const clock = fakeTimers();
  const posted = [];
  let timerCalls = 0;
  const sampler = createStatsSampler({
    run: undefined,
    post: (message) => posted.push(message),
    setTimer: (callback, delay) => {
      timerCalls += 1;
      return clock.setTimer(callback, delay);
    },
    clearTimer: (id) => clock.clearTimer(id),
  });
  sampler.subscribe(true);
  assert.deepEqual(posted, [{ type: 'nekomaci:stats', status: 'unavailable' }]);
  assert.equal(timerCalls, 0);
  assert.equal(clock.pendingCount(), 0);
});

test('dispose clears the timer and permanently stops sampling', async () => {
  const h = makeSampler();
  h.sampler.subscribe(true);
  await flush();
  assert.equal(h.clock.pendingCount(), 1);
  h.sampler.dispose();
  assert.equal(h.clock.pendingCount(), 0);
  h.clock.advance(STATS_INTERVAL_MS * 3);
  await flush();
  assert.equal(h.calls, 1);
  h.sampler.subscribe(true);
  assert.equal(h.calls, 1);
});

test('the sampler rejects missing options instead of arming silently', () => {
  assert.throws(() => createStatsSampler({ run: () => '' }), /post must be a function/);
  assert.throws(
    () => createStatsSampler({ run: () => '', post: () => {}, intervalMs: 0 }),
    /intervalMs must be a positive number/,
  );
});
