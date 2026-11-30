import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, symlink, realpath, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, resolve, join, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
const assets=join(root,'uebersicht-widgets');
const run=(path,...args)=>spawnSync('bash',[join(root,'install.sh'),'--widgets-dir',path,...args],{encoding:'utf8'});
async function fixture(t) {
  const prefix=join(tmpdir(),'nekomaci-install-');
  const folder=await mkdtemp(prefix);
  t.after(async()=>{
    // Only delete the exact isolated test directory created above, never links' targets.
    assert.ok(folder.startsWith(prefix) && !folder.slice(prefix.length).includes(sep));
    await rm(folder,{recursive:true});
  });
  return folder;
}
test('installer adds one widget and leaves another widget unchanged',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'widgets');
  await mkdir(widgets);await writeFile(join(widgets,'other.jsx'),'keep me');
  const result=run(widgets);
  assert.equal(result.status,0,result.stderr);
  assert.equal(await realpath(join(widgets,'nekomaci')),assets);
  assert.equal(await readFile(join(widgets,'other.jsx'),'utf8'),'keep me');
  assert.deepEqual((await readdir(widgets)).sort(),['nekomaci','other.jsx']);
});
test('installer is idempotent',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'widgets');
  assert.equal(run(widgets).status,0);
  const second=run(widgets);
  assert.equal(second.status,0);assert.match(second.stdout,/already installed/);
  assert.deepEqual(await readdir(widgets),['nekomaci']);
});
test('installer refuses an existing different directory without changing it',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'widgets');
  await mkdir(join(widgets,'nekomaci'),{recursive:true});
  await writeFile(join(widgets,'nekomaci','important.txt'),'untouched');
  const result=run(widgets);
  assert.equal(result.status,1);assert.match(result.stderr,/Refusing to replace/);
  assert.equal(await readFile(join(widgets,'nekomaci','important.txt'),'utf8'),'untouched');
});
test('installer refuses a conflicting or broken symlink',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'widgets');
  await mkdir(widgets);await symlink(join(folder,'missing'),join(widgets,'nekomaci'));
  assert.equal(run(widgets).status,1);
});
test('installer handles the old widgets-root link without adding a recursive link',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'widgets');
  await symlink(assets,widgets);
  const before=await readdir(assets);
  const result=run(widgets);
  assert.equal(result.status,0);assert.match(result.stdout,/Legacy root link/);
  assert.deepEqual(await readdir(assets),before);
  assert.equal(await realpath(widgets),assets);
});
test('dry run does not create even the widgets directory',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'not created');
  const result=run(widgets,'--dry-run');
  assert.equal(result.status,0);assert.match(result.stdout,/Would create widget link/);
  assert.deepEqual(await readdir(folder),[]);
});
test('installer works with spaces in the widgets path',async t=>{
  const folder=await fixture(t);const widgets=join(folder,'Application Support','My Widgets');
  assert.equal(run(widgets).status,0);
  assert.equal(await realpath(join(widgets,'nekomaci')),assets);
});
test('installer reports invalid arguments',()=>{
  const result=run('/unused','--unknown');
  assert.equal(result.status,1);assert.match(result.stderr,/Unknown option/);
  const missing=spawnSync('bash',[join(root,'install.sh'),'--widgets-dir'],{encoding:'utf8'});
  assert.equal(missing.status,1);assert.match(missing.stderr,/Missing path/);
});
test('installer rejects recursive destinations beneath its own source',()=>{
  const result=run(join(assets,'lib','not-created-widgets'),'--dry-run');
  assert.equal(result.status,1);assert.match(result.stderr,/recursive installation/);
});
test('installer refuses ambiguous parent traversal paths',()=>{
  const result=run('/tmp/elsewhere/../widgets','--dry-run');
  assert.equal(result.status,1);assert.match(result.stderr,/without \.\. components/);
});
