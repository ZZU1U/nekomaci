// A tiny same-origin bridge. The host can be Übersicht or any iframe container.
// Support both the new per-widget install and the legacy widgets-root symlink.
import { normalizeSettings } from './core.js';
import { STATS_INTERVAL_MS, createStatsSampler } from './system-stats.js';

const attached = new WeakSet();
const attempted = new WeakMap();
const states = new WeakMap();
const appMarker = 'name="nekomaci-app" content="3"';
let writeQueue = Promise.resolve();

const defaultTimers = {
  setTimer: (callback, delay) => setTimeout(callback, delay),
  clearTimer: (id) => clearTimeout(id),
};

function isAppDocument(frame) {
  try {
    return Boolean(frame.contentDocument?.querySelector('meta[name="nekomaci-app"][content="3"]'));
  } catch {
    // Cross-origin documents are never accepted.
    return false;
  }
}

function statsFor(frame, state) {
  if (state.stats && state.statsRun !== state.run) {
    state.stats.dispose();
    state.stats = null;
  }
  if (!state.stats) {
    state.statsRun = state.run;
    state.stats = createStatsSampler({
      run: state.run,
      post: (payload) => {
        if (!frame.isConnected) return;
        frame.contentWindow.postMessage(payload, location.origin);
      },
      isConnected: () => frame.isConnected,
      setTimer: state.timers.setTimer,
      clearTimer: state.timers.clearTimer,
    });
  }
  return state.stats;
}

async function findAppURL() {
  // Übersicht rejects same-origin HEAD and returns its SPA shell with HTTP 200
  // for missing files. A successful GET is not enough: verify our unique marker.
  for (const path of ['/nekomaci/lib/companion/index.html','/lib/companion/index.html']) {
    const url = new URL(path,location.origin);
    const response = await fetch(url,{cache:'no-store'});
    if (response.ok && (await response.text()).includes(appMarker)) {
      url.search = '?widget&hosted';
      return url;
    }
  }
  throw new Error('Nekomaci scene not found. Check the widget link and refresh Übersicht.');
}

