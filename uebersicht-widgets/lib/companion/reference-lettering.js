import { REFERENCE_DIGITS, REFERENCE_WORDS } from './reference-bitmaps.js';

export function bitmapPath(rows, dx=0, dy=0) {
  const path = rows.map((row,y)=>[...row].map((pixel,x)=>pixel==='1'
    ? `M${x+dx} ${y+dy}h1v1h-1z` : '').join('')).join('');
  return `<path d="${path}"/>`;
}
export function numberBitmap(value) {
  const string = String(value);
  const text = /^[0-9:.]+$/.test(string) ? string : '0';
  const colon = ['000','000','000','010','010','000','000','000','000','010','010','000','000','000'];
  const dot = ['000','000','000','000','000','000','000','000','000','000','000','010','010','000'];
  const characters = [...text].map(char=>char===':'?colon:char==='.'?dot:REFERENCE_DIGITS[Number(char)].rows);
  const rows = Array.from({length:14},(_,y)=>characters.map(char=>char[y]).join(''));
  return {rows,width:rows[0].length,height:14};
}
export function wordBitmap(value) {
  const key = String(value).toLowerCase();
  const word = Object.prototype.hasOwnProperty.call(REFERENCE_WORDS,key) ? REFERENCE_WORDS[key] : REFERENCE_WORDS.mon;
  return {rows:word.rows,width:word.rows[0].length,height:word.rows.length};
}
export function bitmapSvg(bitmap) {
  return `<svg class="reference-text" width="${bitmap.width}" height="${bitmap.height}" viewBox="0 0 ${bitmap.width} ${bitmap.height}" preserveAspectRatio="xMidYMid meet" shape-rendering="crispEdges" fill="currentColor" aria-hidden="true">${bitmapPath(bitmap.rows)}</svg>`;
}
export const numberSvg = value => bitmapSvg(numberBitmap(value));
export const wordSvg = value => bitmapSvg(wordBitmap(value));
