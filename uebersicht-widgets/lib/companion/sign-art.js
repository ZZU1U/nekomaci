import { OVERLAYS } from '../signs.js';
import { bitmapPath, numberBitmap, wordBitmap } from './reference-lettering.js';

// Full paper planes, measured in the original 68 × 150 artwork. Unlike the old
// largest-white-blob boxes, these include paper hidden by hair, hands and legs.
// Each plane is [top-left, top-right, bottom-left]; its slight tilt is preserved.
export const BOARDS = [
  [[15,39], [53,39], [15,77]],
  [[19,49], [57,47], [21,87]],
  [[11,48], [49,48], [9,86]],
  [[13,61], [51,61], [13,99]],
  [[17,46], [56,46], [17,84]],
  [[12,79], [50,80], [11,118]],
  [[24,88], [62,85], [27,126]],
  [[18,109], [51,109], [18,148]],
  [[9,110], [47,110], [9,148]],
  [[21,107], [59,107], [21,146]],
];

export const SIGN_INSET = 0.10;
export function cardSvg(viewBox, body) {
  // Keep the full paper plane (including occluded parts), but leave a little
  // breathing room between the printed lettering and the card's outline.
  const size = 1 - SIGN_INSET*2;
  return `<svg class="card-glyph" x="${SIGN_INSET}" y="${SIGN_INSET}" width="${size}" height="${size}" viewBox="${viewBox}" preserveAspectRatio="xMidYMid meet" shape-rendering="crispEdges" fill="currentColor" aria-hidden="true">${body}</svg>`;
}
export function digitSvg(digit) {
  const value = /^[0-9]$/.test(String(digit)) ? digit : '0';
  const bitmap = numberBitmap(value);
  return cardSvg(`0 0 ${bitmap.width} ${bitmap.height}`,bitmapPath(bitmap.rows));
}
export function dateSign({weekday,day}) {
  const label = ['MON','TUE','WED','THU','FRI','SAT','SUN'].includes(weekday) ? weekday : 'MON';
  const number = String(Number.isInteger(day)&&day>=1&&day<=31?day:1).padStart(2,'0');
  const word = wordBitmap(label), date = numberBitmap(number);
  const width = Math.max(word.width,date.width), height = word.height+2+date.height;
  return cardSvg(`0 0 ${width} ${height}`,
    bitmapPath(word.rows,Math.floor((width-word.width)/2),0)+
    bitmapPath(date.rows,Math.floor((width-date.width)/2),word.height+2));
}
export function boardMatrix(pose) {
  const [origin,right,bottom] = BOARDS[pose] || BOARDS[0];
  return [right[0]-origin[0],right[1]-origin[1],bottom[0]-origin[0],bottom[1]-origin[1],...origin];
}
export function renderGirl(pose, content, slot, kind='') {
  const index = Number.isInteger(pose)&&pose>=0&&pose<BOARDS.length?pose:0;
  const id = `card-${index}-${String(slot).replace(/[^a-zA-Z0-9-]/g,'-')}`;
  // Resolve from this module, not the document: the static build also has a
  // clean root entry, and may be hosted under a /repository/ URL prefix.
  const source = new URL(`../../img/girls/pose${index}.png`,import.meta.url).href;
  const overlay = new URL(`../../img/girls/ov${index}.png`,import.meta.url).href;
  // The original paper is white/off-white (some poses use #fdfcfc). Extract it
  // at the pixel level, instead of painting a white rectangle over the artwork.
  // RGB sums >= 750 become opaque; other pixels remain untouched. Existing
  // foreground overlays above the ink also protect white cuffs/boots on paper.
  return `<div class="girl ${kind}" data-pose="${index}" style="--slot:${Number(slot)||0}">
    <img src="${source}" alt="" draggable="false">
    <svg class="sign-ink" viewBox="0 0 68 150" aria-hidden="true">
      <defs>
        <filter id="${id}-paper" color-interpolation-filters="sRGB"><feColorMatrix type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  255 255 255 0 -749"/></filter>
        <mask id="${id}-mask" maskUnits="userSpaceOnUse" x="0" y="0" width="68" height="150" style="mask-type:alpha"><image href="${source}" width="68" height="150" filter="url(#${id}-paper)"/></mask>
      </defs>
      <g mask="url(#${id}-mask)"><g class="sign" transform="matrix(${boardMatrix(index).join(' ')})">${content}</g></g>
    </svg>
    ${OVERLAYS[index] ? `<img class="overlay" src="${overlay}" alt="" draggable="false">` : ''}
  </div>`;
}
