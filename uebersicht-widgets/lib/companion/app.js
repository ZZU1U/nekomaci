import { DEFAULTS, PALETTES, normalizeSettings, clockParts, createCast } from './core.js';
import { renderGirl as girl, digitSvg, dateSign } from './sign-art.js';
import { calendarMarkup } from './calendar-view.js';
import { numberSvg, wordSvg } from './reference-lettering.js';
import { CLASSIC_CAST, SAMPLE_STATS, analogSign, metricSign, metricLabel, validStats } from './desk.js';

const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => [...document.querySelectorAll(selector)];
const widget = new URLSearchParams(location.search).has('widget');
if (new URLSearchParams(location.search).has('hosted')) document.documentElement.dataset.hosted = 'true';
const storageKey = 'nekomaci.companions.v3';
// Center new previews, but keep the widget's bottom-left default and saved positions.
const defaults = widget ? DEFAULTS : { ...DEFAULTS, position: 'center' };
let storageAvailable = true;
function readSettings() {
  let raw;
  try { raw = localStorage.getItem(storageKey); }
  catch { storageAvailable = false; return { ...defaults }; }
  try { return normalizeSettings({ ...defaults, ...JSON.parse(raw) }); }
  catch { return { ...defaults }; }
}
let settings = readSettings();
// Match the native clock's first four digits and date holder. On the web,
// use the Mac preview's standing poses for the small Desk readings as well.
let cast = widget ? createCast() : [0, 2, 6, 5, 4];
let deskCast = widget ? [...CLASSIC_CAST] : [4, 2, 3, 0, 5, 6];
let nativeStats = {status:'loading',data:null};
let statsAvailable;
let statsSubscribed = null;
let monthOffset = 0;
let lastMinute = '';
let lastDate = '';
let greetingTimer;
let clockTimer;
let settingsOpen = false;
let durableSaveFailed = false;
const scene = $('#scene');
const preview = $('#desktop-preview');
const sceneSpace = $('#scene-space');
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

function pair(digits, start, caption) {
  return `<div class="scene-group"><div class="pair-girls">${digits.map((digit,i) => girl(cast[start+i],digitSvg(digit),start+i,'time-girl')).join('')}</div><div class="girl-caption">${wordSvg(caption)}<span class="sr-only">${caption}</span></div></div>`;
}

