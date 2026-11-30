import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { once } from 'node:events';

test('preview serves from a symlinked checkout and confines reads to its canonical asset root',{timeout:10000},async t=>{
  const prefix=join(tmpdir(),'nekomaci-preview-');
  const folder=await mkdtemp(prefix);
  const alias=join(folder,'project-link');
  const root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
  await symlink(root,alias);
  const child=spawn(process.execPath,['--preserve-symlinks-main',join(alias,'tools/preview.mjs')],{env:{...process.env,PORT:'0'},stdio:['ignore','pipe','pipe']});
  t.after(async()=>{
    if(child.exitCode===null){const exited=once(child,'exit');child.kill('SIGTERM');await exited;}
    assert.ok(folder.startsWith(prefix)&&!folder.slice(prefix.length).includes(sep));
    await rm(folder,{recursive:true});
  });
  const origin=await new Promise((resolve,reject)=>{
    let output='';child.stdout.on('data',data=>{output+=data;const match=output.match(/http:\/\/127\.0\.0\.1:\d+/);if(match)resolve(match[0]);});
    child.once('error',reject);child.once('exit',code=>reject(new Error(`Preview exited early: ${code}`)));
  });
  const home=await fetch(origin);
  assert.equal(home.status,200);assert.match(await home.text(),/name="nekomaci-app" content="3"/);
  const style=await fetch(origin+'/lib/companion/studio.css');
  assert.equal(style.status,200);assert.match(style.headers.get('content-type'),/text\/css/);
  const traversal=await fetch(origin+'/%2e%2e%2fREADME.md');
  assert.equal(traversal.status,403);
  const method=await fetch(origin+'/lib/companion/index.html',{method:'POST'});
  assert.equal(method.status,405);
});