export async function attachHost(frame, {run,timers} = {}) {
  const activeTimers = {
    setTimer: typeof timers?.setTimer === 'function' ? timers.setTimer : defaultTimers.setTimer,
    clearTimer: typeof timers?.clearTimer === 'function' ? timers.clearTimer : defaultTimers.clearTimer,
  };
  let state = states.get(frame);
  if (!state) {
    state = { verified:false, document:null, systemStats:undefined, run, timers:activeTimers, stats:null, statsRun:undefined };
    states.set(frame,state);
    // Keep the bridge run captured at listener creation, exactly as before.
    const settingsRun = run;
    const onMessage = (event) => {
      if (!frame.isConnected) {
        window.removeEventListener('message',onMessage);
        state.verified = false;
        state.stats?.dispose();
        state.stats = null;
        return;
      }
      if (event.source !== frame.contentWindow || event.origin !== location.origin) return;
      const data = event.data;
      if (!data || typeof data !== 'object') return;
      if (data.type === 'nekomaci:stats-subscribe') {
        // Only a verified app document may ask for native sampling, and only a
        // real boolean can enable it. No subscription means no timer and no shell.
        if (typeof data.enabled !== 'boolean') return;
        if (!state.verified || !isAppDocument(frame)) return;
        statsFor(frame,state).subscribe(data.enabled);
        return;
      }
      if (data.type === 'nekomaci:settings' && settingsRun) {
        // All values are normalized enums/numbers/booleans, never arbitrary shell text.
        const dataText = JSON.stringify(normalizeSettings(data.settings));
        const path = frame.src.includes('/nekomaci/lib/') ? 'nekomaci/lib/companion/.settings.json' : 'lib/companion/.settings.json';
        writeQueue = writeQueue.catch(()=>{}).then(()=>settingsRun(`printf '%s\\n' '${dataText}' > '${path}.tmp' && mv -f '${path}.tmp' '${path}' && printf '\\nNEKOMACI_SAVED\\n'`))
          .then(output=>{
            // Übersicht does not propagate shell exit codes; require a success receipt.
            if (!String(output).split(/\r?\n/).some(line=>line.trim()==='NEKOMACI_SAVED')) throw new Error('Missing save receipt');
            frame.contentWindow.postMessage({type:'nekomaci:saved'},location.origin);
          })
          .catch(()=>frame.contentWindow.postMessage({type:'nekomaci:save-failed'},location.origin));
        return;
      }
      if (data.type !== 'nekomaci:resize') return;
      const {width,height,position} = data;
      if (!Number.isFinite(width) || !Number.isFinite(height)) return;
      const w = Math.max(200,Math.min(width,window.innerWidth-40));
      const h = Math.max(120,Math.min(height,window.innerHeight-40));
      const container = frame.parentElement;
      container.style.width = `${w}px`;
      container.style.height = `${h}px`;
      container.style.left = position === 'right' ? 'auto' : position === 'center' ? `calc(50vw - ${w/2}px)` : '20px';
      container.style.right = position === 'right' ? '20px' : 'auto';
    };
    window.addEventListener('message',onMessage);
  } else {
    state.run = run;
    state.timers = activeTimers;
  }

  const appDocument = isAppDocument(frame);
  if (!appDocument) {
    // Start from an inert data document, never an uncertain HTTP URL: loading
    // Übersicht's fallback shell could recursively embed the widget inside itself.
    // A document that is no longer ours must also lose stats capability.
    state.verified = false;
    state.stats?.dispose();
    state.stats = null;
    try {
      const url = await findAppURL();
      if (attempted.get(frame) === url.href) throw new Error('Nekomaci scene did not load. Refresh Übersicht to retry.');
      attempted.set(frame,url.href);
      frame.src = url.href;
    } catch (error) {
      const diagnostic = frame.parentElement.querySelector?.('[data-nekomaci-error]');
      if (diagnostic) { diagnostic.textContent=error.message; diagnostic.style.display='block'; }
    }
    return;
  }

  state.verified = true;
  const documentChanged = state.document !== frame.contentDocument;
  state.document = frame.contentDocument;
  const systemStats = typeof run === 'function';
  const announceCapabilities = documentChanged || state.systemStats !== systemStats;
  state.systemStats = systemStats;
  if (documentChanged && state.stats) {
    // A fresh scene document must subscribe again; never carry the previous
    // document's timer into it.
    state.stats.dispose();
    state.stats = null;
  }
  const diagnostic = frame.parentElement.querySelector?.('[data-nekomaci-error]');
  if (diagnostic) diagnostic.style.display='none';
  frame.contentWindow.postMessage({type:'nekomaci:measure'},location.origin);
  if (announceCapabilities) {
    // Advertise native stats once per verified scene document. Asking for them is
    // still an explicit, revocable subscription from the scene; the bridge never
    // starts a shell timer on its own.
    frame.contentWindow.postMessage({type:'nekomaci:capabilities',systemStats,statsIntervalMs:STATS_INTERVAL_MS},location.origin);
  }
  if (run) {
    const path = frame.src.includes('/nekomaci/lib/') ? 'nekomaci/lib/companion/.settings.json' : 'lib/companion/.settings.json';
    try {
      const saved = await run(`printf '\\nNEKOMACI_SETTINGS='; if [ -f '${path}' ]; then cat '${path}'; else printf '{}'; fi; printf '\\nNEKOMACI_SETTINGS_END\\n'`);
      // Login-shell profiles and EXIT traps may print around the command output.
      const marker = saved.lastIndexOf('NEKOMACI_SETTINGS=');
      const end = saved.lastIndexOf('NEKOMACI_SETTINGS_END');
      const payload = marker < 0 ? saved : saved.slice(marker+'NEKOMACI_SETTINGS='.length,end>marker?end:undefined);
      const settings = normalizeSettings(JSON.parse(payload));
      frame.contentWindow.postMessage({type:'nekomaci:restore',settings},location.origin);
    } catch { frame.contentWindow.postMessage({type:'nekomaci:save-failed'},location.origin); }
  }
}
