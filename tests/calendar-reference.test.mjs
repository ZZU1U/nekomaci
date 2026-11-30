import test from 'node:test';
import assert from 'node:assert/strict';
import { calendarCells } from '../uebersicht-widgets/lib/companion/core.js';
import { calendarMarkup } from '../uebersicht-widgets/lib/companion/calendar-view.js';

test('reference calendar starts on Sunday without changing the Monday-first default',()=>{
  const sunday=calendarCells(2026,10,0); // November 1, 2026 is a Sunday.
  const monday=calendarCells(2026,10);
  assert.equal(sunday.length,42);
  assert.equal(sunday[0],1);
  assert.equal(sunday[29],30);
  assert.equal(monday[6],1);
});
test('Sunday-first leap February includes every day exactly once',()=>{
  const cells=calendarCells(2028,1,0);
  assert.equal(cells[2],1); // Tuesday.
  assert.deepEqual(cells.filter(Boolean),Array.from({length:29},(_,i)=>i+1));
});
test('week start accepts only the two supported layouts',()=>{
  for(const start of [-1,2,null,'0',NaN]) assert.throws(()=>calendarCells(2026,10,start),/weekStartsOn/);
});
test('calendar uses compact Sunday-first reference labels and no decorative footer',()=>{
  const markup=calendarMarkup(new Date(2026,10,30));
  assert.ok(markup.indexOf('aria-label="Sunday"')<markup.indexOf('aria-label="Monday"'));
  assert.match(markup,/>Sun<\/span>/);
  assert.match(markup,/>Sat<\/span>/);
  assert.equal((markup.match(/class="calendar-day/g)||[]).length,35);
  assert.match(markup,/aria-current="date">.*?<span class="sr-only">30<\/span>/);
  assert.doesNotMatch(markup,/calendar-foot|ONE DAY AT A TIME/);
});
test('browsing another month does not incorrectly highlight the same day number',()=>{
  const markup=calendarMarkup(new Date(2026,10,30),1);
  assert.match(markup,/December 2026/);
  assert.doesNotMatch(markup,/aria-current/);
  assert.match(markup,/data-month-step="-1"/);
  assert.match(markup,/data-month-step="1"/);
  assert.match(markup,/data-today/);
});
test('calendar only reserves the weeks it needs, including real six-week months',()=>{
  const count=date=>(calendarMarkup(date).match(/class="calendar-day/g)||[]).length;
  assert.equal(count(new Date(2026,1,1)),28);
  assert.equal(count(new Date(2026,10,1)),35);
  assert.equal(count(new Date(2026,7,1)),42);
});
