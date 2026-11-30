import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, sep } from 'node:path';
import { spawnSync } from 'node:child_process';
import { attachHost } from '../uebersicht-widgets/lib/companion/host.js';
import { DEFAULTS } from '../uebersicht-widgets/lib/companion/core.js';
import { STATS_INTERVAL_MS } from '../uebersicht-widgets/lib/companion/system-stats.js';

const origin='http://127.0.0.1:41416';
const flush=()=>new Promise(resolve=>setImmediate(resolve));
function fakeTimers(){
  let now=0;let nextId=1;const pending=new Map();
  return {
    setTimer(callback,delay){const id=nextId++;pending.set(id,{callback,at:now+delay});return id;},
    clearTimer(id){pending.delete(id);},
    advance(ms){
      now+=ms;
      const due=[...pending.entries()].filter(([,timer])=>timer.at<=now).sort((a,b)=>a[1].at-b[1].at);
      for(const [id,timer] of due){if(!pending.has(id))continue;pending.delete(id);timer.callback();}
    },
    pendingCount(){return pending.size;},
  };
}
const statsOutput=()=>[
  'NEKOMACI_STATS_BEGIN',
  'NEKOMACI_CPU_BEGIN',
  'Processes: 500 total, 2 running, 498 sleeping',
  'CPU usage: 5.00% user, 5.00% sys, 90.00% idle',
  'CPU usage: 12.50% user, 7.50% sys, 80.00% idle',
  'NEKOMACI_CPU_END',
  'NEKOMACI_MEM_BEGIN',
  'Mach Virtual Memory Statistics: (page size of 16384 bytes)',
  'Pages active: 1000.',
  'Pages wired down: 500.',
  'Pages occupied by compressor: 500.',
  'NEKOMACI_MEM_END',
  'NEKOMACI_HW_BEGIN',
  '163840000',
  '16384',
  'NEKOMACI_HW_END',
  'NEKOMACI_DISK_BEGIN',
  'Filesystem     1024-blocks      Used Available Capacity  Mounted on',
  '/dev/disk3s5     239362496 177546396  34041924    84%    /System/Volumes/Data',
  'NEKOMACI_DISK_END',
  'NEKOMACI_OS_BEGIN',
  'ProductName:\t\tmacOS',
  'ProductVersion:\t\t14.5',
  'BuildVersion:\t\t23F79',
  'NEKOMACI_OS_END',
  'NEKOMACI_STATS_END',
].join('\n');
async function harness(t,{legacy=false,run:override}={}) {
  const folder=await mkdtemp(join(tmpdir(),'nekomaci-host-'));
  const listeners=new Set();const sent=[];const commands=[];const waiters=new Map();
  const previous={window:globalThis.window,location:globalThis.location,fetch:globalThis.fetch};
  globalThis.location={origin};
  globalThis.window={innerWidth:1440,innerHeight:900,addEventListener:(_,fn)=>listeners.add(fn),removeEventListener:(_,fn)=>listeners.delete(fn)};
  const probes=[];
  globalThis.fetch=async (url,options={})=>{
    probes.push({url:String(url),method:options.method||'GET'});
    if(options.method==='HEAD')return {ok:false,status:403,text:async()=> 'Forbidden'};
    return {ok:true,status:200,text:async()=>legacy&&String(url).includes('/nekomaci/')?'<title>Übersicht</title>':'<meta name="nekomaci-app" content="3">'};
  };
  const frame={isConnected:true,src:origin+'/nekomaci/lib/companion/index.html?widget&hosted',parentElement:{style:{}},contentWindow:{postMessage:(data,target)=>{sent.push({data,target});waiters.get(data.type)?.(data);}}};
  frame.contentDocument={querySelector:()=>!legacy};
  const path=join(folder,legacy?'lib/companion':'nekomaci/lib/companion');
  await mkdir(path,{recursive:true});
  const shell=async command=>{
    const result=spawnSync('bash',['-c',command],{cwd:folder,encoding:'utf8'});
    if(result.status!==0) throw new Error(result.stderr);
    return result.stdout;
  };
  const run=async command=>{
    commands.push(command);
    return override ? override(command,shell) : shell(command);
  };
  const send=data=>{for(const listener of listeners)listener({origin,source:frame.contentWindow,data});};
  t.after(async()=>{
    Object.assign(globalThis,previous);
    const prefix=join(tmpdir(),'nekomaci-host-');
    assert.ok(folder.startsWith(prefix)&&!folder.slice(prefix.length).includes(sep));
    await rm(folder,{recursive:true});
  });
  const waitFor=type=>new Promise(resolve=>waiters.set(type,resolve));
  return {frame,run,send,sent,commands,listeners,path,waitFor,probes};
}
test('host restores durable settings from the new install path',async t=>{
  const h=await harness(t);
  await writeFile(join(h.path,'.settings.json'),JSON.stringify({...DEFAULTS,palette:'moss',scale:2}));
  await attachHost(h.frame,{run:h.run});
  const restore=h.sent.find(item=>item.data.type==='nekomaci:restore');
  assert.equal(restore.target,origin);
  assert.equal(restore.data.settings.palette,'moss');assert.equal(restore.data.settings.scale,2);
});
test('host supports legacy root paths and restores once that document loads',async t=>{
  const h=await harness(t,{legacy:true});
  await attachHost(h.frame,{run:h.run});
  assert.equal(h.frame.src,origin+'/lib/companion/index.html?widget&hosted');
  assert.deepEqual(h.probes.map(probe=>probe.method),['GET','GET']);
  assert.equal(h.sent.length,0,'Do not restore or measure a SPA fallback document');
  h.frame.contentDocument={querySelector:()=>true};
  await attachHost(h.frame,{run:h.run});
  assert.equal(h.listeners.size,1);
  assert.deepEqual(h.sent.find(item=>item.data.type==='nekomaci:restore').data.settings,DEFAULTS);
});
test('host validates and persists settings through the supplied shell bridge',{timeout:5000},async t=>{
  const h=await harness(t);await attachHost(h.frame,{run:h.run});
  const receipt=h.waitFor('nekomaci:saved');
  h.send({type:'nekomaci:settings',settings:{...DEFAULTS,palette:'sakura',position:'right',injection:"'; touch BAD; #"}});
  await receipt;
  const saved=JSON.parse(await readFile(join(h.path,'.settings.json'),'utf8'));
  assert.deepEqual(saved,{...DEFAULTS,palette:'sakura',position:'right'});
  assert.ok(!h.commands.at(-1).includes('touch BAD'));
});
test('host clamps dimensions and anchors to the selected desktop edge',async t=>{
  const h=await harness(t);await attachHost(h.frame);
  h.send({type:'nekomaci:resize',width:20000,height:30000,position:'right'});
  assert.deepEqual(h.frame.parentElement.style,{width:'1400px',height:'860px',left:'auto',right:'20px'});
  h.send({type:'nekomaci:resize',width:500,height:300,position:'center'});
  assert.equal(h.frame.parentElement.style.left,'calc(50vw - 250px)');
});
test('host rejects messages from unrelated windows and invalid dimensions',async t=>{
  const h=await harness(t);await attachHost(h.frame);
  for(const listener of h.listeners){
    listener({origin:'https://example.com',source:h.frame.contentWindow,data:{type:'nekomaci:resize',width:500,height:300}});
    listener({origin,source:{},data:{type:'nekomaci:resize',width:500,height:300}});
  }
  h.send({type:'nekomaci:resize',width:NaN,height:300});
  h.send({type:'nekomaci:resize',width:500,height:Infinity});
  assert.deepEqual(h.frame.parentElement.style,{});
});
test('host reports malformed durable state without failing the scene',async t=>{
  const h=await harness(t);await writeFile(join(h.path,'.settings.json'),'not json');
  await attachHost(h.frame,{run:h.run});
  assert.ok(h.sent.some(item=>item.data.type==='nekomaci:measure'));
  assert.ok(h.sent.some(item=>item.data.type==='nekomaci:save-failed'));
});
test('host ignores login-shell banner output before its settings receipt',async t=>{
  const h=await harness(t);
  await attachHost(h.frame,{run:async()=>`Welcome to my shell!\nNEKOMACI_SETTINGS=${JSON.stringify({...DEFAULTS,palette:'moss'})}`});
  assert.equal(h.sent.find(item=>item.data.type==='nekomaci:restore').data.settings.palette,'moss');
});
test('host rejects a save without a success receipt even if run resolves',{timeout:5000},async t=>{
  const h=await harness(t);await attachHost(h.frame,{run:async()=>''});
  const failed=h.waitFor('nekomaci:save-failed');
  h.send({type:'nekomaci:settings',settings:DEFAULTS});
  await failed;
  assert.ok(!h.sent.some(item=>item.data.type==='nekomaci:saved'));
});
test('host discovers a nested installation from an inert blank document',async t=>{
  const h=await harness(t);h.frame.src='data:text/html,%3Ctitle%3ELoading%3C/title%3E';h.frame.contentDocument={querySelector:()=>null};
  await attachHost(h.frame,{run:h.run});
  assert.equal(h.frame.src,origin+'/nekomaci/lib/companion/index.html?widget&hosted');
  assert.equal(h.probes.length,1);assert.equal(h.probes[0].method,'GET');
  assert.equal(h.commands.length,0);
});
test('React 16 adapter uses a load-triggering inert data document, not about:blank',async()=>{
  const jsx=await readFile(new URL('../uebersicht-widgets/nekomimi-scene.jsx',import.meta.url),'utf8');
  assert.match(jsx,/src="data:text\/html,/);
  assert.doesNotMatch(jsx,/src="about:blank"/);
});
test('host reports missing app markers rather than loading a recursive SPA',async t=>{
  const h=await harness(t);h.frame.src='about:blank';h.frame.contentDocument={querySelector:()=>null};
  const diagnostic={textContent:'',style:{}};h.frame.parentElement.querySelector=()=>diagnostic;
  globalThis.fetch=async()=>({ok:true,text:async()=>'<title>Übersicht</title>'});
  await attachHost(h.frame,{run:h.run});
  assert.equal(h.frame.src,'about:blank');assert.equal(diagnostic.style.display,'block');
  assert.match(diagnostic.textContent,/not found/);assert.equal(h.commands.length,0);
});
test('host accepts a save receipt followed by shell EXIT output',{timeout:5000},async t=>{
  const h=await harness(t);await attachHost(h.frame,{run:async()=> 'NEKOMACI_SAVED\nGoodbye from my shell\n'});
  const saved=h.waitFor('nekomaci:saved');h.send({type:'nekomaci:settings',settings:DEFAULTS});await saved;
  assert.equal(h.sent.at(-1).data.type,'nekomaci:saved');
});
test('host ignores both shell banners and trailing EXIT output around restored JSON',async t=>{
  const h=await harness(t);
  await attachHost(h.frame,{run:async()=>`Welcome!\nNEKOMACI_SETTINGS=${JSON.stringify({...DEFAULTS,palette:'sakura'})}\nNEKOMACI_SETTINGS_END\nGoodbye!`});
  assert.equal(h.sent.find(item=>item.data.type==='nekomaci:restore').data.settings.palette,'sakura');
});
test('host advertises native stats only after verifying the app document',async t=>{
  const h=await harness(t);const clock=fakeTimers();
  await attachHost(h.frame,{run:h.run,timers:clock});
  const capability=h.sent.find(item=>item.data.type==='nekomaci:capabilities');
  assert.deepEqual(capability.data,{type:'nekomaci:capabilities',systemStats:true,statsIntervalMs:STATS_INTERVAL_MS});
  assert.equal(capability.target,origin);
  assert.equal(clock.pendingCount(),0);
  assert.equal(h.commands.filter(command=>command.includes('NEKOMACI_STATS_BEGIN')).length,0);
});
test('browser-only host reports stats unavailable without shell or timer activity',async t=>{
  const h=await harness(t);const clock=fakeTimers();
  await attachHost(h.frame,{timers:clock});
  const capability=h.sent.find(item=>item.data.type==='nekomaci:capabilities');
  assert.equal(capability.data.systemStats,false);
  assert.equal(h.commands.length,0);
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  assert.deepEqual(h.sent.filter(item=>item.data.type==='nekomaci:stats').map(item=>item.data),[
    {type:'nekomaci:stats',status:'unavailable'},
  ]);
  assert.equal(h.commands.length,0);
  assert.equal(clock.pendingCount(),0);
  clock.advance(60000);await flush();
  assert.equal(h.commands.length,0);
});
test('host re-announces capabilities when the run bridge appears on the same document',async t=>{
  let statsCalls=0;
  const h=await harness(t,{run:async(command,base)=>{
    if(command.includes('NEKOMACI_STATS_BEGIN')){statsCalls+=1;return statsOutput();}
    return base(command);
  }});
  const clock=fakeTimers();
  await attachHost(h.frame,{timers:clock});
  const first=h.sent.filter(item=>item.data.type==='nekomaci:capabilities');
  assert.equal(first.length,1);assert.equal(first[0].data.systemStats,false);
  await attachHost(h.frame,{run:h.run,timers:clock});
  const announced=h.sent.filter(item=>item.data.type==='nekomaci:capabilities');
  assert.equal(announced.length,2);
  assert.equal(announced[1].data.systemStats,true);
  assert.equal(statsCalls,0);
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  await flush();
  assert.equal(statsCalls,1);
});
test('host samples stats only after an explicit boolean subscription',{timeout:5000},async t=>{
  let statsCalls=0;
  const h=await harness(t,{run:async(command,base)=>{
    if(command.includes('NEKOMACI_STATS_BEGIN')){statsCalls+=1;return statsOutput();}
    return base(command);
  }});
  const clock=fakeTimers();
  await attachHost(h.frame,{run:h.run,timers:clock});
  assert.equal(statsCalls,0);
  for(const enabled of ['true',1,null,undefined]) h.send({type:'nekomaci:stats-subscribe',enabled});
  assert.equal(statsCalls,0);
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  await flush();
  assert.equal(statsCalls,1);
  const messages=h.sent.filter(item=>item.data.type==='nekomaci:stats').map(item=>item.data);
  assert.deepEqual(messages.map(message=>message.status),['loading','live']);
  const live=messages.find(message=>message.status==='live');
  assert.equal(live.data.cpuPercent,20);
  assert.equal(live.data.memoryPercent,20);
  assert.equal(live.data.osName,'macOS');
  assert.equal(live.data.osVersion,'14.5');
  assert.ok(live.data.diskPercent>80&&live.data.diskPercent<85);
  assert.match(live.data.sampledAt,/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
  assert.equal(clock.pendingCount(),1);
  clock.advance(STATS_INTERVAL_MS);await flush();
  assert.equal(statsCalls,2);
  assert.equal(h.sent.filter(item=>item.data.type==='nekomaci:stats'&&item.data.status==='live').length,2);
  h.send({type:'nekomaci:stats-subscribe',enabled:false});
  assert.equal(clock.pendingCount(),0);
  clock.advance(STATS_INTERVAL_MS*3);await flush();
  assert.equal(statsCalls,2);
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  await flush();
  assert.equal(statsCalls,3);
});
test('host ignores stats subscriptions before the app document is verified',async t=>{
  const h=await harness(t,{legacy:true});const clock=fakeTimers();
  await attachHost(h.frame,{run:h.run,timers:clock});
  assert.equal(h.sent.length,0);
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  assert.equal(h.commands.filter(command=>command.includes('NEKOMACI_STATS_BEGIN')).length,0);
  assert.equal(clock.pendingCount(),0);
});
test('host rejects stats subscriptions from unrelated origins or windows',async t=>{
  const h=await harness(t);const clock=fakeTimers();
  await attachHost(h.frame,{run:h.run,timers:clock});
  for(const listener of h.listeners){
    listener({origin:'https://example.com',source:h.frame.contentWindow,data:{type:'nekomaci:stats-subscribe',enabled:true}});
    listener({origin,source:{},data:{type:'nekomaci:stats-subscribe',enabled:true}});
  }
  assert.equal(h.commands.filter(command=>command.includes('NEKOMACI_STATS_BEGIN')).length,0);
  assert.equal(clock.pendingCount(),0);
});
test('host stops native sampling when the scene frame disconnects',{timeout:5000},async t=>{
  let statsCalls=0;
  const h=await harness(t,{run:async(command,base)=>{
    if(command.includes('NEKOMACI_STATS_BEGIN')){statsCalls+=1;return statsOutput();}
    return base(command);
  }});
  const clock=fakeTimers();
  await attachHost(h.frame,{run:h.run,timers:clock});
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  await flush();
  assert.equal(statsCalls,1);
  assert.equal(clock.pendingCount(),1);
  h.frame.isConnected=false;
  clock.advance(STATS_INTERVAL_MS);await flush();
  assert.equal(statsCalls,1);
  assert.equal(clock.pendingCount(),0);
});
test('a reloaded scene document must subscribe again and cannot leak its timer',{timeout:5000},async t=>{
  let statsCalls=0;
  const h=await harness(t,{run:async(command,base)=>{
    if(command.includes('NEKOMACI_STATS_BEGIN')){statsCalls+=1;return statsOutput();}
    return base(command);
  }});
  const clock=fakeTimers();
  await attachHost(h.frame,{run:h.run,timers:clock});
  await attachHost(h.frame,{run:h.run,timers:clock});
  assert.equal(h.sent.filter(item=>item.data.type==='nekomaci:capabilities').length,1);
  h.send({type:'nekomaci:stats-subscribe',enabled:true});
  await flush();
  assert.equal(statsCalls,1);
  assert.equal(clock.pendingCount(),1);
  h.frame.contentDocument={querySelector:()=>true};
  await attachHost(h.frame,{run:h.run,timers:clock});
  assert.equal(clock.pendingCount(),0);
  assert.equal(h.sent.filter(item=>item.data.type==='nekomaci:capabilities').length,2);
  clock.advance(STATS_INTERVAL_MS*2);await flush();
  assert.equal(statsCalls,1);
});