function smallTime(parts) {
  return `${numberSvg(parts.hour+':'+parts.minute)}<span class="sr-only">${parts.hour}:${parts.minute}</span>${settings.hour24?'':` <span class="small-meridiem">${parts.meridiem}</span>`}`;
}
function smallDate(parts) {
  return `${wordSvg(parts.weekday)}<span class="small-date-divider"> / </span>${wordSvg(parts.month)}${numberSvg(parts.day)}<span class="sr-only">${parts.weekday}, ${parts.month} ${parts.day}</span>`;
}
function deskStats() {return widget?nativeStats.data:SAMPLE_STATS;}
function widgetDeskStatus() {
  if(parent===window||statsAvailable===false||nativeStats.status==='unavailable')return {status:'unavailable',text:'LIVE STATS REQUIRE ÜBERSICHT'};
  if(nativeStats.status==='live')return {status:'live',text:'LOCAL SYSTEM STATS · ABOUT EVERY 15 SECONDS'};
  if(nativeStats.status==='error')return {status:'error',text:'STATS UNAVAILABLE · RETRYING LOCALLY'};
  return {status:'loading',text:'READING LOCAL SYSTEM STATS…'};
}
function renderDesk(parts,now) {
  const data=deskStats();
  const top=`<div class="desk-top"><div class="scene-group date-girl">${girl(deskCast[0],dateSign(parts),0)}<div class="scene-caption"></div></div>${settings.calendar?'<div class="calendar-wrap"><section class="calendar" aria-label="Calendar"></section></div>':''}<div class="scene-group analog-girl" role="img" aria-label="Analog clock, ${parts.hour}:${parts.minute}">${girl(deskCast[1],analogSign(now),1)}<div class="desk-clock-caption">${smallTime(parts)}</div></div></div>`;
  const shelf=[['os',2],['disk',3],['cpu',4],['memory',5]].map(([kind,i])=>`<div class="scene-group metric-girl" data-metric="${kind}" role="img" aria-label="${metricLabel(kind,data,!widget)}">${girl(deskCast[i],metricSign(kind,data),i)}</div>`).join('');
  const status = widget && widgetDeskStatus();
  const note = status ? `<p class="desk-status" data-status="${status.status}" role="status">${status.text}</p>` : '';
  return `${top}<div class="desk-monitor">${note}<div class="desk-shelf">${shelf}</div></div>`;
}
function updateDeskStats() {
  if(!widget || settings.layout!=='desk')return;
  const data=deskStats(),status=widgetDeskStatus();
  $$('.metric-girl').forEach(element=>{const kind=element.dataset.metric;element.querySelector('.sign').innerHTML=metricSign(kind,data);element.setAttribute('aria-label',metricLabel(kind,data,!widget));});
  const label=$('.desk-status');if(label){label.textContent=status.text;label.dataset.status=status.status;}
}
function syncStatsSubscription(force=false) {
  if(!widget||parent===window)return;
  const enabled=settings.layout==='desk'&&!document.hidden&&statsAvailable===true;
  if(force||enabled!==statsSubscribed) {
    parent.postMessage({type:'nekomaci:stats-subscribe',enabled},location.origin);
    statsSubscribed=enabled;
  }
}
function renderScene(greet = false) {
  const now = new Date();
  const parts = clockParts(now,settings.hour24);
  const palette = PALETTES[settings.palette];
  scene.style.setProperty('--scale',settings.scale);
  document.documentElement.style.setProperty('--sign-ink',palette.ink);
  document.documentElement.style.setProperty('--sign-accent',palette.accent);
  scene.dataset.motion = settings.motion && !reducedMotion.matches ? 'on' : 'off';
  scene.dataset.arrangement=settings.layout;
  let html = '';
  if(settings.layout==='desk')html=renderDesk(parts,now);
  if (settings.layout === 'parade' || settings.layout === 'small') {
    html += `<div class="date-row"><div class="scene-group date-girl">${girl(cast[4],dateSign(parts),4)}<div class="scene-caption"></div></div>`;
    if (settings.calendar && settings.layout === 'parade') html += '<div class="calendar-wrap"><section class="calendar" aria-label="Calendar"></section></div>';
    html += '</div>';
  }
  if (settings.layout === 'small') {
    html += `<div class="small-clock"><div class="small-time">${smallTime(parts)}</div><div class="small-date">${smallDate(parts)}</div></div>`;
  }
  if (settings.layout !== 'small' && settings.layout !== 'desk') {
    html += '<div class="digital-clock">';
    html += pair(parts.digits.slice(0,2),0,'hour');
    html += '<div class="colon" aria-hidden="true"><i></i><i></i></div>';
    html += pair(parts.digits.slice(2),2,'minute');
    if (!settings.hour24) html += `<span class="scene-meridiem">${parts.meridiem}</span>`;
    html += '</div>';
  }
  scene.innerHTML = html;
  scene.setAttribute('aria-label',`${parts.hour}:${parts.minute}${settings.hour24 ? '' : ` ${parts.meridiem}`}, ${parts.weekday}, ${parts.month} ${parts.day}`);
  renderCalendar(now);
  lastDate = parts.isoDate;
  lastMinute = `${parts.isoDate}-${parts.hour}:${parts.minute}`;
  tick();
  fitScene();
  syncStatsSubscription();
  if (greet) greetCast();
}
function renderCalendar(now = new Date()) {
  const calendar = $('.calendar');
  if (!calendar) return;
  calendar.innerHTML = calendarMarkup(now,monthOffset);
}
function greetCast() {
  if (!settings.motion || reducedMotion.matches) return;
  clearTimeout(greetingTimer);
  scene.classList.remove('is-greeting','is-minute');
  void scene.offsetWidth;
  scene.classList.add('is-greeting');
  greetingTimer = setTimeout(() => scene.classList.remove('is-greeting'),900);
}
function tick() {
  const now = new Date();
  const parts = clockParts(now,settings.hour24);
  const minute = `${parts.isoDate}-${parts.hour}:${parts.minute}`;
  const analog=$('.analog-girl .sign');
  if(analog) {
    analog.innerHTML=analogSign(now);
    $('.analog-girl').setAttribute('aria-label',`Analog clock, ${parts.hour}:${parts.minute}`);
    if(minute!==lastMinute)$('.desk-clock-caption').innerHTML=smallTime(parts);
  }
  if (parts.isoDate !== lastDate || minute !== lastMinute) {
    // Minute updates do not replace the calendar or the user's focused control.
    if (parts.isoDate !== lastDate) {
      monthOffset = 0;
      const dateBox = $('.date-girl .sign');
      if (dateBox) dateBox.innerHTML = dateSign(parts);
      renderCalendar(now);
      lastDate = parts.isoDate;
    }
    $$('.time-girl .sign').forEach((sign,i) => {sign.innerHTML = digitSvg(parts.digits[i]);});
    if ($('.small-time')) $('.small-time').innerHTML = smallTime(parts);
    if ($('.small-date')) $('.small-date').innerHTML = smallDate(parts);
    if ($('.scene-meridiem')) $('.scene-meridiem').textContent = parts.meridiem;
    scene.setAttribute('aria-label',`${parts.hour}:${parts.minute}${settings.hour24 ? '' : ` ${parts.meridiem}`}, ${parts.weekday}, ${parts.month} ${parts.day}`);
    lastMinute = minute;
    if (settings.motion && !reducedMotion.matches) {
      scene.classList.add('is-minute');
      clearTimeout(greetingTimer);
      greetingTimer = setTimeout(() => scene.classList.remove('is-minute'),500);
    }
  }
  scene.dataset.colon = !settings.motion || reducedMotion.matches || parts.seconds%2===0 ? 'on' : 'off';
}
function scheduleTick() {
  clearTimeout(clockTimer);
  if (document.hidden) return;
  tick();
  clockTimer = setTimeout(scheduleTick,1000-(Date.now()%1000)+15);
}
function fitScene() {
  const available = sceneSpace.clientWidth;
  // The page can grow with the scene. Only the desktop iframe limits its height.
  const heightLimit = widget ? Math.max(100,window.innerHeight-38) / scene.offsetHeight : 1;
  const fit = Math.min(1,available/scene.offsetWidth,heightLimit);
  scene.style.transform = `scale(${fit})`;
  sceneSpace.style.height = `${scene.offsetHeight*fit}px`;
  // CSS transforms don't alter flex layout; position against the fitted bounds.
  const width = scene.offsetWidth*fit;
  const align = settings.position === 'right' ? available-width : settings.position === 'center' ? (available-width)/2 : 0;
  scene.style.marginLeft = `${Math.max(0,align)}px`;
  if (widget) {
    const sceneHeight = Math.ceil(scene.offsetHeight+44);
    const settingsHeight = settingsOpen ? $('#settings-panel').scrollHeight+48 : 0;
    parent.postMessage({type:'nekomaci:resize',width:Math.max(settingsOpen?300:0,Math.ceil(scene.offsetWidth+32)),height:Math.max(sceneHeight,settingsHeight),position:settings.position},location.origin);
  }
}
function syncControls() {
  // Keep the sample warning outside the scaled artwork, even on a narrow phone.
  if (!widget) $('#preview-label').textContent = settings.layout === 'desk' ? 'Web preview · Sample stats' : 'Web preview';
  $$('[data-layout]').forEach(button => button.setAttribute('aria-pressed',String(button.dataset.layout===settings.layout)));
  $$('[data-palette]').forEach(button => button.setAttribute('aria-pressed',String(button.dataset.palette===settings.palette)));
  $$('[data-scale]').forEach(button => button.setAttribute('aria-pressed',String(Number(button.dataset.scale)===settings.scale)));
  $$('[data-format]').forEach(button => button.setAttribute('aria-pressed',String((button.dataset.format==='24')===settings.hour24)));
  $$('[data-position]').forEach(button => button.setAttribute('aria-pressed',String(button.dataset.position===settings.position)));
  $('#calendar-toggle').checked = settings.calendar;
  $('#calendar-toggle').disabled = !['parade','desk'].includes(settings.layout);
  $('#motion-toggle').checked = settings.motion;
  $('#saved-note').textContent = durableSaveFailed ? 'Could not save to disk. Check widget-folder permissions.'
    : !storageAvailable ? 'Storage unavailable. Changes last for this visit.'
    : widget ? 'Settings stay on this Mac.' : 'Preview settings only affect this browser.';
}
function changeSettings(patch) {
  settings = normalizeSettings({...settings,...patch});
  if(settings.layout!=='desk')nativeStats={status:'loading',data:null};
  try { localStorage.setItem(storageKey,JSON.stringify(settings)); storageAvailable=true; }
  catch { storageAvailable=false; }
  syncControls();
  renderScene();
  if (widget && parent!==window) parent.postMessage({type:'nekomaci:settings',settings},location.origin);
}
function shuffle() {
  if (settings.layout === 'desk') deskCast = createCast(Math.random,6);
  else {
    const next = createCast();
    // In Solo, a new group can still show the same character.
    if (settings.layout === 'small' && next[4] === cast[4]) [next[0], next[4]] = [next[4], next[0]];
    cast = next;
  }
  renderScene(true);
}
function toggleSettings(open) {
  settingsOpen = open;
  $('#settings-panel').classList.toggle('is-open',open);
  const trigger = widget ? $('#widget-settings') : $('#preview-settings');
  trigger.setAttribute('aria-expanded',String(open));
  if (widget) fitScene();
  if (!open) trigger.focus();
  else if (widget) $('#close-settings').focus();
}
function showWallpaper(name) {
  preview.dataset.wallpaper = name;
  $$('.wallpaper-swatch').forEach(button => button.setAttribute('aria-pressed',String(button.dataset.wallpaper === name)));
}

