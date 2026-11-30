import { cardSvg } from './sign-art.js';
import { bitmapPath, numberBitmap } from './reference-lettering.js';

// Match the reference roles on first use; shuffling is still optional.
export const CLASSIC_CAST = [0,2,9,8,5,7];
export const SAMPLE_STATS = Object.freeze({cpuPercent:12,memoryPercent:42,diskPercent:27,osName:'macOS',osVersion:'15.0'});

export function analogAngles(date) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) throw new TypeError('Expected a valid clock date');
  const seconds=date.getSeconds()+date.getMilliseconds()/1000;
  return {hour:(date.getHours()%12+date.getMinutes()/60+seconds/3600)*30,minute:(date.getMinutes()+seconds/60)*6};
}
export function analogSign(date) {
  const {hour,minute}=analogAngles(date);
  const ticks=Array.from({length:12},(_,i)=>`<line class="dial-tick" x1="50" y1="5" x2="50" y2="${i%3===0?12:9}" transform="rotate(${i*30} 50 50)" stroke-width="${i%3===0?2:1}"/>`).join('');
  return cardSvg('0 0 100 100',`<g fill="none" stroke="currentColor" stroke-linecap="square">${ticks}<line class="hour-hand" x1="50" y1="50" x2="50" y2="26" stroke-width="3" transform="rotate(${hour} 50 50)"/><line class="minute-hand" x1="50" y1="50" x2="50" y2="14" stroke-width="2" transform="rotate(${minute} 50 50)"/></g><circle cx="50" cy="50" r="2.5" fill="currentColor"/>`);
}
export function validStats(data) {
  if (!data || typeof data!=='object' || data.osName!=='macOS' || typeof data.osVersion!=='string' || !/^\d+(?:\.\d+){0,3}$/.test(data.osVersion) || data.osVersion.length>24) return null;
  const values=['cpuPercent','memoryPercent','diskPercent'];
  if(values.some(key=>!Number.isFinite(data[key])||data[key]<0||data[key]>100))return null;
  return Object.fromEntries([...values.map(key=>[key,data[key]]),['osName','macOS'],['osVersion',data.osVersion],['sampledAt',typeof data.sampledAt==='string'?data.sampledAt:'']]);
}
const LABELS={cpu:'CPU',memory:'RAM',disk:'DISK',os:'macOS'};
const KEYS={cpu:'cpuPercent',memory:'memoryPercent',disk:'diskPercent'};
const PERCENT=['1100001','1100010','0000010','0000100','0000100','0001000','0001000','0010000','0010000','0100011','0100011','1000000','0000000','0000000'];
export function metricSign(kind,data=null) {
  data=validStats(data);
  const metric=Object.prototype.hasOwnProperty.call(LABELS,kind)?kind:'cpu';
  const title=`<text x="50" y="25" text-anchor="middle" font-family="ui-monospace,Menlo,monospace" font-size="${metric==='os'?21:24}" font-weight="600" fill="currentColor">${LABELS[metric]}</text>`;
  let value;
  if(!data) value='<text x="50" y="78" text-anchor="middle" font-family="ui-monospace,Menlo,monospace" font-size="32" fill="currentColor">—</text>';
  else {
    const text=metric==='os'?data.osVersion:String(Math.round(data[KEYS[metric]]));
    const number=numberBitmap(text);
    const rows=metric==='os'?number.rows:number.rows.map((row,i)=>row+'00'+PERCENT[i]);
    value=`<svg x="0" y="39" width="100" height="59" viewBox="0 0 ${rows[0].length} 14" preserveAspectRatio="xMidYMid meet" fill="currentColor">${bitmapPath(rows)}</svg>`;
  }
  return cardSvg('0 0 100 100',title+value);
}
export function metricLabel(kind,data,sample=false) {
  kind=Object.prototype.hasOwnProperty.call(LABELS,kind)?kind:'cpu';
  data=validStats(data);
  if(!data)return `${LABELS[kind]||'CPU'} unavailable`;
  const value=kind==='os'?`macOS ${data.osVersion}`:`${LABELS[kind]} ${Math.round(data[KEYS[kind]])} percent`;
  return sample?`${value}, sample value, not this device`:value;
}
