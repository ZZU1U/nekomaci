import test from 'node:test';
import assert from 'node:assert/strict';
import { REFERENCE_DIGITS, REFERENCE_WORDS, REFERENCE_SOURCE } from '../uebersicht-widgets/lib/companion/reference-bitmaps.js';
import { numberBitmap, numberSvg, wordSvg } from '../uebersicht-widgets/lib/companion/reference-lettering.js';

test('reference glyphs retain their original source coordinates and provenance',()=>{
  assert.equal(REFERENCE_DIGITS.length,10);
  assert.match(REFERENCE_SOURCE.url,/haka\.sakura\.ne\.jp\/neko\/neko_clock\.nar$/);
  assert.match(REFERENCE_SOURCE.sha256,/^[a-f0-9]{64}$/);
  for(let i=0;i<10;i++) {
    const glyph=REFERENCE_DIGITS[i];
    assert.equal(glyph.source,`shell/master/surface${2000+i}.png`);
    assert.deepEqual(glyph.bounds,[0,0,8,13]);
    assert.equal(glyph.rows.length,14);
    assert.ok(glyph.rows.every(row=>/^[01]{9}$/.test(row)));
    assert.ok(glyph.rows.some(row=>row.includes('1')));
  }
});
test('every calendar month, weekday and clock caption uses source lettering',()=>{
  for(const word of ['january','february','march','april','may','june','july','august','september','october','november','december','sun','mon','tue','wed','thu','fri','sat','hour','minute','date','week']) {
    const glyph=REFERENCE_WORDS[word];
    assert.ok(glyph,word);
    assert.ok(glyph.rows.every(row=>/^[01]+$/.test(row)&&row.length===glyph.rows[0].length));
    assert.match(wordSvg(word),/class="reference-text"/);
    assert.match(wordSvg(word),/<path d="M/);
  }
});
test('numeric lettering composes dates, years and compact times without a fallback font',()=>{
  for(const value of ['0','31','2026','23:59']) {
    const bitmap=numberBitmap(value);
    assert.equal(bitmap.rows.length,14);
    assert.equal(bitmap.width,bitmap.rows[0].length);
    assert.match(numberSvg(value),/shape-rendering="crispEdges"/);
    assert.doesNotMatch(numberSvg(value),/<text/);
  }
});
test('unknown words and numeric markup cannot inject HTML',()=>{
  assert.equal(wordSvg('__proto__'),wordSvg('mon'));
  assert.equal(numberSvg('<script>'),numberSvg('0'));
});

function counters(rows) {
  const height=rows.length,width=rows[0].length,seen=new Set(),holes=[];
  for(let y=0;y<height;y++) for(let x=0;x<width;x++) {
    const key=y*width+x;
    if(rows[y][x]!=='0'||seen.has(key))continue;
    const stack=[[x,y]],pixels=[];let exterior=false;seen.add(key);
    while(stack.length) {
      const [cx,cy]=stack.pop();pixels.push([cx,cy]);
      if(cx===0||cy===0||cx===width-1||cy===height-1)exterior=true;
      for(const [nx,ny] of [[cx-1,cy],[cx+1,cy],[cx,cy-1],[cx,cy+1]]) {
        if(nx<0||ny<0||nx>=width||ny>=height||rows[ny][nx]!=='0')continue;
        const next=ny*width+nx;if(!seen.has(next)){seen.add(next);stack.push([nx,ny]);}
      }
    }
    if(!exterior)holes.push(pixels);
  }
  return holes;
}
test('zero is an open ring, not a top hole above a filled lower block',()=>{
  const rows=REFERENCE_DIGITS[0].rows;
  assert.deepEqual(REFERENCE_DIGITS[0].corrections,[{kind:'open-counter',bounds:[3,3,5,10]}]);
  for(let y=3;y<=10;y++) assert.equal(rows[y],'011000110');
  assert.equal(rows[1],'011111110');
  assert.equal(rows[12],'011111110');
  const holes=counters(rows);
  assert.equal(holes.length,1);
  assert.equal(holes[0].length,24);
  assert.ok(holes[0].some(([x,y])=>x===4&&y===7));
});
test('the other enclosed digits retain their expected open counters',()=>{
  for(const [digit,count] of [[6,1],[8,2],[9,1]]) {
    const holes=counters(REFERENCE_DIGITS[digit].rows);
    assert.equal(holes.length,count,`digit ${digit}`);
    assert.ok(holes.every(hole=>hole.length>=6),`digit ${digit} has visible counters`);
  }
});
test('clock, year and calendar combinations all use the corrected zero',()=>{
  for(const [text,offsets] of [['00:00',[0,9,21,30]],['2026',[9]],['10',[9]],['20',[9]],['30',[9]]]) {
    const bitmap=numberBitmap(text);
    for(const offset of offsets)for(let y=3;y<=10;y++) {
      assert.equal(bitmap.rows[y].slice(offset+3,offset+6),'000',`${text} at row ${y}`);
      assert.equal(bitmap.rows[y][offset+1],'1');
      assert.equal(bitmap.rows[y][offset+7],'1');
    }
  }
});
