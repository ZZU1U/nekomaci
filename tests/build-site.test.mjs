import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, lstat, realpath, rm, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, sep } from 'node:path';
import { SITE_FILES, rootEntry, buildSite } from '../tools/build-site.mjs';

async function fixture(t) {
  const prefix=join(tmpdir(),'nekomaci-site-test-');
  const root=await mkdtemp(prefix);
  t.after(async()=>{assert.ok(root.startsWith(prefix)&&!root.slice(prefix.length).includes(sep));await rm(root,{recursive:true});});
  const companion=join(root,'uebersicht-widgets/lib/companion');
  const girls=join(root,'uebersicht-widgets/img/girls');
  await mkdir(companion,{recursive:true});await mkdir(girls,{recursive:true});
  for(const name of SITE_FILES)await writeFile(join(companion,name),name==='index.html'?'<meta name="nekomaci-app" content="3"><link href="studio.css"><script src="app.js"></script>':'fixture');
  await writeFile(join(root,'uebersicht-widgets/lib/signs.js'),'export const OVERLAYS = {};');
  for(let i=0;i<10;i++)await writeFile(join(girls,`pose${i}.png`),'fixture png');
  for(const i of [0,1,4,6,7,8,9])await writeFile(join(girls,`ov${i}.png`),'fixture png');
  await writeFile(join(root,'LICENSE'),'fixture code license');await writeFile(join(root,'NOTICE'),'fixture asset notice');
  return {root,companion};
}
test('root entry rewrites only relative resources, preserving anchors and external links',()=>{
  const result=rootEntry('<link href="studio.css"><script src="app.js"></script><a href="#home">home</a><a href="https://example.com/">source</a>');
  assert.match(result,/href="\.\/lib\/companion\/studio\.css"/);
  assert.match(result,/src="\.\/lib\/companion\/app\.js"/);
  assert.match(result,/href="#home"/);assert.match(result,/href="https:\/\/example\.com\/"/);
});
test('the actual landing page and widget entry resolve the same bundled assets under a project prefix', async () => {
  const source = await readFile(new URL('../uebersicht-widgets/lib/companion/index.html', import.meta.url), 'utf8');
  const site = 'https://example.com/nekomaci/';
  const companion = site + 'lib/companion/';
  const assets = (html, base) => [...html.matchAll(/\b(?:src|href)="([^"#:]+)"/g)]
    .map(([,path]) => new URL(path, base).href);
  const bundled = assets(rootEntry(source), site);
  assert.deepEqual(bundled, assets(source, companion));
  assert.ok(bundled.includes(companion + 'app.js'));
  for (const url of bundled) assert.ok(SITE_FILES.some(file => url === companion + file), url);
});

test('the Mac quickstart is available without JavaScript and widget setup stays optional', async () => {
  const readme = await readFile(new URL('../README.md', import.meta.url), 'utf8');
  const html = rootEntry(await readFile(new URL('../uebersicht-widgets/lib/companion/index.html', import.meta.url), 'utf8'));
  const commands = 'make app\nopen .native-build/Nekomaci.app';
  const [page, widget] = html.split('<dialog');
  assert.ok(readme.includes(commands));
  assert.ok(page.includes(commands));
  assert.doesNotMatch(page, /install\.sh/);
  assert.match(widget, /\.\/install\.sh --dry-run/);
  const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map(([,id]) => id);
  assert.equal(new Set(ids).size, ids.length, 'each browser and widget control has one target');
  for (const [,id] of html.matchAll(/aria-(?:controls|labelledby)="([^"]+)"/g)) assert.ok(ids.includes(id), id);
});

test('static build includes the clean site, not local preferences, raw archives or legacy code',async t=>{
  const {root,companion}=await fixture(t);
  await writeFile(join(companion,'.settings.json'),'PRIVATE SETTINGS');
  await writeFile(join(companion,'private-unused.js'),'PRIVATE UNUSED SOURCE');
  await writeFile(join(root,'uebersicht-widgets/lib/config.js'),'legacy');
  const output=await buildSite(root);
  assert.equal(output,join(await realpath(root),'dist'));
  assert.match(await readFile(join(output,'index.html'),'utf8'),/\.\/lib\/companion\/app\.js/);
  assert.match(await readFile(join(output,'lib/companion/index.html'),'utf8'),/src="app\.js\?v=[a-f0-9]{12}"/);
  for(const name of SITE_FILES)assert.ok((await lstat(join(output,'lib/companion',name))).isFile());
  for(const name of ['lib/companion/.settings.json','lib/companion/private-unused.js','lib/config.js','nekor34','monitor'])await assert.rejects(lstat(join(output,name)),{code:'ENOENT'});
  assert.equal(await readFile(join(output,'NOTICE.txt'),'utf8'),'fixture asset notice');
});
test('both static entries invalidate changed assets without changing the source widget', async t => {
  const {root, companion} = await fixture(t);
  const source = await readFile(join(companion, 'index.html'), 'utf8');
  async function build() {
    const output = await buildSite(root);
    const html = await readFile(join(output, 'lib/companion/index.html'), 'utf8');
    assert.equal(await readFile(join(output, 'index.html'), 'utf8'), rootEntry(html));
    assert.equal(await readFile(join(companion, 'index.html'), 'utf8'), source);
    const [, css, js] = html.match(/href="(studio\.css\?v=[a-f0-9]{12})".*src="(app\.js\?v=[a-f0-9]{12})"/);
    return {css, js};
  }
  const original = await build();
  await writeFile(join(companion, 'app.js'), 'updated script');
  const script = await build();
  assert.notEqual(script.js, original.js);
  assert.equal(script.css, original.css);
  await writeFile(join(companion, 'studio.css'), 'updated styles');
  const styles = await build();
  assert.equal(styles.js, script.js);
  assert.notEqual(styles.css, script.css);
});
test('rebuilding an owned dist removes stale generated files',async t=>{
  const {root}=await fixture(t);const output=await buildSite(root);
  await writeFile(join(output,'stale.txt'),'stale');await buildSite(root);
  await assert.rejects(lstat(join(output,'stale.txt')),{code:'ENOENT'});
});
test('build refuses to replace an unmarked directory or linked output',async t=>{
  const first=await fixture(t);await mkdir(join(first.root,'dist'));await writeFile(join(first.root,'dist/keep.txt'),'keep');
  await assert.rejects(buildSite(first.root),/unmarked dist/);
  assert.equal(await readFile(join(first.root,'dist/keep.txt'),'utf8'),'keep');
  const second=await fixture(t);await symlink(first.root,join(second.root,'dist'));
  await assert.rejects(buildSite(second.root),/linked dist/);
  assert.ok((await lstat(join(second.root,'dist'))).isSymbolicLink());
});
