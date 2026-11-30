// Übersicht is only a desktop host. The clock runs in its own local document.
// No recurring shell commands, remote fonts, packages, or build step.
import { attachHost } from './lib/companion/host.js';
import { run } from 'uebersicht';

// Bump this when shipping static scene changes so React remounts the iframe.
const SCENE_REVISION = 'open-zero-counter-4';
export const refreshFrequency = false;
export const className = `
  bottom: 0;
  left: 0;
  pointer-events: none;
`;

const frameFor = (event) => event.currentTarget.closest('[data-nekomaci-host]').querySelector('iframe');
const relay = (event, type) => {
  const frame = frameFor(event);
  const box = frame.getBoundingClientRect();
  frame.contentWindow.postMessage({type, x:event.clientX-box.left, y:event.clientY-box.top, deltaY:event.deltaY || 0},window.location.origin);
};

export const render = () => (
  <div data-nekomaci-host="" style={{
      position: 'fixed', bottom: 20, left: 20,
      width: 800, height: 310,
      maxWidth: 'calc(100vw - 40px)', maxHeight: 'calc(100vh - 40px)',
      pointerEvents: 'none',
    }}>
    {/* React 16 can miss about:blank's initial load event. A nonempty inert
        data document reliably starts host discovery without executing the SPA. */}
    <iframe
      key={SCENE_REVISION}
      title="Nekomaci desktop companions"
      src="data:text/html,%3C!doctype%20html%3E%3Ctitle%3ENekomaci%20loading%3C/title%3E"
      onLoad={(event) => attachHost(event.currentTarget,{run})}
      style={{width: '100%', height: '100%', border: 0, background: 'transparent', pointerEvents: 'none'}}
    />
    <div data-nekomaci-error="" role="alert" style={{display:'none',position:'absolute',left:16,bottom:24,padding:12,background:'#fffdf7',color:'#454344',fontFamily:'monospace',fontSize:11}} />
    {/* Keep pointer handling in Übersicht's native React layer. Iframe clicks
        otherwise pass through on some versions. The scene owns all hit targets. */}
    <div aria-hidden="true" style={{position:'absolute',inset:0,pointerEvents:'auto'}}
      onClick={(event) => relay(event,'nekomaci:click')}
      onWheel={(event) => {event.preventDefault();relay(event,'nekomaci:scroll');}}
    />
  </div>
);
