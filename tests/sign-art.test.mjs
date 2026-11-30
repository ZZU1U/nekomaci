import test from 'node:test';
import assert from 'node:assert/strict';
import { BOARDS, SIGN_INSET, boardMatrix, digitSvg, dateSign, renderGirl } from '../uebersicht-widgets/lib/companion/sign-art.js';
import { OVERLAYS } from '../uebersicht-widgets/lib/signs.js';

test('every pose has a full, valid paper plane in native art coordinates',()=>{
  assert.equal(BOARDS.length,10);
  for(let i=0;i<10;i++) {
    assert.equal(BOARDS[i].length,3);
    for(const [x,y] of BOARDS[i]) {assert.ok(x>=0&&x<=68);assert.ok(y>=0&&y<=150);}
    const [a,b,c,d,x,y]=boardMatrix(i);
    assert.ok([a,b,c,d,x,y].every(Number.isFinite));
    assert.ok(a*d-b*c>1000,'Cards are substantial surfaces, not leftover white slivers');
  }
});
test('covered cards use their full width, not the visible fragment between legs or hair',()=>{
  assert.ok(boardMatrix(7)[0]>28);
  assert.ok(boardMatrix(8)[0]>32);
  assert.ok(boardMatrix(9)[0]>21);
});
test('time digits preserve the source proportions with inset paper margins and no seams',()=>{
  for(const digit of '0123456789') {
    const art=digitSvg(digit);
    assert.ok(SIGN_INSET>=0.08 && SIGN_INSET<=0.12);
    assert.match(art,/x="0.1" y="0.1" width="0.8" height="0.8"/);
    assert.match(art,/preserveAspectRatio="xMidYMid meet"/);
    assert.match(art,/viewBox="0 0 9 14"/);
    assert.match(art,/<path d="M/);
    assert.doesNotMatch(art,/<rect/);
    assert.doesNotMatch(art,/<span/);
  }
});
test('each pose masks its paper and keeps its foreground overlay above the ink',()=>{
  for(let pose=0;pose<10;pose++) {
    const art=renderGirl(pose,digitSvg('8'),pose);
    assert.match(art,/maskUnits="userSpaceOnUse"/);
    assert.match(art,/255 255 255 0 -749/);
    assert.match(art,new RegExp(`pose${pose}\\.png`));
    assert.match(art,/class="sign" transform="matrix\(/);
    assert.doesNotMatch(art,/<div class="sign"/);
    if(OVERLAYS[pose]) assert.ok(art.indexOf('class="overlay"')>art.indexOf('class="sign-ink"'));
    else assert.doesNotMatch(art,/class="overlay"/);
  }
});
test('date lettering is pixel art on the same full-card plane for every weekday',()=>{
  for(const weekday of ['MON','TUE','WED','THU','FRI','SAT','SUN']) {
    for(const day of [1,9,10,30,31]) {
      const art=dateSign({weekday,day});
      assert.match(art,/viewBox="0 0 (18|19|20) 24"/);
      assert.match(art,/preserveAspectRatio="xMidYMid meet"/);
      assert.equal((art.match(/<path /g)||[]).length,2);
      assert.ok(!art.includes('undefined'));
    }
  }
});
test('invalid glyph or pose input cannot inject markup or break a sign',()=>{
  assert.equal(digitSvg('<script>'),digitSvg('0'));
  assert.equal(dateSign({weekday:'<script>',day:99}),dateSign({weekday:'MON',day:1}));
  assert.match(renderGirl(-1,digitSvg('3'),'slot"bad'),/data-pose="0"/);
  assert.doesNotMatch(renderGirl(99,digitSvg('3'),'slot"bad'),/id="[^\"]*"bad/);
});