document.addEventListener('click',event => {
  const button = event.target.closest('button');
  if (!button) return;
  if (button.dataset.layout) changeSettings({layout:button.dataset.layout});
  if (button.dataset.palette) changeSettings({palette:button.dataset.palette});
  if (button.dataset.scale) changeSettings({scale:Number(button.dataset.scale)});
  if (button.dataset.format) changeSettings({hour24:button.dataset.format==='24'});
  if (button.dataset.position) changeSettings({position:button.dataset.position});
  if (button.dataset.wallpaper) showWallpaper(button.dataset.wallpaper);
  if (button.dataset.monthStep) {monthOffset += Number(button.dataset.monthStep);renderCalendar();$('.calendar-nav[data-month-step="'+button.dataset.monthStep+'"]').focus({preventScroll:true});}
  if (button.hasAttribute('data-today')) {monthOffset=0;renderCalendar();$('[data-today]').focus({preventScroll:true});}
});
$('#calendar-toggle').addEventListener('change',event=>changeSettings({calendar:event.target.checked}));
$('#motion-toggle').addEventListener('change',event=>changeSettings({motion:event.target.checked}));
$('#shuffle').addEventListener('click',shuffle);
$('#widget-shuffle').addEventListener('click',shuffle);
$('#reset').addEventListener('click',()=>{
  monthOffset = 0;
  if (!widget) showWallpaper('paper');
  changeSettings(defaults);
});
if (!widget) {
  $('#preview-settings').addEventListener('click',()=>toggleSettings(!settingsOpen));
  $('#setup-button').addEventListener('click',()=>$('#setup-dialog').showModal());
  $('#close-setup').addEventListener('click',()=>$('#setup-dialog').close());
  $('#setup-dialog').addEventListener('click',event=>{if(event.target===$('#setup-dialog')){const r=event.target.getBoundingClientRect();if(event.clientX<r.left||event.clientX>r.right||event.clientY<r.top||event.clientY>r.bottom)event.target.close();}});
} else {
  $('#widget-settings').addEventListener('click',()=>toggleSettings(!settingsOpen));
  $('#close-settings').addEventListener('click',()=>toggleSettings(false));
  $('#setup-dialog').remove();
}
document.addEventListener('keydown',event=>{
  if (event.key === 'Escape' && settingsOpen && !$('#setup-dialog')?.hasAttribute('open')) toggleSettings(false);
});
document.addEventListener('visibilitychange',()=>{scheduleTick();syncStatsSubscription(true);});
window.addEventListener('pageshow',()=>{scheduleTick();syncStatsSubscription(true);});
window.addEventListener('pagehide',()=>{if(widget&&parent!==window)parent.postMessage({type:'nekomaci:stats-subscribe',enabled:false},location.origin);});
window.addEventListener('message',event=>{
  if(!widget || event.source!==parent || event.origin!==location.origin) return;
  if(event.data?.type==='nekomaci:measure') fitScene();
  if(event.data?.type==='nekomaci:capabilities') {statsAvailable=event.data.systemStats===true;syncStatsSubscription(true);updateDeskStats();}
  if(event.data?.type==='nekomaci:stats' && ['loading','live','unavailable','error'].includes(event.data.status)) {
    const data=event.data.status==='live'?validStats(event.data.data):null;
    nativeStats={status:event.data.status==='live'&&!data?'error':event.data.status,data:data||(event.data.status==='loading'?nativeStats.data:null)};
    updateDeskStats();
  }
  if(event.data?.type==='nekomaci:shuffle') shuffle();
  if(event.data?.type==='nekomaci:click' && Number.isFinite(event.data.x) && Number.isFinite(event.data.y)) {
    document.elementFromPoint(event.data.x,event.data.y)?.closest('button,label')?.click();
  }
  if(event.data?.type==='nekomaci:scroll' && settingsOpen && Number.isFinite(event.data.deltaY)) $('#settings-panel').scrollTop+=event.data.deltaY;
  if(event.data?.type==='nekomaci:restore') {
    settings=normalizeSettings(event.data.settings);
    try {localStorage.setItem(storageKey,JSON.stringify(settings));} catch {storageAvailable=false;}
    syncControls();renderScene();
  }
  if(event.data?.type==='nekomaci:save-failed') {durableSaveFailed=true;syncControls();if(settingsOpen)fitScene();}
  if(event.data?.type==='nekomaci:saved') {durableSaveFailed=false;syncControls();if(settingsOpen)fitScene();}
});
window.addEventListener('storage',event=>{if(event.key===storageKey||event.key===null){settings=readSettings();syncControls();renderScene();}});
reducedMotion.addEventListener('change',()=>renderScene());
window.addEventListener('resize',fitScene);
// Also fit after calendar navigation (months vary between four and six rows).
new ResizeObserver(fitScene).observe(scene);
syncControls();
renderScene();
scheduleTick();
