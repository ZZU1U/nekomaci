#!/usr/bin/env node
import { readdir } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
const root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
const folders=['uebersicht-widgets/lib/companion','tools'];
for(const folder of folders)for(const entry of await readdir(join(root,folder),{withFileTypes:true})) {
  if(!entry.isFile()||! /\.(?:mjs|js)$/.test(entry.name))continue;
  const result=spawnSync(process.execPath,['--check',join(root,folder,entry.name)],{stdio:'inherit'});
  if(result.error)throw result.error;
  if(result.status!==0)process.exit(result.status||1);
}
const shell=spawnSync('bash',['-n',join(root,'install.sh')],{stdio:'inherit'});
if(shell.error)throw shell.error;
if(shell.status!==0)process.exit(shell.status||1);
console.log('All browser/tool modules and installer syntax pass.');
