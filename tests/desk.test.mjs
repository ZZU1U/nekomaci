import test from 'node:test';
import assert from 'node:assert/strict';
import { DEFAULTS, normalizeSettings, createCast } from '../uebersicht-widgets/lib/companion/core.js';
import { CLASSIC_CAST, SAMPLE_STATS, analogAngles, analogSign, metricSign, metricLabel, validStats } from '../uebersicht-widgets/lib/companion/desk.js';

test('classic desk is optional and does not change the default clock settings',()=>{
  assert.equal(DEFAULTS.layout,'parade');
  assert.equal(normalizeSettings({layout:'desk'}).layout,'desk');
  assert.equal(normalizeSettings({layout:'unknown'}).layout,'parade');
  assert.equal(new Set(CLASSIC_CAST).size,6);
  assert.ok(CLASSIC_CAST.every(pose=>pose>=0&&pose<10));
});
test('desk shuffling returns six unique companions while legacy casts still have five',()=>{
  assert.equal(createCast(()=>0.5).length,5);
  const cast=createCast(()=>0.5,6);
  assert.equal(cast.length,6);assert.equal(new Set(cast).size,6);
  assert.equal(createCast(()=>0.5,10).length,10);
  for(const size of [0,11,1.5,null,'6'])assert.throws(()=>createCast(Math.random,size),/count/);
});
test('analog hands use local time and include minute/second contributions',()=>{
  assert.deepEqual(analogAngles(new Date(2026,0,1,12,0,0)),{hour:0,minute:0});
  assert.deepEqual(analogAngles(new Date(2026,0,1,3,15,0)),{hour:97.5,minute:90});
  assert.deepEqual(analogAngles(new Date(2026,0,1,6,30,0)),{hour:195,minute:180});
  const late=analogAngles(new Date(2026,0,1,23,59,30));
  assert.ok(Math.abs(late.hour-359.75)<1e-9);
  assert.equal(late.minute,357);
  assert.throws(()=>analogAngles(new Date('invalid')),/valid clock date/);
});
test('analog face is drawn on the same padded card plane as the digits',()=>{
  const face=analogSign(new Date(2026,0,1,3,15));
  assert.equal((face.match(/class="dial-tick"/g)||[]).length,12);
  assert.match(face,/class="hour-hand".*?rotate\(97.5 50 50\)/);
  assert.match(face,/class="minute-hand".*?rotate\(90 50 50\)/);
  assert.match(face,/x="0.1" y="0.1" width="0.8" height="0.8"/);
});
test('stat cards use only validated summaries and never turn errors into fake zeroes',()=>{
  assert.ok(validStats(SAMPLE_STATS));
  for(const data of [null,{}, {...SAMPLE_STATS,cpuPercent:NaN},{...SAMPLE_STATS,memoryPercent:101},{...SAMPLE_STATS,diskPercent:-1},{...SAMPLE_STATS,osVersion:'<script>'}]) {
    assert.equal(validStats(data),null);
    assert.match(metricSign('cpu',data),/>—<\/text>/);
  }
  for(const kind of ['cpu','memory','disk','os']) {
    assert.doesNotMatch(metricSign(kind,SAMPLE_STATS),/>—<\/text>/);
    assert.match(metricLabel(kind,SAMPLE_STATS,true),/sample value, not this device/);
  }
});
