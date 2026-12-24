#!/usr/bin/env node
import { createHash } from 'node:crypto';
import { copyFile, lstat, mkdir, readFile, realpath, rm, writeFile } from 'node:fs/promises';
import { dirname, join, resolve, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const SITE_FILES = [
  'index.html','app.js','core.js','host.js','system-stats.js','desk.js','sign-art.js',
  'calendar-view.js','reference-bitmaps.js','reference-lettering.js',
  'studio.css','reference-calendar.css','reference-lettering.css','widget-settings.css','desk.css','favicon.svg',
];
const MARKER = '.nekomaci-build.json';
const projectRoot = resolve(dirname(fileURLToPath(import.meta.url)),'..');
const resourceAttribute = /\b(src|href)="([^"]*)"/g;

export function rootEntry(html) {
  return html.replace(resourceAttribute,(original,attribute,value)=>{
    if(!value || /^(?:[a-z][a-z0-9+.-]*:|\/|#)/i.test(value))return original;
    return `${attribute}="./lib/companion/${value}"`;
  });
}

// A returning visitor can receive new HTML but still have the previous clock's
// scripts and styles cached. Version direct asset URLs in both static entries.
async function versionedEntry(directory) {
  const html = await readFile(join(directory, 'index.html'), 'utf8');
  const versions = new Map();
  for (const [, , name] of html.matchAll(resourceAttribute)) {
    if (!SITE_FILES.includes(name) || name === 'index.html' || versions.has(name)) continue;
    const bytes = await readFile(join(directory, name));
    versions.set(name, createHash('sha256').update(bytes).digest('hex').slice(0, 12));
  }
  return html.replace(resourceAttribute, (original, attribute, name) =>
    versions.has(name) ? `${attribute}="${name}?v=${versions.get(name)}"` : original);
}

export async function buildSite(project=projectRoot) {
  const root=await realpath(project);
  const output=resolve(root,'dist');
  // Only the canonical project's owned dist directory may ever be replaced.
  if(dirname(output)!==root || output===root)throw new Error('Invalid build output');
  let existing;
  try {existing=await lstat(output);} catch(error) {if(error.code!=='ENOENT')throw error;}
  if(existing) {
    if(existing.isSymbolicLink()||!existing.isDirectory())throw new Error('Refusing to replace non-directory or linked dist');
    let marker;try {marker=JSON.parse(await readFile(join(output,MARKER),'utf8'));}catch{}
    if(marker?.generator!=='nekomaci')throw new Error('Refusing to replace an unmarked dist directory');
    await rm(output,{recursive:true});
  }
  await mkdir(join(output,'lib/companion'),{recursive:true});
  await mkdir(join(output,'img/girls'),{recursive:true});
  await writeFile(join(output,MARKER),JSON.stringify({generator:'nekomaci',format:1})+'\n');
  async function copy(source,target) {
    const info=await lstat(source);
    const canonical=await realpath(source);
    if(info.isSymbolicLink()||!info.isFile()||!canonical.startsWith(root+sep))throw new Error('Build inputs must be regular files inside the project');
    await copyFile(source,target);
  }
  for(const name of SITE_FILES)await copy(join(root,'uebersicht-widgets/lib/companion',name),join(output,'lib/companion',name));
  await copy(join(root,'uebersicht-widgets/lib/signs.js'),join(output,'lib/signs.js'));
  for(let i=0;i<10;i++)await copy(join(root,`uebersicht-widgets/img/girls/pose${i}.png`),join(output,`img/girls/pose${i}.png`));
  for(const i of [0,1,4,6,7,8,9])await copy(join(root,`uebersicht-widgets/img/girls/ov${i}.png`),join(output,`img/girls/ov${i}.png`));
  const html=await versionedEntry(join(output,'lib/companion'));
  await writeFile(join(output,'lib/companion/index.html'),html);
  await writeFile(join(output,'index.html'),rootEntry(html));
  await copy(join(root,'LICENSE'),join(output,'LICENSE.txt'));
  await copy(join(root,'NOTICE'),join(output,'NOTICE.txt'));
  return output;
}
if(process.argv[1] && import.meta.url===pathToFileURL(resolve(process.argv[1])).href) {
  const output=await buildSite();
  console.log(`Static site built → ${output}\nNo website was deployed. Review artwork rights before public hosting.`);
}
