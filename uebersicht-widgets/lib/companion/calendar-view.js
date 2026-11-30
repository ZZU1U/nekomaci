import { calendarCells, monthAtOffset } from './core.js';
import { numberSvg, wordSvg } from './reference-lettering.js';

const WEEKDAYS = ['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];

export function calendarMarkup(now, monthOffset=0) {
  const {year,month} = monthAtOffset(now,monthOffset);
  const monthName = new Date(year,month,1).toLocaleDateString('en',{month:'long'});
  const isCurrent = year===now.getFullYear() && month===now.getMonth();
  const weekdays = WEEKDAYS.map(day=>`<span class="weekday" aria-label="${day}">${wordSvg(day.slice(0,3))}<span class="sr-only">${day.slice(0,3)}</span></span>`).join('');
  const cells = calendarCells(year,month,0);
  while(cells.length>28 && cells.slice(-7).every(day=>day===null)) cells.splice(-7);
  const days = cells.map(day=>{
    const today = isCurrent && day===now.getDate();
    return `<span class="calendar-day${today?' today':''}"${today?' aria-current="date"':''}>${day?numberSvg(day)+`<span class="sr-only">${day}</span>`:''}</span>`;
  }).join('');
  return `<div class="calendar-top"><button class="calendar-nav" type="button" data-month-step="-1" aria-label="Previous month">‹</button><button class="calendar-month" type="button" data-today title="Return to this month" aria-label="${monthName} ${year}. Return to current month">${wordSvg(monthName)}${numberSvg(year)}<span class="sr-only">${monthName} ${year}</span></button><button class="calendar-nav" type="button" data-month-step="1" aria-label="Next month">›</button></div><div class="calendar-weekdays">${weekdays}</div><div class="calendar-grid">${days}</div>`;
}
